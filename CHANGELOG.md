# Changelog

All notable changes to Phantom. The format follows Keep a Changelog; versions
are pre-1.0 and the public API is not stable yet (see `docs/GAPS.md`).

## [0.3.0-rc.2] — 2025-09-09

Second release candidate. Still pre-1.0: no stable API or ABI, no AT-SPI
bridge, no complex-script shaping, and no GTK/Qt-parity performance claim.
`docs/GAPS.md` is the ranked gap map and `docs/BENCH.md` the measured
comparison.

### Added

- **Per-frame semantics ledger** (`src/ui/semantics.zig`). `Ui.end()` now
  records every semantic widget with a stable content/path-hashed id, role,
  name, description, value, logical bounds, focused/disabled/checked/expanded
  state and supported actions. Decorative layout nodes are transparent, and
  two snapshots (current + previous) are retained so an asynchronous reader
  can finish one frame while the next is built. The widget kit declares roles
  for panels, labels, buttons, sliders, checkboxes, lists, text fields, tabs
  and progress bars; the window node is named from `Options.title`.
- **`PHANTOM_A11Y_DUMP` JSON export** — `PHANTOM_A11Y_DUMP=<path>` writes the
  current ledger as deterministic JSON after each frame (`=1` writes
  `a11y.json`). It is a debugging/test data export, not a D-Bus bridge.
- **6 ledger tests** covering role/parent/depth, focus and checked state,
  transparent-node handling, id stability across identical frames and
  appends, two-frame history, JSON escaping, the widget kit and the real
  `Ui.end()` path. Suite is now **179 tests over 20 executables**.

### Changed

- Version bumped to `0.3.0-rc.2`.

### Not claimed

- Accessibility. There is still no AT-SPI/D-Bus client and no screen-reader
  proof; the ledger is the data layer only.

## [0.3.0-rc.1] — 2025-09-09

Release candidate for Phantom 0.3.0. The framework is still pre-1.0: no stable
API or ABI, no accessibility bridge, no complex-script shaping, and no
GTK/Qt-parity performance claim. The detailed, ranked gap map is
`docs/GAPS.md`; the measured comparison is `docs/BENCH.md`.

### Added

- **Client-side key repeat** (`src/framework/key_repeat.zig`). The runtime now
  honours `wl_keyboard.repeat_info` instead of ignoring it, so holding
  Backspace, Delete, arrows, Home/End, Page Up/Down, Tab, Enter or a character
  key repeats at the compositor's rate and delay. Repeats are suppressed for
  modifiers, locks, `Esc`, F-keys, dead keys and Ctrl/Alt chords; bursts are
  capped at 8 per frame with schedule resync; events carry `repeat = true`.
  10 unit tests drive the scheduler over a scripted clock.
- **Opt-in runtime metrics** (`src/framework/metrics.zig`). With
  `PHANTOM_METRICS_JSON=<path>` the runtime records frame-interval, CPU time
  and RSS percentiles, first-frame time and queue→present latency, prints one
  `PHANTOM_METRICS {...}` line and writes the same JSON. Disabled by default
  with an immediate early return.
- **`Runtime.postEvent`** — queues an event exactly as the compositor would,
  copying string payloads. This is the deterministic input path used by tests
  and the benchmark harness.
- **Startup tracing** — `PHANTOM_TRACE_STARTUP=1` prints relative phase marks
  (globals, configure, shm objects, font+atlas, Vulkan instance/device, text
  pipeline). On this host the Vulkan device step accounts for ~181 ms of a
  ~214 ms init.
- **Same-scene benchmark harness** (`tools/bench/run.sh`, `tools/bench/run.py`)
  with GTK4 and Qt6 reference programs, a private headless weston, and a
  `labels` scene shared by all four programs (Phantom Vulkan, Phantom wl_shm,
  GTK4, Qt6). Results, definitions, caveats and raw JSON are in
  `docs/BENCH.md` and `docs/bench/`.
- **`docs/GAPS.md`** — prioritised, evidence-based gap map covering AT-SPI,
  IME, text/Bidi/shaping, clipboard/DND, fractional scaling/HiDPI/
  multi-monitor, GPU recovery, design tokens, keyboard, memory/frame pacing
  and testing/packaging/docs.
- **Release tooling** — `tools/release.sh` builds a deterministic,
  Zig-fetchable source archive from the tagged tree and prints its SHA-256.

### Changed

- Version bumped to `0.3.0-rc.1` for a Zig-package release candidate.

### Fixed

- Startup trace printed raw nanoseconds under an `ms` label for init events;
  it now prints milliseconds.
- Metrics summary copies its sample arrays before sorting, so a summary call no
  longer consumes the recorded series, and `/proc/self/status` is read in a
  loop so `VmHWM` is not missed.
- Runtime no longer aborts when a compositor advertises no `wl_seat` or no
  `wl_data_device_manager`; keyboard/pointer/IME and clipboard are disabled
  with a diagnostic instead (commit `73fc322`).

### Known limitations (unchanged, tracked in `docs/GAPS.md`)

- No AT-SPI accessibility bridge.
- No bidi reordering or complex-script shaping (Arabic/Hebrew/Indic text is not
  rendered correctly); grapheme clustering and Latin editing only.
- Fractional scaling only via environment override; no
  `wp_fractional_scale_v1`/`wp_viewporter`, and only the first `wl_output` is
  bound.
- No GPU device-loss recovery; `vkDestroyDevice`/`vkDestroyInstance` crash on
  the NVIDIA teardown path.
- The Vulkan path's 296 MB peak RSS is the driver floor on this host, but it is
  still the worst row in the comparison and is not excused.
- Live IME round-trip is not verified against a real input method.
