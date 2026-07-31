//! `phantom new <name>` — scaffold a runnable app that consumes Phantom as a
//! build-time package dependency.
//!
//! Two dependency forms are supported, and the caller must pick one:
//!
//!   --path <checkout>          development, a local Phantom checkout
//!   --url <url> --hash <hash>  release, a pinned archive (zig fetch --save)
//!
//! Nothing is guessed: the tool never looks for an installed Phantom, a
//! sibling checkout or an environment variable pointing at a framework tree.
//! The generated app is a standalone binary once built.
const std = @import("std");
const util = @import("util.zig");

const usage =
    \\phantom new <name> [--path CHECKOUT | --url URL --hash HASH]
    \\
    \\  Creates ./<name>/ as a Phantom app: build.zig, build.zig.zon,
    \\  src/main.zig (a running window — Esc quits), README, .gitignore.
    \\
    \\  --path CHECKOUT          depend on a local Phantom checkout (development)
    \\  --url URL --hash HASH    depend on a pinned Phantom archive (release)
    \\
    \\  For the release form, resolve the hash once with:
    \\    zig fetch --save <url>
    \\  and copy the value from the generated build.zig.zon.
    \\
;

const Dep = union(enum) {
    path: []const u8,
    archive: struct { url: []const u8, hash: []const u8 },
};

