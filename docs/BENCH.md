# Benchmarks

Phantom is compared with GTK4 and Qt6 on one scene, one host, one measurement
definition. The table below is the current result set (re-measured for the
Turn 7 SSBO/ring pass; raw JSON in `docs/bench/labels.json`). One environment
caveat changes what the Phantom row means on this host — read it before
quoting any number: under weston's headless backend the NVIDIA ICD reports
no present support on any queue family, so the harness measures Phantom's
Vulkan→`wl_shm` fallback. True-WSI numbers follow separately.

## Host and method

- CPU: Ryzen 7 7435HS
- GPU: RTX 4060 Laptop, NVIDIA ICD
- Session: Wayland
- Zig: 0.17.1
- GTK: 4.24.2
- Qt: 6.12.1
- Harness: `tools/bench/run.sh`, a private headless weston, three runs

Each program draws the same 1120×640 window with a 20×15 grid of labels. Every
label is renumbered every frame, so no program can cache the text runs. Each run
has 30 warmup frames followed by 300 measured frames. The harness interleaves
the programs run by run and reports the median of the three runs for each field.

## Results

Medians of three runs:

| app | spawn to first frame | frame p50 | frame p95 | frame p99 | CPU ms/frame | peak RSS | queue to present p50 | queue to present p95 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Phantom (Vulkan→shm fallback*) | 187.2 ms | 16.70 ms | 18.71 ms | 19.45 ms | 10.89 ms | 215.6 MB | 11.06 ms | 12.84 ms |
| Phantom (wl_shm CPU) | 32.3 ms | 16.70 ms | 18.01 ms | 19.39 ms | 13.60 ms | 10.1 MB | 13.21 ms | 14.02 ms |
| GTK4 4.24.2 | 262.8 ms | 16.67 ms | 18.15 ms | 19.03 ms | 29.10 ms | 383.0 MB | 8.87 ms | 9.82 ms |
| Qt6 6.12.1 | 37.2 ms | 15.98 ms | 17.36 ms | 18.22 ms | 5.39 ms | 61.1 MB | 14.04 ms | 15.29 ms |

\* WSI unavailable under headless weston on this driver (see below); this row
is the offscreen-Vulkan render + `wl_shm` present fallback. GPU timestamp
(`VkQueryPool`, period 1.0 ns) p50 on this row: **277 µs/frame** (median of
the three runs' p50s in `docs/bench/labels.json` raw metrics); `null` on the
pure-CPU row, as expected.

## Column definitions

- **spawn to first frame.** Wall clock from the harness `Popen` to the program's
  own READY marker. This is cold start as the user sees it, including loader,
  driver and window setup.
- **frame percentiles.** Interval between completed frames, captured in process:
  Phantom at `present()` return, GTK at the frame-clock tick callback, Qt at
  `paintEvent` completion. The compositor is the pacer, so all four land near
  16.7 ms.
- **CPU ms/frame.** `getrusage(RUSAGE_SELF)` user plus system delta divided by
  measured frames. All four programs do the same work per frame.
- **peak RSS.** `VmHWM` from `/proc/self/status` for the whole process.
- **queue to present.** Time from posting a callback to the frame that consumes
  it: `g_idle_add` for GTK, `QTimer::singleShot(0)` for Qt, and
  `Runtime.postEvent` for Phantom. Each program records 100 or 101 samples per
  run. The definition excludes kernel and compositor transit, so it is the
  framework's own queue-to-pixel pacing cost, not end-to-end key latency.

## What the numbers say

- **Frame pacing is a tie.** All four present near the compositor's vsync at
  p50. At the start of this pass Phantom's fallback row measured 36.73 ms p50
  (25.45 ms CPU); the SSBO/ring/CPU work brought it to vsync parity.
- **Startup.** Phantom's Vulkan path starts in 187 ms, GTK4 in 263 ms and Qt6
  in 37 ms. The wl_shm path starts in 32 ms, the same order as Qt6.
  `PHANTOM_TRACE_STARTUP=1` attributes the Vulkan path's time to device
  creation on the NVIDIA ICD, not to layout or text.
- **CPU per frame (fallback row).** Phantom is 10.89 ms, GTK4 is 29.10 ms and
  Qt6 is 5.39 ms. Phantom is about twice Qt6 and about a third of GTK4 on
  this path. Phase timing (`PHANTOM_FRAME_TIMING=1`, labels): build 0.40 ms,
  layout 0.03 ms, encode 0.29 ms — the remaining fallback cost is the
  2.9 MB/frame GPU→shm readback copy (bpftrace: 943 MB over 330 frames from
  `Runtime.present`) plus compositor-paced waits, which WSI does not pay.
- **Memory.** Phantom's Vulkan path peaks at 215.6 MB, GTK4 at 383.0 MB, Qt6
  at 61.1 MB, and Phantom's wl_shm path at 10.1 MB. The Vulkan gap is the
  NVIDIA driver's per-client floor for this scene.
- **Queue to present.** Phantom is 11.06 ms at p50, GTK4 is 8.87 ms and Qt6 is
  14.04 ms. The definition excludes compositor transit and input delivery, so
  it is not typing latency on real hardware.
- **GPU time is now measured.** `VkQueryPool` timestamp pairs
  (TOP_OF_PIPE..BOTTOM_OF_PIPE, reset in-command with `vkCmdResetQueryPool`
  because lavapipe's host-form dispatch is null) report real GPU µs in
  `PHANTOM_METRICS_JSON` as `gpu_us`: fallback p50 277 µs, WSI p50 46 µs
  (period 1.0 ns on the RTX 4060 Laptop; skipped gracefully when a driver
  reports period 0). `render_ms` in frame-timing output remains a wall-clock
  phase time, not GPU cost.

## True WSI measurement (nested weston)

Under weston's headless backend this NVIDIA ICD reports present support 0 on
every queue family (verified with a C probe; 1 under the desktop compositor),
so the harness above cannot measure WSI here — reproduced identically on the
pre-pass baseline. Measured instead under a nested wayland-backend weston
(same labels scene/protocol, 3 runs, medians of the run values):

| run | CPU ms/frame | GPU µs p50 | internal startup |
|---|---:|---:|---:|
| 1 | 0.720 | 45.8 | 173 ms |
| 2 | 0.733 | 45.8 | 174 ms |
| 3 | 0.707 | 45.6 | 168 ms |

Frame p50 there is ~1.4 ms because MAILBOX presenting is unthrottled in the
nested compositor, so frame intervals are **not** comparable with the vsync
rows above; CPU/frame (getrusage) is. On that basis Phantom WSI at
~0.72 ms CPU/frame beats Qt6's 5.39 ms headless-harness CPU on this host —
claimed only with both environments labeled exactly as here.

## Reproduce

```sh
zig build -Doptimize=ReleaseFast
tools/bench/run.sh --runs 3 --json bench-out/latest.json
```

`run.sh` refuses to start without `zig-out/bin/phantom-bench` and never calls
`zig build` itself, so it cannot race a concurrent build. It starts its own
headless weston and never opens a window on the desktop. The GTK4 and Qt6
reference programs are built with `cc` and `g++` on first use from
`tools/bench/gtk4/` and `tools/bench/qt6/`.

The JSON contains the aggregate rows plus every raw run. `docs/bench/labels.json`
is the result set behind the table above.
