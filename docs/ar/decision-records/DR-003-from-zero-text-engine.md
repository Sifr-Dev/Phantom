<div dir="rtl" align="right">

# DR-003: محرّك نصوص من الصفر

<a href="../../decision-records/DR-003-from-zero-text-engine.md">English</a> · <strong>العربية</strong>

</div>

<div dir="rtl" align="right">

## القرار

تحليل SFNT وTrueType مباشرة (`src/ui/text/font.zig`)، والتنقيط بمنقّط مسح خطي
مكتوب يدويًا (`src/ui/text/raster.zig`)، ورصف المحارف في أطلس R8
(`src/ui/text/atlas.zig`)، ورسم النص كمربعات منسوجة على GPU
(`src/gpu/vulkan/text.zig`). ولا اعتمادية على FreeType أو HarfBuzz أو font-kit.

## النطاق

- cmap بصيغتي 4 و12 (Unicode BMP والكامل)؛ ولا حاجة إلى الصيغتين 0 و6 للخطوط
  المضمّنة وخطوط النظام.
- محارف `glyf` البسيطة بكل ترميزات الأعلام، والمحارف المركّبة تكراريًا: الوسائط
  كلمات أو بايتات، والمقياس، ومقياس x وy، ومصفوفات 2×2. ويغطي هذا اللاتينية
  والحركات مثل e-acute.
- تقدّمات `hmtx` وحدود الجانب الأيسر، و`head` لوحدات em و`indexToLocFormat`،
  و`hhea` للصاعد والهابط وlineGap لارتفاع السطر.
- المنقّط: تسطيح تكيّفي لمنحنيات Bézier التربيعية في فضاء البكسل بحد أقصى 64
  قطعة، وتعبئة مسح خطي بقاعدة اللف غير الصفري، وأربع عيّنات رأسية وتغطية أفقية
  دقيقة. والخرج حتمي.
- الأطلس: رصف على أرفف في R8 بحجم 1024×1024، والبكسل (0,0) محجوز للأبيض كي
  تستخدم المستطيلات الصلبة النسيج نفسه.

## خارج النطاق عمدًا

لا تشكيل، ولا تقنين، ولا إعادة ترتيب ثنائية الاتجاه، ولا وصل للنصوص المعقّدة.
والمسار نقطة ترميز إلى محرف إلى تقدّم. لذا لا تُرسم العربية والعبرية والهندية
رسمًا صحيحًا. وهذا مذكور في `docs/ar/ARCHITECTURE.md` وفي قيود README.

## الأدلة

مع `/usr/share/fonts/liberation/LiberationSans-Regular.ttf`:

```text
TEXT_FONT_OK glyphs=2620 upem=2048 asc=1854 desc=-434 locfmt=1
TEXT_CMAP_OK gid_A=36 adv_A=1366 adv_space=569
TEXT_OUTLINE_OK A contours=2 bbox=(4,0)-(1362,1409)
TEXT_COMPOSITE_OK e-acute contours=3 ymax=1508
TEXT_RASTER_OK full=470 ink=707 partial=237 left=354 right=353
TEXT_ATLAS_OK measure_H=23.11 ink=1637 brassish=1160
```

ويرسم اختبار GPU محرفًا عبر الأطلس:

```text
GPU_TEXT_OK bytes=61440 solid=45B5EBFF hole/void=0B0604FF moved-frame verified
```

وتعمل العلامات نفسها على ICD الخاص بـ NVIDIA وعلى lavapipe، ونظيفة تحت تحقق
Khronos.

</div>
