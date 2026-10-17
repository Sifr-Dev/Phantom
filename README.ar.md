<div dir="rtl" align="right">

# Phantom

إطار عمل تطبيقات Linux أصلي، يعتمد على Vulkan، وبدون أي اعتماديات خارجية، مكتوب من الصفر بلغة Zig.

**Negative** · علامة المحفظة · <a href="README.md">English</a> · <strong>العربية</strong>

<p>
  <a href="README.md"><img alt="Negative" src="assets/negative-mark.svg" width="34" height="34"></a>
  <br>
  <sub><a href="README.md">English</a> · العربية</sub>
</p>

</div>

<p>
  <a href="https://github.com/Sifr-Dev/Phantom/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/Sifr-Dev/Phantom/actions/workflows/ci.yml/badge.svg"></a>
  <img alt="Zig 0.17.1" src="https://img.shields.io/badge/ZIG-0.17.1-ffb86b?logo=zig&logoColor=white">
  <img alt="اختبارات: 179 ناجحة" src="https://img.shields.io/badge/TESTS-179_PASSING-39c5cf">
  <img alt="الترخيص: MIT" src="https://img.shields.io/badge/LICENSE-MIT-2ea043">
  <img alt="Linux x86_64" src="https://img.shields.io/badge/LINUX-x86__64-58a6ff?logo=linux&logoColor=white">
</p>

> المستودع: `https://github.com/Sifr-Dev/Phantom`. اسم الحزمة `.phantom`، والوحدات
> `phantom` / `phantom-term` / `phantom-audio`، واسم أداة سطر الأوامر `phantom`.
> Phantom اعتمادية وقت بناء فقط: التطبيق الذي يستخدمه يصبح ملفًا تنفيذيًا واحدًا
> مستقلًا، ولا يحتاج إلى تثبيت Phantom على جهاز التشغيل إطلاقًا.

هذا المستند مكتوب من اليمين إلى اليسار؛ الأوامر والمسارات وأسماء المعرّفات تبقى
بالاتجاه اللاتيني داخل كتل الشيفرة، وهي المعتمدة عند النسخ والتنفيذ.

## ما هو Phantom

Phantom إطار عمل واجهات مستخدم لـ Linux، أصلي بالكامل، مكتوب بلغة Zig 0.17.1.
يحمل `libwayland-client` و`libvulkan.so.1` وقت التشغيل عبر `dlopen()` بدل ربطهما
وقت البناء، ثم يرسم واجهة
فورية الوضع (immediate-mode) عبر سلسلة مبادلة (swapchain) من نوع
`VK_KHR_wayland_surface`، ويعود إلى التنقيط البرمجي
عبر `wl_shm` عندما لا يتوفر أي برنامج تشغيل Vulkan (ICD).

كل ما يقع بين التطبيق وهذين المحمّلين موجود داخل هذا المستودع: جداول واجهات
Wayland، وارتباطات Vulkan، ومحلّل خطوط TrueType، والمنقّط (rasterizer)، ومحرّك
التخطيط، وعناصر الواجهة (widgets)، ومكدّس الطرفية (terminal)، ومخرج الصوت.

## القدرات الحالية

- **جلسة عرض Wayland عبر `dlopen()`**: `src/os/linux/wayland/wayland_client.zig`،
  وجداول الواجهات المولّدة في `src/os/linux/wayland/wayland_tables.zig`؛ مغطّاة
  بـ `zig build test` (`WAYLAND_PROTOCOL_OK`).
- **عرض واجهة المستخدم عبر Vulkan مع بديل برمجي**: `src/gpu/vulkan/swapchain.zig`،
  `src/gpu/vulkan/text.zig`، `src/gpu/vulkan/frame.zig`؛ اختبارات البكسل الدقيق
  تُصدر `GPU_FRAME_OK bytes=12288` و`GPU_TEXT_OK bytes=61440` داخل `zig build test`.
- **محرّك TrueType من الصفر**: محلّل SFNT في `src/ui/text/font.zig`، ومنقّط
  بالمسح الخطي (scanline) في `src/ui/text/raster.zig`، وأطلس برصف الأرفف
  (shelf-packed) في `src/ui/text/atlas.zig`؛ يُبلّغ `zig build test` عن
  `TEXT_FONT_OK glyphs=2620 upem=2048` و`TEXT_RASTER_OK` على خط نظام حقيقي.
