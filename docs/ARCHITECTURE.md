# Architecture

## Modules

| Module | Role |
|---|---|
| `src/surface.zig` | App entry proof. Connects to Wayland, runs the frame loop, declares the demo UI (panel, labels, button), converts draw commands to GPU quads, presents. |
| `src/phantom.zig` | The public `phantom` module: re-exports the runtime, input, UI, widgets, GPU, Wayland and type layers. This is the only file an app imports by name. |
| `src/os/linux/wayland/client.zig` | Handwritten Wayland wire client: Unix socket connect, 8-byte header framing (object id, size and opcode), SCM_RIGHTS file-descriptor passing, memfd and mmap `wl_shm` buffers, event decoder with fixed 24.8 values, object id allocator. |
| `src/gpu/vulkan/loader.zig` / `device.zig` | `dlopen("/usr/lib/libvulkan.so.1")` and `dlsym` function table; hand-written `extern struct` Vulkan types (layouts diffed against `/usr/include/vulkan/vulkan.h` with a gcc `offsetof` probe, 114 checks, all matching); instance, device and queue creation. |
| `src/gpu/vulkan/frame.zig` | Offscreen graphics pipeline (fullscreen triangle, push-constant fragment shader) to `vkCmdCopyImageToBuffer` and a host-visible buffer. Exact-pixel tested. |
| `src/gpu/vulkan/text.zig` | Text and UI pipeline: host-visible vertex buffer (position, uv and rgba per vertex), device-local R8 atlas texture with sampler and descriptor set, graphics pipeline, and the same copy-to-host path. |
| `src/gpu/vulkan/swapchain.zig` | `VK_KHR_wayland_surface` swapchain for direct presentation to the compositor. Recreated on resize or `VK_ERROR_OUT_OF_DATE_KHR`. |
| `src/gpu/vulkan/*.vert` / `*.frag` | GLSL 450 sources, compiled to SPIR-V 1.0 with `glslc -O`, validated with `spirv-val`, embedded with `@embedFile`. Fragment shaders store BGRA so host bytes are wl_shm ARGB8888 directly. |
| `src/ui/text/font.zig` | From-zero SFNT parser: table directory, cmap formats 4 and 12, loca and glyf (simple and composite glyphs), head, hhea and hmtx. |
| `src/ui/text/raster.zig` | Adaptive quadratic Bezier flattening, scanline nonzero-winding fill, four vertical subsamples with exact horizontal coverage, 8-bit output coverage. |
| `src/ui/text/atlas.zig` | Shelf-packed 1024×1024 R8 glyph atlas (texel (0,0) reserved white for solid rects), UTF-8 decode, measure and CPU `drawText` with source-over blending. |
| `src/ui/layout.zig` | Flexbox subset: row and column, gap, padding, fixed, grow and fit, cross-axis stretch. Two passes: measure bottom-up, then arrange top-down. |
| `src/ui/ui.zig` | Immediate-mode UI over layout and atlas: `begin/panel/label/button/spacer/end`, emitting `DrawCmd`s for rectangles and text. Button hit-testing uses rects persisted across the per-frame arena. `end()` also rebuilds the semantics ledger. |
| `src/ui/semantics.zig` | Per-frame accessibility semantics ledger: stable content and path hashed ids, role, name, description, value, logical bounds, focus, disabled, checked and expanded state, and actions. Two-frame history. `PHANTOM_A11Y_DUMP` writes JSON. There is no AT-SPI or D-Bus bridge. |
| `src/framework/runtime.zig` | Wayland session, event loop, surface and buffer lifecycle, input dispatch, IME state, text field focus and frame pacing. |
| `src/framework/key_repeat.zig` | Client-side key repeat: arms on a press, synthesises `repeat = true` key events from `wl_keyboard.repeat_info`, excludes modifiers, locks, Escape, function keys, dead keys and Ctrl or Alt chords, caps bursts and resyncs after a stall. Pure clock-driven state machine. |
| `src/framework/metrics.zig` | Opt-in measurement (`PHANTOM_METRICS_JSON`): frame intervals, queue-to-present latency, CPU per frame, RSS percentiles and first-frame time. The disabled path returns immediately. |
| `src/term/` | VT parser, grid, kitty keyboard protocol, PTY, terminal server and JSON wire protocol. Exposed as the `phantom-term` module. |
| `src/audio/` | Output sink with null, WAV, ALSA and Pulse backends loaded through `dlopen`, plus WAV reading and writing. Exposed as the `phantom-audio` module. |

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
   `.path`; a release pins an archive with `.url` and `.hash`
   (`zig fetch --save <url>` produces the hash). Nothing is auto-discovered.
2. `build.zig` asks for the module and imports it:
   `b.dependency("phantom", .{ .target = target, .optimize = optimize }).module("phantom")`,
   then `app_mod.addImport("phantom", phantom)`.
3. `src/phantom.zig` and its transitive sources are compiled into the app. The
   bundled font and license arrive through the `resources` anonymous import.

At runtime there is no Phantom tree to find: no `PHANTOM_HOME`, no
`/usr/lib/phantom`, no CLI invocation and no framework service. The only runtime
expectations are the system C loader, a Wayland session (`libwayland-client` is
loaded with `dlopen`) and, for the GPU path, a Vulkan ICD (`libvulkan.so.1` is
loaded with `dlopen`). The modules `phantom-term` and `phantom-audio` follow the
same rule for the terminal and audio layers.

