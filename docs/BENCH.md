# Benchmarks

Phantom is compared with GTK4 and Qt6 on one scene, one host, one measurement
definition. The table below is the current result set. Raw JSON is in
`docs/bench/labels.json`; the harness transcript is in
`docs/bench/harness.log`.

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
| Phantom (Vulkan WSI) | 169.3 ms | 16.65 ms | 17.40 ms | 17.94 ms | 10.11 ms | 299.9 MB | 10.49 ms | 11.59 ms |
| Phantom (wl_shm CPU) | 29.2 ms | 16.69 ms | 17.27 ms | 18.22 ms | 12.68 ms | 7.1 MB | 12.58 ms | 13.22 ms |
| GTK4 4.24.2 | 239.0 ms | 16.67 ms | 16.80 ms | 18.21 ms | 32.15 ms | 478.5 MB | 9.38 ms | 10.06 ms |
| Qt6 6.12.1 | 35.4 ms | 15.89 ms | 17.00 ms | 17.73 ms | 4.94 ms | 62.6 MB | 14.11 ms | 15.20 ms |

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
  p50. Phantom's p95 is slightly above GTK's and Qt's; its p99 sits between
  theirs. No pacing win is claimed.
- **Startup.** Phantom's Vulkan path starts in 169 ms, GTK4 in 239 ms and Qt6 in
  35 ms. The wl_shm path starts in 29 ms, the same order as Qt6.
  `PHANTOM_TRACE_STARTUP=1` attributes the Vulkan path's time to device
  creation on the NVIDIA ICD, not to layout or text.
- **CPU per frame.** Phantom is 10.11 ms, GTK4 is 32.15 ms and Qt6 is 4.94 ms.
  Phantom is about twice Qt6 and about a third of GTK4. It is not the cheapest
  CPU frame in the room.
- **Memory.** Phantom's Vulkan path peaks at 299.9 MB, GTK4 at 478.5 MB, Qt6 at
  62.6 MB, and Phantom's wl_shm path at 7.1 MB. The Vulkan gap is the NVIDIA
  driver's per-client floor for this scene. Phantom's default path uses more
  memory than Qt6 and less than GTK4 in this table; the number is not presented
  as a win.
- **Queue to present.** Phantom is 10.49 ms at p50, GTK4 is 9.38 ms and Qt6 is
  14.11 ms. The definition excludes compositor transit and input delivery, so
  it is not typing latency on real hardware.
- **No GPU-time claim.** `render_ms` remains vsync-wait dominated. There are no
  Vulkan timestamp queries, so no column in this table is GPU cost.

## Caveats

- One machine, one driver, one compositor. A lavapipe, Intel and AMD baseline is
  missing.
- Frame pacing and CPU numbers move by roughly 10 to 20 percent between sessions
  on a busy host. Peak RSS and startup time move more: the same binaries
  differed by more than 50 percent in peak RSS across sessions on this host
  while frame and CPU medians stayed within a few percent. Compare rows inside
  one session, and rerun on a quiet machine before treating a small difference
  as real.
- The two Phantom rows are the same scene and the same binary with different
  present paths. The wl_shm row exists as a portability fallback, not as the
  recommended desktop mode.
- GTK4 and Qt6 are mature toolkits measured through their normal application
  paths. They do more per frame than Phantom in areas the scene does not
  exercise, such as accessibility trees and theme resolution.
- The scene measures labels, layout and presentation. It does not measure text
  shaping, images, video, scrolling or input latency.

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
