<div dir="rtl" align="right">

# البدء مع Phantom

<a href="../GETTING_STARTED.md">English</a> · <strong>العربية</strong>

</div>

<div dir="rtl" align="right">

تطبيق Phantom ملف تنفيذي واحد. يحتاج وقت التشغيل إلى جلسة Wayland، وإلى ICD
لـ Vulkan في مسار GPU. ولا يحتاج GTK ولا Qt ولا Electron ولا أي صندوق أدوات
داخل العملية.

هذا الدليل مكتوب لـ Linux x86_64 وZig 0.17.1، وهو الحدّ الأدنى المعلن في
`build.zig.zon`. كل أمر وُصف بأنه مشغَّل نُفّذ فعلًا على جهاز التطوير: Ryzen 7
7435HS مع RTX 4060 Laptop، وWayland، وLinux. وإذا فشلت خطوة، يبيّن
`phantom doctor` المتطلب الناقص.

## المتطلبات

- **Zig 0.17.1** من <https://ziglang.org/download/> أو عبر مدير إصدارات مثل
  `zigup`
- جلسة **Wayland** مع تعيين `WAYLAND_DISPLAY` و`XDG_RUNTIME_DIR`
- **Vulkan ICD** لمسار GPU، أو لا شيء منه للمسار البرمجي
  (`vulkan-swrast` على Arch، و`mesa-vulkan-drivers` على Debian)
- **لا حاجة لخط مثبّت.** خط Instrument Sans ورخصته SIL OFL مضمّنان في كل
  تطبيق. ويقبل `Options.font_data` بايتات SFNT مضمّنة، ويقبل `Options.font_path`
  خطًا خارجيًا صريحًا. الخط الصريح يجب أن يُحمّل، ولا يُستبدل بصمت بخط بديل.

المنصّة الوحيدة اليوم هي **Linux**. ولا توجد خلفيات لـ macOS أو Windows.

## بناء الإطار وأداة سطر الأوامر

```sh
git clone https://github.com/Sifr-Dev/Phantom.git Phantom
cd Phantom
zig build
```

ينتج الأمر `zig-out/bin/phantom` و`phantom-surface` و`phantom-hello`
و`phantom-bench`، وأداة اللقطات `snapdiff`. والملف `phantom` هو أداة المطوّر:
يولّد التطبيقات، ويغلّف `zig build` و`zig build run`، ويفحص الجهاز. والتطبيقات
المبنية لا تستدعيها.

افحص الجهاز:

```sh
./zig-out/bin/phantom doctor
```

الخرج على جهاز جاهز:

```text
phantom doctor: is this machine ready for phantom apps?

  ✓ zig 0.17.1
  ✓ wayland session (WAYLAND_DISPLAY=wayland-0, XDG_SESSION_TYPE=wayland)
  ✓ libwayland-client
  ✓ libxkbcommon
  ✓ vulkan: 2 device(s), VK_KHR_wayland_surface present (WSI path; wl_shm fallback also available)
  ✓ font found

phantom doctor: OK. This machine can build and run phantom apps.
```

## توليد تطبيقك الأول

```sh
cd /wherever/you/keep/projects
/path/to/Phantom/zig-out/bin/phantom new my-app --path /path/to/Phantom
```

مصدر الاعتمادية صريح. لا تبحث الأداة عن إطار مثبّت ولا عن مجلد شقيق ولا عن
متغيّر بيئة.

```sh
# للتطوير: نسخة عمل محلية، نسبية أو مطلقة
phantom new my-app --path ../Phantom

# للإصدار: أرشيف مثبّت؛ يطبع zig fetch --save <url> البصمة
phantom new my-app --url <archive-url> --hash <hash>
```

الخرج على هذا الجهاز:

```text
created my-app/: an app that already runs.

  cd my-app
  zig build run

```

يحتوي المشروع المولّد على `build.zig`
(`b.dependency("phantom", ...).module("phantom")`)، و`build.zig.zon` بالاعتمادية
المختارة وبصمة صحيحة، و`src/main.zig` بنافذة ولوحة وعنوان وزر، و`README.md`،
و`.gitignore`، و`AGENTS.md`. ولا شيء في التطبيق يقرأ متغيّر بيئة أو يستدعي أداة
`phantom` أو يبحث عن إطار مثبّت. الإطار يُترجم داخل التطبيق.

## تشغيله

```sh
cd my-app
zig build
```

