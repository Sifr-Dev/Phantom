//! Client-side key repeat.
//!
//! Wayland pushes `wl_keyboard.repeat_info(rate, delay)` and expects the
//! client to synthesise repeated key events; the compositor never sends
//! them. Until this module existed Phantom ignored that event, so holding
//! Backspace deleted one character and holding an arrow key moved one cell,
//! the most visible text-editing defect the framework had at the time.
//!
//! The scheduler is a pure state machine over an explicit clock so it can be
//! tested without a compositor: `press` arms it, `release`/`reset` disarm it,
//! and `take` returns every repeat that is due at a given timestamp. Delivering
//! those events is the runtime's job.
//!
//! Policy, matching GTK/Qt behaviour rather than repeating blindly:
//!   * repeat never applies to modifiers, locks, `Esc` or `F1`–`F12`;
//!   * repeats are suppressed while Ctrl or Alt is held, so command shortcuts
//!     (Ctrl+C, Ctrl+Q, Alt+Left) fire once per physical press;
//!   * a printable key with no character (dead key / compose prefix) does not
//!     repeat, because there is nothing to insert;
//!   * at most `max_repeats_per_frame` events are emitted per call. After a
//!     stall the schedule resynchronises instead of replaying a burst, which
//!     keeps a paused tab from dumping a hundred deletions on resume.

const std = @import("std");
const input = @import("input.zig");

pub const KeyRepeat = struct {
    /// Upper bound on repeats delivered in one frame; protects against a
    /// long stall (debugger, suspend) producing a flood of edits.
    pub const max_repeats_per_frame: usize = 8;

    /// Repetitions per second; 0 means the compositor asked for no repeat.
    rate_hz: u32 = 0,
    /// Delay before the first repeat, nanoseconds.
    delay_ns: i64 = 0,
    /// Inter-key interval while repeating, nanoseconds. 0 = disabled.
    interval_ns: i64 = 0,

    /// Template for the repeated event: the physical press that armed it.
    held: ?input.KeyEvent = null,
    /// Monotonic deadline of the next repeat.
    next_ns: i64 = 0,

    pub fn enabled(self: *const KeyRepeat) bool {
        return self.held != null and self.interval_ns > 0;
    }

    /// Apply `wl_keyboard.repeat_info`. Negative or zero values disable
    /// repeat, exactly as the protocol specifies; absurd values from a hostile
    /// compositor are clamped (200 Hz, 10 s delay) rather than trusted.
    pub fn setInfo(self: *KeyRepeat, rate: i32, delay: i32, now_ns: i64) void {
        const rate_u: u32 = if (rate > 0) @intCast(@min(rate, 200)) else 0;
        const delay_ms: u32 = if (delay > 0) @intCast(@min(delay, 10_000)) else 0;
        self.rate_hz = rate_u;
        self.delay_ns = @as(i64, delay_ms) * std.time.ns_per_ms;
        self.interval_ns = if (rate_u == 0 or delay_ms == 0)
            0
        else
            @divTrunc(std.time.ns_per_s, @as(i64, rate_u));
        if (self.interval_ns == 0) {
            self.held = null;
        } else if (self.held != null) {
            // Re-arm against the new rate from now, not from a stale deadline.
            self.next_ns = now_ns + self.interval_ns;
        }
    }

    /// Whether a physical press is eligible for repeat.
    pub fn repeatable(ev: input.KeyEvent) bool {
        if (!ev.pressed) return false;
        if (ev.mods.ctrl() or ev.mods.alt()) return false;
        return switch (ev.key) {
            .left_ctrl, .right_ctrl, .left_shift, .right_shift, .left_alt, .right_alt => false,
            .caps_lock, .num_lock, .scroll_lock, .unknown, .esc => false,
            .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12 => false,
            .printable => ev.char != null,
            else => true,
        };
    }

    /// A physical key went down. The most recent eligible key wins; the
    /// compositor's delay starts now.
    pub fn press(self: *KeyRepeat, ev: input.KeyEvent, now_ns: i64) void {
        if (!KeyRepeat.repeatable(ev) or self.interval_ns == 0) return;
        self.held = ev;
        self.next_ns = now_ns + self.delay_ns;
    }

    /// The physical key with this evdev code was released.
    pub fn release(self: *KeyRepeat, code: u32) void {
        if (self.held) |h| {
            if (h.code == code) self.held = null;
        }
    }

    /// Drop all repeat state (keyboard focus left the surface, window closed).
    pub fn reset(self: *KeyRepeat) void {
        self.held = null;
    }

    /// Next moment at which `take` would emit something, or null.
    pub fn nextDeadline(self: *const KeyRepeat) ?i64 {
        if (!self.enabled()) return null;
        return self.next_ns;
    }

    pub fn due(self: *const KeyRepeat, now_ns: i64) bool {
        return self.enabled() and now_ns >= self.next_ns;
    }

    /// Collect every repeat due at `now_ns` into `out`, up to
    /// `max_repeats_per_frame`, and return how many were written. Each
    /// returned event has `pressed = true` and `repeat = true`.
    pub fn take(self: *KeyRepeat, now_ns: i64, out: *[max_repeats_per_frame]input.KeyEvent) usize {
        if (!self.enabled() or now_ns < self.next_ns) return 0;
        const held = self.held.?;
        var n: usize = 0;
        while (n < out.len and self.next_ns <= now_ns) : (n += 1) {
            var ev = held;
            ev.pressed = true;
            ev.repeat = true;
            out[n] = ev;
            self.next_ns += self.interval_ns;
        }
        if (n == out.len and self.next_ns <= now_ns) {
            // Stalled longer than the burst allows: skip the backlog so the
            // next repeat lands one interval from now.
            self.next_ns = now_ns + self.interval_ns;
        }
        return n;
    }
};

