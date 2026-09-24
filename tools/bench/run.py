#!/usr/bin/env python3
"""Reproducible like-for-like benchmark harness for Phantom, GTK4 and Qt6.

Runs the same scene (1120x640 window, 20x15 grid of labels updated every
frame) in three programs under a private headless weston compositor, so no
desktop session is disturbed and no window appears on the user's screen.

For every program it records:

  * spawn -> first presented frame (wall clock, from the harness),
  * frame interval percentiles reported by the program itself,
  * CPU time per frame (getrusage user+sys delta / measured frames),
  * peak and current RSS,
  * queued-callback -> presented-frame latency percentiles.

The programs measure their own intervals; this script only starts them,
timestamps their READY marker, and aggregates repeated runs.

Usage:
  tools/bench/run.py                 # 3 runs of each program, default scene
  tools/bench/run.py --runs 5
  tools/bench/run.py --skip-build    # reuse zig-out/bin and the C binaries
  tools/bench/run.py --json out.json

The Zig build is *not* run by default: build with
  /home/sifr/Workspaces/negative-build/bin/with-build-lock zig build -Doptimize=ReleaseFast
first (or pass --build to let the script call plain `zig build`).
"""
import argparse
import json
import os
import shutil
import statistics
import subprocess
import sys
import tempfile
import threading
import time

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
BENCH_DIR = os.path.join(ROOT, "tools", "bench")
OUT_DIR = os.path.join(ROOT, "bench-out")


def log(msg):
    print(msg, file=sys.stderr, flush=True)


def build_refs():
    gtk_src = os.path.join(BENCH_DIR, "gtk4", "main.c")
    gtk_bin = os.path.join(OUT_DIR, "gtk4-labels")
    qt_src = os.path.join(BENCH_DIR, "qt6", "main.cpp")
    qt_bin = os.path.join(OUT_DIR, "qt6-labels")
    os.makedirs(OUT_DIR, exist_ok=True)
    flags = subprocess.check_output(["pkg-config", "--cflags", "--libs", "gtk4"], text=True).split()
    subprocess.check_call(["cc", gtk_src, "-O2", "-o", gtk_bin, *flags])
    flags = subprocess.check_output(["pkg-config", "--cflags", "--libs", "Qt6Widgets"], text=True).split()
    subprocess.check_call(["g++", "-fPIC", "-O2", qt_src, "-o", qt_bin, *flags])
    return gtk_bin, qt_bin


