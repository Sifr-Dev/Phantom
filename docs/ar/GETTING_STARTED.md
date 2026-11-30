<div dir="rtl" align="right">

# البدء مع phantom

<a href="../GETTING_STARTED.md">English</a> · <strong>العربية</strong>

</div>

ملف تنفيذي واحد، وبلا أي خطوة تثبيت. تطبيقات Phantom ملفات تنفيذية مفردة لا
تحتاج وقت التشغيل إلا جلسة Wayland، و(لمسار GPU) ICD لـ Vulkan. لا GTK، ولا Qt،
ولا Electron، ولا أي صندوق أدوات داخل العملية.

هذا الدليل موجّه لمن لم يرَ هذا المستودع من قبل. كل أمر أدناه شُغّل وتحقّق على
Linux مع Zig 0.17.1 (Arch، مدير التركيبات Wayland باسم `umbriel`، NVIDIA RTX
4060). إذا فشلت خطوة عندك، فإن `phantom doctor` (أدناه) يخبرك بالقطعة الناقصة في
جهازك.

## 0. المتطلبات

- **Zig 0.17.1** من <https://ziglang.org/download/> (أو `zigup`)
- جلسة **Wayland** (أي مدير تركيبات: GNOME، KDE Plasma، أي مدير مبني على wlroots…)
- **Vulkan ICD** يطابق بطاقتك (NVIDIA/AMD/Intel)، أو ICD برمجي
  (`vulkan-swrast` على Arch، `mesa-vulkan-drivers` على Debian) — يعمل phantom
  أيضًا بلا GPU إطلاقًا عبر بديل `wl_shm` + التنقيط البرمجي، وهذا مقبول
- **لا حاجة لخط مثبّت للواجهة الافتراضية.** خط Instrument Sans ورخصته SIL OFL
  يُترجمان داخل كل تطبيق. استخدم `Options.font_data` لبايتات SFNT مضمّنة أو
  `Options.font_path` لخط خارجي صريح. الخط المحدّد صراحةً يجب أن يُحمّل بنجاح،
  ولا يُستبدل بصمت بخط بديل آخر.

دعم المنصات اليوم: **Linux**. لا توجد نسخ لـ macOS/Windows بعد — وهذا المستند لا
يدّعي غير ذلك.

## 1. بناء الإطار وأداة سطر الأوامر

```sh
git clone https://github.com/Sifr-Dev/Phantom.git Phantom
cd Phantom
zig build          # builds zig-out/bin/{phantom-surface,phantom-hello,phantom}
```

`phantom` هي أداة سطر أوامر الإطار:

```sh
./zig-out/bin/phantom version    # phantom 0.2.0 (zig >= 0.17.1)
./zig-out/bin/phantom doctor     # checks this machine, prints what's missing
```

أداة سطر الأوامر راحة للمطوّر: توليد القوالب، وتغليف `zig build`/`zig build run`،
وفحص الجهاز. التطبيقات المبنية لا تستدعيها ولا تبحث عنها أبدًا.

مخرجات doctor المتوقّعة على جهاز جاهز (كل العلامات ✓ يعني خروجًا بالرمز 0):

```text
  ✓ zig 0.17.1
  ✓ wayland session
  ✓ libwayland-client
  ✓ libxkbcommon
  ✓ vulkan: N device(s), VK_KHR_wayland_surface present
  ✓ font found
phantom doctor: OK — this machine can build and run phantom apps.
```

## 2. توليد تطبيقك الأول

```sh
cd /wherever/you/keep/projects
/path/to/Phantom/zig-out/bin/phantom new my-app --path /path/to/Phantom
```

مصدر الاعتمادية صريح — الأداة لا تبحث عن إطار عمل أبدًا:

```sh
# development: a local checkout (relative or absolute path)
phantom new my-app --path ../Phantom

# release: a pinned archive; `zig fetch --save <url>` prints the hash
phantom new my-app --url https://example.com/phantom-0.2.0.tar.gz --hash 0x…
```

المخرجات:

```text
created my-app/ — an app that already runs.

  cd my-app
  zig build run

Phantom dependency: ../Phantom
```

ما تحصل عليه: `build.zig` (بصيغة `b.dependency("phantom", …).module("phantom")`)،
و`build.zig.zon` (بالاعتمادية المختارة وبصمة صحيحة)، و`src/main.zig` (نافذة بها
لوحة وعنوان وزر — **Esc يغلقها**)، و`README.md`، و`.gitignore`، و`AGENTS.md`
(ملاحظات لوكلاء البرمجة العاملين في المستودع). لا شيء في التطبيق المولّد يقرأ
متغيّر بيئة، ولا يستدعي أداة `phantom`، ولا يبحث عن إطار عمل مثبّت: الإطار
يُترجم داخل التطبيق.

## 3. تشغيله

```sh
cd my-app
zig build run
```

تُفتح النافذة على مدير التركيبات؛ وتنتقل الإطارات مباشرة من Vulkan إلى مدير
التركيبات عبر سلسلة المبادلة (`render path = vulkan-wsi`).

فحص بلا واجهة / في CI:

```sh
PHANTOM_MAX_FRAMES=2 zig-out/bin/my-app
# phantom: WAYLAND_PROTOCOL_OK frames=2   → exit 0
PHANTOM_DUMP_FRAME=/tmp/frame.ppm PHANTOM_MAX_FRAMES=5 zig-out/bin/my-app
```

## 4. تعديله

`src/main.zig` — التطبيق دالتان على `struct` عادي باسم `App`:

```zig
pub const App = struct {
    pub fn onEvent(self: *App, rt: *phantom.runtime.Runtime, ev: phantom.input.Event) void {
        // keys, wheel, mouse, resize, paste, close, focus
    }
    pub fn onFrame(self: *App, rt: *phantom.runtime.Runtime) !void {
        const u = rt.ui() orelse return;   // framework UI services (immediate-mode)
        try u.panel(.{ .fixed = 460 }, .{ .fixed = 170 }, 16, 12);
        try u.label("hello", phantom.ui.COLOR_TEXT);
        try u.label("…", phantom.ui.COLOR_TEXT_DIM);
        if (try u.button("Click")) { /* ... */ }
        u.endPanel();
    }
};
```

الإطار لا يرسم أبدًا إلا عندما تطلب: العناصر تُرسم عبر خط أنابيب المربعات نفسه
المستخدم في كل شيء آخر. لا DOM افتراضي، ولا مصالحة، ولا توقّف جمع قمامة، ولا
خيط خفي داخل الإطار — `onFrame` هو نداء الرسم الخاص بك.

أوليّات التخطيط: `u.panel(size, padding)`، و`.dir = .row/.column`، وعناوين،
وأزرار، وأشرطة تمرير، ومربّعات اختيار، وتبويبات، وحقول نص، وقوائم، وأشرطة تقدّم…
(`phantom.widgets`). لوحة المفاتيح/الفأرة/العجلة تصل عبر `onEvent`؛ والتحديد
بالسحب والتمرير الخلفي يوفّرهما الإطار.

## 5. شحنه

```sh
zig build -Doptimize=ReleaseSmall
```

ملف تنفيذي واحد في `zig-out/bin/`. على أنظمة Wayland التي بها ICD لـ Vulkan،
هذا كل ما يحتاجه؛ والملف نفسه يحمل تطبيقك والإطار والخط الافتراضي. افحص الملف
التنفيذي الذي ينتجه بناؤك فعلًا:

```sh
ls -lh zig-out/bin/my-app
readelf -d zig-out/bin/my-app
```

مسجّل على هذا الجهاز لـ `phantom-hello` التابع للإطار (Debug):

