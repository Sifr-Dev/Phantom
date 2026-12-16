//! Portable backend seams over the Vulkan/Wayland implementation.
//!
//! `RenderBackend` is the single-pass submission contract: a flat
//! `text.Primitive` slice (the same std430 layout the Vulkan SSBO uses)
//! goes in, one instanced draw comes out. A future Metal or X11 backend
//! consumes the identical slice — primitives are backend-neutral data
//! (device-pixel rects/uvs/colors/clips), only presentation differs.
//! `PlatformSurface` abstracts acquire/present/recreate of the window
//! surface; the Wayland+Vulkan swapchain is today's only implementation.
//!
//! These interfaces are intentionally thin vtables. The runtime keeps
//! owning the concrete `GpuText`/`Swapchain` objects; the Vulkan adapters
//! below are how other code (and future backends) talk to them.
const std = @import("std");
const device = @import("vulkan/device.zig");
const text = @import("vulkan/text.zig");
const swapchain_mod = @import("vulkan/swapchain.zig");

pub const Vulkan = device.Vulkan;
pub const Device = device.Device;
pub const Primitive = text.Primitive;

/// Surface extent in device pixels (named so vtable signatures from
/// different declarations share type identity).
pub const Size = struct { width: u32, height: u32 };

/// A presentable window surface, backend-neutral.
pub const PlatformSurface = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        acquire: *const fn (ptr: *anyopaque, vk: *Vulkan, dev: *const Device) anyerror!u32,
        present: *const fn (ptr: *anyopaque, vk: *Vulkan, dev: *const Device, image_index: u32) anyerror!void,
        recreate: *const fn (ptr: *anyopaque, vk: *Vulkan, dev: *const Device, width: u32, height: u32) anyerror!void,
        size: *const fn (ptr: *anyopaque) Size,
    };

    pub fn acquire(self: PlatformSurface, vk: *Vulkan, dev: *const Device) !u32 {
        return self.vtable.acquire(self.ptr, vk, dev);
    }

    pub fn present(self: PlatformSurface, vk: *Vulkan, dev: *const Device, image_index: u32) !void {
        return self.vtable.present(self.ptr, vk, dev, image_index);
    }

    pub fn recreate(self: PlatformSurface, vk: *Vulkan, dev: *const Device, width: u32, height: u32) !void {
        return self.vtable.recreate(self.ptr, vk, dev, width, height);
    }

    pub fn size(self: PlatformSurface) Size {
        return self.vtable.size(self.ptr);
    }
};

/// Single-pass flat-primitive submission contract.
pub const RenderBackend = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        submitPrimitives: *const fn (ptr: *anyopaque, vk: *Vulkan, dev: *const Device, prims: []const Primitive) anyerror!void,
        submitPresentPrimitives: *const fn (ptr: *anyopaque, vk: *Vulkan, dev: *const Device, prims: []const Primitive, surface: PlatformSurface) anyerror!void,
        queueAtlas: *const fn (ptr: *anyopaque, vk: *Vulkan, dev: *const Device, data: []const u8, y0: u32, y1: u32) anyerror!void,
        gpuUs: *const fn (ptr: *const anyopaque) ?f64,
        deinit: *const fn (ptr: *anyopaque, vk: *Vulkan, dev: *const Device) void,
    };

    pub fn submitPrimitives(self: RenderBackend, vk: *Vulkan, dev: *const Device, prims: []const Primitive) !void {
        return self.vtable.submitPrimitives(self.ptr, vk, dev, prims);
    }

    pub fn submitPresentPrimitives(self: RenderBackend, vk: *Vulkan, dev: *const Device, prims: []const Primitive, surface: PlatformSurface) !void {
        return self.vtable.submitPresentPrimitives(self.ptr, vk, dev, prims, surface);
    }

    pub fn queueAtlas(self: RenderBackend, vk: *Vulkan, dev: *const Device, data: []const u8, y0: u32, y1: u32) !void {
        return self.vtable.queueAtlas(self.ptr, vk, dev, data, y0, y1);
    }

    pub fn gpuUs(self: RenderBackend) ?f64 {
        return self.vtable.gpuUs(self.ptr);
    }

    pub fn deinit(self: RenderBackend, vk: *Vulkan, dev: *const Device) void {
        self.vtable.deinit(self.ptr, vk, dev);
    }
};

fn swapOf(surface: PlatformSurface) *swapchain_mod.Swapchain {
    return @ptrCast(@alignCast(surface.ptr));
}

