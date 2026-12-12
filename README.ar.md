<div dir="rtl" align="right">

# Phantom

إطار عمل تطبيقات Linux أصلي، مبني على Vulkan، ومكتوب من الصفر بلغة Zig بلا أي اعتماديات خارجية.

</div>

<p>
  <a href="https://github.com/Sifr-Dev/Phantom/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/Sifr-Dev/Phantom/actions/workflows/ci.yml/badge.svg"></a>
  <img alt="Zig 0.17.1" src="https://img.shields.io/badge/ZIG-0.17.1-ffb86b?logo=zig&logoColor=white">
  <img alt="اختبارات: 179 ناجحة" src="https://img.shields.io/badge/TESTS-179_PASSING-39c5cf">
  <img alt="الترخيص: MIT" src="https://img.shields.io/badge/LICENSE-MIT-2ea043">
  <img alt="Linux x86_64" src="https://img.shields.io/badge/LINUX-x86__64-58a6ff?logo=linux&logoColor=white">
</p>

<p align="center"><img src="assets/brand/product.svg" alt="Phantom" width="64" height="64"></p>

<p dir="rtl" align="right">
  <sub><a href="README.md">English</a> · <strong>العربية</strong></sub>
</p>

> المستودع: `https://github.com/Sifr-Dev/Phantom`. اسم الحزمة `.phantom`، والوحدات
> `phantom` / `phantom-term` / `phantom-audio`، واسم أداة سطر الأوامر `phantom`.
> Phantom اعتمادية وقت بناء فقط: التطبيق الذي يستخدمه يصبح ملفًا تنفيذيًا واحدًا
> مستقلًا، ولا يحتاج إلى تثبيت Phantom على جهاز التشغيل.

هذا المستند مكتوب من اليمين إلى اليسار. الأوامر والمسارات وأسماء المعرّفات تبقى
بالاتجاه اللاتيني داخل كتل الشيفرة، وهي المعتمدة عند النسخ والتنفيذ.

## ما هو Phantom

Phantom إطار عمل وواجهة تشغيل للتطبيقات الأصلية على Linux، مكتوب بلغة Zig
0.17.1. يفتح `libwayland-client` و`libvulkan.so.1` عبر `dlopen` بدل ربطهما وقت
البناء، ويبني جداول واجهات Wayland بنفسه، ثم يرسم واجهة فورية الوضع عبر سلسلة
مبادلة من نوع `VK_KHR_wayland_surface`. وعند غياب برنامج تشغيل Vulkan (ICD)
ينتقل إلى منقّط برمجي يعرض عبر `wl_shm`.

كل ما يقع بين التطبيق وهذين المحمّلين موجود في هذا المستودع: عميل Wayland
السلكي، وارتباطات Vulkan، ومحلّل SFNT، والمنقّط بالمسح الخطي، وأطلس المحارف،
ومحرّك تخطيط flexbox، ومجموعة عناصر الواجهة، ومحلّل VT وخادم الطرفية، ومخرج
الصوت. ولا يوجد GTK ولا Qt ولا Electron ولا WebKit ولا ارتباطات بروتوكول مولّدة
ولا غلاف C داخل البناء.

Phantom قبل الإصدار 1.0. واجهة البرمجة وABI غير مستقرّين، والنواقص المذكورة في
قسم «ما لا يفعله Phantom» حقيقية وليست تفاصيل هامشية.

## لمن هذا الإطار

Phantom موجّه إلى من يبني تطبيقات سطح مكتب جديدة على Linux بلغة Zig، ويريد ملفًا
تنفيذيًا صغيرًا ومستقلًا لا تحته بيئة أدوات كاملة. يناسب الأدوات التي كانت
ستُبنى كتطبيق ويب أو كتطبيق GTK/Qt كبير: الطرفيات ولوحات المراقبة والمشغّلات
وواجهات الوسائط.

وهو أيضًا لمن يريد قراءة المكدّس كله وتعديله: عميل Wayland، ومحمّل Vulkan،
ومحرّك النصوص، وتنفيذ الطرفية صغيرة بما يكفي للدراسة والتغيير.

Phantom ليس بديلًا مباشرًا لتطبيقات GTK أو Qt القائمة، ولا يعمل على غير Linux
اليوم، وليس محرّك عرض ويب ولا محرّك سمة لأدوات أخرى، ولا يقدّم إمكانية وصول
مكتملة.

