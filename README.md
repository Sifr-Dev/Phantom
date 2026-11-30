# Phantom

A zero-dependency, Vulkan-native Linux application framework written from scratch in Zig.

<p>
  <a href="https://github.com/Sifr-Dev/Phantom/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/Sifr-Dev/Phantom/actions/workflows/ci.yml/badge.svg"></a>
  <img alt="Zig 0.17.1" src="https://img.shields.io/badge/ZIG-0.17.1-ffb86b?logo=zig&logoColor=white">
  <img alt="Tests: 179 passing" src="https://img.shields.io/badge/TESTS-179_PASSING-39c5cf">
  <img alt="License: MIT" src="https://img.shields.io/badge/LICENSE-MIT-2ea043">
  <img alt="Linux x86_64" src="https://img.shields.io/badge/LINUX-x86__64-58a6ff?logo=linux&logoColor=white">
</p>

<p>
  <a href="README.ar.md"><img alt="Negative" src="assets/negative-mark.svg" width="34" height="34"></a>
  <br>
  <sub><strong>Negative</strong> · portfolio mark · <a href="README.ar.md">العربية</a> · <strong>English</strong></sub>
</p>

> Repository: `https://github.com/Sifr-Dev/Phantom`. Package `.phantom`, modules
> `phantom` / `phantom-term` / `phantom-audio`, CLI binary `phantom`. Phantom is a
> build-time dependency only — an app that uses it is one standalone binary and
> needs no Phantom installation at runtime.

## What it is

Phantom is a from-zero native Linux GPU UI framework in Zig 0.17.1. It dlopen()s
`libwayland-client` and `libvulkan.so.1` instead of linking them, renders an
immediate-mode UI through a `VK_KHR_wayland_surface` swapchain, and falls back
to software rasterization over `wl_shm` when no Vulkan ICD is available.
Everything between the application and those two loaders is in this repository:
the Wayland interface tables, the Vulkan bindings, the TrueType parser, the
rasterizer, the layout engine, the widgets, the terminal stack, and the audio
sink.

## Current capabilities

- **Wayland display session over dlopen()** — `src/os/linux/wayland/wayland_client.zig`,
  generated interface tables in `src/os/linux/wayland/wayland_tables.zig`; covered
  by `zig build test` (`WAYLAND_PROTOCOL_OK`, `src/os/linux/wayland/wayland_client.zig`).
- **Vulkan UI presentation and software fallback** — `src/gpu/vulkan/swapchain.zig`,
  `src/gpu/vulkan/text.zig`, `src/gpu/vulkan/frame.zig`; exact-pixel tests emit
  `GPU_FRAME_OK bytes=12288` and `GPU_TEXT_OK bytes=61440` in `zig build test`.
- **From-zero TrueType engine** — SFNT parser (`src/ui/text/font.zig`), scanline
  rasterizer (`src/ui/text/raster.zig`), shelf-packed atlas (`src/ui/text/atlas.zig`);
  `zig build test` reports `TEXT_FONT_OK glyphs=2620 upem=2048` and
  `TEXT_RASTER_OK` on a real system font.
- **Immediate-mode flexbox UI and widgets** — `src/ui/layout.zig`, `src/ui/ui.zig`,
  `src/ui/widgets.zig`; `src/ui/widgets_test.zig` (12 tests) covers tabs, focus,
  tooltips, menus, scrollbars and text editing.
- **Terminal stack** — VT parser, grid, kitty keyboard protocol, PTY, server and
  JSON wire protocol under `src/term/`; exercised by `src/term/term_test.zig` and
  the e2e tests (`E2E_SPAWN_OK`, `SERVER_CAPTURE_OK` in `zig build test`).
- **Audio output sink** — `src/audio/sink.zig` with null, WAV-capture, ALSA and
  Pulse backends loaded through `dlopen`; `src/audio/sink_test.zig` (8 tests)
  includes a WAV round-trip and clean skips when no audio server is running.
- **Application framework and CLI** — `src/framework/runtime.zig`,
  `src/framework/input.zig`, text field/IME model, and client-side key repeat
  driven by `wl_keyboard.repeat_info` (`src/framework/key_repeat.zig`, 10 unit
  tests); `phantom new`, `phantom doctor` and the scaffold are documented and
  exercised in `docs/GETTING_STARTED.md`.
- **Opt-in measurement** — `PHANTOM_METRICS_JSON` records frame-interval, CPU,
  RSS and queue→present percentiles in-process; `PHANTOM_TRACE_STARTUP=1` prints
  startup phases; `tools/bench/` runs the same scene in Phantom, GTK4 and Qt6
  under a private headless compositor.
