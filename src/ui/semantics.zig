//! Per-frame accessibility semantics ledger.
//!
//! This is the data layer an AT-SPI bridge would read, not a bridge. Each
//! `Ui.end()` walks the laid-out node tree and records every node whose
//! `layout.Semantics.role` is not `.none`: a stable id, role, name,
//! description, value, logical bounds, focus/disabled/checked/expanded state
//! and the supported actions. Decorative layout nodes are transparent and do
//! not appear in the ledger.
//!
//! Two frames are retained (current + previous) so an asynchronous reader can
//! finish walking one snapshot while the next frame is built. Entries and
//! their strings are copied into the ledger's own arenas, because the UI's
//! per-frame arena is reset by the next `Ui.begin()`.
//!
//! `PHANTOM_A11Y_DUMP=<path>` (or `=1` for `a11y.json`) writes the current
//! snapshot after each frame. Nothing here talks to D-Bus: accessibility is
//! still absent and is not claimed; see the accessibility limits in `README.md`.
const std = @import("std");
const layout = @import("layout.zig");

pub const Role = layout.Role;
pub const Action = layout.Action;

/// One semantic node in a snapshot.
pub const Entry = struct {
    id: u64,
    parent: u64,
    depth: u16,
    role: Role,
    name: []const u8,
    description: []const u8,
    value: []const u8,
    bounds: layout.Rect,
    focused: bool,
    disabled: bool,
    checked: bool,
    expanded: bool,
    actions: u16,
};