- **واجهة فورية الوضع بتخطيط flexbox وعناصر جاهزة**: `src/ui/layout.zig`،
  `src/ui/ui.zig`، `src/ui/widgets.zig`؛ ويغطي `src/ui/widgets_test.zig` (12 اختبارًا)
  التبويبات والتركيز والتلميحات والقوائم وأشرطة التمرير وتحرير النص.
- **مكدّس الطرفية**: محلّل VT، والشبكة (grid)، وبروتوكول لوحة مفاتيح kitty،
  وPTY، وخادم وبروتوكول JSON السلكي تحت `src/term/`؛ تختبره
  `src/term/term_test.zig` واختبارات e2e (`E2E_SPAWN_OK` و`SERVER_CAPTURE_OK`).
- **مخرج صوتي**: `src/audio/sink.zig` بواجهات خلفية null وWAV-capture وALSA
  وPulse تُحمّل عبر `dlopen`؛ ويضم `src/audio/sink_test.zig` (8 اختبارات) دورة
  WAV كاملة وتخطيًا نظيفًا عند غياب خادم الصوت.
- **إطار التطبيق وأداة سطر الأوامر**: `src/framework/runtime.zig`،
  `src/framework/input.zig`، ونموذج حقل النص وIME، وتكرار المفاتيح على جانب
  العميل وفق `wl_keyboard.repeat_info` (`src/framework/key_repeat.zig`، عشرة
  اختبارات وحدة)؛ والأوامر `phantom new` و`phantom doctor` والقالب المولّد
  موثّقة ومُختبرة في `docs/GETTING_STARTED.md`.
- **قياس اختياري داخل العملية**: `PHANTOM_METRICS_JSON` يسجّل فترات الإطارات
  وزمن CPU وذاكرة RSS ومئينات زمن الطابور حتى العرض؛ و`PHANTOM_TRACE_STARTUP=1`
  يطبع مراحل الإقلاع؛ ويشغّل `tools/bench/` المشهد نفسه في Phantom وGTK4 وQt6
  خلف مدير تركيبات headless خاص.
- **بوابة لقطة مرجعية حتمية (snapshot)**: `zig build snapshot` يعيد توليد الإطار
  البرمجي ويقارنه بـ `tests/golden/hello.sha256`.
- **صفر اعتماديات أدوات على مستوى الربط**: يُظهر `ldd` على تطبيق مبني محمّل C
  والمكتبة القياسية فقط؛ أما Wayland وVulkan فيُحلّان وقت التشغيل
  (`src/gpu/vulkan/loader.zig`).

## المتطلبات

- **Zig 0.17.1** من <https://ziglang.org/download/> (أو عبر `zigup`).
- جلسة **Wayland** بأي مدير تركيبات (GNOME، KDE Plasma، أي مدير مبني على wlroots…)،
  أي أن `WAYLAND_DISPLAY` و`XDG_RUNTIME_DIR` مضبوطان.
- **Vulkan ICD** يطابق بطاقتك (NVIDIA/AMD/Intel)، أو ICD برمجي
  (`vulkan-swrast` على Arch، و`mesa-vulkan-drivers` على Debian). يمكن تشغيل
  Phantom بلا GPU إطلاقًا عبر مسار `wl_shm` مع التنقيط البرمجي.
- **لا حاجة لأي خط مثبّت على النظام** للواجهة الافتراضية: خط Instrument Sans
  ورخصته SIL OFL مضمّنان في كل تطبيق. استخدم `Options.font_data` لبيانات SFNT
  مضمّنة، أو `Options.font_path` لخط خارجي صريح. الخط الذي تحدّده صراحةً يجب أن
  يُحمّل بنجاح، ولا يُستبدل تلقائيًا بخط بديل.

دعم المنصات اليوم: **Linux** فقط. لا توجد نسخ لـ macOS أو Windows بعد، وهذا
المستند لا يدّعي غير ذلك.

## التثبيت والتهيئة

لا يوجد «تثبيت» بالمعنى التقليدي؛ Phantom اعتمادية بناء تُستهلك من المستودع:

```sh
git clone https://github.com/Sifr-Dev/Phantom.git Phantom
cd Phantom
zig build                      # zig-out/bin/{phantom-surface,phantom-hello,phantom}
zig build test                 # اختبارات الوحدة والتكامل
./zig-out/bin/phantom doctor   # Zig وWayland وVulkan والخطوط
```