pub fn run(alloc: std.mem.Allocator, argv: []const []const u8) !u8 {
    if (argv.len < 1) {
        std.debug.print("{s}", .{usage});
        return 2;
    }
    var name: ?[]const u8 = null;
    var path_arg: ?[]const u8 = null;
    var url_arg: ?[]const u8 = null;
    var hash_arg: ?[]const u8 = null;
    var i: usize = 0;
    while (i < argv.len) : (i += 1) {
        const a = argv[i];
        if (std.mem.eql(u8, a, "--path")) {
            if (i + 1 >= argv.len) {
                std.debug.print("phantom new: --path needs a checkout path\n", .{});
                return 2;
            }
            path_arg = argv[i + 1];
            i += 1;
        } else if (std.mem.eql(u8, a, "--url")) {
            if (i + 1 >= argv.len) {
                std.debug.print("phantom new: --url needs an archive URL\n", .{});
                return 2;
            }
            url_arg = argv[i + 1];
            i += 1;
        } else if (std.mem.eql(u8, a, "--hash")) {
            if (i + 1 >= argv.len) {
                std.debug.print("phantom new: --hash needs a package hash\n", .{});
                return 2;
            }
            hash_arg = argv[i + 1];
            i += 1;
        } else if (std.mem.startsWith(u8, a, "--")) {
            std.debug.print("phantom new: unknown option {s}\n{s}", .{ a, usage });
            return 2;
        } else if (name == null) {
            name = a;
        } else {
            std.debug.print("phantom new: unexpected argument {s}\n", .{a});
            return 2;
        }
    }
    const n = name orelse {
        std.debug.print("{s}", .{usage});
        return 2;
    };
    if (!validName(n)) {
        std.debug.print("phantom new: '{s}' is not a valid name (letters, digits, '-' and '_', 1-64 chars)\n", .{n});
        return 2;
    }

    const dep: Dep = blk: {
        if (path_arg != null and url_arg != null) {
            std.debug.print("{s}", .{usage});
            return 2;
        }
        if (path_arg) |p| break :blk .{ .path = p };
        if (url_arg) |u| {
            const h = hash_arg orelse {
                std.debug.print("phantom new: --url also needs --hash (zig fetch --save <url> prints it)\n", .{});
                return 2;
            };
            break :blk .{ .archive = .{ .url = u, .hash = h } };
        }
        std.debug.print("phantom new: choose a dependency form\n\n{s}", .{usage});
        return 2;
    };

    if (util.exists(n)) {
        std.debug.print("phantom new: '{s}' already exists\n", .{n});
        return 1;
    }

    var cwd_buf: [4096]u8 = undefined;
    const cwd_len = std.os.linux.getcwd(&cwd_buf, cwd_buf.len);
    if (std.posix.errno(cwd_len) != .SUCCESS) {
        std.debug.print("phantom new: cannot read cwd\n", .{});
        return 1;
    }
    const cwd: []const u8 = cwd_buf[0..cwd_len];
    const app_dir = try std.fs.path.join(alloc, &.{ cwd, n });
    defer alloc.free(app_dir);

    // The dependency entry: a local checkout is relativized against the app
    // directory (build.zig.zon paths resolve from the package root); an
    // archive URL is written verbatim with its hash.
    var dep_zon: []u8 = undefined;
    var source_note: []const u8 = "";
    switch (dep) {
        .path => |chosen| {
            const abs = if (std.fs.path.isAbsolute(chosen))
                try alloc.dupe(u8, chosen)
            else
                try std.fs.path.resolve(alloc, &.{ cwd, chosen });
            defer alloc.free(abs);
            if (!util.isDir(abs)) {
                std.debug.print("phantom new: no Phantom checkout at {s}\n", .{abs});
                return 1;
            }
            const rel = try std.fs.path.relativeAlloc(alloc, app_dir, null, app_dir, abs);
            dep_zon = try std.fmt.allocPrint(alloc, ".phantom = .{{ .path = \"{s}\" }},", .{rel});
            // rel stays alive through the final status message (page allocator,
            // process-lifetime); it must not be freed while source_note points
            // at it.
            source_note = rel;
        },
        .archive => |a| {
            dep_zon = try std.fmt.allocPrint(alloc, ".phantom = .{{ .url = \"{s}\", .hash = {s} }},", .{ a.url, a.hash });
            source_note = a.url;
        },
    }
    defer alloc.free(dep_zon);

    // Fingerprint: non-zero/non-0xffffffff id + CRC32(zon name), as zig does.
    var prng = std.Random.DefaultPrng.init(blk: {
        var ts: std.os.linux.timespec = undefined;
        _ = std.os.linux.clock_gettime(.REALTIME, &ts);
        break :blk (@as(u64, @intCast(ts.sec)) << 32) ^ @as(u64, @intCast(ts.nsec)) ^ (@as(u64, @intCast(std.c.getpid())) << 1);
    });
    const id = prng.random().intRangeLessThan(u32, 1, 0xffffffff);
    const zn = try alloc.dupe(u8, n);
    std.mem.replaceScalar(u8, zn, '-', '_');
    defer alloc.free(zn);
    const checksum = std.hash.Crc32.hash(zn);
    // zig's Fingerprint is a packed struct(u64) { id: u32, checksum: u32 } —
    // first field occupies the LOW bits: upper half = CRC32(name), lower = id.
    const fingerprint = (@as(u64, checksum) << 32) | @as(u64, id);

    const src_dir = try std.fs.path.join(alloc, &.{ n, "src" });
    defer alloc.free(src_dir);
    try util.makeDir(n);
    try util.makeDir(src_dir);

    const build_zig = try std.fmt.allocPrint(alloc,
        \\const std = @import("std");
        \\
        \\pub fn build(b: *std.Build) void {{
        \\    const target = b.standardTargetOptions(.{{}});
        \\    const optimize = b.standardOptimizeOption(.{{}});
        \\
        \\    // Phantom is a build-time dependency: this module is compiled into
        \\    // the app. The finished binary needs no Phantom installation.
        \\    const phantom = b.dependency("phantom", .{{ .target = target, .optimize = optimize }}).module("phantom");
        \\
        \\    const app_mod = b.createModule(.{{
        \\        .root_source_file = b.path("src/main.zig"),
        \\        .target = target,
        \\        .optimize = optimize,
        \\    }});
        \\    app_mod.link_libc = true;
        \\    app_mod.addImport("phantom", phantom);
        \\
        \\    const exe = b.addExecutable(.{{ .name = "{s}", .root_module = app_mod }});
        \\    b.installArtifact(exe);
        \\    const run = b.addRunArtifact(exe);
        \\    b.step("run", "Run {s}").dependOn(&run.step);
        \\}}
        \\
    , .{ n, n });
    defer alloc.free(build_zig);

    const fingerprint_hex = fingerprint;
    const build_zon = try std.fmt.allocPrint(alloc,
        \\.{{
        \\    .name = .{s},
        \\    .version = "0.1.0",
        \\    .fingerprint = 0x{x},
        \\    .minimum_zig_version = "0.17.1",
        \\    .dependencies = .{{
        \\        {s}
        \\    }},
        \\    .paths = .{{ "build.zig", "build.zig.zon", "src", "README.md" }},
        \\}}
        \\
    , .{ zn, fingerprint_hex, dep_zon });
    defer alloc.free(build_zon);

    const main_zig = try std.fmt.allocPrint(alloc,
        \\//! {s} — an app built on the Phantom framework.
        \\//! Esc quits; edit src/main.zig and rebuild with `zig build run`.
        \\const std = @import("std");
        \\const phantom = @import("phantom");
        \\
        \\pub const App = struct {{
        \\    frames: u64 = 0,
        \\
        \\    pub fn onEvent(self: *App, rt: *phantom.runtime.Runtime, ev: phantom.input.Event) void {{
        \\        _ = self;
        \\        switch (ev) {{
        \\            .key => |k| {{ if (k.pressed and k.key == .esc) rt.requestQuit(); }},
        \\            .close => rt.requestQuit(),
        \\            else => {{}},
        \\        }}
        \\    }}
        \\
        \\    pub fn onFrame(self: *App, rt: *phantom.runtime.Runtime) !void {{
        \\        const u = rt.ui() orelse return;
        \\        self.frames += 1;
        \\        try u.panel(.{{ .fixed = 460 }}, .{{ .fixed = 170 }}, 16, 12);
        \\        try u.label("{s}", phantom.ui.COLOR_TEXT);
        \\        var buf: [64]u8 = undefined;
        \\        const s = try std.fmt.bufPrint(&buf, "frame {{d}} — zero-install native window", .{{self.frames}});
        \\        try u.label(s, phantom.ui.COLOR_TEXT_DIM);
        \\        if (try u.button("Esc quits")) rt.requestQuit();
        \\        u.endPanel();
        \\    }}
        \\}};
        \\
        \\pub fn main(init: std.process.Init.Minimal) !void {{
        \\    _ = init;
        \\    var app = App{{}};
        \\    try phantom.runtime.run(App, &app);
        \\}}
        \\
    , .{ n, n });
    defer alloc.free(main_zig);

    const readme = try std.fmt.allocPrint(alloc,
        \\# {s}
        \\
        \\An app built with the [Phantom](https://github.com/Sifr-Dev/Phantom) framework.
        \\
        \\## Run it
        \\
        \\```sh
        \\zig build run
        \\```
        \\
        \\Requires Zig 0.17.1 and a Wayland session (XWayland not required).
        \\No Phantom runtime or installed font is required: the framework modules
        \\and the default font are compiled into the executable. Platform
        \\requirements are the system C loader, a Wayland session and its
        \\libraries, and a Vulkan ICD for GPU acceleration (software fallback:
        \\`PHANTOM_FORCE_SOFTWARE=1`).
        \\
        \\The `phantom` dependency is declared in `build.zig.zon`:
        \\`{s}`.
        \\
        \\## Standalone binary
        \\
        \\```sh
        \\zig build -Doptimize=ReleaseSafe
        \\ldd zig-out/bin/{s}          # libc, libm and the ELF loader only
        \\```
        \\
        \\Phantom is a build-time dependency. The binary carries the framework,
        \\the text engine and the font; nothing looks for a Phantom checkout.
        \\
    , .{ n, source_note, n });
    defer alloc.free(readme);

    const gitignore = ".zig-cache/\nzig-out/\n";

    const agents = try std.fmt.allocPrint(alloc,
        \\# Working on {s}
        \\
        \\- Build: `zig build` · run: `zig build run` · test: `zig build test`
        \\- The app imports `phantom` from the package dependency in build.zig.zon
        \\- PHANTOM_MAX_FRAMES=N runs N frames then exits (headless checks)
        \\- PHANTOM_DUMP_FRAME=/path.ppm dumps the frame (readback verification)
        \\- Never commit .zig-cache/ or zig-out/
        \\
    , .{n});
    defer alloc.free(agents);

    const files = .{
        .{ "build.zig", build_zig },
        .{ "build.zig.zon", build_zon },
        .{ "src/main.zig", main_zig },
        .{ "README.md", readme },
        .{ ".gitignore", gitignore },
        .{ "AGENTS.md", agents },
    };
    inline for (files) |f| {
        const p = try std.fs.path.join(alloc, &.{ n, f[0] });
        defer alloc.free(p);
        try util.writeFile(p, f[1]);
    }

    std.debug.print(
        \\created {s}/ — an app that already runs.
        \\
        \\  cd {s}
        \\  zig build run
        \\
        \\Phantom dependency: {s}
        \\
    , .{ n, n, source_note });
    return 0;
}

fn validName(n: []const u8) bool {
    if (n.len == 0 or n.len > 64) return false;
    for (n, 0..) |c, i| {
        const ok = (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '-' or c == '_';
        if (!ok) return false;
        if (i == 0 and (c == '-' or c == '_')) return false;
    }
    return true;
}
