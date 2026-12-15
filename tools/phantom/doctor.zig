//! `phantom doctor`: is this machine able to run phantom apps?
//! Checks zig, the Wayland session, the dlopen'd runtime libs, a Vulkan
//! instance with at least one physical device, and a usable font.
//! Exit 0 only when every hard check passes.
const std = @import("std");
const util = @import("util.zig");

extern "c" fn dlopen(path: [*:0]const u8, mode: c_int) ?*anyopaque;
extern "c" fn dlclose(handle: ?*anyopaque) c_int;
extern "c" fn dlsym(handle: ?*anyopaque, name: [*:0]const u8) ?*anyopaque;
const RTLD_NOW: c_int = 2;

// Minimal Vulkan handles for instance creation + enumeration (v1.0 structs).
const VkApplicationInfo = extern struct {
    sType: i32,
    pNext: ?*const anyopaque,
    pApplicationName: [*c]const u8,
    applicationVersion: u32,
    pEngineName: [*c]const u8,
    engineVersion: u32,
    apiVersion: u32,
};
const VkInstanceCreateInfo = extern struct {
    sType: i32,
    pNext: ?*const anyopaque,
    flags: u32,
    pApplicationInfo: ?*const anyopaque,
    enabledLayerCount: u32,
    ppEnabledLayerNames: ?*const anyopaque,
    enabledExtensionCount: u32,
    ppEnabledExtensionNames: ?*const anyopaque,
};
const VkExtensionProperties = extern struct {
    extensionName: [256]u8,
    specVersion: u32,
};
const VK_SUCCESS: i32 = 0;
const VK_STRUCTURE_TYPE_APPLICATION_INFO: i32 = 0;
const VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO: i32 = 1;

const vkCreateInstanceFn = *const fn (info: ?*const anyopaque, alloc: ?*const anyopaque, out: *?*anyopaque) callconv(.c) i32;
const vkEnumerateInstanceExtensionPropertiesFn = *const fn (layer: ?[*:0]const u8, count: *u32, props: ?[*]VkExtensionProperties) callconv(.c) i32;
const vkEnumeratePhysicalDevicesFn = *const fn (instance: ?*anyopaque, count: *u32, devices: ?[*]?*anyopaque) callconv(.c) i32;
const vkDestroyInstanceFn = *const fn (instance: ?*anyopaque, alloc: ?*const anyopaque) callconv(.c) void;

pub const Status = enum { ok, warn, fail };

pub const Entry = struct {
    status: Status = .ok,
    message: [256]u8 = undefined,
    len: usize = 0,

    pub fn text(self: *const Entry) []const u8 {
        return self.message[0..self.len];
    }
};

/// Collected doctor results. Checks record entries instead of printing
/// directly, so the same run renders as the human text report or as
/// `--json` for scripts. `hard_failures`/`warnings` are maintained by
/// `add`, so every recorded fail/warn is counted exactly once.
pub const Report = struct {
    entries: [16]Entry = undefined,
    len: usize = 0,
    hard_failures: u32 = 0,
    warnings: u32 = 0,

    pub fn add(self: *Report, status: Status, comptime fmt: []const u8, args: anytype) void {
        switch (status) {
            .fail => self.hard_failures += 1,
            .warn => self.warnings += 1,
            .ok => {},
        }
        if (self.len >= self.entries.len) return;
        const full = std.fmt.allocPrint(std.heap.page_allocator, fmt, args) catch return;
        defer std.heap.page_allocator.free(full);
        const e = &self.entries[self.len];
        self.len += 1;
        e.status = status;
        e.len = @min(full.len, e.message.len);
        @memcpy(e.message[0..e.len], full[0..e.len]);
    }

    pub fn ok(self: *const Report) bool {
        return self.hard_failures == 0;
    }
};

pub const doctor_usage =
    \\phantom doctor [--json]
    \\
    \\  Check zig, the Wayland session, runtime libraries, Vulkan and fonts.
    \\  Exit 0 only when every hard check passes.
    \\
    \\    --json      machine-readable JSON on stdout (same exit code)
    \\
;