بعد البناء يمكنك توليد تطبيق جديد يعتمد على نسخة العمل هذه:

```sh
cd ..
./Phantom/zig-out/bin/phantom new my-app --path ./Phantom
cd my-app && zig build run     # نافذة؛ Esc للخروج
```

يطلب `phantom new` مصدر اعتمادية صريحًا: `--path <checkout>` للتطوير، أو
`--url <archive> --hash <hash>` لإصدار مثبّت. لا يبحث الأمر أبدًا عن إطار عمل
مثبّت على النظام أو عن مجلد شقيق أو عن متغيّر بيئة، والتطبيق المولّد لا يعتمد
على Phantom وقت التشغيل.

`apps/hello.zig` هو المثال الصغير المرجعي، ويُشغّل بـ `zig build run-hello`.

## البدء السريع

```sh
zig build
zig build run-hello
zig build run
zig build test
./zig-out/bin/phantom doctor
```

```text
zig build                      بناء الإطار والأدوات والأمثلة
zig build run-hello            نافذة بها جولة كاملة في عناصر الواجهة؛ Esc للخروج
zig build run                  إثبات سطح العرض (surface) مع واجهة تجريبية
zig build test                 179 اختبارًا موزّعة على 20 ملف اختبار
./zig-out/bin/phantom doctor   التحقق من متطلبات الجهاز
```

فحص بلا نافذة (مناسب لـ CI):

```sh
PHANTOM_MAX_FRAMES=2 ./zig-out/bin/phantom-hello
# phantom: WAYLAND_PROTOCOL_OK frames=2   → exit 0
PHANTOM_DUMP_FRAME=/tmp/frame.ppm PHANTOM_MAX_FRAMES=5 ./zig-out/bin/phantom-hello
```

السطر المعلَّق هو خرج `phantom-hello` المتوقّع: `WAYLAND_PROTOCOL_OK` ورمز خروج 0.

## الاستخدام داخل مشروع

ملفان فقط، بلا تثبيت وبلا متغيّرات بيئة:

```zig
// build.zig.zon
.dependencies = .{
    // للتطوير: نسخة محلية
    .phantom = .{ .path = "../Phantom" },
    // للإصدار: أرشيف مثبَّت (يطبع zig fetch --save <url> البصمة)
    // .phantom = .{ .url = "https://…/phantom-0.2.0.tar.gz", .hash = 0x… },
},
```

```zig
// build.zig
const phantom = b.dependency("phantom", .{ .target = target, .optimize = optimize })
    .module("phantom");
app_mod.addImport("phantom", phantom);
```

يحتوي الملف التنفيذي الناتج على الإطار ومحرّك النصوص والخط المضمّن.
المجلد `tests/consumer/` مشروع كامل مبني بهذه الطريقة بالضبط؛ و`zig build consumer`
يبنيه ويشغّله بلا واجهة ويثبت بـ `ldd` أنه يعتمد على مكتبة C في النظام فقط.
أما `tools/check-standalone.sh` فيُفشل البناء إذا أشار أي ملف تنفيذي إلى مسار
Phantom أو إلى مكتبة مشتركة تابعة له أو إلى رمز من رموز الإطار.

## الاستخدام وواجهة البرمجة

بنية التطبيق عبارة عن `struct` عادي بدالتين اثنتين:

```zig
const std = @import("std");
const phantom = @import("phantom");

pub const App = struct {
    pub fn onEvent(self: *App, rt: *phantom.runtime.Runtime, ev: phantom.input.Event) void {
        _ = self;
        _ = rt;
        _ = ev; // المفاتيح، وعجلة الفأرة، والفأرة، وتغيير الحجم، واللصق، والإغلاق، والتركيز
    }

    pub fn onFrame(self: *App, rt: *phantom.runtime.Runtime) !void {
        _ = self;
        const u = rt.ui() orelse return;
        try u.panel(.{ .fixed = 460 }, .{ .fixed = 170 }, 16, 12);
        try u.label("hello", phantom.ui.COLOR_TEXT);
        if (try u.button("Click")) { /* … */ }
        u.endPanel();
    }
};

pub fn main(init: std.process.Init.Minimal) !void {
    var app = App{};
    try phantom.runtime.run(App, &app);
}
```