```console
$ ldd zig-out/bin/phantom-hello
	linux-vdso.so.1 (0x00007f56f0c05000)
	libc.so.6 => /usr/lib/libc.so.6 (0x00007f56f0800000)
	/lib64/ld-linux-x86-64.so.2 => /usr/lib64/ld-linux-x86-64.so.2 (0x00007f56f0c07000)

$ readelf -d zig-out/bin/phantom-hello | grep NEEDED
 0x0000000000000001 (NEEDED)  Shared library: [libc.so.6]
 0x0000000000000001 (NEEDED)  Shared library: [ld-linux-x86-64.so.2]
```

لا توجد مكتبة Phantom ولا مسار Phantom ولا رمز منه في تلك القائمة — الإطار
داخل الملف التنفيذي. ويفرض `zig build check-standalone` ذلك: مدخلات `NEEDED`
من النظام فقط، ولا رمز ديناميكي للإطار، ولا مسار نسخة عمل في البايتات المجرّدة،
وتطبيق hello يبدأ تحت `env -i` بلا أي متغيّر `PHANTOM_*` وبلا شجرة مثبّتة.
ويطبّق `zig build consumer` الإثبات نفسه على `tests/consumer/`، وهو مشروع منفصل
يعتمد على Phantom عبر `build.zig.zon` فقط.

على إعداد Linux x86_64 المختبَر، الاعتماديات الديناميكية هي مكتبة C في النظام
ومحمّل ELF؛ ولا يوجد وقت تشغيل Phantom أو Zig أو Qt أو GTK مثبّت بشكل منفصل.
ويبقى مدير التركيبات ومكتبات النظام وبرنامج تشغيل GPU متطلبات للمنصة.

متغيّرات بيئة تستحق المعرفة: `PHANTOM_MAX_FRAMES`، `PHANTOM_DUMP_FRAME`،
`PHANTOM_FORCE_SOFTWARE=1`، `PHANTOM_DISABLE_WSI=1`، `PHANTOM_FRAME_TIMING=1`،
`PHANTOM_FORCE_SCALE=<n>`، `PHANTOM_A11Y_DUMP=<path>` (أو `=1` لكتابة
`a11y.json`؛ يكتب سجل الدلالات بصيغة JSON، ولا يوجد جسر AT-SPI).

## 6. تعلّم الإطار

- `docs/ARCHITECTURE.md` — كيف تتركّب الطبقات
- `docs/LANDSCAPE.md` + `docs/INTERNALS.md` — أين يقف phantom مقابل Qt/GTK/GPUI/MyGo/nanoui (بأرقام مقيسة)
- `apps/hello.zig` (في هذا المستودع) — جولة العناصر الكاملة؛ `zig build run-hello`،
  وEsc يغلق النافذة، والإطارات تبني كل نوع من العناصر
- `examples/` — موجّه لمعرض أمثلة (قيد العمل، فجوة مُعلنة بصراحة)

## 7. ما phantom *ليس* كذلك اليوم (قائمة صريحة)

- ليس استكمالًا لمكتبة عناصر Qt/GTK — العُدّة فتية (أزرار، قوائم، تبويبات، حقول
  نص…)؛ والحركة ومكوّنات العُدّة والحوارات تأتي عبر خارطة الطريق (انظر
  `docs/LANDSCAPE.md` §5 و§8).
- ليس متاحًا لقارئات الشاشة بعد — عمل AT-SPI2 مجدول (D7)؛ ولا شيء يُدّعى أنه
  متاح اليوم.
- ليس متعدّد المنصات بعد — Linux فقط اليوم.
- ليس webview — إن أردت HTML فهذا الإطار الخطأ.
- ليس «متوافقًا مع كل ما يعمل بالفعل على Wayland» — إنه إطار لبناء تطبيقات
  *جديدة*، لا محرّك سمة.

## 8. إذا تعطّل شيء

1. `./zig-out/bin/phantom doctor` — المتطلبات على مستوى الجهاز
2. شغّل مع `WAYLAND_DEBUG=1` (أخطاء Wayland على مستوى البروتوكول)
3. `PHANTOM_FORCE_SOFTWARE=1` — يستبعد مشاكل GPU/برنامج التشغيل
4. أبلغ عن مشكلة مع مخرجات `phantom doctor` والأمر الذي فشل