## المعمارية

يتكوّن Phantom من خمس طبقات. الطبقة `src/os/linux/wayland/` عميل Wayland مكتوب
يدويًا، وفيه جداول الواجهات وتأطير المقابس وتمرير واصفات الملفات ومخازن
`wl_shm`. والطبقة `src/gpu/vulkan/` تربط Vulkan وقت التشغيل، وتنشئ الجهاز
وخطوط الأنابيب، وتعرض إما عبر سلسلة مبادلة Wayland أو عبر صورة خارج الشاشة
تُنسخ إلى ذاكرة المضيف. والطبقة `src/ui/` تضم محلّل SFNT والمنقّط والأطلس
وتخطيط flexbox بمرحلتين والواجهة الفورية والعناصر. والطبقة `src/framework/`
تملك حلقة التشغيل وأحداث الإدخال وحالة إدخال النص وتكرار المفاتيح والقياسات.
أما `src/term/` و`src/audio/` فتقدّمان مكدّس الطرفية ومخرج الصوت كوحدتين
منفصلتين.

يبدأ الإطار في `onFrame`: تعلن العناصر نفسها، ثم يشغّل `Ui.end()` التخطيط
ويصدر أوامر الرسم، ويحوّل العارض المستطيلات والمحارف إلى مربعات. في النافذة
الحية تعرض سلسلة مبادلة Vulkan مباشرة إلى مدير التركيبات. وفي المسار البرمجي
تُرسم الأوامر نفسها إلى مخزن `wl_shm` وتُربط بالسطح. تستخدم الاختبارات مسار
الرسم خارج الشاشة لتقارن البكسلات بدقة دون سطح مكتب.

```text
src/phantom.zig              الوحدة العامة: runtime, ui, widgets, input, gpu
src/surface.zig              إثبات مدخل التطبيق: جلسة Wayland، حلقة الإطارات، واجهة تجريبية
src/core/types.zig           المقابض والأخطاء والتشخيصات
src/os/linux/wayland/        غلاف libwayland-client المحمّل بـ dlopen + جداول مولّدة
src/gpu/vulkan/              libvulkan عبر dlopen: الجهاز، خطوط الأنابيب، سلسلة المبادلة، الشيدرات
src/ui/text/                 محلّل SFNT، المنقّط، الأطلس، تجزئة المحارف والتحرير
src/ui/                      تخطيط flexbox، عناصر فورية الوضع، الحركة، سجل الدلالات
src/term/                    محلّل VT، الشبكة، PTY، مفاتيح kitty، الخادم، بروتوكول JSON
src/audio/                   مخرج صوتي (null/WAV/ALSA/Pulse) وقراءة/كتابة WAV
src/framework/               حلقة التشغيل، أحداث الإدخال، حقل النص، IME، القياسات
apps/                        أمثلة hello وbench وتطبيقات
docs/                        البدء، المعمارية، الداخل، القياسات، سجلات القرار
```

## البناء

المتطلبات:

- Zig 0.17.1، وهو الحدّ الأدنى المعلن في `build.zig.zon`
- Linux x86_64
- جلسة Wayland مع `WAYLAND_DISPLAY` و`XDG_RUNTIME_DIR`
- ICD لـ Vulkan في مسار GPU، أو لا شيء منه إطلاقًا لمسار `wl_shm`
- لا حاجة لأي خط مثبّت: خط Instrument Sans ورخصته OFL مضمّنان في كل تطبيق.
  ويمكن تمرير خط خارجي عبر `Options.font_path`.

```sh
git clone https://github.com/Sifr-Dev/Phantom.git Phantom
cd Phantom
zig build
```

يُنتج الأمر `zig-out/bin/phantom` و`phantom-surface` و`phantom-hello`
و`phantom-bench`، وأداة اللقطات `snapdiff`. ولا يُثبّت الإطار نفسه على النظام.

تشغيل الاختبارات:

```sh
PHANTOM_SKIP_PERF_GATE=1 zig build test
```

