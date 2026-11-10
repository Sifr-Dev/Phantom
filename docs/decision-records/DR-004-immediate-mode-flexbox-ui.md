# DR-004: Immediate-mode UI over a from-zero flexbox layout

## Decision

Build the UI in two layers:

1. `src/ui/layout.zig` is a flexbox subset with row and column direction, gap,
   padding, fixed, grow and fit sizes, and cross-axis stretch. It runs two
   passes: `measure` computes intrinsic sizes bottom-up, and `arrange` assigns
   rects top-down.
2. `src/ui/ui.zig` is an immediate-mode API (`begin/panel/label/button/spacer/end`)
   over a per-frame arena. `end()` runs layout and emits `DrawCmd`s for
   rectangles and text. Widget hit-testing reads rects persisted from the
   previous frame in `prev_rects`, because the arena resets each frame.

Rendering maps rectangles to quads that sample the reserved white atlas texel
(coverage 1, solid vertex colour) and text runs to per-glyph quads. One draw call
renders the quads through the text pipeline. The frame is then either presented
through the swapchain or copied to wl_shm.

## Why immediate mode

It matches the from-zero and zero-dependency goals, keeps the demo stateless per
frame, and makes the frame function the only drawing contract. Ids are
sequential per frame, and rects persist only for input. There is no retained
widget tree, no reconciliation and no framework thread.

## Evidence

- Layout is exact: column padding 8 and gap 10 place child A at
  `(8, 8, 100, 20)` and child B at `(8, 38, 384, 50)`. A row with 300 px of free
  space and one fixed 100 px child gives grow widths 66.67 and 133.33.
- UI: a panel, label and button emit exactly four draw commands (two rects, two
  texts). The button rect is `(12, 43, 276, 39)`. A click returns true only when
  pressed at the button centre on frame 2, and false elsewhere on frame 3.
- Semantics: six tests cover ids, state, transparent nodes, two-frame history,
  JSON escaping, the widget kit and the real `Ui.end()` path.

## Wayland protocol details

- `get_toplevel` is opcode 1 on `xdg_surface`, not on `xdg_wm_base`. Opcode 1 on
  `xdg_wm_base` is `create_positioner`.
- `get_keyboard` and `get_pointer` are requests on the bound `wl_seat` object,
  not on the global name.
- Keyboard events use time at index 0, key at index 1 and state at index 2.
