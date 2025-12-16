//! Cipher app runtime: owns the Wayland connection, the window, keyboard /
//! pointer / clipboard input, and the vsync frame loop. Apps implement
//! `onInit` / `onEvent` / `onFrame` and draw with the immediate-mode `Ui`;
//! the runtime renders the UI through the GPU text pipeline into wl_shm.
//!
//! Run an app with `cipher.runtime.run(MyApp, &app)`.
const std = @import("std");
const wayland = @import("../os/linux/wayland/client.zig");
const device = @import("../gpu/vulkan/device.zig");
const text_gpu = @import("../gpu/vulkan/text.zig");
const atlas_mod = @import("../ui/text/atlas.zig");
const ui_mod = @import("../ui/ui.zig");
const input = @import("input.zig");

pub const DEFAULT_FONT = "/usr/share/fonts/liberation/LiberationSans-Regular.ttf";
pub const DEFAULT_UI_PX: f32 = 20;
pub const DEFAULT_W: u32 = 960;
pub const DEFAULT_H: u32 = 600;

pub const Options = struct {
    title: []const u8 = "cipher",
    app_id: []const u8 = "cipher",
    font_path: []const u8 = DEFAULT_FONT,
    /// Extra fonts tried (in order) when the primary misses a glyph.
    /// Their SFNT data must stay alive for the process lifetime; apps
    /// typically pass paths (the runtime reads them) rather than buffers.
    fallback_font_paths: []const []const u8 = &.{},
    /// Integer buffer scale for HiDPI (1 = normal, 2 = 200%). Can be
    /// overridden at startup with CIPHER_FORCE_SCALE=<n>. A compositor that
    /// sends wl_output.scale changes the value dynamically (best effort).
    scale: u32 = 1,
    /// Fractional density factor for HiDPI (e.g. 1.5 = render at 150% device
    /// pixels with a 1:1 mapping; the umbriel compositor reports scale 1 for
    /// such surfaces). Set via CIPHER_FORCE_SCALE_FRAC. The
    /// wp_fractional_scale/wp_viewporter session-object path was removed —
    /// umbriel kills the client connection when those objects are created.
    fractional_scale: f32 = 1.0,
    ui_px: f32 = DEFAULT_UI_PX,
    width: u32 = DEFAULT_W,
    height: u32 = DEFAULT_H,
};

fn readFileAlloc(path: []const u8, allocator: std.mem.Allocator) ![]u8 {
    const fd = try std.posix.openat(std.posix.AT.FDCWD, path, .{ .ACCMODE = .RDONLY }, 0);
    defer _ = std.c.close(fd);
    const buf = try allocator.alloc(u8, 16 * 1024 * 1024);
    var off: usize = 0;
    while (off < buf.len) {
        const n = try std.posix.read(fd, buf[off..]);
        if (n == 0) break;
        off += n;
    }
    return try allocator.realloc(buf, off);
}

/// 0xAARRGGBB -> linear-ish rgba for the GPU vertex color.
pub fn rgba01(c: u32) [4]f32 {
    return .{
        @as(f32, @floatFromInt((c >> 16) & 0xFF)) / 255.0,
        @as(f32, @floatFromInt((c >> 8) & 0xFF)) / 255.0,
        @as(f32, @floatFromInt(c & 0xFF)) / 255.0,
        @as(f32, @floatFromInt((c >> 24) & 0xFF)) / 255.0,
    };
}