/// Wrap a live Vulkan swapchain as a PlatformSurface.
pub fn waylandSurface(swap: *swapchain_mod.Swapchain) PlatformSurface {
    return .{ .ptr = swap, .vtable = &wayland_vtable };
}

const wayland_vtable = PlatformSurface.VTable{
    .acquire = struct {
        fn f(ptr: *anyopaque, vk: *Vulkan, dev: *const Device) anyerror!u32 {
            const s: *swapchain_mod.Swapchain = @ptrCast(@alignCast(ptr));
            return s.acquire(vk, dev);
        }
    }.f,
    .present = struct {
        fn f(ptr: *anyopaque, vk: *Vulkan, dev: *const Device, image_index: u32) anyerror!void {
            const s: *swapchain_mod.Swapchain = @ptrCast(@alignCast(ptr));
            return s.present(vk, dev, image_index);
        }
    }.f,
    .recreate = struct {
        fn f(ptr: *anyopaque, vk: *Vulkan, dev: *const Device, width: u32, height: u32) anyerror!void {
            const s: *swapchain_mod.Swapchain = @ptrCast(@alignCast(ptr));
            return s.recreate(vk, dev, width, height);
        }
    }.f,
    .size = struct {
        fn f(ptr: *anyopaque) Size {
            const s: *swapchain_mod.Swapchain = @ptrCast(@alignCast(ptr));
            return .{ .width = s.width, .height = s.height };
        }
    }.f,
};

/// Wrap a live GpuText as a RenderBackend.
pub fn vulkanBackend(gt: *text.GpuText) RenderBackend {
    return .{ .ptr = gt, .vtable = &vulkan_vtable };
}

const vulkan_vtable = RenderBackend.VTable{
    .submitPrimitives = struct {
        fn f(ptr: *anyopaque, vk: *Vulkan, dev: *const Device, prims: []const Primitive) anyerror!void {
            const g: *text.GpuText = @ptrCast(@alignCast(ptr));
            return g.renderPrimitives(vk, dev, prims);
        }
    }.f,
    .submitPresentPrimitives = struct {
        fn f(ptr: *anyopaque, vk: *Vulkan, dev: *const Device, prims: []const Primitive, surface: PlatformSurface) anyerror!void {
            const g: *text.GpuText = @ptrCast(@alignCast(ptr));
            return g.renderPresentPrimitives(vk, dev, prims, swapOf(surface));
        }
    }.f,
    .queueAtlas = struct {
        fn f(ptr: *anyopaque, vk: *Vulkan, dev: *const Device, data: []const u8, y0: u32, y1: u32) anyerror!void {
            const g: *text.GpuText = @ptrCast(@alignCast(ptr));
            return g.queueAtlasUpload(vk, dev, data, y0, y1);
        }
    }.f,
    .gpuUs = struct {
        fn f(ptr: *const anyopaque) ?f64 {
            const g: *const text.GpuText = @ptrCast(@alignCast(ptr));
            return g.lastGpuUs();
        }
    }.f,
    .deinit = struct {
        fn f(ptr: *anyopaque, vk: *Vulkan, dev: *const Device) void {
            const g: *text.GpuText = @ptrCast(@alignCast(ptr));
            g.deinitSoft(vk, dev);
        }
    }.f,
};

const MockSurface = struct {
    acquires: u32 = 0,
    presents: u32 = 0,
    recreates: u32 = 0,
    w: u32 = 800,
    h: u32 = 600,
    fn self(ptr: *anyopaque) *MockSurface {
        return @ptrCast(@alignCast(ptr));
    }
    const vtable = PlatformSurface.VTable{
        .acquire = struct {
            fn f(ptr: *anyopaque, vk: *Vulkan, dev: *const Device) anyerror!u32 {
                _ = vk;
                _ = dev;
                const m = MockSurface.self(ptr);
                m.acquires += 1;
                return 3;
            }
        }.f,
        .present = struct {
            fn f(ptr: *anyopaque, vk: *Vulkan, dev: *const Device, image_index: u32) anyerror!void {
                _ = vk;
                _ = dev;
                _ = image_index;
                MockSurface.self(ptr).presents += 1;
            }
        }.f,
        .recreate = struct {
            fn f(ptr: *anyopaque, vk: *Vulkan, dev: *const Device, width: u32, height: u32) anyerror!void {
                _ = vk;
                _ = dev;
                const m = MockSurface.self(ptr);
                m.recreates += 1;
                m.w = width;
                m.h = height;
            }
        }.f,
        .size = struct {
            fn f(ptr: *anyopaque) Size {
                const m = MockSurface.self(ptr);
                return .{ .width = m.w, .height = m.h };
            }
        }.f,
    };
};

