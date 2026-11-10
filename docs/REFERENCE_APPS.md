# Reference applications and what Phantom is not

This document records the frameworks Phantom was designed against, and the
boundary between Phantom and the applications built on it.

## References studied

**nanoui** (`https://github.com/justrach/nanoui`, Zig, MIT)

- Views are immediate mode: a function of app state, re-run on each event.
- The Linux backend uses GTK 4, or GTK 3 when GTK 4 is absent, loaded through
  `dlopen`. Windows are Wayland clients when the session is Wayland. Input
  methods, clipboard, dialogs and layer-shell surfaces come from the platform.
- Native UI is drawn through OpenGL inside a `GtkGLArea`, with its own GL
  loader. A CPU renderer (`NANOUI_RENDERER=cpu`) produces the same output.
- It has its own TrueType reader, flexbox layout, Gaussian shadows, SVG icons,
  motion system and an offscreen tester for screenshot and widget tests.
- Accessibility is not implemented on Linux and Windows.

**mygo** (`https://github.com/egoist/mygo`, Go, MIT)

- Native UI drawn on the GPU, with web frontends through the system webview,
  typed IPC, and single-binary apps with installers and auto-updates.
- On Linux the window and input path runs through GTK.

## What Phantom is

Phantom targets the same native-UI-on-the-GPU experience with nothing between the
application and the hardware except the GPU driver. There is no GTK, no X11, no
WebKitGTK, no generated protocol binding and no C in the tree.

| Layer | nanoui | mygo | Phantom |
|---|---|---|---|
| Window | GTK through `dlopen` | platform SDKs | raw Wayland wire protocol, in-tree |
| GPU | OpenGL inside `GtkGLArea` | Metal, D3D, OpenGL | own Vulkan loader and swapchain |
| Text | own TrueType reader | platform text stack | own SFNT parser, rasterizer and atlas |
| Layout | own flexbox | own flexbox-like layout | own flexbox subset |
| UI model | immediate mode | immediate mode | immediate mode |
| IPC and types | generated nanoui.js client | generated typed client | in-tree Zig API |
| Accessibility | Apple only | screen-reader support on some platforms | semantics ledger, no AT-SPI bridge |

The trade-off is deliberate. By not using GTK, Phantom owns the Wayland surface
protocol, input-method handling, the clipboard, the accessibility bridge and
compositor negotiations, all of which nanoui and mygo inherit from their
platform. That ownership is the point of the project: a complete path from app
code to the driver. It also means Phantom has more work to do before it matches
the breadth of a mature toolkit.

## What Phantom is not

- **Not a drop-in toolkit for existing applications.** An app built on GTK or Qt
  cannot switch to Phantom by replacing a dependency. Phantom is for new apps.
- **Not a webview.** If the product needs HTML or a browser engine, Phantom is
  the wrong foundation.
- **Not an accessibility-complete framework.** The semantics ledger is a data
  layer. There is no AT-SPI client, no event stream and no screen-reader proof.
- **Not a cross-platform framework.** Linux is the only target.
- **Not a theme engine for other toolkits.** Phantom draws its own widgets and
  does not restyle GTK or Qt applications.
- **Not a terminal multiplexer or a player.** Janus, Nebula and Nocturne are the
  applications. Phantom is the framework they build on.

## Ecosystem

- **Janus** (`Sifr-Dev/janus`): GPU-native terminal.
- **Nebula** (`Sifr-Dev/nebula`): terminal multiplexer and engine.
- **Nocturne** (`Sifr-Dev/nocturne`): offline FLAC player.

PhantomDesk was the earlier combined apps repository. Its apps now live in the
three repositories above. It is retired and receives no new work.