/// Convert UI draw commands into GPU quads (rects sample the reserved white
/// texel (0,0); text expands to per-glyph quads from the atlas).
pub fn buildQuads(atlas: *atlas_mod.TextAtlas, cmds: []const ui_mod.DrawCmd, out_in: []text_gpu.Quad, offset: usize) !usize {
    const out = out_in[offset..];
    var n: usize = 0;
    for (cmds) |c| {
        switch (c) {
            .rect => |r| {
                if (n >= out.len) return error.TooManyQuads;
                out[n] = .{
                    .x = r.rect.x,
                    .y = r.rect.y,
                    .w = r.rect.w,
                    .h = r.rect.h,
                    .u0 = 0,
                    .v0 = 0,
                    .u1 = 0,
                    .v1 = 0,
                    .color = rgba01(r.color),
                };
                n += 1;
            },
            .text => |t| {
                var pen = t.x;
                const col = rgba01(t.color);
                var i: usize = 0;
                while (i < t.str.len) {
                    const d = atlas_mod.TextAtlas.decodeUtf8(t.str[i..]) orelse {
                        i += 1;
                        continue;
                    };
                    const g = atlas.glyphSafe(d.cp);
                    if (g.w > 0 and g.h > 0) {
                        if (n >= out.len) return error.TooManyQuads;
                        const aw = @as(f32, @floatFromInt(atlas.atlas_w));
                        const ah = @as(f32, @floatFromInt(atlas.atlas_h));
                        out[n] = .{
                            .x = pen + g.bearing_x,
                            .y = t.baseline - g.top,
                            .w = @floatFromInt(g.w),
                            .h = @floatFromInt(g.h),
                            .u0 = @as(f32, @floatFromInt(g.atlas_x)) / aw,
                            .v0 = @as(f32, @floatFromInt(g.atlas_y)) / ah,
                            .u1 = @as(f32, @floatFromInt(g.atlas_x + g.w)) / aw,
                            .v1 = @as(f32, @floatFromInt(g.atlas_y + g.h)) / ah,
                            .color = col,
                        };
                        n += 1;
                    }
                    pen += g.advance;
                    i += d.len;
                }
            },
        }
    }
    return offset + n;
}

/// CPU rasterizer for one GPU-shaped quad (solid rect when the UVs are the
/// reserved (0,0)-(0,0) white texel, else an atlas-sampled glyph quad).
/// Blends source-over into the ARGB8888 (0xAARRGGBB) shm framebuffer.
/// Used only when no Vulkan device is available (CIPHER_FORCE_SOFTWARE=1
/// or headless/driverless sessions).
fn rasterQuad(px: []u32, fb_w: u32, fb_h: u32, q: text_gpu.Quad, atlas: []const u8, atlas_w: u32, atlas_h: u32) void {
    const solid = q.u0 == 0 and q.v0 == 0 and q.u1 == 0 and q.v1 == 0;
    const fw = @as(f32, @floatFromInt(fb_w));
    const fh = @as(f32, @floatFromInt(fb_h));
    const fx0 = @max(0.0, q.x);
    const fy0 = @max(0.0, q.y);
    const fx1 = @min(fw, q.x + q.w);
    const fy1 = @min(fh, q.y + q.h);
    if (fx1 <= fx0 or fy1 <= fy0) return;
    const ix0: i32 = @intFromFloat(@floor(fx0));
    const iy0: i32 = @intFromFloat(@floor(fy0));
    const ix1: i32 = @intFromFloat(@ceil(fx1));
    const iy1: i32 = @intFromFloat(@ceil(fy1));
    const cr = q.color[0];
    const cg = q.color[1];
    const cb = q.color[2];
    const ca = q.color[3];
    const afw = @as(f32, @floatFromInt(atlas_w));
    const afh = @as(f32, @floatFromInt(atlas_h));
    var py = iy0;
    while (py < iy1) : (py += 1) {
        var pxi = ix0;
        while (pxi < ix1) : (pxi += 1) {
            var cov: u32 = 255;
            if (!solid) {
                const u = (@as(f32, @floatFromInt(pxi)) + 0.5 - q.x) / q.w * (q.u1 - q.u0) + q.u0;
                const v = (@as(f32, @floatFromInt(py)) + 0.5 - q.y) / q.h * (q.v1 - q.v0) + q.v0;
                const tu: f32 = std.math.clamp(u, 0.0, @as(f32, @floatFromInt(atlas_w - 1)) / afw);
                const tv: f32 = std.math.clamp(v, 0.0, @as(f32, @floatFromInt(atlas_h - 1)) / afh);
                const tx: u32 = @intFromFloat(@floor(tu * afw));
                const ty: u32 = @intFromFloat(@floor(tv * afh));
                cov = atlas[@as(usize, ty) * @as(usize, atlas_w) + tx];
                if (cov == 0) continue;
            }
            const sa = @as(f32, @floatFromInt(cov)) / 255.0 * ca;
            if (sa <= 0) continue;
            const idx: usize = @as(usize, @intCast(py)) * @as(usize, fb_w) + @as(usize, @intCast(pxi));
            const dst = px[idx];
            const da = @as(f32, @floatFromInt((dst >> 24) & 0xFF)) / 255.0;
            const dr = @as(f32, @floatFromInt((dst >> 16) & 0xFF)) / 255.0;
            const dg = @as(f32, @floatFromInt((dst >> 8) & 0xFF)) / 255.0;
            const db = @as(f32, @floatFromInt(dst & 0xFF)) / 255.0;
            const oa = sa + da * (1 - sa);
            const orr = if (oa > 0) (cr * sa + dr * da * (1 - sa)) / oa else 0;
            const ogr = if (oa > 0) (cg * sa + dg * da * (1 - sa)) / oa else 0;
            const obl = if (oa > 0) (cb * sa + db * da * (1 - sa)) / oa else 0;
            px[idx] = (@as(u32, @intFromFloat(@round(oa * 255))) << 24) |
                (@as(u32, @intFromFloat(@round(orr * 255))) << 16) |
                (@as(u32, @intFromFloat(@round(ogr * 255))) << 8) |
                @as(u32, @intFromFloat(@round(obl * 255)));
        }
    }
}

