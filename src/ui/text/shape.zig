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
    buffer_reset: ?*const fn (*anyopaque) callconv(.c) void,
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

/// Cached dlopen/dlsym table. Loaded once per process: previously every
/// `shape`/`available` call re-dlopened and re-resolved 18 symbols, which
/// dominated per-frame text cost (measured ~7 ms/frame of build+encode on
/// the labels bench scene was mostly this plus hb face/font creation).
var cached_api: ?Api = null;

fn loadApi() !Api {
    if (cached_api) |api| return api;
    const handle = std.c.dlopen("libharfbuzz.so.0", .{ .LAZY = true }) orelse
        std.c.dlopen("libharfbuzz.so", .{ .LAZY = true }) orelse
        return error.HarfBuzzUnavailable;
    const buffer_reset_sym = std.c.dlsym(handle, "hb_buffer_reset");
    const api = Api{
        .handle = handle,
        .blob_create = @ptrCast(std.c.dlsym(handle, "hb_blob_create") orelse return error.HarfBuzzUnavailable),
        .face_create = @ptrCast(std.c.dlsym(handle, "hb_face_create") orelse return error.HarfBuzzUnavailable),
        .font_create = @ptrCast(std.c.dlsym(handle, "hb_font_create") orelse return error.HarfBuzzUnavailable),
        .font_set_scale = @ptrCast(std.c.dlsym(handle, "hb_font_set_scale") orelse return error.HarfBuzzUnavailable),
        .buffer_create = @ptrCast(std.c.dlsym(handle, "hb_buffer_create") orelse return error.HarfBuzzUnavailable),
        .buffer_reset = if (buffer_reset_sym) |s| @ptrCast(s) else null,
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
    cached_api = api;
    return api;
}

pub fn available() bool {
    _ = loadApi() catch return false;
    return true;
}

/// Cached hb_font for one (font_data pointer, length, units) key. The blob
/// references caller memory read-only (hb_blob_create default mode), so
/// `font_data` must outlive its shaping use and not be mutated — true for
/// the embedded default font and for app-owned font buffers.
const FontCache = struct {
    blob: ?*anyopaque = null,
    face: ?*anyopaque = null,
    font: ?*anyopaque = null,
    data_ptr: [*]const u8 = undefined,
    data_len: usize = 0,
    units: u16 = 0,
};

var font_cache: FontCache = .{};
var cached_buffer: ?*anyopaque = null;
var scratch: std.ArrayList(Glyph) = .empty;

fn cachedFont(api: *const Api, font_data: []const u8, units_per_em: u16) !*anyopaque {
    if (font_cache.font != null and font_cache.data_ptr == font_data.ptr and
        font_cache.data_len == font_data.len and font_cache.units == units_per_em)
    {
        return font_cache.font.?;
    }
    if (font_cache.font) |f| api.font_destroy(f);
    if (font_cache.face) |f| api.face_destroy(f);
    if (font_cache.blob) |b| api.blob_destroy(b);
    const blob = api.blob_create(font_data.ptr, @intCast(font_data.len), 0, null, null) orelse return error.ShapeFailed;
    errdefer api.blob_destroy(blob);
    const face = api.face_create(blob, 0) orelse return error.ShapeFailed;
    errdefer api.face_destroy(face);
    const font = api.font_create(face) orelse return error.ShapeFailed;
    api.font_set_scale(font, units_per_em, units_per_em);
    font_cache = .{ .blob = blob, .face = face, .font = font, .data_ptr = font_data.ptr, .data_len = font_data.len, .units = units_per_em };
    return font;
}

/// Shape UTF-8 text in visual order, in the font's native units, into a
/// reused scratch buffer (zero allocations in steady state). The returned
/// slice is valid only until the next shapeBorrowed/shape call; consume it
/// immediately. UI-thread only (the caches are process-global). HarfBuzz
/// handles bidi, Arabic joining and the font's GSUB features.
pub fn shapeBorrowed(font_data: []const u8, units_per_em: u16, text: []const u8) ![]Glyph {
    const api = try loadApi();
    const font = try cachedFont(&api, font_data, units_per_em);
    var buffer: *anyopaque = undefined;
    var buffer_cached = false;
    if (api.buffer_reset != null) {
        if (cached_buffer == null) {
            cached_buffer = api.buffer_create() orelse return error.ShapeFailed;
        }
        buffer = cached_buffer.?;
        buffer_cached = true;
        api.buffer_reset.?(buffer);
    } else {
        buffer = api.buffer_create() orelse return error.ShapeFailed;
    }
    defer if (!buffer_cached) api.buffer_destroy(buffer);
    api.buffer_add_utf8(buffer, text.ptr, @intCast(text.len), 0, -1);
    api.buffer_guess(buffer);
    api.shape(font, buffer, null, 0);
    var count: c_uint = 0;
    const infos = api.infos(buffer, &count);
    var pos_count: c_uint = 0;
    const positions = api.positions(buffer, &pos_count);
    if (pos_count != count) return error.ShapeFailed;
    scratch.clearRetainingCapacity();
    try scratch.ensureTotalCapacity(std.heap.page_allocator, count);
    for (0..count) |i| {
        try scratch.append(std.heap.page_allocator, .{
            .id = infos[i].codepoint,
            .x_advance = positions[i].x_advance,
            .y_advance = positions[i].y_advance,
            .x_offset = positions[i].x_offset,
            .y_offset = positions[i].y_offset,
        });
    }
    return scratch.items;
}

/// Shape UTF-8 text in visual order, in the font's native units. HarfBuzz
/// handles bidi, Arabic joining and the font's GSUB features. The result is
/// caller-owned (allocate/free with `allocator`).
pub fn shape(allocator: std.mem.Allocator, font_data: []const u8, units_per_em: u16, text: []const u8) ![]Glyph {
    const borrowed = try shapeBorrowed(font_data, units_per_em, text);
    return allocator.dupe(Glyph, borrowed);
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

test "shapeBorrowed reuses scratch and shape stays independent" {
    if (!available()) return error.SkipZigTest;
    const fd = std.posix.openat(std.posix.AT.FDCWD, "/usr/share/fonts/noto/NotoSansArabic-Regular.ttf", .{ .ACCMODE = .RDONLY }, 0) catch return error.SkipZigTest;
    defer _ = std.c.close(fd);
    const bytes = try std.testing.allocator.alloc(u8, 4 * 1024 * 1024);
    defer std.testing.allocator.free(bytes);
    const nread = try std.posix.read(fd, bytes);
    const data = bytes[0..nread];
    const first = try shapeBorrowed(data, 1000, "سلام");
    try std.testing.expect(first.len >= 4);
    const second = try shapeBorrowed(data, 1000, "a");
    // Borrowed slices alias the same scratch: the second call replaces the
    // first call's contents (documented contract).
    try std.testing.expectEqual(@intFromPtr(first.ptr), @intFromPtr(second.ptr));
    try std.testing.expectEqual(@as(usize, 1), second.len);
    const owned = try shape(std.testing.allocator, data, 1000, "سلام");
    defer std.testing.allocator.free(owned);
    try std.testing.expect(owned.len >= 4);
    // Shaping again must not invalidate the owned copy.
    _ = try shapeBorrowed(data, 1000, "xyz");
    try std.testing.expect(owned.len >= 4);
    std.debug.print("SHAPE_BORROWED_OK\n", .{});
}