### Proof, not assertion

| gate | command | what it enforces |
|---|---|---|
| consumer project | `zig build consumer` | `tests/consumer/` resolves Phantom only from `build.zig.zon`, builds, and runs headless |
| standalone binary | `zig build check-standalone` | `readelf -d` NEEDED entries are system libraries only; no dynamic Phantom or framework symbol; no checkout path or installed-framework path in the stripped binary bytes; the hello app starts with `env -i` |
| naming | `zig build check-name` | no tracked file or filename carries the retired product name |
| all of it | `zig build verify` | tests and all three gates |

`ldd` on the built app is the short version of the proof: `libm.so.6`,
`libc.so.6` and the loader, nothing else. `docs/GETTING_STARTED.md` shows the
recorded output.

## Frame data flow

### Live window

1. `ui.begin(w, h, mouse...)`; the app declares widgets; `ui.end()` runs layout
   and emits draw commands.
2. `buildQuads()` turns each rect into a quad sampling the white atlas texel
   (coverage 1, solid vertex color) and each text run into per-glyph quads with
   uv into the atlas rect.
3. The Vulkan text pipeline records one render pass into the acquired swapchain
   image, submits it, and `vkQueuePresentKHR` hands the image to the compositor.
4. `wl_surface` frame callbacks pace the next frame. The swapchain acquire is
   also the vsync pacer on the WSI path.

### Software and test path

1. The same layout and draw commands are rendered into an offscreen
   `R8G8B8A8_UNORM` image.
2. `vkCmdCopyImageToBuffer` copies it into a host-visible coherent buffer.
   Fragment shaders store BGRA, so the host bytes are wl_shm ARGB8888
   little-endian.
3. Those bytes are copied into a `wl_shm` buffer and attached, damaged and
   committed to the surface.
4. With no Vulkan ICD or no font, the atlas `drawText` path rasterizes the same
   commands on the CPU into the shm buffer.

The two paths share layout, draw commands and the atlas, which is why exact-pixel
tests can compare them.

## Keyboard, key repeat and IME

`wl_keyboard.keymap` is read from its file descriptor and parsed with
`libxkbcommon`, so `keyChar` is layout, shift and caps aware. Modifier mask
updates feed both the xkb state and `Runtime.mods_raw`.

The compositor does not send repeated keys. `wl_keyboard.repeat_info(rate, delay)`
is decoded in the runtime, and `key_repeat.KeyRepeat` schedules repeats. They are
delivered through the same event queue as physical presses and carry
`KeyEvent.repeat = true`.

Text-input-v3 (`zwp_text_input_v3`) drives IME preedit, commit and
delete-surrounding through `framework/text_input.zig`. The session and text field
are unit-tested. A live round trip with a real input method is not verified, and
preedit styling ranges are parsed but not rendered.

## Tests

`zig build test` runs each module as a test binary (`link_libc` for the
dlopen/dlsym modules). Hardware tests run against whatever ICD is active.
`VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json` selects lavapipe and
`VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation` adds validation.

Evidence artifacts are written into per-test `.zig-cache/tmp` directories, not
fixed shared paths in `/tmp`. The default Instrument Sans font and its OFL
license are compiled into applications through the package-root `resources`
module. `Options.font_data` supplies borrowed embedded data; `Options.font_path`
opts into a runtime-owned external file.

### Snapshot gate

`PHANTOM_FORCE_SOFTWARE=1 PHANTOM_DUMP_FRAME=<frame.ppm> PHANTOM_MAX_FRAMES=3`
produces a deterministic software frame on the same machine and font.
`zig build snapshot` regenerates the frame and checks it against
`tests/golden/hello.sha256`. The committed golden was recorded against an earlier
render and does not match the current frame, so the gate reports `SNAP_FAIL`; it
is a local gate, not a headless CI step. If you change the font, rasterizer or
theme defaults, regenerate it with `snapdiff write`, inspect the frame, and
record the intentional visual change before committing.

## Known limitations

- `vkDestroyDevice` and `vkDestroyInstance` crash in the NVIDIA ICD teardown
  path; tests skip explicit destruction and let process exit clean up.
- Flexbox subset only: no wrap, and no align or justify beyond stretch.
- Text: no shaping, no kerning, no bidi reordering and no complex-script
  joining. Codepoint to glyph to advance only, so Arabic, Hebrew and Indic text
  is not rendered correctly. Input is not NFC or NFD normalised.
- Composite glyphs support translation and 2×2 transforms, enough for Latin
  accents such as e-acute.
- Integer HiDPI scale works. There is no `wp_fractional_scale_v1`, no
  `wp_viewporter`, and only the first `wl_output` is bound.
- There is no GPU device-loss recovery and no Vulkan timestamp query; the first
  enumerated physical device is used with no GPU preference. `render_ms` is
  vsync-wait dominated.
- Compose and dead-key sequences are not wired to `xkb_compose`, so a dead key
  does not produce a composed character.
- Every presented frame redraws the whole quad list. There is no damage
  tracking, so an idle window keeps presenting.
- Incoming paste, clipboard ownership and URI-list drop work. Outgoing drag is
  not implemented.
