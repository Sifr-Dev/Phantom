//! Higher-level widgets built on the immediate-mode Ui: slider, checkbox,
//! scrollable list, text input, tabs, progress bar. Custom widgets draw from
//! the previous frame's rect (prev_rects), like button hit-testing.
const std = @import("std");
const layout = @import("layout.zig");
const ui_mod = @import("ui.zig");
const input = @import("../framework/input.zig");

const C = ui_mod;

const zero_rect = layout.Rect{ .x = 0, .y = 0, .w = 0, .h = 0 };

fn lineH(ui: *ui_mod.Ui) f32 {
    const f = ui.atlas.font;
    return @as(f32, @floatFromInt(f.ascender - f.descender + f.line_gap)) * ui.atlas.scale;
}

fn ascent(ui: *ui_mod.Ui) f32 {
    return @as(f32, @floatFromInt(ui.atlas.font.ascender)) * ui.atlas.scale;
}

/// Horizontal slider. `value` is read and written.
pub fn slider(ui: *ui_mod.Ui, w: f32, min: f32, max: f32, value: *f32) !void {
    const id = ui.next_id;
    ui.next_id += 1;
    const st = try ui.wstate(id, .{ .slider = value.* });
    const n = try ui.newNode();
    n.id = id;
    n.w = .{ .fixed = w };
    n.h = .{ .fixed = 24 };
    try ui.current().addChild(ui.allocator(), n);

    const kb = ui.beginFocusable(id);
    const prev = ui.prev_rects.get(id) orelse zero_rect;
    if (ui.mouse_pressed and prev.contains(ui.mouse_x, ui.mouse_y)) {
        ui.active = id;
        ui.focus_index = kb.pos;
    }
    if (kb.focused) {
        const mult: f32 = if (ui.kb_shift) 10 else 1;
        const step = (max - min) / 100.0 * mult;
        if (ui.kb_arrow_left) st.slider = @max(min, st.slider - step);
        if (ui.kb_arrow_right) st.slider = @min(max, st.slider + step);
    }
    if (ui.active == id and ui.mouse_down and prev.w > 0) {
        const frac = std.math.clamp((ui.mouse_x - prev.x) / prev.w, 0.0, 1.0);
        st.slider = min + frac * (max - min);
    }
    if (!ui.mouse_down) ui.active = 0;
    value.* = std.math.clamp(st.slider, min, max);
    st.slider = value.*;

    var vbuf: [32]u8 = undefined;
    const vtext = std.fmt.bufPrint(&vbuf, "{d:.1}", .{value.*}) catch "0";
    n.sem = .{
        .role = .slider,
        .value = try ui.allocator().dupe(u8, vtext),
        .actions = layout.Action.focus | layout.Action.set_value |
            layout.Action.increment | layout.Action.decrement,
    };

    if (prev.w > 0) {
        const track = layout.Rect{ .x = prev.x, .y = prev.y + prev.h / 2 - 2, .w = prev.w, .h = 4 };
        try ui.addRect(track, C.COLOR_BUTTON);
        const frac = if (max > min) (value.* - min) / (max - min) else 0;
        const hw: f32 = 8;
        const hx = prev.x + frac * (prev.w - hw * 2) + hw;
        try ui.addRect(.{ .x = hx - hw / 2, .y = prev.y + 2, .w = hw, .h = prev.h - 4 }, C.COLOR_TEXT);
    }
}

/// Checkbox with label. Returns true if toggled this frame.
pub fn checkbox(ui: *ui_mod.Ui, label: []const u8, value: *bool) !bool {
    const id = ui.next_id;
    ui.next_id += 1;
    const st = try ui.wstate(id, .{ .checkbox = value.* });
    const n = try ui.newNode();
    n.id = id;
    n.w = .{ .fixed = 18 };
    n.h = .{ .fixed = 18 };
    try ui.current().addChild(ui.allocator(), n);
    const kb = ui.beginFocusable(id);
    const prev = ui.prev_rects.get(id) orelse zero_rect;
    var toggled = false;
    if (ui.mouse_pressed and prev.contains(ui.mouse_x, ui.mouse_y)) {
        st.checkbox = !st.checkbox;
        toggled = true;
        ui.focus_index = kb.pos;
    }
    if (kb.focused and ui.activate_pressed) {
        st.checkbox = !st.checkbox;
        toggled = true;
    }
    value.* = st.checkbox;
    n.sem = .{
        .role = .checkbox,
        .name = try ui.allocator().dupe(u8, label),
        .checked = value.*,
        .actions = layout.Action.focus | layout.Action.press,
    };
    if (prev.w > 0) {
        try ui.addRect(prev, C.COLOR_BUTTON);
        if (st.checkbox) {
            const m: f32 = 4;
            try ui.addRect(.{ .x = prev.x + m, .y = prev.y + m, .w = prev.w - 2 * m, .h = prev.h - 2 * m }, C.COLOR_BUTTON_ACTIVE);
        }
        try ui.addText(prev.x + prev.w + 8, prev.y + prev.h - 4, label, C.COLOR_TEXT);
    }
    return toggled;
}

