//! A minimal project that consumes Phantom as a package dependency.
//!
//! It is the executable proof of the standalone model: `zig build` here
//! resolves `phantom` from build.zig.zon, compiles the framework modules into
//! this binary, and the result runs with no Phantom checkout nearby.
const std = @import("std");
const phantom = @import("phantom");

pub const App = struct {
    frames: u64 = 0,

    pub fn onEvent(self: *App, rt: *phantom.runtime.Runtime, ev: phantom.input.Event) void {
        _ = self;
        switch (ev) {
            .key => |k| {
                if (k.pressed and k.key == .esc) rt.requestQuit();
            },
            .close => rt.requestQuit(),
            else => {},
        }
    }

    pub fn onFrame(self: *App, rt: *phantom.runtime.Runtime) !void {
        const u = rt.ui() orelse return;
        self.frames += 1;

        try u.panel(.{ .fixed = 480 }, .{ .fixed = 180 }, 16, 12);
        try u.label("Phantom consumer", phantom.ui.COLOR_TEXT);

        var buf: [96]u8 = undefined;
        const line = try std.fmt.bufPrint(&buf, "frame {d} — framework compiled in, nothing installed", .{self.frames});
        try u.label(line, phantom.ui.COLOR_TEXT_DIM);

        if (try u.button("Esc quits")) rt.requestQuit();
        u.endPanel();
    }
};

pub fn main(init: std.process.Init.Minimal) !void {
    _ = init;
    var app = App{};
    try phantom.runtime.run(App, &app);
}
