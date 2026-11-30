# Phantom gap map (living document)

_Last updated 2026-11-30, against the `release/0.3.0-rc` candidate._

This is the working map of what Phantom does not have yet, ranked by what
blocks the claim "flagship Linux-native Zig GUI framework". It replaces
guesswork with file paths, commands and measurements. A gap is only marked
**verified** when a command in this repository proves it on this host; anything
read but not run is marked **unverified**.

Nothing here is an accessibility, complex-script, IME-conformance or
GTK/Qt-parity claim. Those claims stay off until the acceptance proof listed
next to each gap exists.

## 0. Baseline at this revision (measured)

| item | result | command |
|---|---|---|
| unit suites | 179 tests, 0 failed, 20 executables | `zig build test` |
| builds | Debug, ReleaseSafe, ReleaseFast all exit 0 | `zig build -Doptimize=…` |
| standalone proof | system libraries only | `zig build check-standalone` |
| out-of-tree consumer | builds, runs, links nothing from Phantom | `zig build consumer` |
| naming gate | no retired product name in tracked files | `zig build check-name` |
| frame pacing (labels scene) | p50 16.67 ms, p95 17.28 ms | `tools/bench/run.sh` |
| startup (labels scene) | 181 ms Vulkan / 30 ms wl_shm | same |
| CPU per frame | 9.97 ms Vulkan / 12.58 ms wl_shm | same |
| peak RSS | 296 MB Vulkan / 6.8 MB wl_shm | same |

The full table, definitions, caveats and raw JSON are in `docs/BENCH.md` and
`docs/bench/2026-11-30-labels.json`.

## 1. Status legend and ranking

- **P0** — the framework can be useful without it, but the flagship claim is
  dishonest without it. Adds a new subsystem.
- **P1** — a visible product gap on a supported path (Linux + Vulkan/Wayland).
- **P2** — polish, breadth, or tooling.

Status: **done** (shipped, tested), **partial** (works on one path or lacks
proof), **absent**.

## 2. Area-by-area

### 2.1 Accessibility / AT-SPI2 — partial (data layer only) — P0

- Implemented in this revision: a **per-frame semantics ledger**
  (`src/ui/semantics.zig`). `Ui.end()` records role, stable id, name,
  description, value, logical bounds, focused/disabled/checked/expanded state
  and supported actions for every semantic node; decorative nodes are
  transparent. Two snapshots are retained, and ids are content/path hashes so
  they survive unrelated tree edits. The widget kit declares roles for panel,
  label, button, slider, checkbox, list, text field, tabs and progress.
  `PHANTOM_A11Y_DUMP=<path>` (`=1` → `a11y.json`) writes the snapshot after
  every frame as JSON. Proof: 6 ledger tests plus an end-to-end headless run
  of `phantom-hello` (`zig build run-hello` under weston, JSON inspected;
  see `docs/RELEASE.md`).
- Still absent: no AT-SPI, D-Bus or `org.a11y` code exists
  (`grep -rn atspi src/` is empty); there are no accessibility events, no
  caret/selection ranges, no text-value interface, no context-menu rows in the
  ledger, and no screen-reader proof.
- What "done" now requires, in order:
  1. ~~a per-frame semantics ledger~~ — done above.
  2. an `org.a11y.Bus` + `org.a11y.atspi.*` client over `libdbus`
     (`dlopen`, consistent with the wayland/xkb/vulkan policy), plus the
     `PHANTOM_A11Y_DUMP` export for daemon-free CI — the export is done, the
     D-Bus client is not.
  3. events: focus, state change, property change, text caret/selection.
  4. proof: Orca reads `phantom-hello` and a text field; an Accerciser tree
     dump is committed as a golden file; CI runs the JSON export without a
     desktop.
- Do not claim "accessible" before step 4. The ledger is a data model, not a
  bridge.

### 2.2 Text input / IME — partial — P1

- Implemented: `zwp_text_input_v3` wire protocol
  (`src/os/linux/wayland/text_input.zig`), request/commit batching and
  preedit/delete-surrounding/content-type/action state machines
  (`src/framework/text_input.zig`), cursor rectangle, and the first-frame
  focus seeding that prevents the initial `enable` being dropped
  (`Runtime.textField`, `src/framework/runtime.zig`).
- Verified: unit tests only. **Not verified**: a live round trip against a
  real input method (ibus/fcitx) on a real compositor.
- Gaps: preedit styling ranges are parsed but not rendered (`Styling ranges
  are not yet represented`); no conformance harness; no CJK candidate-window
  positioning test.
- Next step: an in-process IME double that speaks the same `Session` API and
  a compositor-level harness (weston + a scripted text-input endpoint), then
  an Orca-independent golden log of enable/commit/preedit order.

### 2.3 Key repeat — done in this release — P1 (closed)

- Before: `wl_keyboard.repeat_info` was decoded but ignored, so holding
  Backspace deleted one character and holding an arrow moved one cell.