الإطار لا يرسم شيئًا إلا عندما تطلبه: العناصر تُرسم عبر مسار المربعات (quads)
نفسه المستخدم في كل شيء آخر. لا يوجد DOM افتراضي، ولا مصالحة (reconcile)، ولا
توقّف لجمع القمامة، ولا خيط خفي داخل الإطار؛ و`onFrame` هو نداء الرسم الخاص بك.

### التهيئة: `phantom.runtime.Options`

| الحقل | النوع | الافتراضي | الوظيفة |
|---|---|---|---|
| `title` | `[]const u8` | `"phantom"` | عنوان النافذة |
| `app_id` | `[]const u8` | `"phantom"` | معرّف التطبيق لدى مدير التركيبات |
| `font_data` | `?[]const u8` | `null` | بيانات SFNT مستعارة يجب أن تبقى حيّة؛ عند `null` يُستخدم الخط المضمّن |
| `font_path` | `?[]const u8` | `null` | خط خارجي صريح يستبدل الخط المضمّن، ويملك الإطار دورة حياته |
| `fallback_font_paths` | `[]const []const u8` | `&.{}` | خطوط إضافية تُجرّب بالترتيب عند غياب محرف |
| `scale` | `u32` | `1` | مقياس HiDPI صحيح (2 = 200%)؛ يمكن تجاوزه بـ `PHANTOM_FORCE_SCALE` |
| `fractional_scale` | `f32` | `1.0` | معامل كثافة كسري (1.5 = 150%)؛ يُضبط بـ `PHANTOM_FORCE_SCALE_FRAC` |
| `ui_px` | `f32` | `20` | حجم الخط الأساسي للواجهة |
| `width` / `height` | `u32` | `960` / `600` | الأبعاد الابتدائية للنافذة |

### واجهة الرسم الفوري: `phantom.ui.Ui`

```zig
try u.begin(w, h, mouse_x, mouse_y, mouse_down, mouse_pressed, scale);
try u.panel(width, height, padding, gap);   // .fixed / .grow / .fit
try u.label("text", phantom.ui.COLOR_TEXT);
if (try u.button("Press")) { … }
try u.spacer(8);
u.endPanel();
try u.end();
```

```text
if (try u.button("Press")) { … }            تعيد true عند النقر
try u.end();                                يشغّل التخطيط ويصدر أوامر الرسم
```

### عناصر الواجهة: `phantom.widgets`

```zig
try phantom.widgets.slider(u, 220, 0, 100, &value);
_ = try phantom.widgets.checkbox(u, "Enable", &enabled);
try phantom.widgets.listView(u, 320, 10, items, &selected);
_ = try phantom.widgets.textInput(u, 320, &buffer, "hint");
try phantom.widgets.tabs(u, labels, &active);
try phantom.widgets.tooltip(u, hover_rect, "hint");
try phantom.widgets.progress(u, 220, 0.42);
if (try phantom.widgets.contextMenu(u, anchor_rect, items)) |index| { … }
```

### مرجع متغيّرات البيئة

| المتغيّر | الأثر |
|---|---|
| `PHANTOM_MAX_FRAMES` | يحدّد عدد الإطارات ثم يخرج (مفيد للاختبار بلا واجهة) |
| `PHANTOM_DUMP_FRAME` | يكتب الإطار كملف PPM في المسار المحدّد |
| `PHANTOM_FORCE_SOFTWARE` | `1` يفرض مسار `wl_shm` البرمجي بدل Vulkan |
| `PHANTOM_DISABLE_WSI` | يعطّل العرض المباشر عبر سلسلة المبادلة |
| `PHANTOM_FRAME_TIMING` | `1` يطبع توقيت كل إطار |
| `PHANTOM_FORCE_SCALE` | يفرض مقياسًا صحيحًا (`1`، `2`، …) |
| `PHANTOM_FORCE_SCALE_FRAC` | يفرض معامل كثافة كسريًا (`1.5` مثلًا) |
| `PHANTOM_SKIP_PERF_GATE` | `1` يتخطى بوابة أداء VT المعتمدة على الآلة (كما في CI) |
| `WAYLAND_DEBUG` | `1` يطبع رسائل بروتوكول Wayland |

### أداة سطر الأوامر `phantom`

```text
phantom new <name> (--path CHECKOUT | --url URL --hash HASH)   توليد تطبيق
phantom build [ARGS…]                                          zig build ARGS
phantom run [ARGS…]                                            zig build run -- ARGS
phantom doctor                                                 فحص zig وWayland وVulkan والخطوط
phantom version                                                طباعة الإصدار
```

