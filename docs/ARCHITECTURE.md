# Architecture

## Modules

| Module | Role |
|---|---|
| `src/surface.zig` | App entry proof. Connects to Wayland, runs the frame loop, declares the demo UI (panel, labels, button), converts draw commands to GPU quads, presents. |
| `src/phantom.zig` | The public `phantom` module: re-exports the runtime, input, UI, widgets, GPU, Wayland and type layers. This is the only file an app imports by name. |
| `src/os/linux/wayland/client.zig` | Handwritten Wayland wire client: Unix socket connect, 8-byte header framing (object id, size+opcode), SCM_RIGHTS fd passing, memfd + mmap wl_shm buffers, event decoder with fixed24.8, object id allocator. |
| `src/gpu/vulkan/loader.zig` / `device.zig` | `dlopen("/usr/lib/libvulkan.so.1")` + `dlsym` function table; hand-written `extern struct` Vulkan types (layouts diffed against `/usr/include/vulkan/vulkan.h` with gcc offsetof — 114 checks, all match); instance/device/queue creation. |
| `src/gpu/vulkan/frame.zig` | Offscreen graphics pipeline (fullscreen triangle, push-constant fragment shader) → `vkCmdCopyImageToBuffer` → host-visible buffer. Exact-pixel tested. |
| `src/gpu/vulkan/text.zig` | Text/UI pipeline: host-visible vertex buffer (pos+uv+rgba per vertex), device-local R8 atlas texture + sampler + descriptor set, graphics pipeline, same copy-to-host present path. |
| `src/gpu/vulkan/*.vert/.frag` | GLSL 450 sources; compiled to SPIR-V 1.0 with `glslc -O`, validated with `spirv-val`, embedded via `@embedFile`. Fragment shaders store BGRA so host bytes are wl_shm ARGB8888 directly. |
| `src/ui/text/font.zig` | From-zero SFNT parser: table directory, cmap formats 4/12, loca/glyf (simple + composite glyphs), head/hhea/hmtx. |
| `src/ui/text/raster.zig` | Adaptive quadratic-Bézier flattening + scanline nonzero-winding fill, 4 vertical subsamples with exact horizontal coverage → 8-bit coverage. |
| `src/ui/text/atlas.zig` | Shelf-packed 1024×1024 R8 glyph atlas (texel (0,0) reserved white for solid rects), UTF-8 decode, measure, CPU drawText (source-over). |
| `src/ui/layout.zig` | Flexbox subset: row/column, gap, padding, fixed/grow/fit, cross stretch. Two passes: measure (bottom-up) then arrange (top-down). |
| `src/ui/ui.zig` | Immediate-mode UI over layout+atlas: `begin/panel/label/button/spacer/end`, emits `DrawCmd`s (rect/text). Button hit-testing uses rects persisted across the per-frame arena (`prev_rects`). `end()` also rebuilds the semantics ledger. |
| `src/ui/semantics.zig` | Per-frame accessibility semantics ledger: stable content/path-hashed ids, role, name, description, value, logical bounds, focus/disabled/checked/expanded state and actions; two-frame history. `PHANTOM_A11Y_DUMP` writes JSON. There is no AT-SPI/D-Bus bridge. |
| `src/framework/key_repeat.zig` | Client-side key repeat: arms on a press, synthesises `repeat = true` key events from `wl_keyboard.repeat_info`, excludes modifiers/locks/Esc/F-keys/dead keys/Ctrl-Alt chords, caps bursts and resyncs after a stall. Pure clock-driven state machine, unit-tested. |
| `src/framework/metrics.zig` | Opt-in measurement (`PHANTOM_METRICS_JSON`): frame intervals, queue→present latency, CPU per frame, RSS percentiles, first-frame time. Disabled path returns immediately. |

## Consuming Phantom

Phantom is a **build-time dependency**, never a runtime or system dependency.

```
app build.zig.zon ──► b.dependency("phantom") ──► .module("phantom")
                                                        │
                                            compiled into the app
                                                        │
                                             zig-out/bin/<app>  (standalone)
```

1. `build.zig.zon` declares the package. Development points at a checkout with
   `.path`; a release pins an archive with `.url` + `.hash`
   (`zig fetch --save <url>` produces the hash). Nothing is auto-discovered.
2. `build.zig` asks for the module and imports it:
   `b.dependency("phantom", .{ .target = target, .optimize = optimize }).module("phantom")`,
   then `app_mod.addImport("phantom", phantom)`.
3. `src/phantom.zig` and its transitive sources are compiled into the app. The
   bundled font and license arrive through the `resources` anonymous import.

At runtime there is no Phantom tree to find: no `PHANTOM_HOME`, no
`/usr/lib/phantom`, no CLI invocation, no framework service. The only runtime
expectations are the system C loader, a Wayland session (`libwayland-client` is
`dlopen`ed) and, for the GPU path, a Vulkan ICD (`libvulkan.so.1` is
`dlopen`ed). The modules `phantom-term` and `phantom-audio` follow the same
rule for the terminal and audio layers.