/// Scrollable single-selection list. `items` are the row strings; `sel` is the
/// selected index (-1 = none). Rows are clickable; wheel scrolls when hovered.
pub fn listView(ui: *ui_mod.Ui, w: f32, rows: u32, items: []const []const u8, sel: *i32) !void {
    const id = ui.next_id;
    ui.next_id += 1;
    const st = try ui.wstate(id, .{ .list = .{ .sel = sel.* } });
    const lh = lineH(ui);
    const n = try ui.newNode();
    n.id = id;
    n.w = .{ .fixed = w };
    n.h = .{ .fixed = lh * @as(f32, @floatFromInt(rows)) + 4 };
    try ui.current().addChild(ui.allocator(), n);

    const kb = ui.beginFocusable(id);
    if (kb.focused) {
        const last: i32 = @intCast(items.len -| 1);
        if (ui.kb_arrow_up) st.list.sel = @max(0, st.list.sel - 1);
        if (ui.kb_arrow_down) st.list.sel = @min(last, st.list.sel + 1);
    }
    const prev = ui.prev_rects.get(id) orelse zero_rect;
    if (prev.w > 0) {
        // wheel scroll when hovered
        if (prev.contains(ui.mouse_x, ui.mouse_y)) {
            for (ui.events) |e| {
                if (e == .wheel and e.wheel.dy != 0) st.list.scroll -= e.wheel.dy * lh;
            }
        }
        if (ui.mouse_pressed and prev.contains(ui.mouse_x, ui.mouse_y)) ui.focus_index = kb.pos;
        const max_scroll = @max(0, @as(f32, @floatFromInt(items.len)) * lh - (prev.h - 4));
        // scrollbar geometry (needed before click handling so thumb wins)
        const track_w: f32 = 3;
        const tx = prev.x + prev.w - track_w - 2;
        const ty = prev.y + 2;
        const th = prev.h - 4;
        const content_h = @as(f32, @floatFromInt(items.len)) * lh;
        const thumb_h = if (max_scroll > 0) @max(16, th * th / content_h) else th;
        const travel = th - thumb_h;
        const thumb_y = ty + (if (max_scroll > 0) st.list.scroll / max_scroll else 0) * travel;
        var engaged_drag = false;
        if (ui.mouse_pressed and max_scroll > 0) {
            if (ui.mouse_x >= tx - 3 and ui.mouse_x <= tx + track_w + 3 and
                ui.mouse_y >= thumb_y and ui.mouse_y <= thumb_y + thumb_h)
            {
                st.list.drag = true;
                st.list.grab = ui.mouse_y - thumb_y;
                engaged_drag = true;
            } else {
                st.list.drag = false; // pressed elsewhere cancels an in-flight drag
            }
        }
        if (st.list.drag and ui.mouse_down and max_scroll > 0) {
            const ny = @max(ty, @min(ty + travel, ui.mouse_y - st.list.grab));
            st.list.scroll = if (travel > 0) (ny - ty) / travel * max_scroll else 0;
        }
        if (!ui.mouse_down) st.list.drag = false;
        st.list.scroll = std.math.clamp(st.list.scroll, 0, max_scroll);
        // click a row (unless we engaged the scrollbar thumb)
        if (ui.mouse_pressed and !engaged_drag and prev.contains(ui.mouse_x, ui.mouse_y)) {
            const row = @as(i32, @intFromFloat(@floor((ui.mouse_y - prev.y - 2 + st.list.scroll) / lh)));
            if (row >= 0 and row < items.len) st.list.sel = row;
        }
        // draw
        try ui.addRect(prev, C.COLOR_PANEL);
        const first: usize = @intFromFloat(@floor(st.list.scroll / lh));
        var i: usize = first;
        while (i < items.len) : (i += 1) {
            const ry = prev.y + 2 + @as(f32, @floatFromInt(i)) * lh - st.list.scroll;
            if (ry + lh < prev.y + 2 or ry > prev.y + prev.h - 2) continue;
            const r = layout.Rect{ .x = prev.x + 2, .y = ry, .w = prev.w - 4, .h = lh };
            const is_sel = @as(i32, @intCast(i)) == st.list.sel;
            try ui.addRect(r, if (is_sel) C.COLOR_BUTTON_ACTIVE else C.COLOR_BUTTON);
            try ui.addText(r.x + 6, r.y + ascent(ui) * 0.8, items[i], if (is_sel) C.COLOR_VOID else C.COLOR_TEXT);
        }
        if (max_scroll > 0) {
            try ui.addRect(.{ .x = tx, .y = ty, .w = track_w, .h = th }, C.COLOR_BUTTON);
            try ui.addRect(.{ .x = tx, .y = thumb_y, .w = track_w, .h = thumb_h }, if (st.list.drag) C.COLOR_FOCUS_RING else C.COLOR_TEXT_DIM);
        }
    }
    sel.* = st.list.sel;
    const sel_text = if (st.list.sel >= 0 and st.list.sel < items.len) items[@intCast(st.list.sel)] else "";
    n.sem = .{
        .role = .list,
        .value = try ui.allocator().dupe(u8, sel_text),
        .actions = layout.Action.focus | layout.Action.set_value,
    };
}