const MockBackend = struct {
    prims_seen: usize = 0,
    presents_seen: usize = 0,
    atlas_rows: u32 = 0,
    fn self(ptr: *anyopaque) *MockBackend {
        return @ptrCast(@alignCast(ptr));
    }
    const vtable = RenderBackend.VTable{
        .submitPrimitives = struct {
            fn f(ptr: *anyopaque, vk: *Vulkan, dev: *const Device, prims: []const Primitive) anyerror!void {
                _ = vk;
                _ = dev;
                MockBackend.self(ptr).prims_seen += prims.len;
            }
        }.f,
        .submitPresentPrimitives = struct {
            fn f(ptr: *anyopaque, vk: *Vulkan, dev: *const Device, prims: []const Primitive, surface: PlatformSurface) anyerror!void {
                _ = vk;
                _ = dev;
                _ = surface;
                MockBackend.self(ptr).presents_seen += prims.len;
            }
        }.f,
        .queueAtlas = struct {
            fn f(ptr: *anyopaque, vk: *Vulkan, dev: *const Device, data: []const u8, y0: u32, y1: u32) anyerror!void {
                _ = vk;
                _ = dev;
                _ = data;
                MockBackend.self(ptr).atlas_rows = y1 -| y0;
            }
        }.f,
        .gpuUs = struct {
            fn f(ptr: *const anyopaque) ?f64 {
                _ = ptr;
                return 12.5;
            }
        }.f,
        .deinit = struct {
            fn f(ptr: *anyopaque, vk: *Vulkan, dev: *const Device) void {
                _ = ptr;
                _ = vk;
                _ = dev;
            }
        }.f,
    };
};

test "PlatformSurface vtable dispatch (mock)" {
    var mock = MockSurface{};
    const surf = PlatformSurface{ .ptr = &mock, .vtable = &MockSurface.vtable };
    var vk: Vulkan = undefined;
    var dev: Device = .{};
    try std.testing.expectEqual(@as(u32, 3), try surf.acquire(&vk, &dev));
    try surf.present(&vk, &dev, 3);
    try surf.recreate(&vk, &dev, 1024, 768);
    const sz = surf.size();
    try std.testing.expectEqual(@as(u32, 1024), sz.width);
    try std.testing.expectEqual(@as(u32, 768), sz.height);
    try std.testing.expectEqual(@as(u32, 1), mock.acquires);
    try std.testing.expectEqual(@as(u32, 1), mock.presents);
    try std.testing.expectEqual(@as(u32, 1), mock.recreates);
    std.debug.print("BACKEND_SURFACE_MOCK_OK\n", .{});
}

test "RenderBackend vtable dispatch (mock)" {
    var mock = MockBackend{};
    const backend = RenderBackend{ .ptr = &mock, .vtable = &MockBackend.vtable };
    var vk: Vulkan = undefined;
    var dev: Device = .{};
    const prims = [_]Primitive{
        .{ .rect = .{ 0, 0, 1, 1 }, .uv = .{ 0, 0, 0, 0 }, .color = .{ 1, 1, 1, 1 }, .aux1 = .{ 0, 0, 0, 0 }, .aux2 = .{ 0, 0, 0, 0 }, .clip = .{ 0, 0, 10, 10 } },
        .{ .rect = .{ 2, 2, 1, 1 }, .uv = .{ 0, 0, 0, 0 }, .color = .{ 1, 0, 0, 1 }, .aux1 = .{ 0, 0, 0, 0 }, .aux2 = .{ 0, 0, 0, 0 }, .clip = .{ 0, 0, 10, 10 } },
    };
    try backend.submitPrimitives(&vk, &dev, &prims);
    try backend.queueAtlas(&vk, &dev, &.{}, 4, 40);
    try std.testing.expectEqual(@as(f64, 12.5), backend.gpuUs().?);
    try std.testing.expectEqual(@as(usize, 2), mock.prims_seen);
    try std.testing.expectEqual(@as(u32, 36), mock.atlas_rows);
    std.debug.print("BACKEND_RENDER_MOCK_OK prims=2\n", .{});
}
