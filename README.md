# Phantom

A zero-dependency, Vulkan-native Linux application framework written from scratch in Zig.

<p>
  <a href="https://github.com/Sifr-Dev/Phantom/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/Sifr-Dev/Phantom/actions/workflows/ci.yml/badge.svg"></a>
  <img alt="Zig 0.17.1" src="https://img.shields.io/badge/ZIG-0.17.1-ffb86b?logo=zig&logoColor=white">
  <img alt="208 tests passed with the VT performance gate skipped" src="https://img.shields.io/badge/TESTS-208_passed_performance_gate_skipped-39c5cf">
  <img alt="License: MIT" src="https://img.shields.io/badge/LICENSE-MIT-2ea043">
  <img alt="Linux x86_64" src="https://img.shields.io/badge/LINUX-x86__64-58a6ff?logo=linux&logoColor=white">
</p>

<p align="center"><img src="https://raw.githubusercontent.com/Sifr-Dev/phantom/main/.github/banner.svg" alt="Phantom" width="72" height="72"></p>

<p>
  <sub><a href="README.ar.md">العربية</a> · <strong>English</strong></sub>
</p>

> Repository: `https://github.com/Sifr-Dev/Phantom`. Package `.phantom`, modules
> `phantom` / `phantom-term` / `phantom-audio`, CLI binary `phantom`. Phantom is a
> build-time dependency only. An app that uses it is one standalone binary and
> needs no Phantom installation at runtime.

## What Phantom is

Phantom is a native Linux UI and application runtime written in Zig 0.17.1. It
opens `libwayland-client` and `libvulkan.so.1` with `dlopen` instead of linking
them, builds its own Wayland interface tables, and renders an immediate-mode UI
through a `VK_KHR_wayland_surface` swapchain. When no Vulkan ICD is available it
falls back to a software rasterizer presenting through `wl_shm`.

Everything between the application and those two system loaders lives in this
repository: the Wayland wire client, the Vulkan bindings, the SFNT parser, the
scanline rasterizer, the glyph atlas, the flexbox layout engine, the widget kit,
the VT parser and terminal server, and the audio sink. There is no GTK, Qt,
Electron, WebKit, generated protocol binding or C wrapper in the build.