/// Single-line text input. `buf` is a caller-owned []u8 used as storage;
/// contents persist in widget state across frames. Click to focus, then type.
pub fn textInput(ui: *ui_mod.Ui, w: f32, buf: []u8, hint: []const u8) ![]u8 {
    const id = ui.next_id;
    ui.next_id += 1;
    const st = try ui.wstate(id, .{ .text = .{ .len = 0, .cursor = 0 } });
    if (st.text.len == 0 and buf.len > 0) {
        const n = @min(buf.len, st.text.buf.len);
        @memcpy(st.text.buf[0..n], buf[0..n]);
        st.text.len = n;
        st.text.cursor = n;
    }
    const n = try ui.newNode();
    n.id = id;
    n.w = .{ .fixed = w };
    n.h = .{ .fixed = lineH(ui) + 10 };
    try ui.current().addChild(ui.allocator(), n);

    const kb = ui.beginFocusable(id);
    const prev = ui.prev_rects.get(id) orelse zero_rect;
    if (ui.mouse_pressed) {
        if (prev.contains(ui.mouse_x, ui.mouse_y)) {
            ui.active = id;
            ui.focus_index = kb.pos;
        } else if (ui.active == id) ui.active = 0;
    }
    const focused = ui.active == id or kb.focused;
    if (focused) {
        for (ui.events) |e| {
            switch (e) {
                .key => |k| {
                    if (!k.pressed) continue;
                    if (k.mods.ctrl() or k.mods.alt()) continue;
                    switch (k.key) {
                        .backspace => {
                            if (st.text.cursor > 0 and st.text.len > 0) {
                                const c = st.text.cursor;
                                @memcpy(st.text.buf[c - 1 .. st.text.len - 1], st.text.buf[c..st.text.len]);
                                st.text.len -= 1;
                                st.text.cursor -= 1;
                            }
                        },
                        .delete => {
                            if (st.text.cursor < st.text.len) {
                                const c = st.text.cursor;
                                @memcpy(st.text.buf[c .. st.text.len - 1], st.text.buf[c + 1 .. st.text.len]);
                                st.text.len -= 1;
                            }
                        },
                        .left => st.text.cursor = if (st.text.cursor > 0) st.text.cursor - 1 else 0,
                        .right => st.text.cursor = @min(st.text.cursor + 1, st.text.len),
                        .home => st.text.cursor = 0,
                        .end => st.text.cursor = st.text.len,
                        else => {
                            if (k.char) |c| {
                                if (c >= 0x20 and c < 0x7F and st.text.len < st.text.buf.len) {
                                    const ci = st.text.cursor;
                                    @memcpy(st.text.buf[ci + 1 .. st.text.len + 1], st.text.buf[ci..st.text.len]);
                                    st.text.buf[ci] = @intCast(c);
                                    st.text.len += 1;
                                    st.text.cursor += 1;
                                }
                            }
                        },
                    }
                },
                .paste => |p| {
                    for (p) |ch| {
                        if (ch >= 0x20 and ch < 0x7F and st.text.len < st.text.buf.len) {
                            const ci = st.text.cursor;
                            @memcpy(st.text.buf[ci + 1 .. st.text.len + 1], st.text.buf[ci..st.text.len]);
                            st.text.buf[ci] = ch;
                            st.text.len += 1;
                            st.text.cursor += 1;
                        }
                    }
                },
                else => {},
            }
        }
    }
    if (prev.w > 0) {
        try ui.addRect(prev, if (focused) C.COLOR_BUTTON_HOT else C.COLOR_BUTTON);
        const text = st.text.buf[0..st.text.len];
        if (text.len > 0) {
            try ui.addText(prev.x + 8, prev.y + prev.h - 7, text, C.COLOR_TEXT);
        } else {
            try ui.addText(prev.x + 8, prev.y + prev.h - 7, hint, C.COLOR_TEXT_DIM);
        }
        if (focused) {
            const before = text[0..@min(st.text.cursor, text.len)];
            const tw = (ui.atlas.measure(before) catch 0) / ui.scale;
            try ui.addRect(.{ .x = prev.x + 8 + tw, .y = prev.y + 5, .w = 2, .h = prev.h - 10 }, C.COLOR_TEXT);
        }
    }
    const final_text = st.text.buf[0..st.text.len];
    n.sem = .{
        .role = .text_field,
        .name = try ui.allocator().dupe(u8, hint),
        .description = try ui.allocator().dupe(u8, hint),
        .value = try ui.allocator().dupe(u8, final_text),
        .actions = layout.Action.focus | layout.Action.set_value,
    };
    return st.text.buf[0..st.text.len];
}

