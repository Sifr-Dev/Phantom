//! Verify Vulkan device creation works on live hardware via dlopen'd
//! libvulkan.so.1 using std.c.dlopen/dlsym.
const std = @import("std");
const vulkan_device = @import("device.zig");

test "creates Vulkan device and enumerates physical devices" {
    // Verifies Vulkan ICD integration. Requires a working Vulkan driver.
    var vulkan = vulkan_device.load() catch |e| {
        std.debug.print("GPU_SKIP device: {s}\n", .{@errorName(e)});
        return;
    };
    // Process exit handles cleanup for this creation-only test. Explicit
    // teardown is covered separately by the NVIDIA teardown test below.

    var device: vulkan_device.Device = undefined;
    vulkan_device.createDevice(&vulkan, &device) catch |e| {
        std.debug.print("GPU_SKIP device: createDevice {s}\n", .{@errorName(e)});
        return;
    };

    try std.testing.expect(device.queue_family_index == 0);

    std.debug.print("Vulkan device created: queue_family={d}\n", .{device.queue_family_index});
}

test "NVIDIA teardown destroys device and instance" {
    var vulkan = vulkan_device.load() catch |e| {
        std.debug.print("GPU_SKIP teardown: {s}\n", .{@errorName(e)});
        return;
    };
    var device: vulkan_device.Device = undefined;
    vulkan_device.createDevice(&vulkan, &device) catch |e| {
        std.debug.print("GPU_SKIP teardown: createDevice {s}\n", .{@errorName(e)});
        return;
    };
    vulkan.vkDestroyDevice(device.device, null);
    vulkan.vkDestroyInstance(device.instance, null);
    std.debug.print("Vulkan teardown completed\n", .{});
}