pub fn run(alloc: std.mem.Allocator, argv: []const []const u8) !u8 {
    var json = false;
    for (argv) |a| {
        if (std.mem.eql(u8, a, "--json")) {
            json = true;
        } else if (std.mem.eql(u8, a, "--help") or std.mem.eql(u8, a, "-h")) {
            std.debug.print("{s}", .{doctor_usage});
            return 0;
        } else {
            std.debug.print("phantom doctor: unknown option {s}\n{s}", .{ a, doctor_usage });
            return 2;
        }
    }

    var rep = Report{};

    // 1. zig
    var zig_buf: [512]u8 = undefined;
    if (util.findZig(&zig_buf)) |z| {
        const out = util.runCapture(alloc, z, &.{"version"}, 4096) catch "";
        const v = std.mem.trim(u8, out, " \r\n");
        if (std.mem.startsWith(u8, v, "0.17.")) {
            rep.add(.ok, "zig {s}", .{v});
        } else {
            rep.add(.warn, "zig {s} (phantom is built and tested against 0.17.x)", .{v});
        }
    } else {
        rep.add(.fail, "zig not found on PATH (or in $ZIG)", .{});
    }

    // 2. Wayland session
    const display = util.env("WAYLAND_DISPLAY") orelse "wayland-0";
    const runtime_dir = util.env("XDG_RUNTIME_DIR") orelse "/run/user"; // best effort
    const session_type = util.env("XDG_SESSION_TYPE") orelse "?";
    var sock_buf: [4096]u8 = undefined;
    const sock = if (std.mem.startsWith(u8, display, "/")) display else std.fmt.bufPrint(&sock_buf, "{s}/{s}", .{ runtime_dir, display }) catch "";
    if (util.exists(sock) or session_type.len > 0 and std.mem.eql(u8, session_type, "wayland")) {
        rep.add(.ok, "wayland session (WAYLAND_DISPLAY={s}, XDG_SESSION_TYPE={s})", .{ display, session_type });
    } else {
        rep.add(.fail, "no Wayland session (WAYLAND_DISPLAY={s}, socket {s} missing)", .{ display, sock });
    }

    // 3. dlopen'd runtime libraries (same sonames the framework probes)
    checkLibs(&rep, &.{
        "libwayland-client.so.0",
        "/usr/lib/libwayland-client.so.0",
        "libwayland-client.so",
    }, "libwayland-client", true);
    checkLibs(&rep, &.{"libxkbcommon.so.0"}, "libxkbcommon", false);

    // 4. Vulkan: instance + at least one physical device
    checkVulkan(&rep);

    // 5. A font phantom apps can use
    const font_candidates = [_][]const u8{
        "/usr/share/fonts/TTF/JetBrainsMonoNerdFontMono-Regular.ttf",
        "/usr/share/fonts/TTF/JetBrainsMono-Regular.ttf",
        "/usr/share/fonts/liberation/LiberationSans-Regular.ttf",
        "/usr/share/fonts/TTF/DejaVuSans.ttf",
        "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
        "/usr/share/fonts/TTF/LiberationMono-Regular.ttf",
    };
    var font_ok = false;
    for (font_candidates) |f| {
        if (util.exists(f)) {
            font_ok = true;
            break;
        }
    }
    if (font_ok) {
        rep.add(.ok, "font found", .{});
    } else {
        rep.add(.warn, "no optional system font found; the built-in Instrument Sans font requires no installation", .{});
    }

    if (json) {
        const out = try renderJson(alloc, &rep);
        defer alloc.free(out);
        writeStdout(out) catch return 1;
        return if (rep.ok()) 0 else 1;
    }

    std.debug.print("phantom doctor: is this machine ready for phantom apps?\n\n", .{});
    for (rep.entries[0..rep.len]) |*e| {
        const mark = switch (e.status) {
            .ok => "✓",
            .warn => "!",
            .fail => "✗",
        };
        std.debug.print("  {s} {s}\n", .{ mark, e.text() });
    }
    std.debug.print("\n", .{});
    if (rep.ok()) {
        std.debug.print("phantom doctor: OK. This machine can build and run phantom apps.\n", .{});
        return 0;
    }
    std.debug.print("phantom doctor: {d} hard problem(s) ({d} warning(s)):\n", .{ rep.hard_failures, rep.warnings });
    std.debug.print("hints:\n", .{});
    std.debug.print("  arch:    pacman -S vulkan-icd-loader vulkan-swrast  # software ICD (llvmpipe)\n", .{});
    std.debug.print("           pacman -S vulkan-radeon / vulkan-intel / nvidia-utils   # your driver\n", .{});
    std.debug.print("  debian:  apt install libvulkan1 mesa-vulkan-drivers\n", .{});
    std.debug.print("  wayland: any Wayland compositor (GNOME, KDE, wlroots-based); no X11 needed\n", .{});
    return 1;
}