/// Tab bar. `sel` is the selected tab index.
pub fn tabs(ui: *ui_mod.Ui, labels: []const []const u8, sel: *i32) !void {
    const base_id = ui.next_id;
    ui.next_id += @intCast(labels.len);
    const st = try ui.wstate(base_id, .{ .tabs = sel.* });
    const n = try ui.newNode();
    n.id = base_id;
    n.dir = .row;
    n.gap = 4;
    n.h = .{ .fixed = lineH(ui) + 10 };
    n.w = .fit;
    n.sem = .{ .role = .tab_list, .name = "tabs" };
    try ui.current().addChild(ui.allocator(), n);
    const kb = ui.beginFocusable(base_id);
    if (kb.focused) {
        const last: i32 = @intCast(labels.len -| 1);
        if (ui.kb_arrow_left and st.tabs > 0) st.tabs -= 1;
        if (ui.kb_arrow_right and st.tabs < last) st.tabs += 1;
    }
    for (labels, 0..) |lab, i| {
        const tid = base_id + 1 + @as(u32, @intCast(i));
        const tn = try ui.newNode();
        tn.id = tid;
        tn.w = .{ .fixed = @max(64, ui.atlas.measure(lab) catch 0 + 24) };
        tn.h = .{ .fixed = lineH(ui) + 10 };
        try n.addChild(ui.allocator(), tn);
        const prev = ui.prev_rects.get(tid) orelse zero_rect;
        if (ui.mouse_pressed and prev.contains(ui.mouse_x, ui.mouse_y)) {
            st.tabs = @intCast(i);
            ui.focus_index = kb.pos;
        }
        const active = st.tabs == @as(i32, @intCast(i));
        tn.sem = .{
            .role = .tab,
            .name = try ui.allocator().dupe(u8, lab),
            .checked = active,
            .actions = layout.Action.focus | layout.Action.press,
        };
        if (prev.w > 0) {
            try ui.addRect(prev, if (active) C.COLOR_BUTTON_ACTIVE else C.COLOR_BUTTON);
            const tw = (ui.atlas.measure(lab) catch 0) / ui.scale;
            try ui.addText(prev.x + (prev.w - tw) / 2, prev.y + prev.h - 7, lab, if (active) C.COLOR_VOID else C.COLOR_TEXT);
        }
    }
    sel.* = st.tabs;
}