- **Deterministic snapshot gate** — `zig build snapshot` regenerates the
  software frame and compares it with `tests/golden/hello.sha256`.
- **Zero link-time toolkit dependencies** — `ldd` on a built app shows only the
  C loader/libc; Wayland and Vulkan are resolved at runtime (`src/gpu/vulkan/loader.zig`).

## Quick start

```sh
git clone https://github.com/Sifr-Dev/Phantom.git Phantom
cd Phantom
zig build                      # zig-out/bin/{phantom-surface,phantom-hello,phantom}
zig build test                 # unit and integration tests
./zig-out/bin/phantom doctor   # Zig + Wayland + Vulkan + fonts
```

Build your own app against this checkout:

```sh
cd ..
./Phantom/zig-out/bin/phantom new my-app --path ./Phantom
cd my-app && zig build run     # a window; Esc quits
```

`phantom new` requires an explicit dependency source: `--path <checkout>` for
development or `--url <archive> --hash <hash>` for a pinned release. It never
searches for an installed framework, a sibling directory or an environment
variable, and the generated app has no runtime dependency on Phantom.

Requirements: Zig 0.17.1, a Wayland compositor (`WAYLAND_DISPLAY`,
`XDG_RUNTIME_DIR`), and a Vulkan ICD for the GPU path. `apps/hello.zig` is the
canonical small example (`zig build run-hello`).

## Using Phantom in a project

Two files, no installation, no environment variables:

```zig
// build.zig.zon
.dependencies = .{
    // development: a local checkout
    .phantom = .{ .path = "../Phantom" },
    // release: a pinned archive (zig fetch --save <url> prints the hash)
    // .phantom = .{ .url = "https://…/phantom-0.3.0-rc.2.tar.gz", .hash = 0x… },
},
```

```zig
// build.zig
const phantom = b.dependency("phantom", .{ .target = target, .optimize = optimize })
    .module("phantom");
app_mod.addImport("phantom", phantom);
```

The resulting executable contains the framework, the text engine and the
bundled font. `tests/consumer/` is a complete project built exactly this way;
`zig build consumer` builds it, runs it headless, and proves with `ldd` that it
depends only on the system C runtime. `tools/check-standalone.sh` fails the
build if a binary references a Phantom path, a Phantom shared object or a
framework symbol.

## Verification

Run on this host (Ryzen 7 7435HS, RTX 4060 Laptop, Wayland, Zig 0.17.1):

```sh
PHANTOM_SKIP_PERF_GATE=1 zig build test
```

Observed: exit 0, **179 tests passed, 0 failed**, across 20 test executables
(the machine-dependent VT throughput gate is skipped by `PHANTOM_SKIP_PERF_GATE`,
as in CI). Builds:

```sh
zig build
zig build -Doptimize=ReleaseSafe
zig build -Doptimize=ReleaseFast
```

All three exit 0 on this host. CI runs the same test command twice — once on a
shared runner without a GPU, once against lavapipe with
`VK_LAYER_KHRONOS_validation`; GPU-only tests skip honestly when no ICD exists.
See `.github/workflows/ci.yml`.

Dependency and naming proof:

```sh
zig build verify          # tests + check-name + check-standalone + consumer
```

`verify` runs the unit suites, fails if the retired product name survives,
checks that built binaries link system libraries only, and builds/runs the
out-of-tree consumer project in `tests/consumer/`. Recorded `ldd` output and
the exact checks are in `docs/GETTING_STARTED.md` §5 and
`docs/ARCHITECTURE.md` (Consuming Phantom).

## Architecture

```
src/phantom.zig              public module: runtime, ui, widgets, input, gpu…
src/surface.zig              app entry proof: Wayland session, frame loop, demo UI
src/core/types.zig           handles, errors, diagnostics
src/os/linux/wayland/        dlopen'd libwayland-client wrapper + generated tables
src/gpu/vulkan/              dlopen'd libvulkan: device, pipelines, swapchain, shaders
src/ui/text/                 SFNT parser, rasterizer, atlas, grapheme/editing
src/ui/                      flexbox layout, immediate-mode widgets, motion
src/term/                    VT parser, grid, PTY, kitty keys, server, JSON protocol
src/audio/                   output sink (null/WAV/ALSA/Pulse) and WAV I/O
src/framework/               runtime loop, input events, text field and IME model
apps/                        hello, bench and app examples
docs/                        getting started, architecture, internals, benchmarks, ADRs
```

`docs/ARCHITECTURE.md` has the module map and frame data flow;
`docs/decision-records/` records the binding, pipeline, text-engine and UI
decisions with their evidence.

## Ecosystem

