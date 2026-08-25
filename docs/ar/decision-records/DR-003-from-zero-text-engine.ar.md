<div dir="rtl" align="right">

# DR-003: محرّك نصوص من الصفر (بلا FreeType/HarfBuzz)

<a href="../../decision-records/DR-003-from-zero-text-engine.md">English</a> · <strong>العربية</strong>

</div>

## القرار

تحليل SFNT/TrueType مباشرة (`src/ui/text/font.zig`)، والتنقيط بمنقّط مسح خطي
مكتوب يدويًا (`src/ui/text/raster.zig`)، وتجميع المحارف في أطلس R8
(`src/ui/text/atlas.zig`)، ورسم النص كمربعات منسوجة على GPU
(`src/gpu/vulkan/text.zig`).

## النطاق المختار

- صيغتا cmap: 4 و12 (Unicode BMP والكامل)؛ والصيغتان 0/6 غير لازمتَين لخطوط
  العرض التجريبي.
- محارف glyf البسيطة (كل ترميزات الأعلام: المتجهات القصيرة، والتكرار، وبتات
  same/positive) + المحارف المركّبة تكراريًا (الوسائط كلمات/بايتات، ومقياس /
  مقياس x&y / مصفوفات 2×2) — يغطي اللاتينية والحركات (é متحقَّق: 3 كنتورات).
- تقدّمات hmtx + lsb؛ وhead unitsPerEm/indexToLocFormat؛ وhhea ascender/
  descender/lineGap لارتفاع السطر.
- المنقّط: تسطيح تربيعي تكيّفي (تسطّح في فضاء البكسل، ≤64 قطعة)، وتعبئة مسح خطي
  بقاعدة اللف غير الصفري مع 4 عيّنات رأسية وتغطية أفقية دقيقة ← تغطية u8.
  حتمي (مُثبَت بمساواة إعادة الرسم).

## خارج النطاق عن قصد

لا تشكيل (بلا HarfBuzz): نقطة ترميز ← محرف ← تقدّم فقط. ولا تقنين (kerning).
مذكور في قيود ARCHITECTURE.md.

## الأدلة (مقابل `/usr/share/fonts/liberation/LiberationSans-Regular.ttf`)

- `TEXT_FONT_OK glyphs=2620 upem=2048 asc=1854 desc=-434 locfmt=1`
- `TEXT_CMAP_OK gid_A=36 adv_A=1366 adv_space=569`
- `TEXT_OUTLINE_OK A contours=2 bbox=(4,0)-(1362,1409)`؛
  `TEXT_COMPOSITE_OK é contours=3 ymax=1508`
- `TEXT_RASTER_OK full=432 ink=558 partial=126 left=277 right=281` (حرف 'A' بحجم
  64px: داخل صلب، وزوايا فارغة، وحواف AA، وحبر يمين/يسار ضمن 5%، وحتمي)
- `TEXT_ATLAS_OK measure_H=23.11 ink=693 brassish=480` + `/tmp/sifr_text.ppm`
- GPU: `GPU_TEXT_OK bytes=61440 solid=45B5EBFF hole/void=0B0604FF` +
  `/tmp/sifr_gpu_text.ppm` (NVIDIA + lavapipe، وتحقق نظيف)
