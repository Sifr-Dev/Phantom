<div dir="rtl" align="right">

# DR-001: ربط Vulkan عبر dlopen/dlsym + `extern struct` مكتوبة يدويًا

<a href="../../decision-records/DR-001-vulkan-binding-and-struct-layouts.md">English</a> · <strong>العربية</strong>

</div>

## القرار

يُربط `libvulkan.so.1` وقت التشغيل بـ `std.c.dlopen`/`std.c.dlsym`، وتُعلن دوال
Vulkan المستخدمة كمؤشرات دالة مُنمَّطة بـ `callconv(.c)` داخل `struct` باسم
`Vulkan` (`src/gpu/vulkan/device.zig`). وتُعلن بنى C-ABI كـ `extern struct` في Zig؛
وكل المقابض `*anyopaque` (8 بايت، كواجهة C على LP64).

## لماذا

شرط صفر الاعتماديات: لا `-lvulkan` وقت الربط، ولا ارتباطات مولّدة، ولا غلاف C.
والمحمّل يعبر عبر جدول إرسال الجهاز، فتعمل نقاط الدخول المحمّلة بـ dlsym لدوال
المثيل والجهاز والأوامر.

## التحقق

- إنشاء الجهاز متحقَّق حيًّا على RTX 4060 (NVIDIA 620.70.06): المثيل، والتعداد
  (جهاز فيزيائي واحد)، والجهاز، وقائمة التنفيذ كلها `VK_SUCCESS`؛
  `Vulkan device created: queue_family=0`.
- تخطيطات البنى: قُورن مسبار gcc (`offsetof`/`sizeof` مقابل
  `/usr/include/vulkan/vulkan.h`) بمسبار Zig (`@offsetOf`/`@sizeOf`) — 114 فحص
  حقل، كلها متطابقة.

## ملاحظة السبب الجذري (تصحّح تشخيصًا سابقًا خاطئًا)

نُسب «segfault الربط مع NVIDIA» عند `vkCmdBeginRenderPass` أولًا إلى برنامج
التشغيل، ثم إلى ثوابت enum خاطئة (نقطة الربط، والمراحل، والتخطيطات، والاستخدام —
وكانت *فعلًا* خاطئة وأُصلحت). أما السبب الحقيقي النهائي: بنية
`VkRenderPassBeginInfo` عندنا كانت تحمل حقل `flags` وهميًا. والبنية الحقيقية في
`vulkan_core.h` **بلا** عضو flags (الحجم 64، و`renderPass@16`)، فجلس `renderPass`
عندنا عند الإزاحة 24، وقرأ ICD الإزاحة 16 (= 0) كمقبض ← إلغاء إشارة مقبض فارغ
(`memcpy` من `0x1` داخل ICD؛ والتحقق أبلغ
`renderPass Invalid VkRenderPass Object 0x0` وأظهر قيمة renderPass عندنا في خانة
framebuffer — إزاحة 8 بايت). ومسبار C مرجعي باستخدام `vulkan.h` الحقيقي
(`/tmp/vkgfx_ref.c`) شغّل التدفق نفسه بنجاح، فثبّت التباين في بنيتنا. الإصلاح:
حذف الحقل؛ وإعادة مقارنة كل التخطيطات مع الترويسة.

## مطبّات Zig 0.17.1 التي واجهناها (للتسجيل)

- `callconv(.c)` (لا `.C`)؛ و`@ptrCast` بأحدة واحدة؛ و`@alignCast` عند زيادة
  المحاذاة؛ و`extern struct` لـ C ABI؛ و`@embedFile` يعيد `[N:0]u8` (انزع الحارس
  قبل `@bitCast` إلى `[]const u32`)؛ ووحدات الاختبار التي تستدعي `std.c.dlopen`
  تحتاج `link_libc = true`؛ و`std.posix.openat(AT.FDCWD, …)`؛
  و`std.c.write(fd, ptr, len)`؛ و`bool` في FFI بايت واحد مقابل `VkBool32` في C —
  أُبقي على الاستخدامات الصحيحة فقط.
