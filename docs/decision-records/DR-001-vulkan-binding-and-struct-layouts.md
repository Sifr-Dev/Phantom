# DR-001: Bind Vulkan through dlopen and hand-written extern structs

## Decision

Bind `libvulkan.so.1` at runtime with `std.c.dlopen` and `std.c.dlsym`, and
declare the used Vulkan functions as typed `callconv(.c)` function pointers in a
`Vulkan` struct (`src/gpu/vulkan/device.zig`). Declare C ABI structs as Zig
`extern struct`; all handles are `*anyopaque` (8 bytes, the same as the C API on
LP64).

## Why

The zero-dependency requirement rules out a link-time `-lvulkan`, generated
bindings and a C wrapper. The loader trampolines dispatch through the device
dispatch table, so dlsym'd entry points work for global, instance and device
commands.

## Verification

- Device creation succeeds on the NVIDIA ICD: instance, enumerate (one physical
  device), device and queue all return `VK_SUCCESS`, and the runtime prints
  `Vulkan device created: queue_family=0`.
- Struct layouts were checked with a gcc probe (`offsetof` and `sizeof` against
  `/usr/include/vulkan/vulkan.h`) and a Zig probe (`@offsetOf` and `@sizeOf`).
  All 114 field checks match.

## Layout pitfall

`VkRenderPassBeginInfo` has no `flags` member. A hand-written struct that added
one shifted `renderPass` from offset 16 to offset 24, so the ICD read offset 16
as the render pass handle and dereferenced null. The fix is to match the header
exactly and to re-diff every struct after any change.

## Zig 0.17.1 interop notes

- Use `callconv(.c)`, not `.C`.
- `@ptrCast` takes one argument; `@alignCast` is required when alignment
  increases.
- `@embedFile` returns `[N:0]u8`; strip the sentinel before casting to
  `[]const u32`.
- Test modules that call `std.c.dlopen` need `link_libc = true`.
- Use `std.posix.openat(AT.FDCWD, ...)` and `std.c.write(fd, ptr, len)`.
- A C `VkBool32` is 4 bytes while a Zig `bool` is 1 byte. Keep booleans to
  true-only uses or convert explicitly.