/// Machine-readable form of a report:
/// `{"ok":bool,"hard_failures":n,"warnings":m,"checks":[{"status":..,"message":..},..]}`
/// with a trailing newline. Caller owns the returned slice.
pub fn renderJson(alloc: std.mem.Allocator, rep: *const Report) ![]u8 {
    var out = std.ArrayList(u8).empty;
    errdefer out.deinit(alloc);
    try out.appendSlice(alloc, "{\"ok\":");
    try out.appendSlice(alloc, if (rep.ok()) "true" else "false");
    try out.appendSlice(alloc, ",\"hard_failures\":");
    try appendJsonUint(&out, alloc, rep.hard_failures);
    try out.appendSlice(alloc, ",\"warnings\":");
    try appendJsonUint(&out, alloc, rep.warnings);
    try out.appendSlice(alloc, ",\"checks\":[");
    for (rep.entries[0..rep.len], 0..) |*e, i| {
        if (i > 0) try out.append(alloc, ',');
        try out.appendSlice(alloc, "{\"status\":\"");
        try out.appendSlice(alloc, @tagName(e.status));
        try out.appendSlice(alloc, "\",\"message\":");
        try appendJsonString(&out, alloc, e.text());
        try out.append(alloc, '}');
    }
    try out.appendSlice(alloc, "]}\n");
    return out.toOwnedSlice(alloc);
}

fn appendJsonUint(out: *std.ArrayList(u8), alloc: std.mem.Allocator, v: u32) !void {
    var buf: [16]u8 = undefined;
    const s = try std.fmt.bufPrint(&buf, "{d}", .{v});
    try out.appendSlice(alloc, s);
}

fn appendJsonString(out: *std.ArrayList(u8), alloc: std.mem.Allocator, s: []const u8) !void {
    try out.append(alloc, '"');
    for (s) |c| {
        switch (c) {
            '"' => try out.appendSlice(alloc, "\\\""),
            '\\' => try out.appendSlice(alloc, "\\\\"),
            '\n' => try out.appendSlice(alloc, "\\n"),
            '\r' => try out.appendSlice(alloc, "\\r"),
            '\t' => try out.appendSlice(alloc, "\\t"),
            0x00...0x08, 0x0B, 0x0C, 0x0E...0x1F => {
                var buf: [8]u8 = undefined;
                const esc = try std.fmt.bufPrint(&buf, "\\u{x:0>4}", .{c});
                try out.appendSlice(alloc, esc);
            },
            else => try out.append(alloc, c),
        }
    }
    try out.append(alloc, '"');
}

fn writeStdout(bytes: []const u8) !void {
    var off: usize = 0;
    while (off < bytes.len) {
        const n = std.os.linux.write(std.posix.STDOUT_FILENO, bytes[off..].ptr, bytes.len - off);
        if (std.posix.errno(n) != .SUCCESS) return error.WriteFailed;
        if (n == 0) return error.WriteFailed;
        off += @intCast(n);
    }
}

/// Try candidate sonames in order; report once for the logical library.
fn checkLibs(rep: *Report, candidates: []const []const u8, label: []const u8, hard: bool) void {
    for (candidates) |name| {
        var buf: [256]u8 = undefined;
        if (name.len >= buf.len) continue;
        @memcpy(buf[0..name.len], name);
        buf[name.len] = 0;
        const z: [*:0]const u8 = @ptrCast(&buf);
        const h = dlopen(z, RTLD_NOW);
        if (h) |handle| {
            _ = dlclose(handle);
            rep.add(.ok, "{s}", .{label});
            return;
        }
    }
    if (hard) {
        rep.add(.fail, "{s} not loadable (tried {s})", .{ label, joinHint(candidates) });
    } else {
        rep.add(.warn, "{s} not loadable", .{label});
    }
}

fn joinHint(candidates: []const []const u8) []const u8 {
    return if (candidates.len == 0) "" else candidates[0];
}