الأداة مساعدة للمطوّر فقط: تولّد القوالب، وتغلّف `zig build`/`zig build run`،
وتفحص الجهاز. التطبيقات المبنية لا تستدعيها ولا تبحث عنها.

مخرجات `phantom doctor` المتوقّعة على جهاز جاهز (كل العلامات ✓ يعني خروجًا بالرمز 0):

```text
  ✓ zig 0.17.1
  ✓ wayland session
  ✓ libwayland-client
  ✓ libxkbcommon
  ✓ vulkan: N device(s), VK_KHR_wayland_surface present
  ✓ font found
phantom doctor: OK — this machine can build and run phantom apps.
```

## التحقق والاختبار

شُغّل على العتاد التالي (Ryzen 7 7435HS، RTX 4060 Laptop، Wayland، Zig 0.17.1):

```sh
PHANTOM_SKIP_PERF_GATE=1 zig build test
```

النتيجة: رمز خروج 0، **179 اختبارًا ناجحًا، 0 فاشل**، موزّعة على 20 ملف
اختبار (بوابة إنتاجية VT المعتمدة على الآلة تُتخطى بـ `PHANTOM_SKIP_PERF_GATE`،
كما في CI). وعمليات البناء:

```sh
zig build
zig build -Doptimize=ReleaseSafe
zig build -Doptimize=ReleaseFast
```

الثلاثة تُرجع 0 على العتاد المذكور. يشغّل CI أمر الاختبار نفسه مرتين: مرة على
مشغّل مشترك بلا GPU، ومرة على lavapipe مع `VK_LAYER_KHRONOS_validation`؛
والاختبارات الخاصة بـ GPU تُتخطى بصراحة عند غياب ICD. انظر
`.github/workflows/ci.yml`.

### إثبات الاعتمادية والتسمية

```sh
zig build verify          # الاختبارات وcheck-name وcheck-standalone والمستهلك
```

يشغّل `verify` مجموعات الاختبار، ويفشل إذا بقي اسم المنتج المتقاعد، ويتحقق من أن
الملفات المبنية تربط مكتبات النظام فقط، ويبني ويشغّل مشروع المستهلك الخارجي في
`tests/consumer/`. مخرجات `ldd` المسجّلة والفحوص الدقيقة موجودة في
`docs/GETTING_STARTED.md` §5 و`docs/ARCHITECTURE.md` (قسم Consuming Phantom).

### بوابة اللقطة الحتمية

`zig build snapshot` يعيد توليد الإطار البرمجي بمتغيّرات
`PHANTOM_FORCE_SOFTWARE=1 PHANTOM_DUMP_FRAME=<frame.ppm> PHANTOM_MAX_FRAMES=3`
ثم يقارن بصمته بـ `tests/golden/hello.sha256` باستخدام `snapdiff check`؛
رمز الخروج 0 يعني التطابق. إذا غيّرت الخط أو المنقّط أو افتراضيات السمة،
أعد توليد اللقطة بـ `snapdiff write`، وافحص الإطار، ووثّق التغيير البصري المقصود
قبل الإيداع. تتطلب البوابة جلسة Wayland، فهي بوابة محلية لا خطوة CI بلا واجهة.

## المعمارية والتنفيذ

```text
src/phantom.zig              الوحدة العامة: runtime, ui, widgets, input, gpu…
src/surface.zig              إثبات مدخل التطبيق: جلسة Wayland، حلقة الإطارات، واجهة تجريبية
src/core/types.zig           المقابض (handles) والأخطاء والتشخيصات
src/os/linux/wayland/        غلاف libwayland-client المحمّل بـ dlopen + جداول مولّدة
src/gpu/vulkan/              libvulkan عبر dlopen: الجهاز، خطوط الأنابيب، سلسلة المبادلة، الشيدرات
src/ui/text/                 محلّل SFNT، المنقّط، الأطلس، التعامل مع المحارف والتحرير
src/ui/                      تخطيط flexbox، عناصر فورية الوضع، الحركة
src/term/                    محلّل VT، الشبكة، PTY، مفاتيح kitty، الخادم، بروتوكول JSON
src/audio/                   مخرج صوتي (null/WAV/ALSA/Pulse) وقراءة/كتابة WAV
src/framework/               حلقة التشغيل، أحداث الإدخال، حقل النص ونموذج IME
apps/                        أمثلة hello وbench وتطبيقات
docs/                        البدء، المعمارية، الداخل، القياسات، سجلات القرار
```