### Proof, not assertion

| gate | command | what it enforces |
|---|---|---|
| consumer project | `zig build consumer` | `tests/consumer/` resolves Phantom only from `build.zig.zon`, builds, and runs headless |
| standalone binary | `zig build check-standalone` | `readelf -d` NEEDED entries are system libraries only; no dynamic `phantom`/framework symbol; no checkout path or installed-framework path in the stripped binary bytes; the hello app starts with `env -i` |
| naming | `zig build check-name` | no tracked file (or filename) carries the retired product name |
| all of it | `zig build verify` | tests + all three gates |

An `ldd` on the built app is the short version of the proof: `libc.so.6`,
`libm.so.6` and the loader, nothing else. `docs/GETTING_STARTED.md` §5 shows
the recorded output.

## Frame data flow (GPU path)

1. `ui.begin(w, h, mouse...)`; app declares widgets; `ui.end()` runs layout and
   emits draw commands.
2. `buildQuads()` turns each rect into a quad sampling the white atlas texel
   (coverage 1 → solid vertex color) and each text run into per-glyph quads
   (uv into the atlas rect).
3. `GpuText.render()`: fills the mapped vertex buffer, records one render pass
   (clear BGRA-swizzled void, bind pipeline, bind descriptor set, push
   constants, draw, end), barrier, `vkCmdCopyImageToBuffer`, submit, wait on
   fence.
4. `@memcpy(shm_buf.pixels, pipe.pixels())` — the fragment shader stores BGRA,
   so host bytes are exactly wl_shm ARGB8888 little-endian.
5. wl_surface attach + damage + commit + frame callback.

Software fallback: if no Vulkan ICD or no font is available, the same UI is
rasterized on the CPU (atlas `drawText` into the shm buffer) — same draw
commands, same layout.

## Keyboard, key repeat and IME

`wl_keyboard.keymap` is read from its fd and parsed with `libxkbcommon`
(`keyboardKeymapListener`), so `keyChar` is layout-, shift- and caps-aware.
Modifier mask updates feed both the xkb state and `Runtime.mods_raw`. The
compositor never sends repeated keys: `wl_keyboard.repeat_info(rate, delay)`
is decoded in the runtime, and `key_repeat.KeyRepeat` schedules the repeats,
which are delivered through the same event queue as physical presses and carry
`KeyEvent.repeat = true`. Text-input-v3 (`zwp_text_input_v3`) drives IME
preedit/commit/delete-surrounding through `framework/text_input.zig`; see
`docs/GAPS.md` §2.2 for what is and is not verified.

## Tests

`zig build test` runs each module as a test binary (`link_libc` for the
dlopen/dlsym modules). Hardware tests run against whatever ICD is active;
`VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json` selects lavapipe and
`VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation` adds validation (clean).
Evidence artifacts are written into per-test `.zig-cache/tmp` directories,
not fixed shared paths in `/tmp`. The default Instrument Sans font and its OFL
license are compiled into applications through the package-root `resources`
module. `Options.font_data` supplies borrowed embedded data;
`Options.font_path` opts into a runtime-owned external file.

### Snapshot gate

Rendering regressions are caught by a deterministic software-shm snapshot:
`PHANTOM_FORCE_SOFTWARE=1 PHANTOM_DUMP_FRAME=<frame.ppm> PHANTOM_MAX_FRAMES=3`
produces a reference frame (same font, same machine ⇒ byte-identical hash
across runs). `zig build snapshot` regenerates the frame and checks it
against `tests/golden/hello.sha256` with `snapdiff check`; exit 0 = match.
The golden is specific to the bundled font, rasterizer and compositor-provided
window geometry — if you change the font, rasterizer, or theme defaults,
regenerate it with `snapdiff write`, inspect the frame, and document the
intentional visual change before committing. A mismatch fails the build. Verified 2025-02-07: the gate
catches a font swap (exits 1) and passes after revert (exits 0).

Requires a Wayland session (the software path still commits to wl_shm);
it is a local gate, not a headless CI step.

## Known limitations

- `vkDestroyDevice`/`vkDestroyInstance` crash in the NVIDIA ICD teardown path;
  tests skip explicit destruction (process exit cleans up).
- Flexbox subset only: no wrap, no align/justify beyond stretch, no min/max
  constraints beyond what's needed by the demo.
- Text: no shaping (harfbuzz-free), no kerning, no bidi reordering and no
  complex-script joining — codepoint → glyph → advance. Arabic/Hebrew/Indic
  text is therefore not rendered correctly; see `docs/GAPS.md` §2.4.
- Composite glyphs support translation + 2×2 transforms (enough for Latin
  accents like é).
