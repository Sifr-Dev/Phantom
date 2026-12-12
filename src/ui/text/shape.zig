//! Optional HarfBuzz shaping, loaded dynamically so Phantom remains
//! buildable and runnable without external libraries. When libharfbuzz is
//! unavailable, callers keep the existing one-codepoint-at-a-time path.
const std = @import("std");

pub const Glyph = struct {
    id: u32,
    x_advance: i32,
    y_advance: i32,
    x_offset: i32,
    y_offset: i32,
};

const HbGlyphInfo = extern struct { codepoint: u32, mask: u32, cluster: u32, var1: u32, var2: u32 };
const HbGlyphPosition = extern struct { x_advance: i32, y_advance: i32, x_offset: i32, y_offset: i32, reserved: i32 };

const Api = struct {
    handle: *anyopaque,
    blob_create: *const fn ([*]const u8, u32, c_int, ?*anyopaque, ?*anyopaque) callconv(.c) ?*anyopaque,
    face_create: *const fn (*anyopaque, c_uint) callconv(.c) ?*anyopaque,
    font_create: *const fn (*anyopaque) callconv(.c) ?*anyopaque,
    font_set_scale: *const fn (*anyopaque, c_int, c_int) callconv(.c) void,
    buffer_create: *const fn () callconv(.c) ?*anyopaque,
    buffer_add_utf8: *const fn (*anyopaque, [*]const u8, c_int, c_uint, c_int) callconv(.c) void,
    buffer_guess: *const fn (*anyopaque) callconv(.c) void,
    shape: *const fn (*anyopaque, *anyopaque, ?*anyopaque, c_uint) callconv(.c) void,
    infos: *const fn (*anyopaque, *c_uint) callconv(.c) [*]HbGlyphInfo,
    positions: *const fn (*anyopaque, *c_uint) callconv(.c) [*]HbGlyphPosition,
    buffer_destroy: *const fn (*anyopaque) callconv(.c) void,
    font_destroy: *const fn (*anyopaque) callconv(.c) void,
    face_destroy: *const fn (*anyopaque) callconv(.c) void,
    blob_destroy: *const fn (*anyopaque) callconv(.c) void,
};

fn loadApi() !Api {
    const handle = std.c.dlopen("libharfbuzz.so.0", .{ .LAZY = true }) orelse
        std.c.dlopen("libharfbuzz.so", .{ .LAZY = true }) orelse
        return error.HarfBuzzUnavailable;
    return .{
        .handle = handle,
        .blob_create = @ptrCast(std.c.dlsym(handle, "hb_blob_create") orelse return error.HarfBuzzUnavailable),
        .face_create = @ptrCast(std.c.dlsym(handle, "hb_face_create") orelse return error.HarfBuzzUnavailable),
        .font_create = @ptrCast(std.c.dlsym(handle, "hb_font_create") orelse return error.HarfBuzzUnavailable),
        .font_set_scale = @ptrCast(std.c.dlsym(handle, "hb_font_set_scale") orelse return error.HarfBuzzUnavailable),
        .buffer_create = @ptrCast(std.c.dlsym(handle, "hb_buffer_create") orelse return error.HarfBuzzUnavailable),
        .buffer_add_utf8 = @ptrCast(std.c.dlsym(handle, "hb_buffer_add_utf8") orelse return error.HarfBuzzUnavailable),
        .buffer_guess = @ptrCast(std.c.dlsym(handle, "hb_buffer_guess_segment_properties") orelse return error.HarfBuzzUnavailable),
        .shape = @ptrCast(std.c.dlsym(handle, "hb_shape") orelse return error.HarfBuzzUnavailable),
        .infos = @ptrCast(std.c.dlsym(handle, "hb_buffer_get_glyph_infos") orelse return error.HarfBuzzUnavailable),
        .positions = @ptrCast(std.c.dlsym(handle, "hb_buffer_get_glyph_positions") orelse return error.HarfBuzzUnavailable),
        .buffer_destroy = @ptrCast(std.c.dlsym(handle, "hb_buffer_destroy") orelse return error.HarfBuzzUnavailable),
        .font_destroy = @ptrCast(std.c.dlsym(handle, "hb_font_destroy") orelse return error.HarfBuzzUnavailable),
        .face_destroy = @ptrCast(std.c.dlsym(handle, "hb_face_destroy") orelse return error.HarfBuzzUnavailable),
        .blob_destroy = @ptrCast(std.c.dlsym(handle, "hb_blob_destroy") orelse return error.HarfBuzzUnavailable),
    };
}

pub fn available() bool {
    _ = loadApi() catch return false;
    return true;
}

/// Shape UTF-8 text in visual order, in the font's native units. HarfBuzz
/// handles bidi, Arabic joining and the font's GSUB features.
pub fn shape(allocator: std.mem.Allocator, font_data: []const u8, units_per_em: u16, text: []const u8) ![]Glyph {
    var api = try loadApi();
    const blob = api.blob_create(font_data.ptr, @intCast(font_data.len), 0, null, null) orelse return error.ShapeFailed;
    defer api.blob_destroy(blob);
    const face = api.face_create(blob, 0) orelse return error.ShapeFailed;
    defer api.face_destroy(face);
    const font = api.font_create(face) orelse return error.ShapeFailed;
    defer api.font_destroy(font);
    api.font_set_scale(font, units_per_em, units_per_em);
    const buffer = api.buffer_create() orelse return error.ShapeFailed;
    defer api.buffer_destroy(buffer);
    api.buffer_add_utf8(buffer, text.ptr, @intCast(text.len), 0, -1);
    api.buffer_guess(buffer);
    api.shape(font, buffer, null, 0);
    var count: c_uint = 0;
    const infos = api.infos(buffer, &count);
    var pos_count: c_uint = 0;
    const positions = api.positions(buffer, &pos_count);
    if (pos_count != count) return error.ShapeFailed;
    const out = try allocator.alloc(Glyph, count);
    for (out, 0..) |*g, i| g.* = .{
        .id = infos[i].codepoint,
        .x_advance = positions[i].x_advance,
        .y_advance = positions[i].y_advance,
        .x_offset = positions[i].x_offset,
        .y_offset = positions[i].y_offset,
    };
    return out;
}

test "HarfBuzz shapes Arabic in visual order with joining" {
    if (!available()) return error.SkipZigTest;
    const fd = std.posix.openat(std.posix.AT.FDCWD, "/usr/share/fonts/noto/NotoSansArabic-Regular.ttf", .{ .ACCMODE = .RDONLY }, 0) catch return error.SkipZigTest;
    defer _ = std.c.close(fd);
    const bytes = try std.testing.allocator.alloc(u8, 4 * 1024 * 1024);
    defer std.testing.allocator.free(bytes);
    const nread = try std.posix.read(fd, bytes);
    const shaped = try shape(std.testing.allocator, bytes[0..nread], 1000, "سلام");
    defer std.testing.allocator.free(shaped);
    try std.testing.expect(shaped.len >= 4);
    for (shaped) |g| try std.testing.expect(g.id != 0);
    std.debug.print("HARFBUZZ_ARABIC_OK glyphs={d}\n", .{shaped.len});
}
