//! Semantics ledger tests: stable ids, roles/parents/depth, focus/checked
//! state, two-frame history, JSON escaping and the Ui end() integration.
const std = @import("std");
const layout = @import("layout.zig");
const sem = @import("semantics.zig");
const ui_mod = @import("ui.zig");
const widgets = @import("widgets.zig");
const atlas_mod = @import("text/atlas.zig");
const resources = @import("resources");

fn mk(arena: std.mem.Allocator, role: layout.Role, name: []const u8) !*layout.Node {
    const n = try arena.create(layout.Node);
    n.* = .{};
    n.sem = .{ .role = role, .name = name };
    return n;
}

fn mkChild(arena: std.mem.Allocator, parent: *layout.Node, role: layout.Role, name: []const u8) !*layout.Node {
    const n = try mk(arena, role, name);
    try parent.addChild(arena, n);
    return n;
}

fn idOf(ledger: *const sem.Ledger, role: layout.Role, name: []const u8) ?u64 {
    for (ledger.entries) |e| {
        if (e.role == role and std.mem.eql(u8, e.name, name)) return e.id;
    }
    return null;
}

test "semantics: roles, parents, depth, focus and transparent nodes" {
    var tree = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer tree.deinit();
    const a = tree.allocator();

    const root = try mk(a, .window, "root");
    root.rect = .{ .x = 0, .y = 0, .w = 640, .h = 400 };
    root.id = 0;
    const group = try mkChild(a, root, .group, "");
    group.rect = .{ .x = 10, .y = 10, .w = 300, .h = 200 };
    const label = try mkChild(a, group, .label, "Hello");
    label.rect = .{ .x = 12, .y = 12, .w = 60, .h = 20 };
    const button = try mkChild(a, group, .button, "OK");
    button.id = 7;
    button.sem.actions = layout.Action.focus | layout.Action.press;
    button.rect = .{ .x = 12, .y = 40, .w = 80, .h = 30 };
    const check = try mkChild(a, group, .checkbox, "enabled");
    check.sem.checked = true;
    check.rect = .{ .x = 12, .y = 80, .w = 18, .h = 18 };
    // Decorative spacer (role .none) with a semantic slider underneath: the
    // slider must attach to the group, not to the spacer.
    const spacer = try mkChild(a, group, .none, "");
    const slider = try mkChild(a, spacer, .slider, "");
    slider.sem.value = "42.0";
    slider.rect = .{ .x = 12, .y = 110, .w = 200, .h = 24 };

    var ledger = sem.Ledger.init(std.testing.allocator);
    defer ledger.deinit();
    try ledger.rebuild(root, 640, 400, 1.0, 7);

    try std.testing.expectEqual(@as(usize, 6), ledger.entries.len);
    try std.testing.expectEqual(layout.Role.window, ledger.entries[0].role);
    try std.testing.expectEqual(@as(u64, 0), ledger.entries[0].parent);
    try std.testing.expectEqual(@as(u16, 0), ledger.entries[0].depth);

    const group_id = idOf(&ledger, .group, "") orelse return error.NoGroup;
    const label_entry = blk: {
        for (ledger.entries) |e| if (e.role == .label) break :blk e;
        return error.NoLabel;
    };
    try std.testing.expectEqual(group_id, label_entry.parent);
    try std.testing.expectEqual(@as(u16, 2), label_entry.depth);

    const button_id = idOf(&ledger, .button, "OK") orelse return error.NoButton;
    for (ledger.entries) |e| {
        if (e.role == .button) {
            try std.testing.expect(e.focused);
            try std.testing.expect(e.actions & layout.Action.press != 0);
        }
    }
    try std.testing.expect(button_id != 0);

    for (ledger.entries) |e| {
        if (e.role == .checkbox) try std.testing.expect(e.checked);
        if (e.role == .slider) {
            try std.testing.expectEqual(group_id, e.parent);
            try std.testing.expectEqualStrings("42.0", e.value);
            try std.testing.expectEqual(@as(u16, 2), e.depth);
        }
    }

    std.debug.print("SEMANTICS_TREE_OK nodes={d}\n", .{ledger.entries.len});
}

