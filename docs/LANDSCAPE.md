# The Linux framework landscape

This is a comparison reference, not a roadmap. It describes the frameworks a
Phantom user is likely to evaluate, what each one optimises for, and where
Phantom differs. Measured comparisons against GTK4 and Qt6 are in
`docs/BENCH.md`; this document stays qualitative.

## What Phantom optimises for

Phantom is built around four constraints:

1. **No toolkit in the process.** The app talks to Wayland and Vulkan through
   `dlopen`. GTK, Qt, GLib and WebKit are not linked and not loaded.
2. **One binary.** The framework, text engine and default font compile into the
   executable. There is no runtime package to install.
3. **A readable stack.** The Wayland client, Vulkan bindings, TrueType parser,
   rasterizer, atlas, layout engine and terminal are in the tree.
4. **Direct presentation.** The GPU path owns a `VK_KHR_wayland_surface`
   swapchain and presents to the compositor without a toolkit compositor in
   between.

Those constraints explain both what Phantom does well and what it lacks. It has
a small dependency surface and a small feature surface.

## The field

### Qt 6

Qt is a complete application framework: widgets, Qt Quick and QML, a scene
graph, 3D, networking, SQL, multimedia, accessibility, mobile and embedded
targets. On Linux it presents through QPA plugins and RHI over Vulkan, OpenGL or
another backend.

The cost is size and abstraction. A Qt application carries a large runtime and a
commercial or LGPL licensing decision. Qt is the right choice when breadth and
long-term API stability matter more than binary size or a minimal process.

### GTK 4

GTK is GNOME's toolkit. It offers a C API with bindings for many languages, GDK
on top of Wayland, and a GSK renderer that can use GL, Vulkan or Cairo. It has
mature AT-SPI2 accessibility and broad Linux integration.

GTK brings GLib and GObject, a signal system, and a large runtime. A small GTK
application still pays for the toolkit and its graphics stack. GTK is the
pragmatic choice for a GNOME-native application that needs the platform's
widgets and accessibility today.

### GPUI (Zed)

GPUI is the Rust UI framework behind Zed. It combines an entity model with
immediate-style element trees, virtualized lists, and a GPU renderer. On Linux
it uses Rust Wayland crates and `wgpu`, with X11 as a first-class backend.

GPUI is deep and production-hardened by one large application. It is also tied
to Zed's needs and release cadence, and it carries the Rust crate graph. It is a
strong reference for GPU UI architecture, not a general-purpose toolkit with a
stable contract.

### MyGo

MyGo is a Go framework for native applications. It draws its own UI on the GPU,
offers flexbox and grid layout, widgets, text editing, IME, virtualized lists,
SVG icons, animations and a large system-integration surface. On Linux its
window and input path runs through GTK, loaded through purego.

MyGo is broad and ships real applications. Its Linux backend still depends on
GTK at runtime, which is the dependency Phantom removes.

### nanoui

nanoui is the closest Zig peer. It provides immediate-mode views, flexbox, a
glyph atlas, animation, virtualized lists, SVG, IME on some platforms, kit
components and a CLI with snapshot testing. On Linux its renderer runs inside a
GTK window through `GtkGLArea` and OpenGL; on Apple platforms it uses Metal.

nanoui has more product breadth than Phantom: motion, kit components, a larger
widget set, mobile targets and a shipped application family. Phantom's
difference is the Linux display path: no GTK, a direct Vulkan swapchain, and a
terminal and audio stack in the same tree.

### egui

egui is an immediate-mode Rust library built on `winit` and `wgpu`. It is
excellent for tools, debug overlays and internal UIs. It is not a desktop
application framework: system integration, IME behaviour and platform services
are outside its scope.

### Electron and Tauri

Electron ships Chromium with each app. Tauri uses the system webview and a Rust
core. Both optimise for web technology and ecosystem size, at the cost of memory
and a browser engine in the process. Phantom is the opposite trade: native
drawing, a small binary, and no web runtime.

## Depth comparison