- Now: `src/framework/key_repeat.zig` schedules repeats from the compositor's
  rate/delay, suppresses repeats for modifiers, locks, `Esc`, F-keys,
  dead keys and Ctrl/Alt chords, caps bursts at 8 per frame, and marks the
  event `repeat = true`. The runtime wakes its poll loop for a due repeat and
  delivers the events through the normal queue.
- Proof: 10 unit tests over a scripted clock, including catch-up resync and
  policy exclusions (`zig test src/framework/key_repeat.zig`).
- Not verified: a live held-key run under a compositor (no keyboard injection
  in headless weston). Do not describe repeat as compositor-verified.

### 2.4 Text, Unicode, Bidi and shaping — partial — P0 for the Arabic audience — P1

- Implemented and tested: SFNT parsing/rasterisation, atlas, grapheme cluster
  segmentation (combining marks stay one cluster), caret/selection editing,
  composite glyphs for accented Latin, system-independent bundled font.
- Absent: **bidi reordering** (no UAX#9), **complex-script shaping** (no
  HarfBuzz-class shaper, no joining/ligature/mark positioning), **NFC/NFD
  normalisation**, and fallback across multiple fonts beyond the bundled list.
- Consequence: Arabic/Hebrew text renders in logical order with disconnected
  letters and wrong caret positions. This is the single most damaging gap for
  an Arabic-first portfolio, and it must not be papered over.
- Next step (ordered): bidi paragraph/run split + visual/logical map in the
  editor, then an optional `dlopen("libharfbuzz.so.0")` shaper with the
  existing codepoint path as fallback (keeps the zero-dependency build), then
  golden frames for `العربية`, `שלום`, `ไทย`, `हिन्दी` and an RTL caret test.

### 2.5 Clipboard and drag-and-drop — partial — P2

- Implemented: text selection ownership (`wl_data_source` for
  `text/plain;charset=utf-8`), paste receive, URI-list drop converted to
  file paths (`uriListToPaths`), bounded reads so a dead source cannot wedge
  the loop (`Runtime.receiveOffer`).
- Absent: outgoing drag (`wl_data_device.start_drag` exists in the generated
  tables but is never called), data-device `enter`/`leave`/`motion` handling
  (so no drop-target highlight or drag position), image/mime negotiation,
  clipboard history, `wl_data_offer.finish` semantics.
- Next step: `start_drag` + DND offer events behind a `Runtime.startDrag`
  API, unit-tested offer/mime state machine, then one manual proof on
  umbriel and Mutter.

### 2.6 Display: fractional scaling, HiDPI, multi-monitor — partial — P1

- Implemented: integer `wl_output.scale` applied at runtime with buffer
  reallocation (`Runtime.applyScale`), `PHANTOM_FORCE_SCALE` pinning,
  logical→device conversion in layout/text, and an env-only fractional
  emission scale (`PHANTOM_FORCE_SCALE_FRAC`) used for testing density.
- Absent: `wp_fractional_scale_v1` and `wp_viewporter` objects (the code
  comments record that a session-object path was removed), per-surface
  scale from `wl_surface.enter/leave`, and multiple outputs — the runtime
  binds the **first** `wl_output` only (`findGlobal("wl_output")`), so on a
  mixed-DPI desk the last `scale` event wins for the whole window.
- Next step: output registry keyed by proxy id, surface enter/leave tracking,
  per-surface effective scale; then fractional-scale + viewporter with
  destination-size commits. Proof: weston with two outputs at different
  scales plus a 1.25 golden-frame dump.

### 2.7 GPU lifecycle and recovery — partial — P1

- Implemented: Vulkan via `dlopen`, WSI swapchain, recreation on
  `VK_ERROR_OUT_OF_DATE_KHR`/`SUBOPTIMAL` (resize), software `wl_shm`
  fallback when no ICD/WSI exists, `PHANTOM_FORCE_SOFTWARE` for tests,
  startup phase tracing (`PHANTOM_TRACE_STARTUP`), CPU/RSS metrics.
- Absent: `VK_ERROR_DEVICE_LOST` handling (a lost device currently degrades
  to a frozen window with repeated present failures), graceful degradation
  to the shm path at runtime, GPU timestamp queries (so `render_ms` still
  includes vsync wait), explicit sync (`wp_linux_drm_syncobj_v1`), dmabuf
  import/export, and physical-device selection beyond "first enumerated".
- Known host issue, documented in `docs/ARCHITECTURE.md`:
  `vkDestroyDevice`/`vkDestroyInstance` crash in the NVIDIA teardown path;
  tests skip explicit destruction and let process exit clean up.
- Next step: map `VkResult` to typed errors, on `DeviceLost` log once and
  switch to the shm path (disable WSI and the GPU text pipeline, keep the
  atlas), with a fault-injection env var and a headless test that asserts the
  window keeps presenting. Then calibrated timestamps.

### 2.8 Design tokens and theming — absent — P2

- Evidence: colours are constants in `src/ui/ui.zig` (`COLOR_TEXT`,
  `COLOR_SURFACE`, …) with no spacing/type/radius tokens and no theme object;
  widgets hard-code padding values.