/// Floating help panel shown while the mouse hovers `hover_rect`.
/// Paint order: call at the end of onFrame so the panel lands on top.
pub fn tooltip(ui: *ui_mod.Ui, hover_rect: layout.Rect, text: []const u8) !void {
    if (text.len == 0) return;
    if (hover_rect.w <= 0 or hover_rect.h <= 0) return;
    if (!hover_rect.contains(ui.mouse_x, ui.mouse_y)) return;
    const lh = lineH(ui);
    const tw = (ui.atlas.measure(text) catch 0) / ui.scale;
    const pad_x: f32 = 10;
    const w = tw + 2 * pad_x;
    const h = lh + 12;
    var x = hover_rect.x;
    const max_x = @as(f32, ui.frame_w) - w - 4;
    if (x > max_x) x = max_x;
    var y = hover_rect.y + hover_rect.h + 4;
    if (y + h > @as(f32, ui.frame_h) - 2) y = hover_rect.y - h - 4; // flip above if no room below
    try ui.addRect(.{ .x = x, .y = y, .w = w, .h = h }, C.COLOR_BUTTON_HOT);
    try ui.addRect(.{ .x = x, .y = y, .w = w, .h = 1 }, C.COLOR_FOCUS_RING); // hairline top
    try ui.addText(x + pad_x, y + h - 6, text, C.COLOR_TEXT);
}

/// Progress bar, frac in [0,1].
pub fn progress(ui: *ui_mod.Ui, w: f32, frac: f32) !void {
    const id = ui.next_id;
    ui.next_id += 1;
    const n = try ui.newNode();
    n.id = id;
    n.w = .{ .fixed = w };
    n.h = .{ .fixed = 8 };
    try ui.current().addChild(ui.allocator(), n);
    var pbuf: [32]u8 = undefined;
    const ptext = std.fmt.bufPrint(&pbuf, "{d:.0}%", .{std.math.clamp(frac, 0, 1) * 100}) catch "";
    n.sem = .{ .role = .progress_indicator, .value = try ui.allocator().dupe(u8, ptext) };
    const prev = ui.prev_rects.get(id) orelse zero_rect;
    if (prev.w > 0) {
        try ui.addRect(prev, C.COLOR_BUTTON);
        const f = std.math.clamp(frac, 0, 1);
        try ui.addRect(.{ .x = prev.x, .y = prev.y, .w = prev.w * f, .h = prev.h }, C.COLOR_BUTTON_ACTIVE);
    }
}

pub const MenuItem = struct { label: []const u8, disabled: bool = false };