/// Decode a text/uri-list payload into newline-separated local paths
/// (file:// prefix stripped, percent-escapes decoded).
pub fn uriListToPaths(allocator: std.mem.Allocator, data: []const u8) ![]u8 {
    var out = std.ArrayList(u8).empty;
    errdefer out.deinit(allocator);
    var lines = std.mem.splitScalar(u8, data, '\n');
    while (lines.next()) |line_raw| {
        const line = std.mem.trim(u8, line_raw, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;
        const uri = if (std.mem.startsWith(u8, line, "file://")) line["file://".len..] else line;
        // percent-decode
        var i: usize = 0;
        while (i < uri.len) {
            if (uri[i] == '%' and i + 2 < uri.len) {
                const hex = uri[i + 1 .. i + 3];
                if (std.fmt.parseInt(u8, hex, 16)) |v| {
                    try out.append(allocator, v);
                    i += 3;
                    continue;
                } else |_| {}
            }
            try out.append(allocator, uri[i]);
            i += 1;
        }
        try out.append(allocator, '\n');
    }
    return out.toOwnedSlice(allocator);
}

/// The framework runtime. One per process; owns connection, window, GPU
/// pipelines, UI state, input, clipboard, and the frame loop.
pub const Runtime = struct {
    opts: Options,
    conn: wayland.Connection,
    ids: wayland.ObjectIds = .{},
    // bound globals
    g_compositor: u32 = 0,
    g_shm: u32 = 0,
    g_wm_base: u32 = 0,
    g_seat: u32 = 0,
    g_dm: u32 = 0,
    // objects
    surface: u32 = 0,
    xdg_surface: u32 = 0,
    toplevel: u32 = 0,
    shm_pool: u32 = 0,
    buffer: u32 = 0,
    keyboard: ?u32 = null,
    pointer: ?u32 = null,
    data_device: ?u32 = null,
    data_source: ?u32 = null,

    width: u32, // device pixels (logical * scale)
    height: u32,
    scale: u32 = 1, // wl_buffer scale (compositor HiDPI factor, integer)
    scale_pinned: bool = false, // CIPHER_FORCE_SCALE / Options.scale pins scale; wl_output is ignored then
    scale_f: f32 = 1.0, // effective emission scale (integer or fractional)
    fractional_scale: f32 = 1.0,
    fractional_active: bool = false,
    logical_w: u32 = 0,
    logical_h: u32 = 0,
    shm_buf: wayland.ShmBuffer,

    // GPU / UI
    vk: device.Vulkan = undefined,
    dev: device.Device = undefined,
    vk_loaded: bool = false,
    gt: ?text_gpu.GpuText = null,
    atlas: ?*atlas_mod.TextAtlas = null, // heap-boxed: Ui holds a pointer; Runtime is moved by value
    ui_state: ?ui_mod.Ui = null,
    font_data: ?[]u8 = null,
    quads_buf: []text_gpu.Quad,
    /// App-provided extra quads appended after the UI quads each frame
    /// (used by terminal renderers). present() consumes and clears it.
    extra_quads: ?[]const text_gpu.Quad = null,

    // input state
    mouse_x: f32 = 0,
    mouse_y: f32 = 0,
    mouse_down: bool = false,
    mouse_pressed: bool = false,
    mods_raw: u32 = 0,
    focused: bool = false,

    // clipboard
    selection_serial: u32 = 0,
    current_offer: ?u32 = null,
    offer_mimes: std.ArrayList([]u8),
    pending_offer: ?u32 = null,
    clipboard_text: ?[]u8 = null,

    // frame loop
    quit: bool = false,
    frame_due: bool = false,
    frame_cb: ?u32 = null,
    pending_events: std.ArrayList(input.Event),
    events_arena: std.heap.ArenaAllocator,
    app_ref: ?*const App = null,

    pub fn init(opts: Options) !Runtime {
        const runtime_dir: []const u8 = if (std.c.getenv("XDG_RUNTIME_DIR")) |p| std.mem.span(p) else "/run/user/1000";
        const display: []const u8 = if (std.c.getenv("WAYLAND_DISPLAY")) |p| std.mem.span(p) else "wayland-0";

        var self: Runtime = @import("../core/types.zig").zeroed(Runtime);
        self.opts = opts;
        // HiDPI scale: CIPHER_FORCE_SCALE beats Options.scale; integer clamp.
        var scale: u32 = opts.scale;
        var pinned = opts.scale != 1;
        if (std.c.getenv("CIPHER_FORCE_SCALE")) |p| {
            if (std.fmt.parseInt(u32, std.mem.span(p), 10)) |s| {
                if (s >= 1 and s <= 8) {
                    scale = s;
                    pinned = true;
                }
            } else |_| {}
        }
        var fractional: f32 = opts.fractional_scale;
        if (std.c.getenv("CIPHER_FORCE_SCALE_FRAC")) |p| {
            if (std.fmt.parseFloat(f32, std.mem.span(p))) |f| {
                if (f >= 1.0 and f <= 4.0) fractional = f;
            } else |_| {}
        }
        self.fractional_scale = fractional;
        self.fractional_active = fractional != 1.0;
        self.scale = scale;
        self.scale_pinned = pinned;
        self.scale_f = if (self.fractional_active) fractional else @as(f32, @floatFromInt(scale));
        self.logical_w = opts.width;
        self.logical_h = opts.height;
        const dev_w: u32 = @intFromFloat(@ceil(@as(f32, @floatFromInt(opts.width)) * self.scale_f));
        const dev_h: u32 = @intFromFloat(@ceil(@as(f32, @floatFromInt(opts.height)) * self.scale_f));
        std.debug.print("cipher: scale={d} fractional={} (opts {d}x{d} -> {d}x{d} device px)\n", .{ self.scale_f, self.fractional_active, opts.width, opts.height, dev_w, dev_h });
        self.conn = try wayland.Connection.connect(runtime_dir, display);
        self.ids = .{};
        self.width = dev_w;
        self.height = dev_h;
        self.shm_buf = try wayland.ShmBuffer.allocate(self.width, self.height);
        self.offer_mimes = .empty;
        self.pending_events = .empty;
        self.events_arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        self.quads_buf = try std.heap.page_allocator.alloc(text_gpu.Quad, 65536);
        self.extra_quads = null;

        // Registry roundtrip to collect globals.
        var ids = &self.ids;
        ids.registry = ids.new();
        var cursor = wayland.Cursor{};
        cursor.writeU32(ids.registry.?);
        try self.conn.send(wayland.WL_DISPLAY, 1, cursor.slice());
        ids.sync_callback = ids.new();
        cursor = wayland.Cursor{};
        cursor.writeU32(ids.sync_callback.?);
        try self.conn.send(wayland.WL_DISPLAY, 0, cursor.slice());

        var compositor_g: ?u32 = null;
        var shm_g: ?u32 = null;
        var wm_base_g: ?u32 = null;
        var seat_g: ?u32 = null;
        var dm_g: ?u32 = null;
        var output_g: ?u32 = null;
        var output_v: u32 = 1;
        while (true) {
            var event = wayland.Event{};
            try self.conn.recv(&event);
            if (ids.registry != null and event.sender == ids.registry.? and event.opcode == 0) {
                var pos: usize = 0;
                const name = event.read32(0);
                pos = 4;
                const iface_len = event.read32(1);
                pos += 4;
                const iface = event.payload()[pos..][0 .. iface_len - 1];
                pos += iface_len;
                while (pos % 4 != 0) pos += 1;
                if (std.mem.eql(u8, iface, "wl_compositor")) compositor_g = name;
                if (std.mem.eql(u8, iface, "wl_shm")) shm_g = name;
                if (std.mem.eql(u8, iface, "xdg_wm_base")) wm_base_g = name;
                if (std.mem.eql(u8, iface, "wl_seat")) seat_g = name;
                if (std.mem.eql(u8, iface, "wl_data_device_manager")) dm_g = name;
                if (std.mem.eql(u8, iface, "wl_output")) {
                    output_g = name;
                    output_v = std.mem.readInt(u32, event.payload()[pos..][0..4], .little);
                }
                if (std.c.getenv("CIPHER_DEBUG_GLOBALS") != null) {
                    const ver = std.mem.readInt(u32, event.payload()[pos..][0..4], .little);
                    std.debug.print("cipher: global {s} v{d} name={d}\n", .{ iface, ver, name });
                }
            }
            if (ids.sync_callback != null and event.sender == ids.sync_callback.? and event.opcode == 0) break;
        }
        self.g_compositor = compositor_g orelse return error.NoCompositor;
        self.g_shm = shm_g orelse return error.NoShm;
        self.g_wm_base = wm_base_g orelse return error.NoWmBase;
        self.g_seat = seat_g orelse return error.NoSeat;
        self.g_dm = dm_g orelse return error.NoDataDeviceManager;

        // Bind globals.
        if (output_g) |og| {
            const oid = ids.new();
            self.ids.output = oid;
            cursor = wayland.Cursor{};
            cursor.writeU32(og);
            cursor.str("wl_output");
            cursor.writeU32(@min(output_v, 4));
            cursor.writeU32(oid);
            try self.conn.send(ids.registry.?, 0, cursor.slice());
        }
        const debug_globals = std.c.getenv("CIPHER_DEBUG_GLOBALS") != null;
        inline for (.{ .{ "wl_compositor", 4, &self.g_compositor, &self.ids.compositor }, .{ "wl_shm", 1, &self.g_shm, &self.ids.shm }, .{ "xdg_wm_base", 6, &self.g_wm_base, &self.ids.wm_base }, .{ "wl_seat", 5, &self.g_seat, &self.ids.seat } }) |b| {
            const object_id = ids.new();
            if (debug_globals) std.debug.print("cipher: bind {s} -> id {d}\n", .{ b[0], object_id });
            cursor = wayland.Cursor{};
            cursor.writeU32(b[2].*);
            cursor.str(b[0]);
            cursor.writeU32(b[1]);
            cursor.writeU32(object_id);
            try self.conn.send(ids.registry.?, 0, cursor.slice());
            b[3].* = object_id;
        }
        {
            const object_id = ids.new();
            cursor = wayland.Cursor{};
            cursor.writeU32(self.g_dm);
            cursor.str("wl_data_device_manager");
            cursor.writeU32(3);
            cursor.writeU32(object_id);
            try self.conn.send(ids.registry.?, 0, cursor.slice());
            self.g_dm = self.g_dm; // bound object id tracked below
            self.ids.linux_dmabuf = object_id; // reuse field as dm object id
        }

        // Surface + xdg shell.
        self.surface = ids.new();
        cursor = wayland.Cursor{};
        cursor.writeU32(self.surface);
        try self.conn.send(self.ids.compositor.?, 0, cursor.slice());
        self.xdg_surface = ids.new();
        cursor = wayland.Cursor{};
        cursor.writeU32(self.xdg_surface);
        cursor.writeU32(self.surface);
        try self.conn.send(self.ids.wm_base.?, 2, cursor.slice());
        self.toplevel = ids.new();
        cursor = wayland.Cursor{};
        cursor.writeU32(self.toplevel);
        cursor.writeU32(self.xdg_surface);
        try self.conn.send(self.xdg_surface, 1, cursor.slice());
        cursor = wayland.Cursor{};
        cursor.str(opts.title);
        try self.conn.send(self.toplevel, 2, cursor.slice());
        cursor = wayland.Cursor{};
        cursor.str(opts.app_id);
        try self.conn.send(self.toplevel, 3, cursor.slice());
        if (self.scale > 1) {
            cursor = wayland.Cursor{};
            cursor.writeI32(@intCast(self.scale));
            try self.conn.send(self.surface, 8, cursor.slice()); // wl_surface.set_buffer_scale
        }
        try self.conn.send(self.surface, 6, &.{}); // initial commit

        // Blocking wait for the first configure (socket still blocking).
        var configured = false;
        const debug_init_events = std.c.getenv("CIPHER_DEBUG_GLOBALS") != null;
        while (!configured) {
            var event = wayland.Event{};
            try self.conn.recv(&event);
            if (debug_init_events) std.debug.print("cipher: event sender={d} opcode={d} len={d}\n", .{ event.sender, event.opcode, event.payload().len });
            if (event.sender == self.xdg_surface and event.opcode == 0) {
                const serial = event.read32(0);
                cursor = wayland.Cursor{};
                cursor.writeU32(serial);
                try self.conn.send(self.xdg_surface, 4, cursor.slice());
                configured = true;
            }
            try self.dispatchInitEvent(&event);
        }

        // Shm pool + buffer at initial size.
        try self.makeShmObjects();

        // GPU + font + UI (all optional; software fallback presents clear color).
        const force_sw = std.c.getenv("CIPHER_FORCE_SOFTWARE") != null;
        // Load font + atlas unconditionally; software rendering works without Vulkan.
        if (readFileAlloc(opts.font_path, std.heap.page_allocator)) |font_data| {
            self.font_data = font_data;
            if (atlas_mod.TextAtlas.init(std.heap.page_allocator, font_data, opts.ui_px * self.scale_f)) |a| {
                const boxed = try std.heap.page_allocator.create(atlas_mod.TextAtlas);
                boxed.* = a;
                self.atlas = boxed;
                for (opts.fallback_font_paths) |fb_path| {
                    const fb_data = readFileAlloc(fb_path, std.heap.page_allocator) catch continue;
                    self.atlas.?.addFallback(fb_data) catch continue;
                }
                self.atlas.?.bake(32, 126) catch {};
                self.atlas.?.bake(160, 255) catch {};
                // UI state is created now regardless of GPU path so the
                // software-shm fallback can render the UI on CPU.
                self.ui_state = ui_mod.Ui.init(std.heap.page_allocator, self.atlas.?);
                // Optional GPU path
                if (!force_sw) if (device.load()) |v| {
                    self.vk = v;
                    if (device.createDevice(&self.vk, &self.dev)) {
                        self.vk_loaded = true;
                        if (text_gpu.GpuText.init(&self.vk, &self.dev, self.width, self.height, self.atlas.?.atlas_w, self.atlas.?.atlas_h)) |g| {
                            self.gt = g;
                            self.gt.?.uploadAtlas(&self.vk, &self.dev, self.atlas.?.atlas) catch {
                                std.debug.print("cipher: gpu block failed at uploadAtlas\n", .{});
                                self.gt = null;
                            };
                        } else |e| std.debug.print("cipher: gpu block failed at GpuText.init: {s}\n", .{@errorName(e)});
                    } else |e| std.debug.print("cipher: gpu block failed at createDevice: {s}\n", .{@errorName(e)});
                } else |e| std.debug.print("cipher: gpu block failed at load: {s}\n", .{@errorName(e)});
                // CIPHER_DUMP_ATLAS debug output
                if (std.c.getenv("CIPHER_DUMP_ATLAS")) |p| {
                    const fd = std.posix.openat(std.posix.AT.FDCWD, std.mem.span(p), .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true }, 0o644) catch null;
                    if (fd) |f| {
                        defer _ = std.c.close(f);
                        var hdr_buf: [64]u8 = undefined;
                        const hdr = std.fmt.bufPrint(&hdr_buf, "P6\n{d} {d}\n255\n", .{ self.atlas.?.atlas_w, self.atlas.?.atlas_h }) catch unreachable;
                        _ = std.os.linux.write(f, hdr.ptr, hdr.len);
                        var buf3 = try std.heap.page_allocator.alloc(u8, self.atlas.?.atlas.len * 3);
                        defer std.heap.page_allocator.free(buf3);
                        for (self.atlas.?.atlas, 0..) |px, i| {
                            buf3[i * 3] = px;
                            buf3[i * 3 + 1] = px;
                            buf3[i * 3 + 2] = px;
                        }
                        _ = std.os.linux.write(f, buf3.ptr, buf3.len);
                    }
                }
            } else |_| {}
        } else |_| {}
        std.debug.print("cipher: render path = {s}\n", .{if (self.gt != null) "vulkan-gpu-ui" else "software-shm"});

        self.conn.setNonBlocking();
        return self;
    }

    /// Handle the few events that can arrive during the initial blocking wait.
    fn dispatchInitEvent(self: *Runtime, event: *wayland.Event) !void {
        if (event.sender == wayland.WL_DISPLAY and event.opcode == 0) {
            const obj = event.read32(0);
            const code = event.read32(1);
            const msglen: usize = @intCast(event.read32(2));
            const start: usize = 12;
            const msg = if (msglen > 0 and start + msglen - 1 <= event.payload().len) event.payload()[start .. start + msglen - 1] else "?";
            std.debug.print("cipher: WAYLAND_ERROR object={d} code={d} msg={s}\n", .{ obj, code, msg });
            return error.ProtocolError;
        }
        if (self.ids.output != null and event.sender == self.ids.output.? and event.opcode == 3) {
            const ns = event.readI32(0);
            if (ns >= 1) self.applyScale(@intCast(ns)) catch {};
            return;
        }
        if (self.ids.seat != null and event.sender == self.ids.seat.? and event.opcode == 0) {
            try self.onSeatCapabilities(event.read32(0));
        }
        if (self.keyboard != null and event.sender == self.keyboard.? and event.opcode == 0) {
            if (event.fd) |fd| _ = std.c.close(fd); // keymap: we assume evdev/us layout
        }
    }

    fn onSeatCapabilities(self: *Runtime, caps: u32) !void {
        var cursor = wayland.Cursor{};
        if (caps & 2 != 0 and self.keyboard == null) {
            const kbd = self.ids.new();
            cursor = wayland.Cursor{};
            cursor.writeU32(kbd);
            try self.conn.send(self.ids.seat.?, 1, cursor.slice());
            self.keyboard = kbd;
        }
        if (caps & 1 != 0 and self.pointer == null) {
            const ptr = self.ids.new();
            cursor = wayland.Cursor{};
            cursor.writeU32(ptr);
            try self.conn.send(self.ids.seat.?, 0, cursor.slice());
            self.pointer = ptr;
        }
        if (self.data_device == null) {
            const dd = self.ids.new();
            cursor = wayland.Cursor{};
            cursor.writeU32(dd);
            cursor.writeU32(self.ids.seat.?);
            try self.conn.send(self.ids.linux_dmabuf.?, 0, cursor.slice()); // dm object id stored there
            self.data_device = dd;
        }
    }

    /// Change the HiDPI buffer scale at runtime (wl_output.scale). Reallocates
    /// the shm buffer and GPU target at device resolution; layout, mouse
    /// coordinates and damage are scaled accordingly from then on.
    fn applyScale(self: *Runtime, ns: u32) !void {
        if (ns < 1 or ns > 8) return;
        if (self.scale_pinned) {
            std.debug.print("cipher: wl_output.scale={d} ignored (pinned to {d}; unset CIPHER_FORCE_SCALE to follow the compositor)\n", .{ ns, self.scale });
            return;
        }
        if (ns == self.scale) return;
        const lw = self.width / self.scale;
        const lh = self.height / self.scale;
        self.scale = ns;
        if (self.surface != 0) {
            var cursor = wayland.Cursor{};
            cursor.writeI32(@intCast(ns));
            try self.conn.send(self.surface, 8, cursor.slice()); // wl_surface.set_buffer_scale
        }
        if (self.logical_w != 0) try self.resize(self.logical_w, self.logical_h);
        std.debug.print("cipher: wl_output.scale -> {d} ({d}x{d} device px)\n", .{ ns, lw * ns, lh * ns });
    }

    fn makeShmObjects(self: *Runtime) !void {
        var cursor = wayland.Cursor{};
        self.shm_pool = self.ids.new();
        cursor = wayland.Cursor{};
        cursor.writeU32(self.shm_pool);
        cursor.writeI32(@intCast(self.shm_buf.pixels.len));
        try self.conn.sendFd(self.ids.shm.?, 0, cursor.slice(), self.shm_buf.fd);
        self.buffer = self.ids.new();
        cursor = wayland.Cursor{};
        cursor.writeU32(self.buffer);
        cursor.writeI32(0);
        cursor.writeI32(@intCast(self.width));
        cursor.writeI32(@intCast(self.height));
        cursor.writeI32(@intCast(self.shm_buf.stride));
        cursor.writeU32(0); // WL_SHM_FORMAT_ARGB8888
        try self.conn.send(self.shm_pool, 0, cursor.slice());
    }

    pub fn deinit(self: *Runtime) void {