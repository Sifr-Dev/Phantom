# DR-003: From-zero text engine

## Decision

Parse SFNT and TrueType directly (`src/ui/text/font.zig`), rasterize with a
hand-written scanline rasterizer (`src/ui/text/raster.zig`), pack glyphs into an
R8 atlas (`src/ui/text/atlas.zig`), and draw text as textured quads on the GPU
(`src/gpu/vulkan/text.zig`). There is no FreeType, HarfBuzz or font-kit
dependency.

## Scope

- cmap formats 4 and 12 (Unicode BMP and full range); formats 0 and 6 are not
  needed for the bundled and system fonts.
- `glyf` simple glyphs with every flag encoding, plus composite glyphs
  recursively: arguments as words or bytes, scale, x and y scale, and 2×2
  matrices. This covers Latin and accents such as e-acute.
- `hmtx` advances and left side bearings, `head` unitsPerEm and
  indexToLocFormat, and `hhea` ascender, descender and lineGap for line height.
- Rasterizer: adaptive quadratic flattening in pixel space with at most 64
  segments, scanline nonzero-winding fill, four vertical subsamples and exact
  horizontal coverage. Output is deterministic.
- Atlas: shelf packing into 1024×1024 R8, with texel (0,0) reserved white so
  solid rectangles use the same texture.

## Deliberately out of scope

No shaping, no kerning, no bidi reordering and no complex-script joining. The
path is codepoint to glyph to advance. Arabic, Hebrew and Indic text is
therefore not rendered correctly. This is stated in `docs/ARCHITECTURE.md` and
in the README limitations.

## Evidence

Against `/usr/share/fonts/liberation/LiberationSans-Regular.ttf`:

```
TEXT_FONT_OK glyphs=2620 upem=2048 asc=1854 desc=-434 locfmt=1
TEXT_CMAP_OK gid_A=36 adv_A=1366 adv_space=569
TEXT_OUTLINE_OK A contours=2 bbox=(4,0)-(1362,1409)
TEXT_COMPOSITE_OK e-acute contours=3 ymax=1508
TEXT_RASTER_OK full=470 ink=707 partial=237 left=354 right=353
TEXT_ATLAS_OK measure_H=23.11 ink=1637 brassish=1160
```

The GPU test renders a glyph through the atlas:

```
GPU_TEXT_OK bytes=61440 solid=45B5EBFF hole/void=0B0604FF moved-frame verified
```

The same markers run on the NVIDIA ICD and on lavapipe, and are clean under
Khronos validation.