/// Right-click context menu, declared LAST so it paints above everything.
/// Opens on BTN_RIGHT inside `anchor`; arrow keys move selection, Enter
/// activates, Esc closes, click outside closes. Returns the activated item
/// index this frame, or null.
pub fn contextMenu(ui: *ui_mod.Ui, anchor: layout.Rect, items: []const MenuItem) !?usize {
    const BTN_RIGHT: u32 = 0x111;
    const PAD_X: f32 = 12;
    const ITEM_H: f32 = lineH(ui) + 8;
    if (items.len == 0) return null;

    const id = ui.next_id;
    ui.next_id += 1;
    const st = try ui.wstate(id, .{ .menu = .{} });
    const n = try ui.newNode();
    n.id = id;
    n.kind = .none;
    n.w = .{ .fixed = 0 };
    n.h = .{ .fixed = 0 };
    try ui.current().addChild(ui.allocator(), n);

    // right-click inside anchor opens at cursor
    for (ui.events) |e| switch (e) {
        .mouse_button => |b| {
            if (b.button == BTN_RIGHT and b.pressed and anchor.contains(ui.mouse_x, ui.mouse_y)) {
                st.menu.open = true;
                st.menu.x = ui.mouse_x;
                st.menu.y = ui.mouse_y;
                st.menu.sel = 0;
            }
        },
        else => {},
    };
    if (!st.menu.open) return null;

    // measure the widest label for panel sizing
    var menu_w: f32 = 64;
    for (items) |it| {
        const w = (ui.atlas.measure(it.label) catch 0) / ui.scale + 2 * PAD_X;
        if (w > menu_w) menu_w = w;
    }
    const menu_h: f32 = 2 + @as(f32, @floatFromInt(items.len)) * ITEM_H + 2;

    // keyboard navigation while open
    var activated: ?usize = null;
    for (ui.events) |e| switch (e) {
        .key => |k| {
            if (!k.pressed) continue;
            switch (k.key) {
                .up => st.menu.sel = if (st.menu.sel > 0) st.menu.sel - 1 else @intCast(items.len - 1),
                .down => st.menu.sel = if (st.menu.sel + 1 < @as(i32, @intCast(items.len))) st.menu.sel + 1 else 0,
                .enter, .keypad_enter, .space => {
                    const i: usize = @intCast(st.menu.sel);
                    if (i < items.len and !items[i].disabled) {
                        activated = i;
                        st.menu.open = false;
                    }
                },
                .esc => st.menu.open = false,
                else => {},
            }
        },
        else => {},
    };

    // click rows (and handle click outside -> close)
    const panel = layout.Rect{ .x = st.menu.x, .y = st.menu.y, .w = menu_w, .h = menu_h };
    for (items, 0..) |it, i| {
        if (it.disabled) continue;
        const r = layout.Rect{ .x = panel.x + 1, .y = panel.y + 1 + @as(f32, @floatFromInt(i)) * ITEM_H, .w = panel.w - 2, .h = ITEM_H };
        if (ui.mouse_pressed and r.contains(ui.mouse_x, ui.mouse_y)) {
            activated = i;
            st.menu.open = false;
        }
    }
    if (ui.mouse_pressed and !panel.contains(ui.mouse_x, ui.mouse_y)) st.menu.open = false;
    if (!st.menu.open) return activated;

    // paint: panel + hairline border + rows with hover/sel highlight
    try ui.addRect(panel, C.COLOR_PANEL);
    try ui.addRect(.{ .x = panel.x, .y = panel.y, .w = panel.w, .h = 1 }, C.COLOR_FOCUS_RING);
    try ui.addRect(.{ .x = panel.x, .y = panel.y + panel.h - 1, .w = panel.w, .h = 1 }, C.COLOR_FOCUS_RING);
    try ui.addRect(.{ .x = panel.x, .y = panel.y, .w = 1, .h = panel.h }, C.COLOR_FOCUS_RING);
    try ui.addRect(.{ .x = panel.x + panel.w - 1, .y = panel.y, .w = 1, .h = panel.h }, C.COLOR_FOCUS_RING);
    for (items, 0..) |it, i| {
        const r = layout.Rect{ .x = panel.x + 2, .y = panel.y + 2 + @as(f32, @floatFromInt(i)) * ITEM_H, .w = panel.w - 4, .h = ITEM_H };
        const hovered = r.contains(ui.mouse_x, ui.mouse_y);
        if (hovered or st.menu.sel == @as(i32, @intCast(i))) {
            try ui.addRect(r, C.COLOR_BUTTON_HOT);
        }
        if (hovered) st.menu.sel = @intCast(i);
        const tcol: u32 = if (it.disabled) C.COLOR_TEXT_DIM else C.COLOR_TEXT;
        try ui.addText(r.x + PAD_X, r.y + r.h - 4, it.label, tcol);
    }
    return activated;
}

/// Row-label provider for `virtualList`: fills `buf` with the label for
/// row `row` and returns the filled slice. Called only for visible rows
/// (plus at most the selected row for semantics), so it may format from
/// an index instead of materializing row strings.
pub const RowProvider = struct {
    ctx: *anyopaque,
    label: *const fn (ctx: *anyopaque, row: u32, buf: []u8) []const u8,
};