Phantom is pre-1.0 software. The API and ABI are not stable, and the gaps listed
under [What it does not do](#what-it-does-not-do) are real.

## Who it is for

Phantom is for developers building new Linux desktop applications in Zig who
want a small standalone executable with no toolkit runtime underneath it. It fits
tools that would otherwise ship a terminal, a dashboard, a launcher or a media
interface as a web app or as a large GTK/Qt application.

It is also for people who want to read and modify the whole stack: the Wayland
client, the Vulkan loader, the text engine and the terminal implementation are
small enough to study and change.

Phantom is not for existing GTK or Qt applications that need a drop-in widget
library. It is not cross-platform: Linux is the only target today. It is not a
webview, a theme engine for other toolkits, or an accessibility-complete
framework.

## Architecture

Phantom has five layers. `src/os/linux/wayland/` is a handwritten Wayland client
with generated interface tables, socket framing, file-descriptor passing and
`wl_shm` buffers. `src/gpu/vulkan/` binds Vulkan at runtime, creates the device
and pipelines, and presents either through a Wayland swapchain or through an
offscreen image copied to host memory. `src/ui/` contains the SFNT parser,
rasterizer, atlas, two-pass flexbox layout, immediate-mode UI and widgets.
`src/framework/` owns the runtime loop, input events, text input state, key
repeat and metrics. `src/term/` and `src/audio/` provide the terminal stack and
the audio sink as separate modules.

A frame starts in `onFrame`: widgets declare themselves, `Ui.end()` runs layout
and emits draw commands, and the renderer turns rectangles and glyphs into quads.
On a live window the Vulkan swapchain presents directly to the compositor. On the
software path the same commands are rasterized into a `wl_shm` buffer and
attached to the surface. Tests use the offscreen path so they can compare exact
pixels without a desktop.

```
src/phantom.zig              public module: runtime, ui, widgets, input, gpu
src/surface.zig              app entry proof: Wayland session, frame loop, demo UI
src/core/types.zig           handles, errors, diagnostics
src/os/linux/wayland/        dlopen'd libwayland-client wrapper + generated tables
src/gpu/vulkan/              dlopen'd libvulkan: device, pipelines, swapchain, shaders
src/ui/text/                 SFNT parser, rasterizer, atlas, grapheme and editing
src/ui/                      flexbox layout, immediate-mode widgets, motion, semantics
src/term/                    VT parser, grid, PTY, kitty keys, server, JSON protocol
src/audio/                   output sink (null/WAV/ALSA/Pulse) and WAV I/O
src/framework/               runtime loop, input events, text field, IME, metrics
apps/                        hello, bench and app examples
docs/                        getting started, architecture, internals, benchmarks, ADRs
```

## Build

Requirements:

- Zig 0.17.1, the minimum version declared in `build.zig.zon`
- Linux x86_64
- A Wayland session (`WAYLAND_DISPLAY`, `XDG_RUNTIME_DIR`)
- A Vulkan ICD for the GPU path, or none at all for the `wl_shm` fallback
- No installed font: Instrument Sans and its OFL license are compiled into every
  app. `Options.font_path` can supply an external font instead.

```sh
git clone https://github.com/Sifr-Dev/Phantom.git Phantom
cd Phantom
zig build
```

That produces `zig-out/bin/phantom`, `phantom-surface`, `phantom-hello`,
`phantom-bench` and the `snapdiff` snapshot tool. The framework itself is not
installed.

Run the test suite:

```sh
PHANTOM_SKIP_PERF_GATE=1 zig build test
```

On this host the suite reports **208 tests passed, 0 failed**, across 23 test
executables and 47 build steps (`zig build test --summary all`).
`PHANTOM_SKIP_PERF_GATE` skips the
machine-dependent VT throughput assertion, as CI does. Debug, ReleaseSafe and
ReleaseFast builds all exit 0.

## Quick start

Check the machine first:

```sh
./zig-out/bin/phantom doctor
```

Output on this host:

```
phantom doctor: is this machine ready for phantom apps?

  ✓ zig 0.17.1
  ✓ wayland session (WAYLAND_DISPLAY=wayland-0, XDG_SESSION_TYPE=wayland)
  ✓ libwayland-client
  ✓ libxkbcommon
  ✓ vulkan: 2 device(s), VK_KHR_wayland_surface present (WSI path; wl_shm fallback also available)
  ✓ font found

phantom doctor: OK. This machine can build and run phantom apps.
```

For scripts, `phantom doctor --json` prints the same checks as JSON on
stdout (exit code unchanged: 0 when every hard check passes, 1 otherwise):

```sh
./zig-out/bin/phantom doctor --json
```

Output on this host:

```
{"ok":true,"hard_failures":0,"warnings":0,"checks":[{"status":"ok","message":"zig 0.17.1"},{"status":"ok","message":"wayland session (WAYLAND_DISPLAY=wayland-0, XDG_SESSION_TYPE=wayland)"},{"status":"ok","message":"libwayland-client"},{"status":"ok","message":"libxkbcommon"},{"status":"ok","message":"vulkan: 2 device(s), VK_KHR_wayland_surface present (WSI path; wl_shm fallback also available)"},{"status":"ok","message":"font found"}]}
```

Scaffold an app against the checkout. The dependency source is explicit: the
command never searches for an installed framework, a sibling directory or an
environment variable.

```sh
cd ..
./Phantom/zig-out/bin/phantom new my-app --path ./Phantom
cd my-app
zig build
PHANTOM_MAX_FRAMES=2 ./zig-out/bin/my-app
```

The generated app is a window with a panel, a label and a button. Escape quits.
The headless run ends with:

```
phantom: render path = vulkan-wsi
phantom: WAYLAND_PROTOCOL_OK frames=2
```

`apps/hello.zig` is the full widget tour in this repository (`zig build
run-hello`). `zig build run` starts the surface demo.

## Using Phantom in a project

A project needs two files and no installation:

```zig
// build.zig.zon
.dependencies = .{
    .phantom = .{ .path = "../Phantom" },
},
```

```zig
// build.zig
const phantom = b.dependency("phantom", .{ .target = target, .optimize = optimize })
    .module("phantom");
app_mod.addImport("phantom", phantom);
```

A release replaces `.path` with `.url` and `.hash`; `zig fetch --save <url>`
prints the hash. Nothing is auto-discovered.

The resulting executable contains the framework, the text engine and the bundled
font. `tests/consumer/` is a complete project built exactly this way: `zig build
consumer` builds it, runs it headless, and proves with `readelf` that its dynamic
dependencies are system libraries only. `zig build check-standalone` applies the
same check to the framework's own binaries and fails on a Phantom path, a
Phantom shared object or a framework symbol. On this host `ldd` on
`phantom-hello` lists `libm.so.6`, `libc.so.6` and the ELF loader, nothing else.

## Verification

```sh
PHANTOM_SKIP_PERF_GATE=1 zig build test
zig build
zig build -Doptimize=ReleaseSafe
zig build -Doptimize=ReleaseFast
zig build check-name
zig build check-standalone
zig build consumer
```

All of the commands above were run on this host and exited 0, except
`zig build test`, which exits 0 only with `PHANTOM_SKIP_PERF_GATE=1` because the
VT throughput assertion is machine-dependent. CI runs the test suite twice, once
on a shared runner without a GPU and once against lavapipe with
`VK_LAYER_KHRONOS_validation`; GPU-only tests skip honestly when no ICD exists.
See `.github/workflows/ci.yml`.

`zig build verify` combines the unit suites with `check-name`,
`check-standalone` and `consumer`.

The software snapshot gate is local. `zig build snapshot` regenerates a
`wl_shm` frame and compares it with `tests/golden/hello.sha256`. The golden was
re-recorded against the current render at this compositor's 944×1026 size and
the gate reports `SNAP_OK`; two consecutive runs produced the same hash. The
software path is deterministic at a fixed geometry. Regenerate the golden with
`snapdiff write` after a deliberate visual review whenever the renderer
changes; do not treat a changed hash as a passing test.

## Benchmarks

Measured on a Ryzen 7 7435HS with an RTX 4060 Laptop GPU, Wayland, Zig 0.17.1
and Linux. `tools/bench/run.sh --runs 3` starts a private headless weston, runs
four programs on the same 1120×640 window with a 20×15 grid of labels renumbered
every frame, and reports medians of three runs (30 warmup plus 300 measured
frames per run).

| app | spawn to first frame | frame p50 | frame p95 | frame p99 | CPU ms/frame | peak RSS | queue to present p50 | queue to present p95 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Phantom (Vulkan→shm fallback*) | 187.2 ms | 16.70 ms | 18.71 ms | 19.45 ms | 10.89 ms | 215.6 MB | 11.06 ms | 12.84 ms |
| Phantom (wl_shm CPU) | 32.3 ms | 16.70 ms | 18.01 ms | 19.39 ms | 13.60 ms | 10.1 MB | 13.21 ms | 14.02 ms |
| GTK4 4.24.2 | 262.8 ms | 16.67 ms | 18.15 ms | 19.03 ms | 29.10 ms | 383.0 MB | 8.87 ms | 9.82 ms |
| Qt6 6.12.1 | 37.2 ms | 15.98 ms | 17.36 ms | 18.22 ms | 5.39 ms | 61.1 MB | 14.04 ms | 15.29 ms |

\* Important environment caveat, verified on this host: under weston's
headless backend the NVIDIA ICD reports `vkGetPhysicalDeviceSurfaceSupportKHR`
= 0 on every queue family (C probe; = 1 under the desktop compositor), so the
harness's Phantom row measures the Vulkan-render + `wl_shm` present fallback,
not direct WSI presentation. Frame pacing ties at vsync. On the fallback path
Phantom's CPU is still about twice Qt6's and about a third of GTK4's; the
dominant remaining cost there is the 2.9 MB/frame GPU→shm readback copy, which
WSI does not pay. At the start of this optimization pass the same harness
measured Phantom fallback at 25.45 ms CPU / 36.73 ms frame p50; the final
numbers above are after the SSBO mega-draw, frames-in-flight ring and CPU
fast-path work (see `docs/BENCH.md` for phase breakdowns).

True WSI was measured separately under a nested wayland-backend weston (same
labels scene and protocol, three runs, medians): **CPU 0.72 ms/frame, GPU
timestamp p50 45.8 µs** (timestampPeriod 1.0 ns; fallback-path GPU p50 is
277 µs). Frame intervals there (~1.4 ms p50) are unthrottled mailbox pacing,
so only CPU/frame is compared against Qt6's 5.39 ms headless-harness CPU —
with both environments labeled, Phantom's WSI CPU cost beats Qt6's on this
host. Peak RSS is dominated by the NVIDIA driver's per-client floor
(215.6 MB with Vulkan, 10.1 MB without); fallback GPU timestamps and
definitions are in `docs/BENCH.md` and `docs/bench/`.

## Ecosystem

- **Janus** (`Sifr-Dev/janus`): GPU-native terminal built on this framework.
- **Nebula** (`Sifr-Dev/nebula`): terminal multiplexer and engine built on this
  framework.
- **Nocturne** (`Sifr-Dev/nocturne`): offline FLAC player built on this
  framework.

PhantomDesk was the earlier combined apps repository. Its apps now live in the
three repositories above, and the remaining documentation is folded into
Phantom. It is not a separate product.

## Releases

The [Git tags](https://github.com/Sifr-Dev/Phantom/tags) identify source versions. To build a source archive from a clean checkout, run `sh tools/release.sh <tag>`. The script prints the archive’s SHA-256. Publishing the archive is a separate [release step](docs/RELEASE.md).

Check that the asset exists on the [Releases page](https://github.com/Sifr-Dev/Phantom/releases) before using `zig fetch --save <archive-url>`. No 0.x release promises API or ABI stability.

## Documentation

- [Getting started](docs/GETTING_STARTED.md)
- [Architecture](docs/ARCHITECTURE.md)
- [Internals](docs/INTERNALS.md)
- [Benchmarks](docs/BENCH.md)
- [Landscape](docs/LANDSCAPE.md)
- [Reference applications](docs/REFERENCE_APPS.md)
- [Release process](docs/RELEASE.md)
- [Security policy](SECURITY.md)
- [Decision records](docs/decision-records/)

<p align="center"><picture><source media="(prefers-color-scheme: light)" srcset="assets/brand/lockup-horizontal-light.svg"><img src="assets/brand/lockup-horizontal-dark.svg" alt="Sifr" width="240"></picture><br><sub><a href="https://sifr.is-a.dev/p/phantom/">Phantom</a> · part of <a href="https://sifr.is-a.dev">Sifr</a> · <a href="assets/brand/README.md">Brand assets</a></sub></p>

## License

MIT. See `LICENSE`. Copyright (c) 2026 Mohamed Salahy.