test "semantics: ids are stable across identical frames and appends" {
    var t1 = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer t1.deinit();
    const a1 = t1.allocator();
    const root1 = try mk(a1, .window, "root");
    const g1 = try mkChild(a1, root1, .group, "");
    _ = try mkChild(a1, g1, .label, "A");

    var ledger = sem.Ledger.init(std.testing.allocator);
    defer ledger.deinit();
    try ledger.rebuild(root1, 100, 100, 1.0, 0);
    const id_a = idOf(&ledger, .label, "A") orelse return error.NoA;

    // Identical tree: every id must repeat.
    try ledger.rebuild(root1, 100, 100, 1.0, 0);
    try std.testing.expectEqual(id_a, idOf(&ledger, .label, "A").?);
    try std.testing.expectEqual(@as(u64, 2), ledger.frame);

    // Append a second label: A keeps its id because it is still ordinal 0.
    var t2 = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer t2.deinit();
    const a2 = t2.allocator();
    const root2 = try mk(a2, .window, "root");
    const g2 = try mkChild(a2, root2, .group, "");
    _ = try mkChild(a2, g2, .label, "A");
    _ = try mkChild(a2, g2, .label, "B");
    try ledger.rebuild(root2, 100, 100, 1.0, 0);
    try std.testing.expectEqual(id_a, idOf(&ledger, .label, "A").?);
    const id_b = idOf(&ledger, .label, "B") orelse return error.NoB;
    try std.testing.expect(id_a != id_b);

    std.debug.print("SEMANTICS_STABLE_OK id_a=0x{x}\n", .{id_a});
}

test "semantics: previous snapshot survives exactly one rebuild" {
    var tree = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer tree.deinit();
    const a = tree.allocator();
    const root = try mk(a, .window, "root");
    const label = try mkChild(a, root, .label, "old");
    _ = label;

    var ledger = sem.Ledger.init(std.testing.allocator);
    defer ledger.deinit();

    try ledger.rebuild(root, 10, 10, 1.0, 0);
    const first_id = idOf(&ledger, .label, "old").?;
    try std.testing.expectEqual(@as(usize, 0), ledger.previous.len);

    try ledger.rebuild(root, 10, 10, 1.0, 0);
    try std.testing.expectEqual(@as(usize, 2), ledger.previous.len);
    try std.testing.expectEqual(first_id, ledger.previous[1].id);

    // The previous arena is retired on the following rebuild.
    try ledger.rebuild(root, 10, 10, 1.0, 0);
    try std.testing.expectEqual(@as(usize, 2), ledger.previous.len);
    try std.testing.expectEqual(first_id, ledger.previous[1].id);
    std.debug.print("SEMANTICS_HISTORY_OK\n", .{});
}

test "semantics: json escapes quotes, slashes and control bytes" {
    var tree = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer tree.deinit();
    const a = tree.allocator();
    const root = try mk(a, .window, "root");
    const label = try mkChild(a, root, .label, "a\"b\\c\nd\x01");
    label.rect = .{ .x = 1, .y = 2, .w = 3, .h = 4 };

    var ledger = sem.Ledger.init(std.testing.allocator);
    defer ledger.deinit();
    try ledger.rebuild(root, 111, 222, 1.5, 0);

    var buf: [4096]u8 = undefined;
    var w = std.Io.Writer.fixed(&buf);
    try ledger.writeJson(&w);
    const json = w.buffered();

    try std.testing.expect(std.mem.indexOf(u8, json, "\"schema\":1") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"role\":\"label\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "a\\\"b\\\\c\\nd\\u0001") != null);
    try std.testing.expect(std.mem.indexOf(u8, json, "\"scale\":1.50") != null);
    std.debug.print("SEMANTICS_JSON_OK bytes={d}\n", .{json.len});
}