// ---------------------------------------------------------------------------
// Tests: a scripted clock, no compositor.
// ---------------------------------------------------------------------------

const ns = std.time.ns_per_ms;

fn key(code: u32, k: input.Key, char: ?u21) input.KeyEvent {
    return .{ .code = code, .key = k, .char = char, .mods = .{}, .pressed = true };
}

test "repeat_info: 25 Hz / 500 ms becomes a 40 ms interval" {
    var kr = KeyRepeat{};
    kr.setInfo(25, 500, 0);
    try std.testing.expectEqual(@as(u32, 25), kr.rate_hz);
    try std.testing.expectEqual(@as(i64, 500 * ns), kr.delay_ns);
    try std.testing.expectEqual(@as(i64, 40 * ns), kr.interval_ns);
    try std.testing.expect(!kr.enabled()); // nothing held yet
}

test "repeat_info: rate or delay zero disables, hostile values clamp" {
    var kr = KeyRepeat{};
    kr.press(key(14, .backspace, null), 0);

    kr.setInfo(0, 500, 0);
    try std.testing.expectEqual(@as(i64, 0), kr.interval_ns);
    try std.testing.expect(kr.held == null);

    kr.setInfo(-5, -1, 0);
    try std.testing.expectEqual(@as(i64, 0), kr.interval_ns);

    kr.setInfo(1_000_000, 1_000_000, 0);
    try std.testing.expectEqual(@as(u32, 200), kr.rate_hz);
    try std.testing.expectEqual(@as(i64, 10_000 * ns), kr.delay_ns);
}

test "delay then steady repeat at the requested rate" {
    var kr = KeyRepeat{};
    kr.setInfo(25, 500, 0); // 40 ms interval
    try std.testing.expect(KeyRepeat.repeatable(key(14, .backspace, null)));
    kr.press(key(14, .backspace, null), 0);

    var out: [KeyRepeat.max_repeats_per_frame]input.KeyEvent = undefined;
    try std.testing.expectEqual(@as(usize, 0), kr.take(499 * ns, &out));

    try std.testing.expectEqual(@as(usize, 1), kr.take(500 * ns, &out));
    try std.testing.expect(out[0].repeat);
    try std.testing.expect(out[0].pressed);
    try std.testing.expectEqual(@as(u32, 14), out[0].code);
    try std.testing.expectEqual(input.Key.backspace, out[0].key);

    // Next repeat is exactly one interval later.
    try std.testing.expectEqual(@as(usize, 0), kr.take(539 * ns, &out));
    try std.testing.expectEqual(@as(usize, 1), kr.take(540 * ns, &out));
}

