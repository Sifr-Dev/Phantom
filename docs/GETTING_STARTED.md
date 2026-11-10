# Getting started with Phantom

A Phantom app is one executable. At runtime it needs a Wayland session and, for
the GPU path, a Vulkan ICD. It does not need GTK, Qt, Electron or any other
toolkit inside the process.

This guide assumes Linux x86_64 and Zig 0.17.1, the minimum version declared in
`build.zig.zon`. Every command marked as run was executed on the development
host: a Ryzen 7 7435HS with an RTX 4060 Laptop GPU, Wayland and Linux. If a step
fails, `phantom doctor` reports which prerequisite is missing.

## Requirements

- **Zig 0.17.1** from https://ziglang.org/download/ or a version manager such as
  `zigup`
- A **Wayland** session (`WAYLAND_DISPLAY` and `XDG_RUNTIME_DIR` set)
- A **Vulkan ICD** for the GPU path, or none for the software fallback
  (`vulkan-swrast` on Arch, `mesa-vulkan-drivers` on Debian)
- **No installed font.** Instrument Sans and its SIL OFL license are compiled
  into every app. `Options.font_data` accepts embedded SFNT bytes;
  `Options.font_path` accepts an explicit external font. An explicit font must
  load; it is never silently replaced by a different fallback.

The only platform today is **Linux**. macOS and Windows backends do not exist.

## Build the framework and CLI

```sh
git clone https://github.com/Sifr-Dev/Phantom.git Phantom
cd Phantom
zig build
```

This produces `zig-out/bin/phantom`, `phantom-surface`, `phantom-hello`,
`phantom-bench` and the `snapdiff` snapshot tool. The `phantom` binary is the
developer CLI. It scaffolds apps, wraps `zig build` and `zig build run`, and
checks the machine. Built apps never call it.

Check the machine:

```sh
./zig-out/bin/phantom doctor
```

Output on a ready host:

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

## Scaffold your first app

```sh
cd /wherever/you/keep/projects
/path/to/Phantom/zig-out/bin/phantom new my-app --path /path/to/Phantom
```

The dependency source is explicit. The tool never searches for an installed
framework, a sibling directory or an environment variable.

```sh
# development: a local checkout, relative or absolute
phantom new my-app --path ../Phantom

# release: a pinned archive; zig fetch --save <url> prints the hash
phantom new my-app --url <archive-url> --hash <hash>
```

Output on this host:

```
created my-app/: an app that already runs.

  cd my-app
  zig build run

```

The generated project contains `build.zig`
(`b.dependency("phantom", ...).module("phantom")`), `build.zig.zon` with the
chosen dependency and a correct fingerprint, `src/main.zig` with a window, a
panel, a label and a button, `README.md`, `.gitignore` and `AGENTS.md`. Nothing
in the app reads an environment variable, calls the `phantom` CLI or looks up an
installed framework. The framework is compiled into the app.

## Run it

```sh
cd my-app
zig build
```

Start the window on your compositor:

```sh
zig build run
```

Frames go from Vulkan to the compositor through the swapchain
(`render path = vulkan-wsi`). Escape quits.

Headless check:

```sh
PHANTOM_MAX_FRAMES=2 ./zig-out/bin/my-app
```

Expected output:

```
phantom: render path = vulkan-wsi
phantom: WAYLAND_PROTOCOL_OK frames=2
```

Write a frame to disk:

```sh
PHANTOM_DUMP_FRAME=/tmp/frame.ppm PHANTOM_MAX_FRAMES=5 ./zig-out/bin/my-app
```

## Edit it

The app is two callbacks on a plain `App` struct:

```zig
pub const App = struct {
    pub fn onEvent(self: *App, rt: *phantom.runtime.Runtime, ev: phantom.input.Event) void {
        // keys, wheel, mouse, resize, paste, close, focus
    }
    pub fn onFrame(self: *App, rt: *phantom.runtime.Runtime) !void {
        const u = rt.ui() orelse return;
        try u.panel(.{ .fixed = 460 }, .{ .fixed = 170 }, 16, 12);
        try u.label("hello", phantom.ui.COLOR_TEXT);
        try u.label("second line", phantom.ui.COLOR_TEXT_DIM);
        if (try u.button("Click")) { /* ... */ }
        u.endPanel();
    }
};
```

The framework paints only when you ask. Widgets use the same quad pipeline as
everything else. There is no virtual DOM, no reconciliation, no garbage
collector pause and no hidden framework thread. `onFrame` is the draw call.

Layout primitives include panels, rows and columns, labels, buttons, sliders,
checkboxes, tabs, text inputs, lists and progress bars. Keyboard, mouse and wheel
arrive through `onEvent`. Drag selection and scrollback are framework-provided.

## Ship it

```sh
zig build -Doptimize=ReleaseSmall
```

