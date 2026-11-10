# DR-002: Present path

## Decision

Render UI frames with a graphics pipeline into an offscreen
`R8G8B8A8_UNORM` colour attachment (loadOp clear, storeOp store, finalLayout
`TRANSFER_SRC_OPTIMAL`), then use `vkCmdCopyImageToBuffer` into a host-visible
coherent buffer and copy those bytes into the wl_shm buffer. The fragment shader
stores BGRA-swizzled colour so the host copy is byte-identical to wl_shm
ARGB8888 on little-endian.

The live window uses a `VK_KHR_wayland_surface` swapchain instead of the
copy-to-host step. Tests and the software fallback use the copy path.

## Why not compute

An earlier compute-shader version worked, but the graphics path is simpler to
reason about for quads and text: vertex input, viewport, render pass. The
copy-to-buffer present is identical, and there are no compute-specific needs
such as post-processing buffers.

## Byte order and geometry

- Fragment shaders write `vec4(c.b, c.g, c.r, c.a)` into the RGBA attachment.
  Buffer bytes are `B,G,R,A`, which is wl_shm ARGB8888 `0xAARRGGBB` on
  little-endian.
- `vkCmdClear` writes unswizzled RGBA, so the clear colour is given in BGRA
  order (`{11/255, 6/255, 4/255, 1}` for void `#04060B`).
- With a positive-height viewport, NDC y = -1 is the top row. Pixel y-down maps
  as `ndc.y = y / height * 2 - 1`.
- Push constants use a std430-like layout: a `vec4` after a `vec2` lands at
  offset 16, not 8. CPU push-constant structs use two `vec4`s to match.

## Evidence

- `GPU_FRAME_OK bytes=12288 corner=04060B center=EBB545` checks exact pixels on
  the NVIDIA ICD and lavapipe, clean under Khronos validation.
- `GPU_TEXT_OK bytes=61440 solid=45B5EBFF hole/void=0B0604FF` checks a glyph
  quad through the atlas texture, including a second frame with a moved quad.
- The runtime prints `render path = vulkan-wsi` on a window with a swapchain and
  `WAYLAND_PROTOCOL_OK frames=N` at exit.