test "catch-up is bounded and the schedule resynchronises" {
    var kr = KeyRepeat{};
    kr.setInfo(50, 100, 0); // 20 ms interval
    kr.press(key(30, .printable, 'a'), 0);

    var out: [KeyRepeat.max_repeats_per_frame]input.KeyEvent = undefined;
    // 3.5 s of stall would be 175 repeats; only the burst cap is emitted.
    try std.testing.expectEqual(KeyRepeat.max_repeats_per_frame, kr.take(3_600 * ns, &out));
    // …and the backlog is dropped, so the next repeat is one interval later.
    try std.testing.expectEqual(@as(usize, 0), kr.take(3_619 * ns, &out));
    try std.testing.expectEqual(@as(usize, 1), kr.take(3_620 * ns, &out));
}

test "release and focus loss stop repeats" {
    var kr = KeyRepeat{};
    kr.setInfo(25, 0, 0);
    // delay 0 means the compositor disabled repeat; make a real config.
    kr.setInfo(25, 500, 0);
    kr.press(key(106, .right, null), 0);
    try std.testing.expect(kr.due(500 * ns));

    kr.release(999);
    try std.testing.expect(kr.due(500 * ns));
    kr.release(106);
    try std.testing.expect(!kr.due(500 * ns));

    var out: [KeyRepeat.max_repeats_per_frame]input.KeyEvent = undefined;
    try std.testing.expectEqual(@as(usize, 0), kr.take(1_000 * ns, &out));

    kr.press(key(106, .right, null), 0);
    kr.reset();
    try std.testing.expect(!kr.due(1_000 * ns));
}

test "policy: modifiers, locks, Esc, F-keys and dead keys never repeat" {
    var kr = KeyRepeat{};
    kr.setInfo(25, 500, 0);
    const excluded = [_]input.KeyEvent{
        key(29, .left_ctrl, null),
        key(42, .left_shift, null),
        key(58, .caps_lock, null),
        key(1, .esc, null),
        key(59, .f1, null),
        key(30, .printable, null), // dead key: no character to insert
    };
    for (excluded) |ev| {
        kr.press(ev, 0);
        try std.testing.expect(kr.held == null);
    }
    // A released key is not a press.
    var up = key(14, .backspace, null);
    up.pressed = false;
    kr.press(up, 0);
    try std.testing.expect(kr.held == null);
}

test "policy: Ctrl/Alt chords fire once, never on a timer" {
    var kr = KeyRepeat{};
    kr.setInfo(25, 500, 0);
    var ev = key(46, .printable, 'c');
    ev.mods = .{ .raw = 0x4 }; // ctrl
    kr.press(ev, 0);
    try std.testing.expect(kr.held == null);

    var alt = key(105, .left, null);
    alt.mods = .{ .raw = 0x8 };
    kr.press(alt, 0);
    try std.testing.expect(kr.held == null);
}

test "policy: Tab, Enter, Space and editing keys repeat" {
    var kr = KeyRepeat{};
    kr.setInfo(25, 500, 0);
    const included = [_]input.KeyEvent{
        key(15, .tab, 0x09),
        key(28, .enter, 0x0D),
        key(57, .space, ' '),
        key(14, .backspace, null),
        key(111, .delete, null),
        key(103, .up, null),
        key(108, .page_down, null),
        key(102, .home, null),
        key(30, .printable, 'a'),
    };
    for (included) |ev| {
        kr.press(ev, 0);
        try std.testing.expect(kr.held != null);
        kr.reset();
    }
}

test "re-arming mid-hold measures from the new configuration" {
    var kr = KeyRepeat{};
    kr.setInfo(20, 100, 0); // 50 ms interval
    kr.press(key(14, .backspace, null), 0);
    kr.setInfo(50, 100, 1_000 * ns); // 20 ms interval, now at t=1 s
    try std.testing.expectEqual(@as(i64, 1_020 * ns), kr.next_ns);
}
