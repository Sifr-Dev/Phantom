# Phantom bench — first same-hardware head-to-head (2025-02-07)

_Measured on this host (Ryzen 7 7435HS, RTX 4060 Laptop, Wayland/umbriel,
Zig 0.17.1, Linux). Nanoui column = the hillclimb binary built from the
2025-01-06 clone, run unmodified on this host (its `--only nanoui` scenes;
`hillclimb/README.md` methodology: 30 warmup, 300 frames ×3, lowest median;
our host-rendered CPU phases). Phantom column = `phantom-bench` (this repo,
examples/bench), same host, same date, WSI present; per-300-frame window
arithmetic means, three repeats, warmup 30 frames excluded once per process.
The harness does not calculate a median or choose the best repeat._

| scene | nanoui frame CPU (their labels: build+layout+paint) | phantom build+layout | phantom build+layout+encode | nanoui encode CPU |
|---|---:|---:|---:|---:|
| text (300 changing labels) | **0.374 ms** | 0.103 + 0.038 = **0.141 ms** | **0.166 ms** | 4.34 ms (CPU raster) |
| boxes (600 moving boxes) | **0.238 ms** | 0.127 + 0.016 = **0.143 ms** | **0.146 ms** | 75.5 ms (CPU raster) |
| dashboard (12 cards) | **0.104 ms** | 0.055 + 0.007 = **0.062 ms** | **0.065 ms** | 54.0 ms (CPU raster) |

Phantom `render_ms` (WSI): 18.0/11.9/17.1 ms — vsync-wait dominated, **not** GPU
time (no timestamps yet). Nanoui GPU column on Linux: 0.000 (no Metal) — their
CPU-raster numbers above are the comparable ones.

Repeat-to-repeat variance ≤ 2% per scene (build: 0.101–0.103 text,
0.125–0.127 boxes, 0.055 dashboard; layout std ≤ 0.002).

## Current shadowed-boxes measurement (2025-03-31)

The scene now renders 600 moving rounded rectangles with shadows. It was
rebuilt with `zig build -Doptimize=ReleaseSmall` and run on the same host and
compositor with `PHANTOM_FRAME_TIMING=1 ./zig-out/bin/phantom-bench --scene boxes`.
These are arithmetic means over independent 300-frame windows after warmup:

| Window | Build | Layout | Encode | Build+layout | Including encode | `render_ms` |
|---|---:|---:|---:|---:|---:|---:|
| 1 | 0.162 ms | 0.042 ms | 0.006 ms | 0.204 ms | 0.210 ms | 6.747 ms |
| 2 | 0.161 ms | 0.041 ms | 0.006 ms | 0.202 ms | 0.208 ms | 6.752 ms |
| 3 | 0.159 ms | 0.042 ms | 0.005 ms | 0.201 ms | 0.206 ms | 6.738 ms |

`render_ms` includes presentation synchronization and is not a GPU timestamp.
The older `0.143 ms` boxes entry was for plain rectangles and is not comparable
to this scene. No nanoui remeasurement or GPU/CPU superiority claim is made.

## What this does and does not prove

**Historical comparison:** in the older table, Phantom's CPU-side frame cost
(view build + flexbox layout + quad construction) is ~2.0–2.3× lower than
nanoui's on those older scenes, plus ~15–150× lower encode CPU. Their encode
number is the cost of software Gaussian shadows + blend rasterization; ours is
a direct quad build. This is not a claim about the remeasured shadowed scene.

**Does not — stated plainly (owner correction applied, 2025-02-07):**
0. **This host has no CPU graphics output.** All presentation is GPU; the
   CPU-raster comparisons above are compute-only evidence. Presentation
   claims require GPU timestamps; until then, none are made.
1. **Different work per scene.** Their labels carry real text machinery
   (grapheme clusters, wrap caches, composite glyphs) — ours are single-line
   plain labels. Their boxes include rounded corners and 8-sample Gaussian
   shadows. The current Phantom boxes scene has rounded rectangles and shadows
   too, but its geometry and shadow filter are not identical to nanoui's. The
   older `0.143 ms` plain-rectangle result must not be presented as the cost of
   the current shadowed scene. See the remeasurement below.
2. **Feature asymmetry cuts the other way too:** nanoui ships motion, IME,
   accessibility on Apple, webview, kit components, mobile. Phantom ships a
   terminal, a FLAC decoder, and a 12-widget kit. Neither suite's number
   prices in what the other can't do.
3. **Warmup is once per process**, shared across scenes if run with the
   default `--repeats`; per-scene invocations were used for this table.
4. **No claims beyond CPU phases.** Present path (WSI vs their GL/EGL vs CPU
   raster) is unmeasured in both suites on identical drivers/compositors.
5. **One machine.** Ryzen 7 7435HS only. No Apple silicon, no Intel iGPU, no
   Mutter/KWin yet.

## The comparison axes that are valid on this host

