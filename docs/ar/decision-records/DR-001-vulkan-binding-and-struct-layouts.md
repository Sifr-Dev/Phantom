<div dir="rtl" align="right">

# DR-001: ربط Vulkan عبر dlopen وstructs خارجية مكتوبة يدويًا

<a href="../../decision-records/DR-001-vulkan-binding-and-struct-layouts.md">English</a> · <strong>العربية</strong>

</div>

<div dir="rtl" align="right">

## القرار

ربط `libvulkan.so.1` وقت التشغيل بـ `std.c.dlopen` و`std.c.dlsym`، وإعلان دوال
Vulkan المستخدمة كمؤشرات دوال مكتوبة النوع بـ `callconv(.c)` داخل `struct` باسم
`Vulkan` (`src/gpu/vulkan/device.zig`). وإعلان structs الـ C ABI كـ
`extern struct` في Zig. وكل المقابض `*anyopaque` بحجم 8 بايت، وهو حجم واجهة C
على LP64.

## السبب

شرط انعدام الاعتماديات يمنع `-lvulkan` وقت الربط، والارتباطات المولّدة، وغلاف
C. ويمرّر المحمّل التنفيذ عبر جدول إرسال الجهاز، لذا تعمل نقاط الدخول المحلولة
بـ dlsym للأوامر العامة وأوامر المثيل والجهاز.

## التحقق

- ينجح إنشاء الجهاز على ICD الخاص بـ NVIDIA: المثيل، والتعداد (جهاز مادي واحد)،
  والجهاز، وقائمة التنفيذ كلها `VK_SUCCESS`، ويطبع وقت التشغيل
  `Vulkan device created: queue_family=0`.
- قورنت تخطيطات البنى بفحص gcc (`offsetof` و`sizeof` ضد
  `/usr/include/vulkan/vulkan.h`) وبفحص Zig (`@offsetOf` و`@sizeOf`). وكل
  الفحوص الـ 114 متطابقة.

## مزلق التخطيط

لا يوجد عضو `flags` في `VkRenderPassBeginInfo`. وإضافة عضو من هذا النوع إلى
بنية مكتوبة يدويًا نقلت `renderPass` من الإزاحة 16 إلى 24، فقرأ ICD الإزاحة 16
كمقبض تمريرة رسم وفكّ مرجعًا فارغًا. والإصلاح هو مطابقة الترويسة تمامًا وإعادة
مقارنة كل بنية بعد أي تغيير.

## ملاحظات توافق Zig 0.17.1

- استخدم `callconv(.c)` لا `.C`.
- يأخذ `@ptrCast` وسيطًا واحدًا، ويلزم `@alignCast` عند زيادة المحاذاة.
- يعيد `@embedFile` النوع `[N:0]u8`؛ أزل الحارس قبل التحويل إلى `[]const u32`.
- وحدات الاختبار التي تستدعي `std.c.dlopen` تحتاج `link_libc = true`.
- استخدم `std.posix.openat(AT.FDCWD, ...)` و`std.c.write(fd, ptr, len)`.
- النوع `VkBool32` في C بحجم 4 بايت، بينما `bool` في Zig بحجم 1. أبقِ القيم
  المنطقية لاستخدامات الصواب فقط أو حوّلها صراحة.

</div>