pub const Ledger = struct {
    base: std.mem.Allocator,
    arenas: [2]std.heap.ArenaAllocator,
    slot: u1 = 0,
    /// Snapshot produced by the most recent `rebuild`.
    entries: []const Entry = &.{},
    /// Snapshot from the frame before it (survives exactly one rebuild).
    previous: []const Entry = &.{},
    frame: u64 = 0,
    viewport: struct { w: f32 = 0, h: f32 = 0, scale: f32 = 1 } = .{},

    pub fn init(base: std.mem.Allocator) Ledger {
        return .{
            .base = base,
            .arenas = .{
                std.heap.ArenaAllocator.init(base),
                std.heap.ArenaAllocator.init(base),
            },
        };
    }

    pub fn deinit(self: *Ledger) void {
        for (&self.arenas) |*a| a.deinit();
    }

    /// Rebuild the ledger from a laid-out node tree. `kb_focus_id` is the id
    /// of the node that currently owns keyboard focus (0 = none).
    pub fn rebuild(
        self: *Ledger,
        root: *layout.Node,
        viewport_w: f32,
        viewport_h: f32,
        scale: f32,
        kb_focus_id: u32,
    ) !void {
        self.frame += 1;
        const next: u1 = 1 - self.slot;
        _ = self.arenas[next].reset(.free_all);
        const arena = self.arenas[next].allocator();

        var list = std.ArrayList(Entry).empty;
        try self.collect(arena, &list, root, 0, root_seed, 0, 0, kb_focus_id);

        self.previous = self.entries;
        self.entries = try list.toOwnedSlice(arena);
        self.slot = next;
        self.viewport = .{ .w = viewport_w, .h = viewport_h, .scale = scale };
    }

    const root_seed: u64 = 0x9e3779b97f4a7c15;

    fn collect(
        self: *Ledger,
        arena: std.mem.Allocator,
        list: *std.ArrayList(Entry),
        node: *layout.Node,
        parent_id: u64,
        seed: u64,
        depth: u16,
        ordinal: u32,
        kb_focus_id: u32,
    ) !void {
        if (node.sem.role == .none) {
            // Decorative node: keep the nearest semantic ancestor as parent,
            // but mix the child index into the seed so distinct decorative
            // branches cannot produce colliding ids.
            var idx: u32 = 0;
            for (node.children.items) |c| {
                const child_seed = std.hash.Wyhash.hash(seed, std.mem.asBytes(&idx));
                try self.collect(arena, list, c, parent_id, child_seed, depth, 0, kb_focus_id);
                idx += 1;
            }
            return;
        }

        const id = nodeId(seed, node.sem, ordinal);
        try list.append(arena, .{
            .id = id,
            .parent = parent_id,
            .depth = depth,
            .role = node.sem.role,
            .name = try arena.dupe(u8, node.sem.name),
            .description = try arena.dupe(u8, node.sem.description),
            .value = try arena.dupe(u8, node.sem.value),
            .bounds = node.rect,
            .focused = node.id != 0 and node.id == kb_focus_id,
            .disabled = node.sem.disabled,
            .checked = node.sem.checked,
            .expanded = node.sem.expanded,
            .actions = node.sem.actions,
        });

        var child_ordinal: u32 = 0;
        var idx: u32 = 0;
        for (node.children.items) |c| {
            if (c.sem.role == .none) {
                const child_seed = std.hash.Wyhash.hash(id, std.mem.asBytes(&idx));
                try self.collect(arena, list, c, id, child_seed, depth + 1, 0, kb_focus_id);
            } else {
                try self.collect(arena, list, c, id, id, depth + 1, child_ordinal, kb_focus_id);
                child_ordinal += 1;
            }
            idx += 1;
        }
    }

    fn nodeId(seed: u64, sem: layout.Semantics, ordinal: u32) u64 {
        var h = std.hash.Wyhash.init(seed);
        var role: u8 = @backingInt(sem.role);
        h.update(std.mem.asBytes(&role));
        h.update(sem.name);
        h.update(std.mem.asBytes(&ordinal));
        return h.final();
    }

    /// Deterministic JSON for tests, tooling and `PHANTOM_A11Y_DUMP`.
    pub fn writeJson(self: *const Ledger, w: *std.Io.Writer) !void {
        try w.writeAll("{\"schema\":1,\"frame\":");
        try w.print("{d}", .{self.frame});
        try w.writeAll(",\"viewport\":{\"w\":");
        try w.print("{d:.2}", .{self.viewport.w});
        try w.writeAll(",\"h\":");
        try w.print("{d:.2}", .{self.viewport.h});
        try w.writeAll(",\"scale\":");
        try w.print("{d:.2}", .{self.viewport.scale});
        try w.writeAll("},\"nodes\":[");
        for (self.entries, 0..) |e, i| {
            if (i != 0) try w.writeAll(",");
            try w.writeAll("{\"id\":\"0x");
            try w.print("{x}", .{e.id});
            try w.writeAll("\",\"parent\":");
            if (e.parent == 0) {
                try w.writeAll("null");
            } else {
                try w.writeAll("\"0x");
                try w.print("{x}", .{e.parent});
                try w.writeAll("\"");
            }
            try w.writeAll(",\"depth\":");
            try w.print("{d}", .{e.depth});
            try w.writeAll(",\"role\":");
            try writeEscaped(w, @tagName(e.role));
            try w.writeAll(",\"name\":");
            try writeEscaped(w, e.name);
            try w.writeAll(",\"description\":");
            try writeEscaped(w, e.description);
            try w.writeAll(",\"value\":");
            try writeEscaped(w, e.value);
            try w.writeAll(",\"bounds\":{\"x\":");
            try w.print("{d:.2}", .{e.bounds.x});
            try w.writeAll(",\"y\":");
            try w.print("{d:.2}", .{e.bounds.y});
            try w.writeAll(",\"w\":");
            try w.print("{d:.2}", .{e.bounds.w});
            try w.writeAll(",\"h\":");
            try w.print("{d:.2}", .{e.bounds.h});
            try w.writeAll("},\"focused\":");
            try w.writeAll(if (e.focused) "true" else "false");
            try w.writeAll(",\"disabled\":");
            try w.writeAll(if (e.disabled) "true" else "false");
            try w.writeAll(",\"checked\":");
            try w.writeAll(if (e.checked) "true" else "false");
            try w.writeAll(",\"expanded\":");
            try w.writeAll(if (e.expanded) "true" else "false");
            try w.writeAll(",\"actions\":");
            try writeActions(w, e.actions);
            try w.writeAll("}");
        }
        try w.writeAll("]}");
    }

    fn writeActions(w: *std.Io.Writer, actions: u16) !void {
        const names = [_]struct { bit: u16, name: []const u8 }{
            .{ .bit = Action.focus, .name = "focus" },
            .{ .bit = Action.press, .name = "press" },
            .{ .bit = Action.set_value, .name = "set_value" },
            .{ .bit = Action.increment, .name = "increment" },
            .{ .bit = Action.decrement, .name = "decrement" },
        };
        try w.writeAll("[");
        var first = true;
        for (names) |a| {
            if (actions & a.bit == 0) continue;
            if (!first) try w.writeAll(",");
            try writeEscaped(w, a.name);
            first = false;
        }
        try w.writeAll("]");
    }

    fn writeEscaped(w: *std.Io.Writer, s: []const u8) !void {
        const hex = "0123456789abcdef";
        try w.writeAll("\"");
        for (s) |c| switch (c) {
            '"' => try w.writeAll("\\\""),
            '\\' => try w.writeAll("\\\\"),
            '\n' => try w.writeAll("\\n"),
            '\r' => try w.writeAll("\\r"),
            '\t' => try w.writeAll("\\t"),
            0...8, 11...12, 14...0x1f => {
                try w.writeAll("\\u00");
                try w.writeAll(&[_]u8{ hex[c >> 4], hex[c & 0xf] });
            },
            else => try w.writeAll(&[_]u8{c}),
        };
        try w.writeAll("\"");
    }

    /// Write the current snapshot to `path`. Errors are swallowed: a debug
    /// export must never take the app down.
    pub fn dump(self: *const Ledger, path: []const u8) void {
        var aw = std.Io.Writer.Allocating.init(std.heap.page_allocator);
        defer aw.deinit();
        self.writeJson(&aw.writer) catch return;
        const bytes = aw.writer.buffered();
        const fd = std.posix.openat(std.posix.AT.FDCWD, path, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true }, 0o644) catch return;
        defer _ = std.c.close(fd);
        var off: usize = 0;
        while (off < bytes.len) {
            const n = std.os.linux.write(fd, bytes.ptr + off, bytes.len - off);
            if (n == 0) break;
            off += n;
        }
    }
};
