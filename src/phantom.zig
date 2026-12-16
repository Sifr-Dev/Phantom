//! Phantom: zero-dependency native Linux GPU UI framework for Zig.
//!
//! Import this module from an app (`mod.addImport("phantom", phantom_mod)`):
//!
//! ```zig
//! const phantom = @import("phantom");
//! pub fn main(init: std.process.Init.Minimal) !void {
//!     var app = MyApp{};
//!     try phantom.runtime.run(MyApp, &app);
//! }
//! ```
pub const resources = @import("resources");
pub const runtime = @import("framework/runtime.zig");
pub const input = @import("framework/input.zig");
pub const metrics = @import("framework/metrics.zig");
pub const text_field = @import("framework/text_field.zig");
pub const TextField = text_field.TextField;
pub const ui = @import("ui/ui.zig");
pub const semantics = @import("ui/semantics.zig");
pub const widgets = @import("ui/widgets.zig");
pub const layout = @import("ui/layout.zig");
pub const motion = @import("ui/motion.zig");
pub const atlas = @import("ui/text/atlas.zig");
pub const font = @import("ui/text/font.zig");
pub const raster = @import("ui/text/raster.zig");
pub const wayland = @import("os/linux/wayland/client.zig");
pub const vulkan = @import("gpu/vulkan/device.zig");
pub const gpu_frame = @import("gpu/vulkan/frame.zig");
pub const gpu_text = @import("gpu/vulkan/text.zig");
pub const gpu_backend = @import("gpu/backend.zig");
pub const types = @import("core/types.zig");
