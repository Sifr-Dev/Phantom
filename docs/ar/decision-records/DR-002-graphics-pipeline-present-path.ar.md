<div dir="rtl" align="right">

# DR-002: مسار العرض = تمريرة رسم رسومية ← `vkCmdCopyImageToBuffer` ← wl_shm

<a href="../../decision-records/DR-002-graphics-pipeline-present-path.md">English</a> · <strong>العربية</strong>

</div>

## القرار

تُرسم إطارات الواجهة بخط أنابيب **رسومي** إلى مرفق لون خارج الشاشة من نوع
`R8G8B8A8_UNORM` (loadOp clear، storeOp store،
وfinalLayout `TRANSFER_SRC_OPTIMAL`)، ثم `vkCmdCopyImageToBuffer` إلى مخزن
متماسك مرئي للمضيف، ثم `memcpy` لتلك البايتات داخل مخزن wl_shm. ويخزّن شيدر
الجزء اللون **مبدَّلًا إلى BGRA** لتكون نسخة المضيف مطابقة بايتًا لـ wl_shm
ARGB8888 على little-endian.

## لماذا لا compute

وُجدت نسخة سابقة بشيدر compute؛ ومسار الرسوم أبسط في التفكير للمربعات والنصوص
(إدخال الرؤوس، ومنفذ العرض، وتمريرة الرسم)، وعرض النسخ إلى المخزن متطابق. ولا
توجد احتياجات خاصة بـ compute (لا مخازن معالجة لاحقة).

## تفاصيل ترتيب البايتات التي أثّرت

- تكتب شيدرات الجزء `vec4(c.b, c.g, c.r, c.a)` داخل مرفق RGBA ← فبايتات المخزن
  `B,G,R,A` = wl_shm ARGB8888 كـ u32 `0xAARRGGBB` بترتيب LE.
- يكتب `vkCmdClear` RGBA **غير مبدَّل**، فيجب إعطاء لون المسح بترتيب BGRA
  (`{11/255, 6/255, 4/255, 1}` للفراغ `#04060B`) ليطابق.
- تحويل البكسل إلى NDC: مع منفذ عرض بارتفاع موجب، تكون NDC y=-1 هي الصف
  **الأعلى**، فيُخطَّط البكسل باتجاه y نازل كـ `ndc.y = y/H*2 - 1` (النسخة المقلوبة
  كانت ترسم المربعات مقلوبة).
- ثوابت الدفع تستخدم تخطيطًا شبيهًا بـ std430: `vec4` بعد `vec2` يقع عند الإزاحة
  16 لا 8 — فبنية ثوابت الدفع في CPU تستخدم `vec4` اثنين للمطابقة.

## الأدلة

- `GPU_FRAME_OK bytes=12288 corner=04060B center=EBB545` — تأكيدات بكسل دقيقة على
  NVIDIA 620.70.06 وlavapipe، ونظيفة تحت تحقق Khronos.
- `GPU_TEXT_OK bytes=61440 solid=45B5EBFF hole/void=0B0604FF` — مربع محرف عبر نسيج
  الأطلس، بكسلات دقيقة، وإطار ثانٍ بمربع مُزاح.
- تفريغات PPM: `/tmp/sifr_frame.ppm`، `/tmp/sifr_gpu_text.ppm`.
- حيًّا: `sifr: render path = vulkan-gpu-ui` + `WAYLAND_PROTOCOL_OK frames=24` على
  umbriel، مع كلا الـICD، وخروج 0.