على هذا الجهاز تُبلغ المجموعة عن **179 اختبارًا ناجحًا، و0 فاشل**، موزّعة على
20 ملف اختبار و41 خطوة بناء. ويتخطى `PHANTOM_SKIP_PERF_GATE` بوابة إنتاجية VT
المعتمدة على الآلة، كما يفعل CI. وتبنى الأوضاع Debug وReleaseSafe وReleaseFast
كلها برمز خروج 0.

## البدء السريع

افحص الجهاز أولًا:

```sh
./zig-out/bin/phantom doctor
```

الخرج على هذا الجهاز:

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

ولّد تطبيقًا يعتمد على نسخة العمل الحالية. مصدر الاعتمادية صريح: لا يبحث الأمر
عن إطار مثبّت ولا عن مجلد شقيق ولا عن متغيّر بيئة.

```sh
cd ..
./Phantom/zig-out/bin/phantom new my-app --path ./Phantom
cd my-app
zig build
PHANTOM_MAX_FRAMES=2 ./zig-out/bin/my-app
```

التطبيق المولّد نافذة فيها لوحة وتسمية وزر. مفتاح Esc يغلقها. وينتهي التشغيل
بلا نافذة بالسطرين:

```text
phantom: render path = vulkan-wsi
phantom: WAYLAND_PROTOCOL_OK frames=2
```

ويقدّم `apps/hello.zig` جولة كاملة في عناصر الواجهة داخل هذا المستودع
(`zig build run-hello`)، بينما يشغّل `zig build run` واجهة السطح التجريبية.

## الاستخدام في مشروع

يكفي ملفان، بلا تثبيت:

```zig
// build.zig.zon
.dependencies = .{
    .phantom = .{ .path = "../Phantom" },
},
```

```zig
// build.zig
const phantom = b.dependency("phantom", .{ .target = target, .optimize = optimize })
    .module("phantom");
app_mod.addImport("phantom", phantom);
```

وفي الإصدار يُستبدل `.path` بـ `.url` و`.hash`، ويطبع `zig fetch --save <url>`
البصمة. ولا يُكتشف أي شيء تلقائيًا.

يحتوي الملف التنفيذي الناتج على الإطار ومحرّك النصوص والخط المضمّن. والمجلد
`tests/consumer/` مشروع كامل مبني بهذه الطريقة: يبنيه `zig build consumer`
ويشغّله بلا نافذة، ويثبت عبر `readelf` أن اعتمادياته الديناميكية مكتبات نظام
فقط. ويطبّق `zig build check-standalone` الفحص نفسه على ملفات الإطار التنفيذية،
فيفشل عند وجود مسار Phantom أو مكتبة مشتركة تابعة له أو رمز من رموزه. وعلى هذا
الجهاز يُظهر `ldd` على `phantom-hello` المكتبات `libm.so.6` و`libc.so.6`
ومحمّل ELF فقط.

## التحقق

```sh
PHANTOM_SKIP_PERF_GATE=1 zig build test
zig build
zig build -Doptimize=ReleaseSafe
zig build -Doptimize=ReleaseFast
zig build check-name
zig build check-standalone
zig build consumer
```

شُغّلت الأوامر كلها على هذا الجهاز وخرجت بالرمز 0، باستثناء `zig build test`
الذي لا يخرج بالرمز 0 إلا مع `PHANTOM_SKIP_PERF_GATE=1` لأن بوابة إنتاجية VT
تعتمد على الآلة. ويشغّل CI الاختبارات مرتين: مرة على مشغّل مشترك بلا GPU، ومرة
على lavapipe مع `VK_LAYER_KHRONOS_validation`. أما اختبارات GPU فتتخطى بصراحة
عند غياب ICD. انظر `.github/workflows/ci.yml`.

ويجمع `zig build verify` مجموعات الاختبار مع `check-name` و`check-standalone`
و`consumer`.

بوابة اللقطة البرمجية محلية. يعيد `zig build snapshot` توليد إطار `wl_shm`
ويقارنه بـ `tests/golden/hello.sha256`. اللقطة الذهبية المودعة سُجّلت لرسم أقدم
ولا تطابق الإطار الحالي عند مقاس 944×1026 الذي يضبطه مدير التركيبات ولا عند
960×600، لذا تُبلغ البوابة عن `SNAP_FAIL`. والمسار البرمجي نفسه حتمي: ثلاث
تشغيلات بالمقاس نفسه تنتج البصمة نفسها. أعد توليد اللقطة بـ `snapdiff write`
بعد مراجعة بصرية مقصودة، ولا تعامل تغيّر البصمة كاختبار ناجح.

