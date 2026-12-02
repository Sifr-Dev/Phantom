<div dir="rtl" align="right">

# DR-002: مسار العرض

<a href="../../decision-records/DR-002-graphics-pipeline-present-path.md">English</a> · <strong>العربية</strong>

</div>

<div dir="rtl" align="right">

## القرار

رسم إطارات الواجهة بخط أنابيب رسومي في مرفق لوني خارج الشاشة من نوع
`R8G8B8A8_UNORM` (loadOp مسح، وstoreOp تخزين، وfinalLayout
`TRANSFER_SRC_OPTIMAL`)، ثم `vkCmdCopyImageToBuffer` إلى مخزن مرئي للمضيف
ومتسق، ثم نسخ تلك البايتات إلى مخزن wl_shm. ويخزّن شيدر الجزء اللون مبدّلًا إلى
BGRA، فتكون نسخة المضيف مطابقة بايتًا لـ wl_shm ARGB8888 على little-endian.

وتستخدم النافذة الحية سلسلة مبادلة `VK_KHR_wayland_surface` بدل خطوة النسخ إلى
المضيف. أما الاختبارات والمسار البرمجي فتستخدمان مسار النسخ.

## لماذا لا compute

عملت نسخة سابقة بشيدر compute، لكن المسار الرسومي أبسط في التعامل مع المربعات
والنص: إدخال الرؤوس، ومنفذ العرض، وتمريرة الرسم. وعرض النسخ إلى المخزن متطابق،
ولا توجد حاجة خاصة بـ compute مثل مخازن المعالجة اللاحقة.

## ترتيب البايتات والهندسة

- تكتب شيدرات الجزء `vec4(c.b, c.g, c.r, c.a)` في مرفق RGBA. وتكون بايتات
  المخزن `B,G,R,A`، أي wl_shm ARGB8888 بالقيمة `0xAARRGGBB` على little-endian.
- يكتب `vkCmdClear` قيم RGBA غير مبدّلة، لذا يُعطى لون المسح بترتيب BGRA
  (`{11/255, 6/255, 4/255, 1}` للفراغ `#04060B`).
- مع منفذ عرض موجب الارتفاع، تكون NDC y = -1 هي الصف الأعلى. وتُحوَّل البكسل
  y-down كـ `ndc.y = y / height * 2 - 1`.
- تستخدم ثوابت الدفع تخطيطًا شبيهًا بـ std430: يقع `vec4` بعد `vec2` في الإزاحة
  16 لا 8. وتستخدم بنى ثوابت الدفع في المعالج `vec4` اثنين للمطابقة.

## الأدلة

- `GPU_FRAME_OK bytes=12288 corner=04060B center=EBB545` يفحص بكسلات دقيقة على
  ICD الخاص بـ NVIDIA وlavapipe، ونظيف تحت تحقق Khronos.
- `GPU_TEXT_OK bytes=61440 solid=45B5EBFF hole/void=0B0604FF` يفحص مربع محرف عبر
  نسيج الأطلس، بما في ذلك إطار ثانٍ بمربع مُزاح.
- يطبع وقت التشغيل `render path = vulkan-wsi` على نافذة بسلسلة مبادلة، و
  `WAYLAND_PROTOCOL_OK frames=N` عند الخروج.

</div>