- **Janus** (`Sifr-Dev/janus`) — GPU-native terminal built on this framework.
- **Nebula** (`Sifr-Dev/nebula`) — terminal multiplexer/engine built on this framework.
- **Nocturne** (`Sifr-Dev/nocturne`) — offline FLAC player built on this framework.
- **PhantomDesk** (`Sifr-Dev/PhantomDesk`) — the earlier combined apps repository.
  It is **superseded and archived**; its apps now live in the three repositories
  above, and its remaining documentation is folded into Phantom. PhantomDesk is
  not a separate product and receives no new work.

## Benchmarks

Measured comparisons live in `docs/BENCH.md`, with raw JSON under
`docs/bench/`. Hardware: Ryzen 7 7435HS, RTX 4060 Laptop, Wayland (umbriel),
Zig 0.17.1, Linux.

The 2026-11-30 same-scene run (`tools/bench/run.sh`, headless weston, 30 warmup
+ 300 measured frames ×3, medians) puts four programs on one 20×15 label grid:

| app | spawn→first frame | frame p50 / p95 | CPU ms/frame | peak RSS |
|---|---:|---:|---:|---:|
| Phantom (Vulkan WSI) | 181 ms | 16.67 / 17.28 ms | 9.97 | 296 MB |
| Phantom (wl_shm CPU) | 30 ms | 16.69 / 17.37 ms | 12.58 | 6.8 MB |
| GTK4 4.24.2 | 252 ms | 16.67 / 16.78 ms | 30.66 | 435 MB |
| Qt6 6.12.1 | 35 ms | 15.92 / 17.12 ms | 5.00 | 61 MB |

Frame pacing is a tie at vsync; Phantom starts faster than GTK4 and ~5× slower
than Qt6; its CPU frame cost is ~2× Qt6 and ~3× cheaper than GTK4; its Vulkan
RSS is the driver floor on this host (the same scene without Vulkan is 6.8 MB)
but is still the worst row. No GPU-cost, parity or superiority claim is made:
`render_ms` is vsync-wait dominated until timestamp queries land. Earlier
nanoui comparisons remain in `docs/BENCH.md` with their own caveats.

## Limitations

- **Accessibility:** there is no AT-SPI bridge and screen-reader support is not
  claimed. A per-frame semantics ledger (roles, names, states, bounds, stable
  ids) and a `PHANTOM_A11Y_DUMP` JSON export exist as the data layer; D-Bus
  client, events and Orca/Accerciser proof are still missing.
- **IME:** the text-input-v3 session and text field compile and pass unit tests,
  but a live IME round-trip against a real input method has not been verified.
- **Key repeat:** implemented and unit-tested (rate/delay from the compositor,
  Ctrl/Alt chords excluded), but not exercised against a live keyboard here;
  headless compositors offer no key injection.
- **Text:** no complex-script shaping (HarfBuzz-class); single-line and wrapped
  Latin editing only.
- **Widgets:** roughly 15 controls, not thousands; no printing, animation
  timeline, or theme engine.
- **Display scaling:** integer HiDPI scale works; the fractional-scale path was
  blocked by the test compositor and is not verified.
- **Stability:** no stable ABI or API guarantee; the framework is pre-1.0.
- **GPU memory:** the Vulkan path's resident memory is dominated by the NVIDIA
  allocator floor (~270–325 MB in the measured windows; 296 MB peak on the
  300-label scene versus 6.8 MB for the identical wl_shm scene). It is the worst
  row in the comparison and is not presented as a win; a lavapipe/Intel/AMD
  baseline is still missing.

## Roadmap (NOT IMPLEMENTED)

The living, evidence-based list is `docs/GAPS.md`; the headline items are:

- AT-SPI accessibility bridge and screen-reader semantics (a per-frame
  semantics ledger and JSON export exist, but no bridge or screen-reader
  proof).
- Bidi reordering and complex-script shaping (Arabic/Hebrew/Indic are not
  rendered correctly today).
- Live IME round-trip verification and preedit styling.
- `wp_fractional_scale_v1`/`wp_viewporter` and per-output scaling
  (only the first `wl_output` is bound).
- GPU device-loss recovery and GPU timestamp queries.
- Clipboard/drag-and-drop completeness (incoming text/file drop works; no
  outgoing drag).
- A broader widget set and a stable public API/ABI.

## Releases

Each release is a source archive built from its tag with `tools/release.sh`
(`git archive`, so `build.zig.zon` is at the archive root) plus a SHA-256
published with the GitHub release. `zig fetch --save <archive-url>` records the
package hash for consumers. No 0.x release promises API or ABI stability.

## License

MIT — see `LICENSE`. Built from zero.