ثم افتح النافذة على مدير التركيبات:

```sh
zig build run
```

تنتقل الإطارات من Vulkan إلى مدير التركيبات عبر سلسلة المبادلة
(`render path = vulkan-wsi`). ومفتاح Esc يغلق النافذة.

فحص بلا واجهة:

```sh
PHANTOM_MAX_FRAMES=2 ./zig-out/bin/my-app
```

الخرج المتوقّع:

```text
phantom: render path = vulkan-wsi
phantom: WAYLAND_PROTOCOL_OK frames=2
```

لكتابة إطار إلى ملف:

```sh
PHANTOM_DUMP_FRAME=/tmp/frame.ppm PHANTOM_MAX_FRAMES=5 ./zig-out/bin/my-app
```

## تعديله

التطبيق دالتان على `struct` عادي باسم `App`:

```zig
pub const App = struct {
    pub fn onEvent(self: *App, rt: *phantom.runtime.Runtime, ev: phantom.input.Event) void {
        // المفاتيح، والعجلة، والفأرة، وتغيير الحجم، واللصق، والإغلاق، والتركيز
    }
    pub fn onFrame(self: *App, rt: *phantom.runtime.Runtime) !void {
        const u = rt.ui() orelse return;
        try u.panel(.{ .fixed = 460 }, .{ .fixed = 170 }, 16, 12);
        try u.label("hello", phantom.ui.COLOR_TEXT);
        try u.label("second line", phantom.ui.COLOR_TEXT_DIM);
        if (try u.button("Click")) { /* ... */ }
        u.endPanel();
    }
};
```

الإطار لا يرسم إلا عندما تطلب. والعناصر تستخدم خط أنابيب المربعات نفسه المستخدم
في كل شيء آخر. لا DOM افتراضي، ولا مصالحة، ولا توقّف لجمع القمامة، ولا خيط خفي
داخل الإطار. و`onFrame` هو نداء الرسم.

تشمل أوليّات التخطيط اللوحات والصفوف والأعمدة والعناوين والأزرار وأشرطة التمرير
ومربّعات الاختيار والتبويبات وحقول النص والقوائم وأشرطة التقدّم. وتصل لوحة
المفاتيح والفأرة والعجلة عبر `onEvent`، ويوفّر الإطار تحديد السحب والتمرير
الخلفي.

## شحنه

```sh
zig build -Doptimize=ReleaseSmall
```

النتيجة ملف تنفيذي واحد في `zig-out/bin/`. وعلى نظام Wayland فيه ICD لـ Vulkan
يكون الملف كاملًا: التطبيق والإطار والخط الافتراضي. وعلى هذا الجهاز يطبع `ldd`
على `phantom-hello`:

```text
linux-vdso.so.1
libm.so.6 => /usr/lib/libm.so.6
libc.so.6 => /usr/lib/libc.so.6
/lib64/ld-linux-x86-64.so.2 => /usr/lib64/ld-linux-x86-64.so.2
```

ويسرد `readelf -d` المكتبات `libm.so.6` و`libc.so.6` و`ld-linux-x86-64.so.2`
فقط. ولا توجد مكتبة Phantom ولا مسار Phantom ولا رمز منه في الملف التنفيذي.

ويفرض `zig build check-standalone` ذلك: مدخلات `NEEDED` من النظام فقط، ولا رمز
ديناميكي للإطار، ولا مسار نسخة عمل في البايتات المجرّدة، وتطبيق hello يبدأ تحت
`env -i` بلا أي متغيّر `PHANTOM_*` وبلا شجرة مثبّتة. ويطبّق `zig build consumer`
الإثبات نفسه على `tests/consumer/`، وهو مشروع منفصل يعتمد على Phantom عبر
`build.zig.zon` فقط.

ويبقى مدير التركيبات ومكتبات النظام وبرنامج تشغيل GPU متطلبات للمنصة.

## متغيّرات البيئة

