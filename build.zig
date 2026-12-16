const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // ------------------------------------------------------------------
    // Public modules. These are what a consuming project gets through
    //     b.dependency("phantom", .{ .target = target, .optimize = optimize })
    //      .module("phantom")
    // Phantom is a build-time dependency: the module is compiled into the
    // consumer's binary. There is no Phantom runtime, service or installed
    // filesystem tree to find later.
    //
    // The modules are declared without a target/optimize so they inherit the
    // consumer's compilation settings (native, cross, Debug, ReleaseFast…).
    // ------------------------------------------------------------------
    const phantom_mod = b.addModule("phantom", .{
        .root_source_file = b.path("src/phantom.zig"),
    });
    phantom_mod.link_libc = true;
    phantom_mod.addAnonymousImport("resources", .{ .root_source_file = b.path("resources.zig") });

    const term_mod = b.addModule("phantom-term", .{
        .root_source_file = b.path("src/term_api.zig"),
    });
    term_mod.link_libc = true;
    term_mod.addAnonymousImport("resources", .{ .root_source_file = b.path("resources.zig") });

    const audio_mod = b.addModule("phantom-audio", .{
        .root_source_file = b.path("src/audio_api.zig"),
    });
    audio_mod.link_libc = true;

    // ------------------------------------------------------------------
    // Executables in this repository
    // ------------------------------------------------------------------
    const surface_mod = b.createModule(.{
        .root_source_file = b.path("src/surface.zig"),
        .target = target,
        .optimize = optimize,
    });
    surface_mod.link_libc = true;
    surface_mod.addAnonymousImport("resources", .{ .root_source_file = b.path("resources.zig") });
    const surface = b.addExecutable(.{ .name = "phantom-surface", .root_module = surface_mod });
    b.installArtifact(surface);

    const run_surface = b.addRunArtifact(surface);
    run_surface.step.dependOn(b.getInstallStep());
    b.step("run", "Run the Phantom surface proof (framebuffer + GPU UI slice)").dependOn(&run_surface.step);

    const hello_mod = b.createModule(.{
        .root_source_file = b.path("apps/hello.zig"),
        .target = target,
        .optimize = optimize,
    });
    hello_mod.link_libc = true;
    hello_mod.addImport("phantom", phantom_mod);
    const hello = b.addExecutable(.{
        .name = "phantom-hello",
        .root_module = hello_mod,
    });
    b.installArtifact(hello);

    // Bounded, compositor-aware smoke run. Never blocks waiting for input.
    const run_hello = b.addSystemCommand(&.{ "sh", "tools/run-hello.sh" });
    run_hello.addFileArg(hello.getEmittedBin());
    run_hello.step.dependOn(b.getInstallStep());
    b.step("run-hello", "Run the Phantom hello app for a bounded number of frames (Esc quits; skips without a compositor)").dependOn(&run_hello.step);

    // Phantom apps live in their own repositories and consume Phantom as a
    // pinned package dependency; this repo is the framework plus examples.

    // phantom-bench: hillclimb-style benchmark scenes (examples/bench).
    const bench_mod = b.createModule(.{
        .root_source_file = b.path("examples/bench/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    bench_mod.link_libc = true;
    bench_mod.addImport("phantom", phantom_mod);
    const bench = b.addExecutable(.{ .name = "phantom-bench", .root_module = bench_mod });
    b.installArtifact(bench);
    const run_bench = b.addRunArtifact(bench);
    run_bench.step.dependOn(b.getInstallStep());
    b.step("run-bench", "Run the Phantom benchmark (args after --)").dependOn(&run_bench.step);

    // audio-sink example is opt-in. Built and run only via `zig build run-audio-sink`
    // so the default build does not compile or link the audio output module.
    const audio_sink_mod = b.createModule(.{
        .root_source_file = b.path("examples/audio_sink/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    audio_sink_mod.link_libc = true;
    audio_sink_mod.addImport("phantom-audio", audio_mod);
    const audio_sink = b.addExecutable(.{ .name = "phantom-audio-sink", .root_module = audio_sink_mod });
    const run_audio_sink = b.addRunArtifact(audio_sink);
    b.step("run-audio-sink", "Play a short tone through the audio sink (Pulse/ALSA; no-op without a server)").dependOn(&run_audio_sink.step);

    // snapdiff: snapshot contract gate (software path is byte-deterministic).
    const snap_mod = b.createModule(.{
        .root_source_file = b.path("tools/snapdiff/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    snap_mod.link_libc = true;
    const snap = b.addExecutable(.{ .name = "snapdiff", .root_module = snap_mod });
    b.installArtifact(snap);

    const hello_for_snap = b.addRunArtifact(hello);
    hello_for_snap.setEnvironmentVariable("PHANTOM_FORCE_SOFTWARE", "1");
    hello_for_snap.setEnvironmentVariable("PHANTOM_DUMP_FRAME", ".zig-cache/snapshot-hello.ppm");
    hello_for_snap.setEnvironmentVariable("PHANTOM_MAX_FRAMES", "3");
    hello_for_snap.step.dependOn(b.getInstallStep());

    const snap_check = b.addRunArtifact(snap);
    snap_check.addArg("check");
    snap_check.addArg(".zig-cache/snapshot-hello.ppm");
    snap_check.addArg("tests/golden/hello.sha256");
    snap_check.step.dependOn(&hello_for_snap.step);
    b.step("snapshot", "Run the software-path snapshot gate against tests/golden/hello.sha256 (needs a Wayland session)").dependOn(&snap_check.step);

    // phantom: the framework's command-line tool (scaffold/build/run/doctor).
    const cli_mod = b.createModule(.{
        .root_source_file = b.path("tools/phantom/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    cli_mod.link_libc = true;
    const cli = b.addExecutable(.{ .name = "phantom", .root_module = cli_mod });
    b.installArtifact(cli);
    const run_cli = b.addRunArtifact(cli);
    b.step("run-phantom", "Run the phantom CLI (args after --)").dependOn(&run_cli.step);

    // ------------------------------------------------------------------
    // Gates
    // ------------------------------------------------------------------
    const test_step = b.step("test", "Run all tests");
    const units = .{
        .{ "src/core/types.zig", "core_types" },
        .{ "src/os/linux/wayland/wayland_client.zig", "wayland_client" },
        .{ "src/gpu/vulkan/loader.zig", "vulkan_loader" },
        .{ "src/gpu/vulkan/loader_test.zig", "vulkan_loader_test" },
        .{ "src/gpu/vulkan/device.zig", "vulkan_device" },
        .{ "src/gpu/vulkan/device_test.zig", "vulkan_device_test" },
        .{ "src/gpu/vulkan/frame.zig", "vulkan_frame" },
        .{ "src/gpu/vulkan/frame_test.zig", "vulkan_frame_test" },
        .{ "src/ui/text/font.zig", "text_font" },
        .{ "src/ui/text/shape.zig", "text_shape" },
        .{ "src/ui/text/raster.zig", "text_raster" },
        .{ "src/ui/text/atlas.zig", "text_atlas" },
        .{ "src/ui/text/text_test.zig", "text_test" },
        .{ "src/ui_shim.zig", "ui_shim" },
        .{ "src/ui/motion.zig", "ui_motion" },
        .{ "src/framework_shim.zig", "framework_shim" },
        .{ "src/framework_ime_shim.zig", "framework_ime_shim" },
        .{ "src/term_shim.zig", "term_shim" },
        .{ "src/audio_shim.zig", "audio_shim" },
        .{ "src/gpu/vulkan/text.zig", "vulkan_text" },
        .{ "src/gpu/backend.zig", "gpu_backend" },
        .{ "src/gpu_text_test.zig", "gpu_text_test" },
        .{ "tools/phantom/doctor.zig", "phantom_doctor" },
    };
    inline for (units) |unit| {
        const mod = b.createModule(.{
            .root_source_file = b.path(unit[0]),
            .target = target,
            .optimize = optimize,
        });
        mod.link_libc = true;
        mod.addAnonymousImport("resources", .{ .root_source_file = b.path("resources.zig") });
        const tests = b.addTest(.{
            .root_module = mod,
        });
        const run_tests = b.addRunArtifact(tests);
        test_step.dependOn(&run_tests.step);
    }

    // No legacy product name may survive in tracked files.
    const name_gate = b.addSystemCommand(&.{ "sh", "tools/check-legacy-name.sh" });
    b.step("check-name", "Fail if the retired product name appears in tracked files").dependOn(&name_gate.step);

    // The compiled app must not reference Phantom: no dynamic NEEDED entry,
    // no symbol, no checkout path. See tools/check-standalone.sh.
    const standalone_gate = b.addSystemCommand(&.{ "sh", "tools/check-standalone.sh" });
    standalone_gate.addFileArg(hello.getEmittedBin());
    standalone_gate.addFileArg(bench.getEmittedBin());
    standalone_gate.step.dependOn(b.getInstallStep());
    b.step("check-standalone", "Prove built binaries depend only on system libraries, never on Phantom").dependOn(&standalone_gate.step);

    // tests/consumer: a separate project whose only link to Phantom is
    // build.zig.zon. It is the executable proof of the dependency model:
    // build it with the same Zig, run it headless, and verify the binary is
    // standalone. Nothing here installs or locates Phantom.
    const consumer_build = b.addSystemCommand(&.{ "zig", "build", "-Doptimize=ReleaseSafe" });
    consumer_build.setCwd(b.path("tests/consumer"));
    consumer_build.has_side_effects = true;
    const consumer_bin = b.path("tests/consumer/zig-out/bin/phantom-consumer");

    const consumer_run = b.addSystemCommand(&.{ "sh", "tools/run-consumer.sh" });
    consumer_run.addFileArg(consumer_bin);
    consumer_run.step.dependOn(&consumer_build.step);

    const consumer_gate = b.addSystemCommand(&.{ "sh", "tools/check-standalone.sh" });
    consumer_gate.addFileArg(consumer_bin);
    consumer_gate.step.dependOn(&consumer_build.step);

    const consumer_step = b.step("consumer", "Build, run and verify the out-of-tree consumer project (tests/consumer)");
    consumer_step.dependOn(&consumer_build.step);
    consumer_step.dependOn(&consumer_run.step);
    consumer_step.dependOn(&consumer_gate.step);

    const verify = b.step("verify", "Tests, name gate, standalone proof and consumer project");
    verify.dependOn(test_step);
    verify.dependOn(&name_gate.step);
    verify.dependOn(&standalone_gate.step);
    verify.dependOn(&consumer_gate.step);
    verify.dependOn(&consumer_run.step);
}