| layer | Qt 6 | GTK 4 | GPUI | nanoui (Linux) | Phantom |
|---|---|---|---|---|---|
| window channel | QPA plugin | GDK to wayland-client | Rust wayland crates | GTK through dlopen | handwritten Wayland client with generated tables |
| present path | RHI over Vulkan, GL or other | GSK over GL, Vulkan or Cairo | wgpu over Vulkan | OpenGL inside GtkGLArea | direct `VK_KHR_wayland_surface` swapchain |
| text | Qt text engine and HarfBuzz | Pango and HarfBuzz | own text stack plus font-kit | own TrueType reader | own SFNT parser, rasterizer and R8 atlas |
| shaders | GLSL to SPIR-V | GLSL | WGSL through wgpu | GLSL and CPU | own GLSL, embedded SPIR-V |
| layout | Qt layouts and Qt Quick | GTK layout managers | flexbox-like | flexbox | flexbox subset |
| accessibility | mature platform bridges | AT-SPI2 | AccessKit on Linux | Apple only | semantics ledger, no AT-SPI bridge |
| terminal | external | external | external | nanoterm | in-tree VT parser, PTY and server |
| audio | Qt Multimedia | external | external | external | in-tree sink with null, WAV, ALSA and Pulse |
| platform | Linux, Windows, macOS, mobile | Linux, some BSD | Linux, macOS, Windows | Linux, Apple, Windows, Android | Linux |

The table describes architecture, not quality. Qt and GTK are decades ahead in
breadth, accessibility and platform coverage. Phantom is ahead only on the
narrow axis it was built for: a Linux app with no toolkit between it and the
driver.

## Where Phantom differs

- **No GTK on Linux.** This is the defining choice. The runtime speaks the
  Wayland wire protocol and loads `libvulkan.so.1` directly.
- **Build-time dependency.** There is no Phantom shared library, service or
  installed tree. `build.zig.zon` pulls the source and the app compiles it in.
- **One process, one binary.** The text engine, layout, widgets and terminal are
  compiled into the app.
- **A software floor.** When no Vulkan ICD exists, the same UI renders through
  `wl_shm` on the CPU. The fallback shares layout and draw commands with the GPU
  path.
- **Terminal and audio in the framework.** The VT parser, PTY, terminal server
  and audio sink are first-class modules, not examples.

## What Phantom does not match

- **Widget breadth.** Qt and GTK have thousands of controls and behaviours.
  Phantom has roughly 15.
- **Accessibility.** Qt and GTK expose mature AT-SPI trees and events. Phantom
  has a semantics data model and a JSON export, not a bridge.
- **Text.** Qt, GTK and modern toolkits shape complex scripts and reorder
  bidirectional text. Phantom does neither.
- **Platforms.** Phantom is Linux only. Qt and GTK cover more systems; GPUI and
  nanoui cover macOS and Windows.
- **Motion and design systems.** nanoui, MyGo and GPUI ship animation and
  component systems. Phantom has a small motion module and a small kit.
- **System integration.** Portals, notifications, tray icons, file pickers and
  update mechanisms are not part of Phantom.

## Non-goals

- **X11 as a first-class backend.** Phantom targets Wayland. XWayland remains
  the bridge for legacy clients.
- **A webview.** Apps that need HTML should use a browser engine, not Phantom.
- **A drop-in replacement for GTK or Qt.** Phantom is for new applications and
  for code that wants the whole stack in the tree.
- **A stable ABI before 1.0.** Pre-1.0 releases make no compatibility promise.

## Sources

- Qt: https://www.qt.io/development/qt-framework
- GTK: https://www.gtk.org/
- GPUI: https://gpui.rs/ and https://github.com/zed-industries/zed
- MyGo: https://github.com/egoist/mygo
- nanoui: https://github.com/justrach/nanoui
- egui: https://github.com/emilk/egui
- Wayland: https://wayland.freedesktop.org/
- Vulkan: https://www.vulkan.org/

Upstream projects change quickly. The architectural statements above describe
the mechanisms Phantom was designed against, not a promise about a future
release of another project.