### مسار بيانات الإطار (مسار GPU)

1. `ui.begin(w, h, mouse…)`؛ يعلن التطبيق عناصره؛ ثم `ui.end()` يشغّل التخطيط
   ويصدر أوامر الرسم.
2. `buildQuads()` يحوّل كل مستطيل إلى مربع (quad) يأخذ عيّنته من بكسل الأطلس
   الأبيض المحجوز، وكل نص إلى مربعات لكل محرف (uv داخل مستطيل الأطلس).
3. `GpuText.render()` يملأ مخزن الرؤوس المعيّن، ويسجّل تمريرة رسم واحدة، ثم حاجزًا
   (barrier)، ثم `vkCmdCopyImageToBuffer`، ثم يُرسل وينتظر السياج (fence).
4. `@memcpy(shm_buf.pixels, pipe.pixels())`؛ الشيدر يخزّن BGRA، فتكون بايتات
   المضيف مطابقة تمامًا لـ wl_shm ARGB8888 في ترتيب little-endian.
5. wl_surface attach + damage + commit + frame callback.

**البديل البرمجي:** عند غياب ICD لـ Vulkan أو غياب الخط، تُنقّط الواجهة نفسها
على المعالج (رسم الأطلس إلى مخزن `shm`)، بأوامر الرسم والتخطيط نفسيهما.

### نموذج الاعتمادية

Phantom اعتمادية **وقت بناء**، وليست أبدًا اعتمادية وقت تشغيل أو اعتمادية نظام:

```text
app build.zig.zon ──► b.dependency("phantom") ──► .module("phantom")
                                                        │
                                            يُترجم داخل التطبيق
                                                        │
                                             zig-out/bin/<app>  (مستقل)
```

وقت التشغيل لا توجد شجرة Phantom لتُبحث عنها: لا `PHANTOM_HOME`، ولا
`/usr/lib/phantom`، ولا استدعاء لأداة سطر الأوامر، ولا خدمة إطار عمل. التوقعات
الوحيدة وقت التشغيل هي محمّل C في النظام، وجلسة Wayland (`libwayland-client`
يُحمّل بـ `dlopen`)، وICD لـ Vulkan في مسار GPU. والوحدتان `phantom-term`
و`phantom-audio` تتبعان القاعدة نفسها.

## النظام البيئي

- **Janus** (`Sifr-Dev/janus`): طرفية أصلية على GPU مبنية على هذا الإطار.
- **Nebula** (`Sifr-Dev/nebula`): محرّك/مضاعف طرفيات مبني على هذا الإطار.
- **Nocturne** (`Sifr-Dev/nocturne`): مشغّل FLAC بلا اتصال مبني على هذا الإطار.
- **PhantomDesk**: المستودع المدمج الأقدم للتطبيقات، وقد أُوقف. تطبيقاته الآن في
  المستودعات الثلاثة أعلاه، وما بقي من توثيقه مدموج في Phantom. ولم يبق منه
  مستودع مستقل، ولا يتلقّى عملًا جديدًا.

## القياسات والأداء

المقارنات المقيسة وبياناتها الخام في `docs/BENCH.md` و`docs/bench/`. العتاد:
Ryzen 7 7435HS، RTX 4060 Laptop، Wayland (umbriel)، Zig 0.17.1، Linux.

قياس 2025-09-09 على المشهد نفسه (`tools/bench/run.sh`، weston headless، تسخين
30 إطارًا + 300 إطار مقيس ×3، والوسيط) يضع أربعة برامج على شبكة واحدة من
20×15 تسمية:

| البرنامج | من التشغيل إلى أول إطار | الإطار p50 / p95 | CPU مللي ثانية/إطار | ذروة RSS |
|---|---:|---:|---:|---:|
| Phantom (Vulkan WSI) | 181 ms | 16.67 / 17.28 ms | 9.97 | 296 MB |
| Phantom (wl_shm على CPU) | 30 ms | 16.69 / 17.37 ms | 12.58 | 6.8 MB |
| GTK4 4.24.2 | 252 ms | 16.67 / 16.78 ms | 30.66 | 435 MB |
| Qt6 6.12.1 | 35 ms | 15.92 / 17.12 ms | 5.00 | 61 MB |