This machine's CPU has **no graphics output** (Ryzen 7 7435HS) — every frame
presents through the RTX 4060 (Vulkan/WSI). Therefore:

- **Valid comparisons** (CPU compute is CPU in both suites): layout, widget
  build, and quad/command encoding — the `build/layout/encode` columns above.
- **Invalid as product claims**: any CPU-rasterized presentation comparison.
  The software-shm path exists in phantom purely as a portability fallback for
  machines without a Vulkan ICD; on this host it is not a shippable mode, is
  unmeasured, and is never claimed. Nanoui's Linux "frame CPU" reproduced on
  this host via their CPU-raster path, but that path is not the one this host
  ships or displays.
- **Unmeasured both ways until timestamps land**: the GPU present path. Our
  `render_ms` is vsync-wait dominated; nanoui's Linux GPU path (GTK+EGL into
  whatever GL the driver gives) has never been benchmarked on identical
  scenes here either. Neither side has a render-path win claim today.
- **The `2x` speedup in the table is capacity evidence, not a product
  metric** — it shows our layout/build/quad pipeline is cheap on shared CPU;
  it does not imply faster frames on screen, because presentation is GPU and
  unmeasured for both.

## How to reproduce

```sh
# phantom (this repo): per scene, three repeats of 300 measured frames
zig build -Doptimize=ReleaseFast
PHANTOM_FRAME_TIMING=1 ./zig-out/bin/phantom-bench --scene text
PHANTOM_FRAME_TIMING=1 ./zig-out/bin/phantom-bench --scene boxes
PHANTOM_FRAME_TIMING=1 ./zig-out/bin/phantom-bench --scene dashboard
# nanoui (clone of justrach/nanoui @ dd37daa, unmodified):
cd hillclimb && zig build run -- --scene text,boxes,dashboard --only nanoui
```