## القياسات

قيس على جهاز Ryzen 7 7435HS مع بطاقة RTX 4060 Laptop، وWayland، وZig 0.17.1،
وLinux. يشغّل `tools/bench/run.sh --runs 3` مدير weston خاصًا بلا شاشة، ثم
أربعة برامج على النافذة نفسها بمقاس 1120×640 وشبكة 20×15 من التسميات تُعاد
ترقيمها كل إطار، ويبلّغ عن وسيط ثلاث تشغيلات، كل منها 30 إطار تسخين و300 إطار
مقيس.

| البرنامج | من التشغيل إلى أول إطار | الإطار p50 | الإطار p95 | الإطار p99 | CPU مللي ثانية/إطار | ذروة RSS | من الطابور إلى العرض p50 | من الطابور إلى العرض p95 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Phantom (Vulkan WSI) | 169.3 ms | 16.65 ms | 17.40 ms | 17.94 ms | 10.11 ms | 299.9 MB | 10.49 ms | 11.59 ms |
| Phantom (wl_shm CPU) | 29.2 ms | 16.69 ms | 17.27 ms | 18.22 ms | 12.68 ms | 7.1 MB | 12.58 ms | 13.22 ms |
| GTK4 4.24.2 | 239.0 ms | 16.67 ms | 16.80 ms | 18.21 ms | 32.15 ms | 478.5 MB | 9.38 ms | 10.06 ms |
| Qt6 6.12.1 | 35.4 ms | 15.89 ms | 17.00 ms | 17.73 ms | 4.94 ms | 62.6 MB | 14.11 ms | 15.20 ms |

إيقاع الإطارات متعادل لأن مدير التركيبات هو من يضبطه. وPhantom يقلع أسرع من
GTK4 وأبطأ من Qt6. وكلفة الإطار على CPU نحو ضعف Qt6 وثلث GTK4 تقريبًا. وذاكرة
مسار Vulkan يغلب عليها حدّ برنامج تشغيل NVIDIA لكل عميل: المشهد نفسه بلا Vulkan
يبلغ ذروة 7.1 MB، بينما تبلغ عملية Vulkan ذروة 299.9 MB. وتزيد عملية GTK4
المقابلة إلى 478.5 MB، وتنخفض Qt6 إلى 62.6 MB. ولا تُقدَّم هذه الأرقام كورقة
تفوّق. وتغيّرت ذروة RSS بأكثر من 50 بالمئة بين جلسات على هذا الجهاز مع الملفات
التنفيذية نفسها، وتغيّر زمن الإقلاع بنحو الخُمس، لذا يُقرأ الصفّان كلمحة عن جلسة
واحدة.

`render_ms` ليس طابعًا زمنيًا لـ GPU. ولا يُدَّعى أي تفوّق في زمن GPU أو في مسار
العرض. التعريفات وبيانات JSON الخام والتحفظات في `docs/BENCH.md` و
`docs/bench/`.

## ما لا يفعله Phantom

- **إمكانية الوصول.** لا يوجد جسر AT-SPI أو D-Bus، ولا تدفّق أحداث وصول، ولا
  إثبات لقارئ شاشة. يسجّل سجل دلالات لكل إطار الدور والاسم والوصف والقيمة
  والحدود والحالة والإجراءات، ويصدّره `PHANTOM_A11Y_DUMP` بصيغة JSON. هذه طبقة
  بيانات، وليست جسرًا.
- **النصوص المعقّدة.** لا إعادة ترتيب ثنائي الاتجاه ولا تشكيل بمستوى HarfBuzz.
  لذا تُرسم العربية والعبرية والهندية بترتيب منطقي وبحروف منفصلة ومواضع مؤشر
  خاطئة. ولا يُطبَّع الإدخال وفق NFC أو NFD. أما التحرير اللاتيني أحادي السطر
  والملتفّ فيعمل.
- **IME.** تُترجم جلسة `zwp_text_input_v3` وحقل النص وتجتازان اختبارات الوحدة،
  لكن دورة حية مع طريقة إدخال حقيقية لم تُتحقّق.