إيقاع الإطارات متعادل عند المزامنة العمودية؛ وPhantom يقلع أسرع من GTK4 وأبطأ
من Qt6 بنحو خمسة أضعاف؛ وكلفة الإطار على CPU نحو ضعف Qt6 وثلث GTK4 تقريبًا؛
وذاكرة مسار Vulkan هي حدّ برنامج التشغيل على هذا العتاد (المشهد نفسه بلا Vulkan
يستهلك 6.8 MB) لكنها أسوأ صف في الجدول. لا يُدَّعى تفوّق ولا تكافؤ في الأداء، ولا
تُقدَّم أي كلفة GPU قبل توفّر استعلامات الطوابع الزمنية؛ فـ`render_ms` يغلب عليه
انتظار المزامنة العمودية. مقارنات nanoui السابقة باقية في `docs/BENCH.md` بحدودها.

## استكشاف الأخطاء

اتبع هذا الترتيب عند حدوث مشكلة:

1. `./zig-out/bin/phantom doctor`: للتحقق من متطلبات الجهاز (Zig، مقبس Wayland،
   `libvulkan`، الخط، ICD)؛ يُطبع ما هو ناقص.
2. شغّل مع `WAYLAND_DEBUG=1`: تُظهر أخطاء بروتوكول Wayland على مستوى السلك.
3. `PHANTOM_FORCE_SOFTWARE=1`: يستبعد مشاكل GPU أو برنامج التشغيل.
4. عند الفشل في CI أو على خادم بلا شاشة: تحقق من `WAYLAND_DISPLAY` و`XDG_RUNTIME_DIR`،
   واستخدم `PHANTOM_MAX_FRAMES` لتشغيل محدود، وتذكّر أن اختبارات GPU تُتخطى عند
   غياب ICD (التخطي ليس دليلًا على صحة مسار GPU).
5. أبلغ عن المشكلة مع مخرجات `phantom doctor` والأمر الذي فشل.

أعراض شائعة وحلولها:

| العَرَض | السبب المرجّح | المعالجة |
|---|---|---|
| `phantom: WAYLAND...` فشل الاتصال | لا جلسة Wayland أو متغيّرات ناقصة | شغّل داخل جلسة Wayland واضبط `WAYLAND_DISPLAY` و`XDG_RUNTIME_DIR` |
| ظهور مسار برمجي فقط | لا ICD لـ Vulkan | ثبّت ICD مناسبًا أو استخدم `vulkan-swrast`/`mesa-vulkan-drivers` |
| اختلاف بصمة اللقطة | تغيير خط أو منقّط أو هندسة نافذة | أعد التوليد بـ `snapdiff write` ووثّق التغيير |
| فشل `check-name` | ظهور اسم المنتج المتقاعد | احذف الاسم من الملفات والأسماء المتعقّبة |
| فشل `check-standalone` | إشارة إلى مسار Phantom أو رمز منه | استخدم الاعتمادية عبر `build.zig.zon` فقط |
| خطأ في تحميل خط صريح | `font_path` غير صالح | صحّح المسار؛ الخط الصريح لا يُستبدل تلقائيًا |

## القيود

- **إمكانية الوصول:** لا جسر AT-SPI، ولا يُدَّعى دعم قارئات الشاشة. يوجد سجل
  دلالات لكل إطار (الأدوار والأسماء والحالات والحدود والمعرّفات) وتصدير JSON
  عبر `PHANTOM_A11Y_DUMP` كطبقة بيانات فقط؛ عميل D-Bus والأحداث وإثبات
  Orca/Accerciser ما تزال غائبة.
- **IME:** جلسة text-input-v3 وحقل النص يُترجمان ويجتازان اختبارات الوحدات، لكن
  دورة IME حيّة مع طريقة إدخال حقيقية لم تُتحقّق.
- **تكرار المفاتيح:** مُنفَّذ ومُختبَر بالوحدات (المعدّل والتأخير من مدير
  التركيبات، واستثناء تركيبات Ctrl/Alt)، لكنه لم يُجرَّب بلوحة مفاتيح حيّة هنا؛
  فمدير التركيبات الافتراضي في الاختبار لا يوفّر حقن ضغطات المفاتيح.