def start_weston(runtime_dir):
    socket = "phantom-bench"
    log_path = os.path.join(runtime_dir, "weston.log")
    proc = subprocess.Popen(
        [
            "weston",
            "--backend=headless-backend.so",
            f"--socket={socket}",
            "--width=1120",
            "--height=640",
            "--idle-time=0",
            f"--log={log_path}",
        ],
        env={**os.environ, "XDG_RUNTIME_DIR": runtime_dir},
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    deadline = time.monotonic() + 20
    while time.monotonic() < deadline:
        if os.path.exists(os.path.join(runtime_dir, socket)):
            return proc, socket
        if proc.poll() is not None:
            raise RuntimeError("weston exited during startup; see " + log_path)
        time.sleep(0.05)
    proc.kill()
    raise RuntimeError("weston did not create its socket in 20 s")


def run_once(cmd, env, marker, timeout):
    """Spawn one measurement program; return (wall_ms, metrics_dict)."""
    t0 = time.monotonic()
    proc = subprocess.Popen(
        cmd,
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        bufsize=1,
    )
    wall = {"ms": None}
    metrics = {}
    stdout_lines = []
    stderr_lines = []

    def read_stream(stream, sink):
        for line in stream:
            sink.append(line)
            if wall["ms"] is None and marker in line:
                wall["ms"] = (time.monotonic() - t0) * 1000.0
            if any(m in line for m in _METRIC_MARKERS):
                brace = line.find("{")
                if brace >= 0:
                    try:
                        metrics.update(json.loads(line[brace:]))
                    except json.JSONDecodeError:
                        pass

    threads = [
        threading.Thread(target=read_stream, args=(proc.stdout, stdout_lines), daemon=True),
        threading.Thread(target=read_stream, args=(proc.stderr, stderr_lines), daemon=True),
    ]
    for t in threads:
        t.start()
    try:
        proc.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        proc.kill()
        proc.wait()
        raise RuntimeError("timeout after %ss: %s" % (timeout, " ".join(cmd)))
    for t in threads:
        t.join(timeout=2)
    if proc.returncode != 0:
        raise RuntimeError(
            "exit %d: %s\n%s" % (proc.returncode, " ".join(cmd), "".join(stderr_lines[-20:]))
        )
    if wall["ms"] is None:
        raise RuntimeError("no %r marker from %s\n%s" % (marker, cmd[0], "".join(stdout_lines[-10:])))
    if not metrics:
        raise RuntimeError("no metrics line from %s\n%s" % (cmd[0], "".join(stdout_lines[-10:])))
    return wall["ms"], metrics


_METRIC_MARKERS = ("PHANTOM_METRICS ", "GTK4_METRICS ", "QT6_METRICS ")


def median_field(runs, path):
    vals = []
    for r in runs:
        cur = r
        ok = True
        for key in path:
            if isinstance(cur, dict) and key in cur:
                cur = cur[key]
            else:
                ok = False
                break
        if ok and isinstance(cur, (int, float)):
            vals.append(float(cur))
    return statistics.median(vals) if vals else None


def summarize(name, runs):
    return {
        "app": name,
        "runs": len(runs),
        "frames": int(median_field(runs, ["metrics", "frames"]) or 0),
        "spawn_to_first_frame_ms": median_field(runs, ["wall_ms"]),
        "startup_ms": median_field(runs, ["metrics", "startup_ms"]),
        "cpu_ms_per_frame": median_field(runs, ["metrics", "cpu_ms_per_frame"]),
        "rss_peak_kb": median_field(runs, ["metrics", "rss_peak_kb"]),
        "frame_p50_ms": median_field(runs, ["metrics", "frame_ms", "p50"]),
        "frame_p95_ms": median_field(runs, ["metrics", "frame_ms", "p95"]),
        "frame_p99_ms": median_field(runs, ["metrics", "frame_ms", "p99"]),
        "frame_max_ms": median_field(runs, ["metrics", "frame_ms", "max"]),
        "latency_p50_ms": median_field(runs, ["metrics", "latency_ms", "p50"]),
        "latency_p95_ms": median_field(runs, ["metrics", "latency_ms", "p95"]),
        "latency_n": median_field(runs, ["metrics", "latency_ms", "n"]),
    }


def fmt(v, digits=2):
    return "—" if v is None else ("%.*f" % (digits, v))


def print_table(rows):
    header = [
        "app",
        "spawn→frame (ms)",
        "frame p50",
        "frame p95",
        "frame p99",
        "CPU ms/frame",
        "peak RSS (MB)",
        "queue→present p50",
        "queue→present p95",
    ]
    print()
    print("| " + " | ".join(header) + " |")
    print("|" + "|".join(["---"] * len(header)) + "|")
    for r in rows:
        print(
            "| %s | %s | %s | %s | %s | %s | %s | %s | %s |"
            % (
                r["app"],
                fmt(r["spawn_to_first_frame_ms"]),
                fmt(r["frame_p50_ms"]),
                fmt(r["frame_p95_ms"]),
                fmt(r["frame_p99_ms"]),
                fmt(r["cpu_ms_per_frame"], 3),
                fmt((r["rss_peak_kb"] or 0) / 1024.0, 1),
                fmt(r["latency_p50_ms"]),
                fmt(r["latency_p95_ms"]),
            )
        )
    print()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--runs", type=int, default=3)
    ap.add_argument("--warmup", type=int, default=30)
    ap.add_argument("--frames", type=int, default=300)
    ap.add_argument("--json", default=os.path.join(OUT_DIR, "bench.json"))
    ap.add_argument("--build", action="store_true", help="run zig build -Doptimize=ReleaseFast")
    ap.add_argument("--skip-build", action="store_true", help="do not build the C references")
    ap.add_argument("--only", default="", help="comma list: phantom,gtk4,qt6")
    args = ap.parse_args()

    if args.build:
        subprocess.check_call(["zig", "build", "-Doptimize=ReleaseFast"], cwd=ROOT)
    phantom = os.path.join(ROOT, "zig-out", "bin", "phantom-bench")
    gtk_bin = os.path.join(OUT_DIR, "gtk4-labels")
    qt_bin = os.path.join(OUT_DIR, "qt6-labels")
    if not os.access(phantom, os.X_OK):
        sys.exit("missing %s — build with: zig build -Doptimize=ReleaseFast" % phantom)
    if not args.skip_build:
        gtk_bin, qt_bin = build_refs()

    wanted = [w.strip() for w in args.only.split(",") if w.strip()] or [
        "phantom",
        "phantom-software",
        "gtk4",
        "qt6",
    ]
    for name, path in (("gtk4", gtk_bin), ("qt6", qt_bin)):
        if name in wanted and not os.access(path, os.X_OK):
            sys.exit("missing %s — run without --skip-build" % path)

    tmp = tempfile.mkdtemp(prefix="phantom-bench-")
    os.chmod(tmp, 0o700)
    weston = None
    all_runs = {}
    try:
        weston, socket = start_weston(tmp)
        base_env = {
            **os.environ,
            "XDG_RUNTIME_DIR": tmp,
            "WAYLAND_DISPLAY": socket,
            "GDK_BACKEND": "wayland",
            "QT_QPA_PLATFORM": "wayland",
        }
        base_env.pop("PHANTOM_FORCE_SOFTWARE", None)
        total = args.warmup + args.frames
        commands = {
            "phantom": (
                [
                    phantom,
                    "--scene",
                    "labels",
                    "--warmup",
                    str(args.warmup),
                    "--frames",
                    str(args.frames),
                    "--repeats",
                    "1",
                    "--post-every",
                    "3",
                ],
                "PHANTOM_FIRST_FRAME",
                total + 60,
                {},
            ),
            "phantom-software": (
                [
                    phantom,
                    "--scene",
                    "labels",
                    "--warmup",
                    str(args.warmup),
                    "--frames",
                    str(args.frames),
                    "--repeats",
                    "1",
                    "--post-every",
                    "3",
                ],
                "PHANTOM_FIRST_FRAME",
                total + 60,
                # The CPU-rasterised wl_shm fallback used when no Vulkan ICD
                # exists; measured separately so it is never mixed up with the
                # GPU path.
                {"PHANTOM_FORCE_SOFTWARE": "1", "PHANTOM_DISABLE_WSI": "1"},
            ),
            "gtk4": ([gtk_bin], "READY", total + 120, {}),
            "qt6": ([qt_bin], "READY", total + 120, {}),
        }
        for name in wanted:
            cmd, marker, timeout, extra_env = commands[name]
            runs = []
            for i in range(args.runs):
                env = dict(base_env)
                env.update(extra_env)
                env.update({"PHANTOM_MAX_FRAMES": str(total + 2)})
                if name.startswith("phantom"):
                    env["PHANTOM_METRICS_JSON"] = os.path.join(tmp, "phantom-%d.json" % i)
                wall_ms, metrics = run_once(cmd, env, marker, timeout)
                runs.append({"wall_ms": wall_ms, "metrics": metrics})
                log("%s run %d: spawn=%.1f ms %s" % (name, i + 1, wall_ms, json.dumps(metrics)))
            all_runs[name] = runs
    finally:
        if weston is not None:
            weston.terminate()
            try:
                weston.wait(timeout=10)
            except subprocess.TimeoutExpired:
                weston.kill()
        shutil.rmtree(tmp, ignore_errors=True)

    rows = [summarize(name, runs) for name, runs in all_runs.items()]
    print_table(rows)
    os.makedirs(os.path.dirname(args.json), exist_ok=True)
    with open(args.json, "w") as f:
        json.dump({"scene": "labels", "warmup": args.warmup, "frames": args.frames, "runs": args.runs, "rows": rows, "raw": all_runs}, f, indent=2)
    print("wrote", args.json)


if __name__ == "__main__":
    main()