fn checkVulkan(rep: *Report) void {
    const h = dlopen("libvulkan.so.1", RTLD_NOW) orelse {
        rep.add(.fail, "libvulkan.so.1 not loadable (install your driver's Vulkan support)", .{});
        return;
    };
    defer _ = dlclose(h);

    const createInstance: ?vkCreateInstanceFn = @ptrCast(dlsym(h, "vkCreateInstance"));
    const enumExt: ?vkEnumerateInstanceExtensionPropertiesFn = @ptrCast(dlsym(h, "vkEnumerateInstanceExtensionProperties"));
    const enumPhys: ?vkEnumeratePhysicalDevicesFn = @ptrCast(dlsym(h, "vkEnumeratePhysicalDevices"));
    const destroyInstance: ?vkDestroyInstanceFn = @ptrCast(dlsym(h, "vkDestroyInstance"));
    if (createInstance == null or enumExt == null or enumPhys == null or destroyInstance == null) {
        rep.add(.fail, "libvulkan.so.1 loads but is missing core symbols (ancient loader?)", .{});
        return;
    }

    const app_name: [*c]const u8 = "phantom-doctor";
    const app = VkApplicationInfo{
        .sType = VK_STRUCTURE_TYPE_APPLICATION_INFO,
        .pNext = null,
        .pApplicationName = app_name,
        .applicationVersion = 0x00010000,
        .pEngineName = "phantom",
        .engineVersion = 0x00010000,
        .apiVersion = 0x00400000, // Vulkan 1.0
    };
    // Instance creation works with zero extensions; we only inspect what's there.
    const ci = VkInstanceCreateInfo{
        .sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,
        .pNext = null,
        .flags = 0,
        .pApplicationInfo = &app,
        .enabledLayerCount = 0,
        .ppEnabledLayerNames = null,
        .enabledExtensionCount = 0,
        .ppEnabledExtensionNames = null,
    };
    var instance: ?*anyopaque = null;
    const rc = createInstance.?(&ci, null, &instance);
    if (rc != VK_SUCCESS) {
        rep.add(.fail, "vkCreateInstance failed (rc={d}): loader present but broken?", .{rc});
        return;
    }
    defer destroyInstance.?(instance, null);

    // Instance extensions worth having (best-effort enable when present).
    var ext_count: u32 = 0;
    _ = enumExt.?(null, &ext_count, null);
    const ext_props = std.heap.page_allocator.alloc(VkExtensionProperties, ext_count) catch {
        rep.add(.warn, "out of memory enumerating extensions", .{});
        return;
    };
    defer std.heap.page_allocator.free(ext_props);
    var got: u32 = ext_count;
    var wayland_surface = false;
    if (enumExt.?(null, &got, ext_props.ptr) == VK_SUCCESS) {
        var i: u32 = 0;
        while (i < got) : (i += 1) {
            const nm = std.mem.span(@as([*:0]const u8, @ptrCast(&ext_props[i].extensionName)));
            if (std.mem.eql(u8, nm, "VK_KHR_wayland_surface")) wayland_surface = true;
        }
    }

    var dev_count: u32 = 0;
    if (enumPhys.?(instance, &dev_count, null) != VK_SUCCESS or dev_count == 0) {
        rep.add(.fail, "no Vulkan physical devices (no driver for your GPU; try the software ICD: vulkan-swrast / mesa-vulkan-drivers)", .{});
        return;
    }

    if (wayland_surface) {
        rep.add(.ok, "vulkan: {d} device(s), VK_KHR_wayland_surface present (WSI path; wl_shm fallback also available)", .{dev_count});
    } else {
        rep.add(.warn, "vulkan: {d} device(s), but VK_KHR_wayland_surface missing: WSI present unavailable; phantom falls back to software-shm (slower)", .{dev_count});
    }
}

test "doctor json renders counts, statuses and messages" {
    var rep = Report{};
    rep.add(.ok, "zig {s}", .{"0.17.1"});
    rep.add(.warn, "zig {s} (old)", .{"0.16.0"});
    rep.add(.fail, "zig not found on PATH (or in $ZIG)", .{});
    try std.testing.expectEqual(@as(u32, 1), rep.hard_failures);
    try std.testing.expectEqual(@as(u32, 1), rep.warnings);
    try std.testing.expect(!rep.ok());
    const out = try renderJson(std.testing.allocator, &rep);
    defer std.testing.allocator.free(out);
    try std.testing.expectEqualStrings(
        "{\"ok\":false,\"hard_failures\":1,\"warnings\":1,\"checks\":[" ++
            "{\"status\":\"ok\",\"message\":\"zig 0.17.1\"}," ++
            "{\"status\":\"warn\",\"message\":\"zig 0.16.0 (old)\"}," ++
            "{\"status\":\"fail\",\"message\":\"zig not found on PATH (or in $ZIG)\"}" ++
            "]}\n",
        out,
    );
    std.debug.print("DOCTOR_JSON_OK\n", .{});
}

test "doctor json escapes quotes, backslashes and control bytes" {
    var rep = Report{};
    rep.add(.ok, "say \"hi\" \\ path\t{s}", .{"a\x01b"});
    const out = try renderJson(std.testing.allocator, &rep);
    defer std.testing.allocator.free(out);
    try std.testing.expectEqualStrings(
        "{\"ok\":true,\"hard_failures\":0,\"warnings\":0,\"checks\":[" ++
            "{\"status\":\"ok\",\"message\":\"say \\\"hi\\\" \\\\ path\\ta\\u0001b\"}" ++
            "]}\n",
        out,
    );
    std.debug.print("DOCTOR_JSON_ESCAPE_OK\n", .{});
}

test "doctor json empty report is ok with no checks" {
    const rep = Report{};
    const out = try renderJson(std.testing.allocator, &rep);
    defer std.testing.allocator.free(out);
    try std.testing.expectEqualStrings("{\"ok\":true,\"hard_failures\":0,\"warnings\":0,\"checks\":[]}\n", out);
    std.debug.print("DOCTOR_JSON_EMPTY_OK\n", .{});
}