`PHANTOM_FRAME_TIMING=1` prints one `PHANTOM_BENCH` line per 300 measured frames
(warmup excluded; each line is that window's mean).

## Next measurement milestones

- Same-window **rounded rect + shadow** has been implemented and remeasured;
  a comparison with identical competitor geometry and filtering is still needed.
- GPU timestamps (VK_EXT_calibrated_timestamps / query pool) to fill our
  render_ms with GPU time, not vsync waits
- Compositor matrix (umbriel/Mutter/KWin) + lavapipe software ICD
- Scroll/list scenes (1000 rows / 100k-row virtualized list) — needs a list
  widget first

## Same-scene cross-toolkit comparison (2025-09-09)

The first comparison in this file prices Phantom against **nanoui**. This
section prices it against the two mature Linux toolkits on an identical
scene with identical measurement definitions, because "flagship" is a claim
about the product, not about one Zig peer.

Harness: `tools/bench/run.sh` (`tools/bench/run.py`). It starts a private
headless weston (never a window on the desktop), runs four programs that draw
the same 1120x640 window with a 20x15 grid of labels renumbered every frame,
interleaved run by run, and aggregates medians of three runs (30 warmup + 300
measured frames each).

| app | spawn→first frame | frame p50 | frame p95 | frame p99 | CPU ms/frame | peak RSS | queue→present p50 | queue→present p95 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Phantom (Vulkan WSI) | 181.4 ms | 16.67 ms | 17.28 ms | 17.87 ms | 9.97 ms | 296.3 MB | 10.54 ms | 11.59 ms |
| Phantom (wl_shm CPU) | 29.9 ms | 16.69 ms | 17.37 ms | 17.84 ms | 12.58 ms | 6.8 MB | 12.54 ms | 13.21 ms |
| GTK4 4.24.2 | 252.4 ms | 16.67 ms | 16.78 ms | 18.47 ms | 30.66 ms | 434.6 MB | 9.36 ms | 10.03 ms |
| Qt6 6.12.1 (Widgets) | 35.3 ms | 15.92 ms | 17.12 ms | 17.42 ms | 5.00 ms | 61.2 MB | 14.08 ms | 15.16 ms |

Raw JSON and the harness log are committed under `docs/bench/`
(`2025-09-09-labels.json`, `2025-09-09-harness.log`).

### What each column means (same definition in all four programs)

- **spawn→first frame** — harness `Popen` to the program's own READY marker,
  wall clock, excluding nothing. This is the user-visible cold start.
- **frame percentiles** — interval between completed frames, captured in
  process: Phantom at `present()` return, GTK at the frame-clock tick
  callback, Qt at `paintEvent` completion. The compositor is the pacer, so
  all four land near 16.7 ms.
- **CPU ms/frame** — `getrusage(RUSAGE_SELF)` user+system delta divided by
  measured frames. Equal work per frame in all four.
- **peak RSS** — `VmHWM` from `/proc/self/status` for the whole process.
- **queue→present** — timestamp when a callback is queued → the frame that
  consumes it: `g_idle_add` (GTK), `QTimer::singleShot(0)` (Qt),
  `Runtime.postEvent` (Phantom). 100–101 samples per run in each program.
  Kernel/compositor transit is excluded for all four, so this is the
  framework's own queue-to-pixel-pacing cost, not end-to-end key latency.

### What the numbers say (and do not)

- **Frame pacing is a tie.** All four present on the compositor's vsync at
  p50 ≈ 16.7 ms. Phantom's p95 (17.28) and p99 (17.87) sit between GTK's and
  Qt's; no pacing win is claimed, and none is visible.
- **Startup: 5x slower than Qt6, 1.4x faster than GTK4.** 181 ms vs 35 ms vs
  252 ms. `PHANTOM_TRACE_STARTUP=1` attributes Phantom's time to Vulkan
  device creation on the NVIDIA ICD, not to layout or text (see below). The
  wl_shm path starts in 30 ms — the same order as Qt6.
- **CPU per frame: 2x Qt6, 3x cheaper than GTK4.** 9.97 ms vs 5.00 ms vs
  30.66 ms. This is the honest position: Phantom is not the cheapest CPU
  frame in the room, and no claim is made that it is.
- **Memory: the worst axis in this table.** 296 MB peak on the Vulkan path
  versus 61 MB (Qt6) and 435 MB (GTK4); the identical scene on Phantom's
  wl_shm path is 6.8 MB. That gap is the NVIDIA driver's per-client baseline,
  not the framework's own allocations (quad buffer 3.1 MB, atlas ~1 MB), but
  "the driver's fault" is not a product answer: the P1 work is to measure the
  same binary on lavapipe and an Intel/AMD ICD, and to publish the floor per
  driver. Until then Phantom does not claim a memory win on any GPU path.
- **Queue→present: better than Qt6, slightly behind GTK4.** 10.5 ms vs
  9.4 ms vs 14.1 ms at p50. These definitions exclude compositor transit and
  input delivery, so they do not measure typing latency on real hardware.
- **No GPU-time claim.** `render_ms` remains vsync-wait dominated; there are
  no Vulkan timestamp queries yet, so no column above is GPU cost.

### 0.3.0-rc.2 semantics-ledger recheck (single run)

The rc.1 table above was recorded before the per-frame semantics ledger landed.
That ledger walks every semantic node at `Ui.end()` (the labels scene declares
300 labels, so 300 entries with a copied name each frame), so it must be priced
in. This is **one** run, not a median of three, taken on the same host while
other work was running; treat it as a regression check, not a replacement
table. Raw JSON: `docs/bench/2025-09-09-rc2-labels.json`.

| app | spawn→frame | frame p50 | frame p95 | frame p99 | CPU ms/frame | peak RSS | queue→present p50 |
|---|---:|---:|---:|---:|---:|---:|---:|
| Phantom (Vulkan WSI) | 187.6 ms | 16.59 ms | 17.31 ms | 17.81 ms | 10.14 ms | 296.3 MB | 10.59 ms |
| Phantom (wl_shm CPU) | 29.1 ms | 16.63 ms | 17.13 ms | 17.99 ms | 12.69 ms | 7.1 MB | 12.70 ms |
| GTK4 4.24.2 | 325.7 ms | 16.63 ms | 16.77 ms | 18.61 ms | 31.55 ms | 434.4 MB | 9.32 ms |
| Qt6 6.12.1 | 99.9 ms | 15.90 ms | 17.06 ms | 17.81 ms | 4.93 ms | 60.8 MB | 14.06 ms |

Phantom's CPU/frame moved from 9.97 to 10.14 ms (+1.7 %), inside the ±10–20 %
run-to-run noise this document already declares; startup and peak RSS are
unchanged at the measurement's resolution. GTK4's spawn number moved much more
(252 → 326 ms) in the same session, which is the clearest illustration that a
single run is not a publishable comparison. No frame-pacing, CPU, memory or
GPU-time claim is made from this recheck.

### Host conditions (why single-run numbers move)

Measured on the same machine as the rest of this document (Ryzen 7 7435HS,
RTX 4060 Laptop, umbriel, Zig 0.17.1) while other work was running: load
average 2.9–3.8 at the end of the session, up to 13 during an earlier run.
That earlier run put GTK4's p95 at 29.6 ms instead of 16.8 ms and Qt6's
startup at 56 ms instead of 35 ms. Treat ±10–20 % as noise, compare rows
inside one session, and rerun with a quiet machine for a publishable number.

### Reproduce

```sh
# once, serialised with the host build lock:
/home/sifr/Workspaces/negative-build/bin/with-build-lock \
    zig build -Doptimize=ReleaseFast
# then (builds the GTK4/Qt6 references with cc/g++ on first use):
tools/bench/run.sh --runs 3 --json bench-out/latest.json
```

`run.sh` refuses to start without `zig-out/bin/phantom-bench` and never calls
`zig build` itself, so it cannot race a concurrent build.