- **تكرار المفاتيح.** التكرار منفّذ ومُختبَر بالوحدات وفق
  `wl_keyboard.repeat_info`، لكنه لم يُجرَّب بلوحة مفاتيح حية هنا؛ فمدير
  التركيبات بلا شاشة لا يوفّر حقن ضغطات.
- **تركيب المفاتيح.** تسلسلات التركيب والمفاتيح الميتة غير موصولة بـ
  `xkb_compose`، فلا ينتج المفتاح الميت محرفًا مركّبًا.
- **العناصر.** نحو 15 عنصر تحكّم. لا طباعة ولا خط زمني للحركة ولا محرّك سمة.
- **مقياس العرض.** المقياس الصحيح للـ HiDPI يعمل. أما المقياس الكسري
  (`wp_fractional_scale_v1` و`wp_viewporter`) وتعدّد المخارج فغائبان، ويُربط أول
  `wl_output` فقط.
- **دورة حياة GPU.** لا استعادة للجهاز بعد فقدانه، ولا استعلامات طوابع زمنية
  لـ GPU. ويُستخدم أول جهاز مادي معدود دون تفضيل لبطاقة. و`vkDestroyDevice`
  و`vkDestroyInstance` ينهاران في مسار تفكيك NVIDIA، لذا تترك الاختبارات الخروج
  ينظّف العملية.
- **إعادة الرسم عند الخمول.** كل إطار معروض يعيد بناء قائمة المربعات ويرسمها
  كاملة. لا تتبع للتلف، لذا تستمر النافذة الخاملة في العرض.
- **الحافظة والسحب والإفلات.** اللصق وامتلاك التحديد واستقبال قائمة URI تعمل.
  أما السحب الصادر فغير منفّذ.
- **بوابة اللقطة.** الإطار الذهبي مرتبط بهندسة نافذة مدير التركيبات، كما هو
  موضّح في قسم التحقق.
- **الاستقرار.** لا API ولا ABI مستقرّان. الإطار قبل 1.0.
- **المنصّات.** Linux فقط. لا توجد خلفيات لـ macOS أو Windows.

## النظام البيئي

- **Janus** (`Sifr-Dev/janus`): طرفية أصلية على GPU مبنية على هذا الإطار.
- **Nebula** (`Sifr-Dev/nebula`): محرّك ومضاعف طرفيات مبني على هذا الإطار.
- **Nocturne** (`Sifr-Dev/nocturne`): مشغّل FLAC بلا اتصال مبني على هذا الإطار.

كان PhantomDesk المستودع المدمج الأقدم للتطبيقات. انتقلت تطبيقاته إلى
المستودعات الثلاثة أعلاه، وطُوي ما بقي من توثيقه في Phantom. ولم يبق منه منتج
مستقل.

## الإصدارات

كل إصدار أرشيف مصدري يُبنى من وسمه عبر `tools/release.sh` (باستخدام
`git archive`، فيكون `build.zig.zon` في جذر الأرشيف) مع بصمة SHA-256 تُنشر مع
إصدار GitHub. ويسجّل `zig fetch --save <archive-url>` بصمة الحزمة للمستهلكين.
ولا يَعِد أي إصدار 0.x باستقرار API أو ABI.

## التوثيق

- [البدء](docs/ar/GETTING_STARTED.md)
- [المعمارية](docs/ar/ARCHITECTURE.md)
- [الداخل](docs/ar/INTERNALS.md)
- [القياسات](docs/ar/BENCH.md)
- [المشهد](docs/ar/LANDSCAPE.md)
- [التطبيقات المرجعية](docs/ar/REFERENCE_APPS.md)
- [سجلات القرار](docs/ar/decision-records/)

النسخة الإنجليزية هي المرجع عند أي اختلاف: [`README.md`](README.md).

<p align="center"><picture><source media="(prefers-color-scheme: light)" srcset="assets/brand/lockup-horizontal-light.svg"><img src="assets/brand/lockup-horizontal-dark.svg" alt="Sifr" width="240"></picture><br><sub><a href="https://sifr.is-a.dev/p/phantom/">Phantom</a> · part of <a href="https://sifr.is-a.dev">Sifr</a> · <a href="assets/brand/README.md">Brand assets</a></sub></p>

## الترخيص

MIT. انظر `LICENSE`. حقوق النشر (c) 2026 Mohamed Salahy.