test "ui: end() rebuilds the ledger for a real widget tree" {
    var at = try atlas_mod.TextAtlas.init(std.testing.allocator, resources.default_font, 20);
    defer at.deinit();
    var ui = ui_mod.Ui.init(std.testing.allocator, &at);
    defer ui.deinit();
    ui.setA11yEnabled(true);
    ui.setWindowName("hello");

    try ui.begin(400, 300, 0, 0, false, false, 1.0);
    try ui.panel(.{ .fixed = 300 }, .{ .fixed = 200 }, 12, 8);
    try ui.label("Hi", ui_mod.COLOR_TEXT);
    _ = try ui.button("OK");
    ui.endPanel();
    try ui.end();

    try std.testing.expectEqual(@as(usize, 4), ui.semantics.entries.len);
    try std.testing.expectEqual(layout.Role.window, ui.semantics.entries[0].role);
    try std.testing.expectEqualStrings("hello", ui.semantics.entries[0].name);
    var saw_label = false;
    var saw_button = false;
    for (ui.semantics.entries) |e| {
        if (e.role == .label and std.mem.eql(u8, e.name, "Hi")) saw_label = true;
        if (e.role == .button and std.mem.eql(u8, e.name, "OK")) saw_button = true;
    }
    try std.testing.expect(saw_label and saw_button);
    std.debug.print("SEMANTICS_UI_OK nodes={d}\n", .{ui.semantics.entries.len});
}

test "semantics: widget kit declares roles, values and checked state" {
    var at = try atlas_mod.TextAtlas.init(std.testing.allocator, resources.default_font, 20);
    defer at.deinit();
    var ui = ui_mod.Ui.init(std.testing.allocator, &at);
    defer ui.deinit();
    ui.setA11yEnabled(true);

    var slider_value: f32 = 30;
    var checked = true;
    var selected_tab: i32 = 1;
    var text_buf: [8]u8 = undefined;
    var sel: i32 = -1;

    try ui.begin(600, 400, 0, 0, false, false, 1.0);
    try ui.panel(.{ .fixed = 500 }, .{ .fixed = 350 }, 10, 8);
    try widgets.slider(&ui, 200, 0, 100, &slider_value);
    _ = try widgets.checkbox(&ui, "enabled", &checked);
    _ = try widgets.listView(&ui, 200, 2, &[_][]const u8{ "one", "two" }, &sel);
    _ = try widgets.textInput(&ui, 200, text_buf[0..0], "type here");
    try widgets.tabs(&ui, &[_][]const u8{ "a", "b", "c" }, &selected_tab);
    try widgets.progress(&ui, 200, 0.42);
    ui.endPanel();
    try ui.end();

    var roles = [_]bool{ false, false, false, false, false, false, false };
    for (ui.semantics.entries) |e| {
        switch (e.role) {
            .slider => {
                roles[0] = true;
                try std.testing.expectEqualStrings("30.0", e.value);
            },
            .checkbox => {
                roles[1] = true;
                try std.testing.expect(e.checked);
                try std.testing.expectEqualStrings("enabled", e.name);
            },
            .list => roles[2] = true,
            .text_field => {
                roles[3] = true;
                try std.testing.expectEqualStrings("type here", e.name);
            },
            .tab_list => roles[4] = true,
            .tab => {
                roles[5] = true;
                if (std.mem.eql(u8, e.name, "b")) try std.testing.expect(e.checked);
            },
            .progress_indicator => {
                roles[6] = true;
                try std.testing.expectEqualStrings("42%", e.value);
            },
            else => {},
        }
    }
    var i: usize = 0;
    while (i < 7) : (i += 1) try std.testing.expect(roles[i]);
    std.debug.print("SEMANTICS_WIDGETS_OK nodes={d}\n", .{ui.semantics.entries.len});
}
