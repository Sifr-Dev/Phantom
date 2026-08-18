const std = @import("std");

// The canonical consumer pattern. Phantom is a package dependency in
// build.zig.zon; its modules are compiled into this app. Nothing is looked up
// at runtime and no Phantom installation is required to build or run it.
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const phantom = b.dependency("phantom", .{ .target = target, .optimize = optimize }).module("phantom");

    const app_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    app_mod.link_libc = true;
    app_mod.addImport("phantom", phantom);

    const exe = b.addExecutable(.{ .name = "phantom-consumer", .root_module = app_mod });
    b.installArtifact(exe);

    const run = b.addRunArtifact(exe);
    run.setEnvironmentVariable("PHANTOM_MAX_FRAMES", "3");
    b.step("run", "Run the consumer app for three frames").dependOn(&run.step);
}