- Next step: `src/ui/theme.zig` with colour, spacing, type-scale, radius,
  motion and focus-ring tokens; a `Theme` value threaded through `Ui`
  (default = current look, so it is a no-op visually); docs page showing a
  custom theme; token unit tests. Cheap, and it unblocks the app repos.

### 2.9 Keyboard — partial — P2

- Implemented: compositor keymap parsed into an `xkb_state`
  (`keyboardKeymapListener`), modifier mask updates, layout- and
  shift-aware `keyChar`, evdev→semantic key mapping, VT kitty keyboard
  protocol, and now client-side key repeat.
- Absent: compose/dead-key sequences (`xkb_compose_table_new_from_locale` is
  not wired), a keybinding/accelerator registry, and shortcut display
  strings.
- Next step: load the compose table with the locale when libxkbcommon is
  present; add a tiny `Shortcut` matcher to the UI layer.

### 2.10 Memory, frame pacing, idle cost — partial — P1

- Implemented: opt-in metrics (frame interval, queue→present, CPU/frame,
  VmHWM), reproducible GTK4/Qt6/wl_shm comparison, startup trace.
- Measured: 9.97 ms CPU/frame and 296 MB peak RSS on the Vulkan path for a
  300-label scene; 6.8 MB on the wl_shm path. The 296 MB is the NVIDIA ICD
  baseline (same scene, no Vulkan), but it is still the worst number in the
  comparison and is not excused.
- Absent: idle CPU measurement, damage-driven redraw (every present redraws
  every quad; an idle app still presents), and per-driver memory baselines
  (lavapipe/Intel/AMD).
- Next step: (1) idle scene in the harness + `frames_skipped` metric;
  (2) quad-list damage hash to skip identical presents; (3) publish the
  same binary's RSS on lavapipe and a second ICD before making any memory
  statement.

### 2.11 Testing, packaging, DX, docs — partial — P1 for the RC

- Implemented: 179 tests over 20 executables, including 6 semantics-ledger
  tests, software snapshot gate,
  out-of-tree consumer proof, standalone/link proof, name gate, two CI jobs
  (GPU-less and lavapipe+validation), `phantom` CLI with `new`/`build`/`run`/
  `doctor`, English + Arabic docs, four decision records.
- Absent: CI job for the bench harness (needs weston + GTK4/Qt6), any input
  automation test beyond unit level (`Runtime.postEvent` now makes this
  possible), golden frames for RTL/complex text, and API reference generation.
- **Snapshot gate is geometry-coupled** (measured 2026-11-30): the software
  dump is the compositor-configured window size (944×1026 on this host), while
  `tests/golden/hello.sha256` was recorded at another size, so
  `zig build snapshot` fails here even though the pre-branch commit `73fc322`
  produces the identical dump hash at the same size. Fix by adding a
  fixed-size crop (`PHANTOM_DUMP_SIZE`) and regenerating the golden
  deliberately. The release archive + SHA-256 path exists
  (`tools/release.sh`); see `docs/RELEASE.md`.
- Next step for 0.3.0: release archive + SHA-256 + changelog (this branch);
  after that, a bench job on a self-hosted runner and golden Arabic frames.

### 2.12 IME / text-field integration defects found while auditing — done

- `Runtime.textField` seeds the field with the current text-input focus on
  first declaration, so the initial `enable`/composition is not dropped.
- Runtime tolerates a compositor with no `wl_seat` or no
  `wl_data_device_manager` (commit `73fc322`), instead of aborting at init.
- The startup trace printed nanoseconds under a `ms` label for init events;
  fixed in this branch.

## 3. Prioritised next slices (after 0.3.0-rc)

| # | slice | why now | acceptance proof |
|---|---|---|---|
| 1 | Bidi + shaping path | Arabic text is currently unreadable; portfolio credibility | golden frames for ar/he/th/hi + RTL caret test |
| 2 | AT-SPI D-Bus client on top of the semantics ledger | the ledger + JSON export now exist; the bridge is the remaining P0 step | `org.a11y` client drives the ledger; Orca + Accerciser proof plus the CI JSON golden |
| 3 | Multi-output + fractional scale | mixed-DPI laptops are the common Linux case | weston two-output + 1.25 dump |
| 4 | GPU device-loss degradation → shm | one driver reset should not freeze the app | fault-injection test, window keeps presenting |
| 5 | Damage-driven idle presents | battery/CPU story, measurable | idle scene: 0 presented frames, ~0 CPU |
| 6 | IME conformance harness | converts "compiles" into "works" | scripted enable/commit/preedit log |
| 7 | Theme tokens | unblocks app repos, cheap | token tests + custom-theme example |
| 8 | DND outgoing + image mime | table-stakes desktop behaviour | manual umbriel/Mutter proof |
| 9 | CI bench + lavapipe RSS baseline | keep the honest numbers honest | job artifact with JSON |

## 4. Kill-criteria / honesty rules

- No performance claim without a same-scene, same-session, same-definition
  comparison, and never a GPU-time claim before timestamp queries exist.
- No accessibility, IME-conformance, complex-script or toolkit-parity claim
  before the acceptance proof above exists.
- A gap marked "done" must name the test or command that proves it.
- If a number regresses, publish the regression; do not remove the row.