/// O(visible) virtualized list over `row_count` rows (100k+ rows cost the
/// same per frame as 10: only rows intersecting the viewport are labeled
/// and drawn). `sel` is the selected row (-1 = none). Keyboard when
/// focused: Up/Down step, PageUp/PageDown jump a viewport, Home/End go
/// to the ends; the viewport scrolls to keep the selection visible.
/// Mouse wheel scrolls when hovered; clicking a row selects it.
pub fn virtualList(ui: *ui_mod.Ui, w: f32, h_px: f32, row_count: u32, sel: *i32, provider: RowProvider) !void {
    const id = ui.next_id;
    ui.next_id += 1;
    const st = try ui.wstate(id, .{ .vlist = .{ .sel = sel.* } });
    const lh = lineH(ui);
    const n = try ui.newNode();
    n.id = id;
    n.w = .{ .fixed = w };
    n.h = .{ .fixed = h_px };
    try ui.current().addChild(ui.allocator(), n);

    const kb = ui.beginFocusable(id);
    st.vlist.sel = sel.*;
    if (kb.focused and row_count > 0) {
        const last: i32 = @intCast(row_count - 1);
        const page: i32 = @max(1, @as(i32, @intFromFloat(@floor(h_px / lh))));
        if (ui.kb_arrow_up) st.vlist.sel = @max(0, st.vlist.sel - 1);
        if (ui.kb_arrow_down) st.vlist.sel = @min(last, st.vlist.sel + 1);
        for (ui.events) |e| {
            if (e != .key) continue;
            const k = e.key;
            if (!k.pressed) continue;
            switch (k.key) {
                .page_up => st.vlist.sel = @max(0, st.vlist.sel - page),
                .page_down => st.vlist.sel = @min(last, st.vlist.sel + page),
                .home => st.vlist.sel = 0,
                .end => st.vlist.sel = last,
                else => {},
            }
        }
        if (st.vlist.sel < 0) st.vlist.sel = 0;
    }
    const prev = ui.prev_rects.get(id) orelse zero_rect;
    if (prev.w > 0) {
        if (prev.contains(ui.mouse_x, ui.mouse_y)) {
            for (ui.events) |e| {
                if (e == .wheel and e.wheel.dy != 0) st.vlist.scroll -= e.wheel.dy * lh * 3;
            }
        }
        const content_h = @as(f32, @floatFromInt(row_count)) * lh;
        const max_scroll = @max(0, content_h - (prev.h - 4));
        st.vlist.scroll = std.math.clamp(st.vlist.scroll, 0, max_scroll);
        // Keep the selection visible after keyboard/programmatic changes.
        if (st.vlist.sel >= 0) {
            const sel_y = @as(f32, @floatFromInt(st.vlist.sel)) * lh;
            if (sel_y < st.vlist.scroll) st.vlist.scroll = sel_y;
            if (sel_y + lh > st.vlist.scroll + (prev.h - 4)) st.vlist.scroll = sel_y + lh - (prev.h - 4);
            st.vlist.scroll = std.math.clamp(st.vlist.scroll, 0, max_scroll);
        }
        try ui.addRect(prev, C.COLOR_PANEL);
        // O(visible): jump straight to the first row under the scroll
        // offset; never iterate rows outside the viewport.
        const first: u32 = @intFromFloat(@floor(st.vlist.scroll / lh));
        var lbuf: [128]u8 = undefined;
        var row: u32 = first;
        while (row < row_count) : (row += 1) {
            const ry = prev.y + 2 + @as(f32, @floatFromInt(row)) * lh - st.vlist.scroll;
            if (ry + lh < prev.y + 2) continue;
            if (ry > prev.y + prev.h - 2) break;
            const r = layout.Rect{ .x = prev.x + 2, .y = ry, .w = prev.w - 4, .h = lh };
            const is_sel = @as(i32, @intCast(row)) == st.vlist.sel;
            try ui.addRect(r, if (is_sel) C.COLOR_BUTTON_ACTIVE else C.COLOR_BUTTON);
            const text = provider.label(provider.ctx, row, &lbuf);
            // Own the label for this frame (provider buffer is reused).
            try ui.addText(r.x + 6, r.y + ascent(ui) * 0.8, try ui.allocator().dupe(u8, text), if (is_sel) C.COLOR_VOID else C.COLOR_TEXT);
            if (ui.mouse_pressed and r.contains(ui.mouse_x, ui.mouse_y)) {
                st.vlist.sel = @intCast(row);
                ui.focus_index = kb.pos;
            }
        }
    }
    sel.* = st.vlist.sel;
    var sel_buf: [128]u8 = undefined;
    const sel_text: []const u8 = if (st.vlist.sel >= 0 and st.vlist.sel < @as(i32, @intCast(row_count)))
        provider.label(provider.ctx, @intCast(st.vlist.sel), &sel_buf)
    else
        "";
    n.sem = .{
        .role = .list,
        .value = try ui.allocator().dupe(u8, sel_text),
        .actions = layout.Action.focus | layout.Action.set_value,
    };
}
