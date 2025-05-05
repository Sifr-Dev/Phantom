//! sifr framework root module — first vertical slice: native GPU surface.
//! Pure-Zig Wayland client + wl_shm diagnostic presentation.
//! Stage A of FIRST-VERTICAL-SLICE.md.
const std = @import("std");
const types = @import("core/types.zig");
const wayland = @import("os/linux/wayland/client.zig");
const device = @import("gpu/vulkan/device.zig");
const frame = @import("gpu/vulkan/frame.zig");

pub const Error = types.Error;

/// Application lifecycle and capability handle.
pub const Application = struct {
    diagnostics: types.Diagnostics = undefined,

    pub fn init(allocator: std.mem.Allocator) Application {
        return .{
            .diagnostics = types.initDiagnostics(allocator),
        };
    }

    pub fn run(self: *Application, process_init: std.process.Init.Minimal) !void {
        self.diagnostics.record("app", "start");
        defer self.diagnostics.record("app", "stop");

        const runtime_dir = std.process.Environ.getPosix(process_init.environ, "XDG_RUNTIME_DIR") orelse "/run/user/1000";
        const display_name = std.process.Environ.getPosix(process_init.environ, "WAYLAND_DISPLAY") orelse "wayland-0";

        self.diagnostics.record("wayland", "connect");
        var conn = try wayland.Connection.connect(runtime_dir, display_name);
        defer conn.disconnect();

        var ids = wayland.ObjectIds{};
        ids.registry = ids.new();

        // get_registry
        var cursor = wayland.Cursor{};
        cursor.writeU32(ids.registry.?);
        try conn.send(wayland.WL_DISPLAY, 1, cursor.slice());

        // sync to force global delivery
        ids.sync_callback = ids.new();
        cursor = wayland.Cursor{};
        cursor.writeU32(ids.sync_callback.?);
        try conn.send(wayland.WL_DISPLAY, 0, cursor.slice());

        // Collect globals
        var compositor_global: ?u32 = null;
        var shm_global: ?u32 = null;
        var wm_base_global: ?u32 = null;
        var seat_global: ?u32 = null;

        while (true) {
            var event = wayland.Event{};
            try conn.recv(&event);

            if (ids.registry != null and event.sender == ids.registry.? and event.opcode == 0) {
                // registry global event: name u32, interface string, version u32
                var pos: usize = 0;
                const name = std.mem.readInt(u32, event.payload()[0..4], .little);
                pos = 4;
                const iface_len = std.mem.readInt(u32, event.payload()[pos..][0..4], .little);
                pos += 4;
                const iface = event.payload()[pos..][0 .. iface_len - 1];
                pos += iface_len;
                while (pos % 4 != 0) pos += 1;
                const version = std.mem.readInt(u32, event.payload()[pos..][0..4], .little);

                if (std.mem.eql(u8, iface, "wl_compositor")) compositor_global = name;
                if (std.mem.eql(u8, iface, "wl_shm")) shm_global = name;
                if (std.mem.eql(u8, iface, "xdg_wm_base")) wm_base_global = name;
                if (std.mem.eql(u8, iface, "wl_seat")) seat_global = name;

                std.debug.print("global {d} '{s}' v{d}\n", .{ name, iface, version });
            }

            if (ids.sync_callback != null and event.sender == ids.sync_callback.? and event.opcode == 0) {
                break;
            }
        }

        const compositor = compositor_global orelse return error.ProtocolError;
        const shm = shm_global orelse return error.ProtocolError;
        const wm_base = wm_base_global orelse return error.ProtocolError;
        const seat = seat_global orelse return error.ProtocolError;

        // Bind required globals
        {
            const object_id = ids.new();
            cursor = wayland.Cursor{};
            cursor.writeU32(compositor);
            cursor.str("wl_compositor");
            cursor.writeU32(4);
            cursor.writeU32(object_id);
            try conn.send(ids.registry.?, 0, cursor.slice());
            ids.compositor = object_id;
        }
        {
            const object_id = ids.new();
            cursor = wayland.Cursor{};
            cursor.writeU32(shm);
            cursor.str("wl_shm");
            cursor.writeU32(1);
            cursor.writeU32(object_id);
            try conn.send(ids.registry.?, 0, cursor.slice());
            ids.shm = object_id;
        }
        {
            const object_id = ids.new();
            cursor = wayland.Cursor{};
            cursor.writeU32(wm_base);
            cursor.str("xdg_wm_base");
            cursor.writeU32(6);
            cursor.writeU32(object_id);
            try conn.send(ids.registry.?, 0, cursor.slice());
            ids.wm_base = object_id;
        }
        {
            const object_id = ids.new();
            cursor = wayland.Cursor{};
            cursor.writeU32(seat);
            cursor.str("wl_seat");
            cursor.writeU32(5);
            cursor.writeU32(object_id);
            try conn.send(ids.registry.?, 0, cursor.slice());
            ids.seat = object_id;
        }

        // Create surface
        ids.surface = ids.new();
        cursor = wayland.Cursor{};
        cursor.writeU32(ids.surface.?);
        try conn.send(ids.compositor.?, 0, cursor.slice());

        // Create xdg_surface
        ids.xdg_surface = ids.new();
        cursor = wayland.Cursor{};
        cursor.writeU32(ids.xdg_surface.?);
        cursor.writeU32(ids.surface.?);
        try conn.send(ids.wm_base.?, 2, cursor.slice());

        // Create toplevel: xdg_surface.get_toplevel (opcode 1 on xdg_surface,
        // NOT on wm_base — wm_base opcode 1 is create_positioner).
        ids.toplevel = ids.new();
        cursor = wayland.Cursor{};
        cursor.writeU32(ids.toplevel.?);
        cursor.writeU32(ids.xdg_surface.?);
        try conn.send(ids.xdg_surface.?, 1, cursor.slice());

        // Set title and app id
        var title_cursor = wayland.Cursor{};
        title_cursor.str("sifr");
        try conn.send(ids.toplevel.?, 2, title_cursor.slice());
        var appid_cursor = wayland.Cursor{};
        appid_cursor.str("sifr");
        try conn.send(ids.toplevel.?, 3, appid_cursor.slice());

        // Initial commit
        try conn.send(ids.surface.?, 6, &.{});

        // Wait for configure
        var configured: bool = false;
        var serial: u32 = 0;
        while (!configured) {
            var event = wayland.Event{};
            try conn.recv(&event);
            if (ids.xdg_surface != null and event.sender == ids.xdg_surface.? and event.opcode == 0) {
                serial = event.read32(0);
                var ack_cursor = wayland.Cursor{};
                ack_cursor.writeU32(serial);
                try conn.send(ids.xdg_surface.?, 4, ack_cursor.slice());
                configured = true;
            }
        }
        std.debug.print("sifr: xdg toplevel configured (serial {d})\n", .{serial});