The result is one binary in `zig-out/bin/`. On a Wayland system with a Vulkan
ICD it has everything it needs: the app, the framework and the default font. On
this host, `ldd` on `phantom-hello` prints:

```
linux-vdso.so.1
libm.so.6 => /usr/lib/libm.so.6
libc.so.6 => /usr/lib/libc.so.6
/lib64/ld-linux-x86-64.so.2 => /usr/lib64/ld-linux-x86-64.so.2
```

`readelf -d` lists only `libm.so.6`, `libc.so.6` and
`ld-linux-x86-64.so.2`. There is no Phantom library, path or symbol in the
executable.

`zig build check-standalone` enforces that: system `NEEDED` entries only, no
framework dynamic symbol, no checkout path in the stripped bytes, and the hello
app starts under `env -i` with no `PHANTOM_*` variable and no installed tree.
`zig build consumer` applies the same proof to `tests/consumer/`, a separate
project that depends on Phantom only through `build.zig.zon`.

The compositor, system libraries and applicable GPU driver remain platform
requirements.

## Environment variables

| Variable | Effect |
|---|---|
| `PHANTOM_MAX_FRAMES` | Run a fixed number of frames, then exit |
| `PHANTOM_DUMP_FRAME` | Write the frame as a PPM file |
| `PHANTOM_FORCE_SOFTWARE=1` | Force the `wl_shm` software path |
| `PHANTOM_DISABLE_WSI=1` | Disable direct swapchain presentation |
| `PHANTOM_FRAME_TIMING=1` | Print per-frame timing |
| `PHANTOM_FORCE_SCALE` | Force integer scale (1, 2, ...) |
| `PHANTOM_FORCE_SCALE_FRAC` | Force a fractional density factor such as 1.5 |
| `PHANTOM_SKIP_PERF_GATE=1` | Skip the machine-dependent VT throughput assertion |
| `PHANTOM_A11Y_DUMP` | Write the semantics ledger as JSON (`=1` writes `a11y.json`) |
| `PHANTOM_METRICS_JSON` | Write frame, CPU, RSS and latency metrics as JSON |
| `PHANTOM_TRACE_STARTUP=1` | Print startup phase marks |
| `WAYLAND_DEBUG=1` | Print Wayland protocol messages |

## Verify the framework

```sh
PHANTOM_SKIP_PERF_GATE=1 zig build test
```

On this host: **179 tests passed, 0 failed**, across 20 test executables and 41
build steps. The VT throughput assertion is skipped by
`PHANTOM_SKIP_PERF_GATE`, as in CI.

Other gates:

```sh
zig build check-name
zig build check-standalone
zig build consumer
zig build verify
```

`verify` runs the tests and all three gates. `zig build snapshot` is a local
software-frame gate. It regenerates `wl_shm` output and compares it with
`tests/golden/hello.sha256`. The committed golden was recorded against an
earlier render and does not match the current frame, so the gate reports
`SNAP_FAIL`. The software path itself is deterministic at a fixed size.
Regenerate the golden with `snapdiff write` after a deliberate visual review.

## Learn the framework

- `docs/ARCHITECTURE.md`: how the layers fit and how a frame is presented
- `docs/INTERNALS.md`: memory, event loop, text, terminal and audio internals
- `docs/BENCH.md`: measured comparison with GTK4 and Qt6, definitions and caveats
- `docs/LANDSCAPE.md`: how Phantom compares with other Linux frameworks
- `apps/hello.zig`: the full widget tour (`zig build run-hello`)
- `examples/`: bench and audio examples

## What Phantom is not

- Not a drop-in replacement for GTK or Qt. The widget kit is small.
- Not accessible yet. There is a semantics ledger and a JSON export, but no
  AT-SPI bridge, no accessibility events and no screen-reader proof.
- Not cross-platform. Linux only.
- Not a webview. If the product needs HTML, Phantom is the wrong framework.
- Not a theme engine for existing applications. It is for building new apps.
- Not correct for Arabic, Hebrew or Indic text yet. There is no bidi reordering
  and no complex-script shaping.
- Not stable at the API or ABI level. Pre-1.0.

## If something breaks

1. `./zig-out/bin/phantom doctor` checks Zig, Wayland, Vulkan, fonts and the
   Wayland socket.
2. `WAYLAND_DEBUG=1` prints protocol-level Wayland errors.
3. `PHANTOM_FORCE_SOFTWARE=1` rules out GPU or driver trouble.
4. In CI or on a headless server, check `WAYLAND_DISPLAY` and `XDG_RUNTIME_DIR`,
   use `PHANTOM_MAX_FRAMES` for a bounded run, and remember that GPU tests skip
   when no ICD exists. A skip is not proof that the GPU path works.
5. Report the problem with `phantom doctor` output and the failing command.