- **النصوص:** لا تشكيل للنصوص المعقّدة (بمستوى HarfBuzz)، ولا إعادة ترتيب
  ثنائية الاتجاه (bidi)؛ لذا لا تُرسم العربية والعبرية والهندية رسمًا صحيحًا.
  تحرير لاتيني أحادي السطر وملتفّ فقط.
- **العناصر:** نحو 15 عنصر تحكّم، لا آلاف؛ ولا طباعة ولا خط زمني للحركة ولا
  محرّك سمة.
- **مقياس العرض:** المقياس الصحيح للـ HiDPI يعمل؛ مسار المقياس الكسري لا يدعمه
  مدير التركيبات المستخدم في الاختبار، ولم يُتحقَّق منه.
- **الاستقرار:** لا ضمان لـ ABI أو API مستقر؛ الإطار قبل الإصدار 1.0.
- **ذاكرة GPU:** الذاكرة المقيمة في مسار Vulkan يغلب عليها حدّ مخصّص NVIDIA
  (296 ميغابايت ذروةً في مشهد 300 تسمية، مقابل 6.8 ميغابايت للمشهد نفسه عبر
  wl_shm)، وليست هذه الكلفة من كود الإطار؛ لكنها أسوأ صف في المقارنة ولا تُقدَّم
  كورقة تفوّق، وينقصها خط أساس على lavapipe وIntel/AMD.

## خارطة الطريق (غير مُنفّذ)

القائمة الحيّة القائمة على الأدلّة في `docs/GAPS.md`، وأبرز عناصرها:

- جسر إمكانية وصول AT-SPI ودلالات قارئات الشاشة (يوجد سجل دلالات لكل إطار
  وتصدير JSON، لكن لا جسر ولا إثبات لقارئ شاشة بعد).
- إعادة الترتيب ثنائي الاتجاه وتشكيل النصوص المعقّدة (العربية والعبرية
  والهندية لا تُرسم صحيحًا اليوم).
- تحقّق حيّ من دورة IME وتنسيق نص التركيب.
- `wp_fractional_scale_v1`/`wp_viewporter` والمقياس لكل مخرج (يُربط أول
  `wl_output` فقط حاليًا).
- استعادة الجهاز الرسومي بعد فقدانه واستعلامات طوابع زمن GPU.
- استكمال الحافظة والسحب والإفلات (الاستقبال يعمل؛ لا سحب صادر).
- مجموعة عناصر أوسع وواجهة عامة وABI مستقرّان.

## الإصدارات

كل إصدار أرشيف مصدري يُبنى من وسمه عبر `tools/release.sh` (باستخدام
`git archive`، فيكون `build.zig.zon` في جذر الأرشيف) مع بصمة SHA-256 تُنشر مع
إصدار GitHub. ويسجّل `zig fetch --save <archive-url>` بصمة الحزمة للمستهلكين.
ولا يَعِد أي إصدار 0.x باستقرار API أو ABI.

## التوثيق

- العربية: [`docs/ar/GETTING_STARTED.md`](docs/ar/GETTING_STARTED.md)،
  [`docs/ar/ARCHITECTURE.md`](docs/ar/ARCHITECTURE.md)،
  [`docs/ar/INTERNALS.md`](docs/ar/INTERNALS.md)،
  [`docs/ar/BENCH.md`](docs/ar/BENCH.md)،
  [`docs/ar/LANDSCAPE.md`](docs/ar/LANDSCAPE.md)،
  [`docs/ar/REFERENCE_APPS.md`](docs/ar/REFERENCE_APPS.md)،
  [`docs/ar/decision-records/`](docs/ar/decision-records/).
- English (المصدر المعتمد): [`docs/GETTING_STARTED.md`](docs/GETTING_STARTED.md)،
  [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)، [`docs/INTERNALS.md`](docs/INTERNALS.md)،
  [`docs/BENCH.md`](docs/BENCH.md)، [`docs/LANDSCAPE.md`](docs/LANDSCAPE.md)،
  [`docs/REFERENCE_APPS.md`](docs/REFERENCE_APPS.md)،
  [`docs/decision-records/`](docs/decision-records/).
- [`README.md`](README.md): النسخة الإنجليزية من هذا الملف.

النسخة الإنجليزية هي المرجع عند أي اختلاف في الصياغة.

## الترخيص

MIT، انظر `LICENSE`. مبني من الصفر.