| المتغيّر | الأثر |
|---|---|
| `PHANTOM_MAX_FRAMES` | تشغيل عدد ثابت من الإطارات ثم الخروج |
| `PHANTOM_DUMP_FRAME` | كتابة الإطار كملف PPM |
| `PHANTOM_FORCE_SOFTWARE=1` | فرض مسار `wl_shm` البرمجي |
| `PHANTOM_DISABLE_WSI=1` | تعطيل العرض المباشر عبر سلسلة المبادلة |
| `PHANTOM_FRAME_TIMING=1` | طباعة توقيت كل إطار |
| `PHANTOM_FORCE_SCALE` | فرض مقياس صحيح (1، 2، ...) |
| `PHANTOM_FORCE_SCALE_FRAC` | فرض معامل كثافة كسري مثل 1.5 |
| `PHANTOM_SKIP_PERF_GATE=1` | تخطي بوابة إنتاجية VT المعتمدة على الآلة |
| `PHANTOM_A11Y_DUMP` | كتابة سجل الدلالات بصيغة JSON (`=1` يكتب `a11y.json`) |
| `PHANTOM_METRICS_JSON` | كتابة قياسات الإطارات وCPU وRSS والزمن بصيغة JSON |
| `PHANTOM_TRACE_STARTUP=1` | طباعة مراحل الإقلاع |
| `WAYLAND_DEBUG=1` | طباعة رسائل بروتوكول Wayland |

## التحقق من الإطار

```sh
PHANTOM_SKIP_PERF_GATE=1 zig build test
```

على هذا الجهاز: **179 اختبارًا ناجحًا، و0 فاشل**، موزّعة على 20 ملف اختبار
و41 خطوة بناء. وتُتخطى بوابة إنتاجية VT بـ `PHANTOM_SKIP_PERF_GATE`، كما في CI.

بوابات أخرى:

```sh
zig build check-name
zig build check-standalone
zig build consumer
zig build verify
```

يشغّل `verify` الاختبارات والبوابات الثلاث. و`zig build snapshot` بوابة محلية
للإطار البرمجي: تعيد توليد خرج `wl_shm` وتقارنه بـ `tests/golden/hello.sha256`.
اللقطة الذهبية المودعة سُجّلت لرسم أقدم ولا تطابق الإطار الحالي، لذا تُبلغ
البوابة عن `SNAP_FAIL`. والمسار البرمجي نفسه حتمي عند مقاس ثابت. أعد توليد
اللقطة بـ `snapdiff write` بعد مراجعة بصرية مقصودة.

## تعلّم الإطار

- `docs/ar/ARCHITECTURE.md`: كيف تتركّب الطبقات وكيف يُعرض الإطار
- `docs/ar/INTERNALS.md`: الذاكرة وحلقة الأحداث والنصوص والطرفية والصوت
- `docs/ar/BENCH.md`: المقارنة المقيسة مع GTK4 وQt6 وتعريفاتها وتحفظاتها
- `docs/ar/LANDSCAPE.md`: كيف يقارن Phantom بالإطارات الأخرى على Linux
- `apps/hello.zig`: جولة العناصر الكاملة (`zig build run-hello`)
- `examples/`: مثالا bench والصوت

## ما ليس Phantom

- ليس بديلًا مباشرًا لـ GTK أو Qt. مجموعة العناصر صغيرة.
- ليس متاحًا لقارئات الشاشة بعد. يوجد سجل دلالات وتصدير JSON، لكن لا جسر
  AT-SPI ولا أحداث وصول ولا إثبات لقارئ شاشة.
- ليس متعدّد المنصات. Linux فقط.
- ليس webview. إن احتاج المنتج HTML فهذا الإطار الخطأ.
- ليس محرّك سمة لتطبيقات قائمة. إنه لبناء تطبيقات جديدة.
- لا يرسم العربية والعبرية والهندية رسمًا صحيحًا بعد. لا إعادة ترتيب ثنائية
  الاتجاه ولا تشكيل للنصوص المعقّدة.
- لا يضمن استقرار API أو ABI. الإطار قبل 1.0.

## إذا تعطّل شيء

1. يفحص `./zig-out/bin/phantom doctor` Zig وWayland وVulkan والخطوط ومقبس
   Wayland.
2. يطبع `WAYLAND_DEBUG=1` أخطاء بروتوكول Wayland.
3. يستبعد `PHANTOM_FORCE_SOFTWARE=1` مشاكل GPU أو برنامج التشغيل.
4. في CI أو على خادم بلا شاشة، تحقق من `WAYLAND_DISPLAY` و`XDG_RUNTIME_DIR`،
   واستخدم `PHANTOM_MAX_FRAMES` لتشغيل محدود، وتذكّر أن اختبارات GPU تُتخطى عند
   غياب ICD. التخطي ليس دليلًا على صحة مسار GPU.
5. أبلغ عن المشكلة مع خرج `phantom doctor` والأمر الذي فشل.

</div>
