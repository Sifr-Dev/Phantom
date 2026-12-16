//! Optional in-process measurement for reproducible benchmarks.
//!
//! Enabled only when `PHANTOM_METRICS_JSON` names an output file. The runtime
//! then records, without changing behaviour on the fast path:
//!
//!   * frame interval (present completion to present completion),
//!   * queued-event latency (`postEvent` → the frame that consumes it),
//!   * CPU time per frame (`getrusage` user+sys delta),
//!   * peak resident set size (VmHWM from /proc/self/status),
//!   * internal startup (runtime init → first presented frame).
//!
//! At exit it writes one JSON object and prints it as `PHANTOM_METRICS {...}`.
//! The external harness (`tools/bench/run.sh`) also measures spawn → first
//! frame wall time, which is the number comparable with other toolkits.
const std = @import("std");

pub const Percentiles = struct {
    p50: f64 = 0,
    p95: f64 = 0,
    p99: f64 = 0,
    min: f64 = 0,
    max: f64 = 0,
};

pub fn percentiles(sorted_ns: []const i64) Percentiles {
    if (sorted_ns.len == 0) return .{};
    return .{
        .p50 = @as(f64, @floatFromInt(sorted_ns[nearestIndex(sorted_ns.len, 50)])) / 1e6,
        .p95 = @as(f64, @floatFromInt(sorted_ns[nearestIndex(sorted_ns.len, 95)])) / 1e6,
        .p99 = @as(f64, @floatFromInt(sorted_ns[nearestIndex(sorted_ns.len, 99)])) / 1e6,
        .min = @as(f64, @floatFromInt(sorted_ns[0])) / 1e6,
        .max = @as(f64, @floatFromInt(sorted_ns[sorted_ns.len - 1])) / 1e6,
    };
}

fn nearestIndex(n: usize, pct: usize) usize {
    if (n == 1) return 0;
    const idx = (pct * (n - 1) + 50) / 100;
    return @min(idx, n - 1);
}

pub fn nowNs() i64 {
    var ts: std.os.linux.timespec = undefined;
    _ = std.os.linux.clock_gettime(.MONOTONIC, &ts);
    return ts.sec * 1_000_000_000 + ts.nsec;
}

fn cpuNs() i64 {
    const ru = std.posix.getrusage(std.posix.rusage.SELF);
    const u: i64 = @as(i64, @intCast(ru.utime.sec)) * 1_000_000_000 + @as(i64, @intCast(ru.utime.usec)) * 1000;
    const s: i64 = @as(i64, @intCast(ru.stime.sec)) * 1_000_000_000 + @as(i64, @intCast(ru.stime.usec)) * 1000;
    return u + s;
}

pub const Rss = struct { peak: u64 = 0, current: u64 = 0 };

/// Peak and current resident set size in kB, from /proc/self/status.
/// Reads the whole file (status is a few kB and grows with more mappings), so
/// VmHWM is never missed because of a short first read.
fn rssKb() Rss {
    var out: Rss = .{};
    const fd = std.posix.openat(std.posix.AT.FDCWD, "/proc/self/status", .{ .ACCMODE = .RDONLY }, 0) catch return out;
    defer _ = std.c.close(fd);
    var buf: [8192]u8 = undefined;
    var n: usize = 0;
    while (n < buf.len) {
        const got = std.os.linux.read(fd, buf[n..].ptr, buf.len - n);
        if (@as(isize, @bitCast(got)) <= 0) break;
        n += got;
    }
    var lines = std.mem.splitScalar(u8, buf[0..n], '\n');
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, line, "VmHWM:")) {
            out.peak = firstNumber(line) orelse 0;
        } else if (std.mem.startsWith(u8, line, "VmRSS:")) {
            out.current = firstNumber(line) orelse 0;
        }
    }
    return out;
}

fn firstNumber(line: []const u8) ?u64 {
    var i: usize = 0;
    while (i < line.len and (line[i] < '0' or line[i] > '9')) i += 1;
    var j = i;
    while (j < line.len and line[j] >= '0' and line[j] <= '9') j += 1;
    if (j == i) return null;
    return std.fmt.parseInt(u64, line[i..j], 10) catch null;
}

pub const Metrics = struct {
    enabled: bool = false,
    path: []const u8 = "",
    intervals_ns: std.ArrayList(i64) = .empty,
    latency_ns: std.ArrayList(i64) = .empty,
    /// GPU timestamp samples (microseconds/frame) reported by the runtime
    /// from VkQueryPool timestamps; empty when unsupported (period == 0).
    gpu_us: std.ArrayList(f64) = .empty,
    init_ns: i64 = 0,
    first_present_ns: i64 = 0,
    last_present_ns: i64 = 0,
    posted_ns: i64 = 0,
    cpu_first_ns: i64 = 0,
    cpu_last_ns: i64 = 0,
    frames: u64 = 0,
    posted_total: u64 = 0,
    written: bool = false,

    /// Read `PHANTOM_METRICS_JSON`. When unset, every method is a no-op.
    pub fn fromEnv() Metrics {
        const path = std.c.getenv("PHANTOM_METRICS_JSON") orelse return .{};
        return .{
            .enabled = true,
            .path = std.mem.span(path),
            .init_ns = nowNs(),
        };
    }

    pub fn deinit(self: *Metrics) void {
        self.intervals_ns.deinit(std.heap.page_allocator);
        self.latency_ns.deinit(std.heap.page_allocator);
        self.gpu_us.deinit(std.heap.page_allocator);
    }

    /// Record one frame's GPU timestamp (microseconds). No-op when metrics
    /// are disabled; the runtime only calls this when the driver supplied
    /// a sample (`GpuText.lastGpuUs()` non-null).
    pub fn recordGpuUs(self: *Metrics, us: f64) void {
        if (!self.enabled) return;
        self.gpu_us.append(std.heap.page_allocator, us) catch {};
    }

    /// A frame was presented. Records the interval since the previous frame
    /// and, if events were queued since then, their dispatch→present latency.
    pub fn markPresent(self: *Metrics, now: i64) void {
        if (!self.enabled) return;
        self.frames += 1;
        if (self.first_present_ns == 0) {
            self.first_present_ns = now;
            self.cpu_first_ns = cpuNs();
        } else {
            self.intervals_ns.append(std.heap.page_allocator, now - self.last_present_ns) catch {};
        }
        self.last_present_ns = now;
        if (self.posted_ns != 0) {
            self.latency_ns.append(std.heap.page_allocator, now - self.posted_ns) catch {};
            self.posted_ns = 0;
        }
        self.cpu_last_ns = cpuNs();
    }

    /// An event was queued for the next frame; starts (or keeps) the latency
    /// clock. Repeated posts before a present are measured as one sample.
    pub fn markPosted(self: *Metrics, now: i64) void {
        if (!self.enabled) return;
        if (self.posted_ns == 0) {
            self.posted_ns = now;
            self.posted_total += 1;
        }
    }

    pub fn printFirstFrame(self: *Metrics, now: i64) void {
        if (!self.enabled or self.first_present_ns != 0) return;
        std.debug.print("PHANTOM_FIRST_FRAME init_to_first_frame_ms={d:.3}\n", .{
            @as(f64, @floatFromInt(now - self.init_ns)) / 1e6,
        });
    }

    /// Percentile summary of recorded frame intervals, for in-process logging.
    /// Copies the samples, so the recorded series survives the call.
    pub fn frameSummary(self: *Metrics, buf: []u8) []const u8 {
        const sorted = std.heap.page_allocator.dupe(i64, self.intervals_ns.items) catch return "";
        defer std.heap.page_allocator.free(sorted);
        std.mem.sort(i64, sorted, {}, std.sort.asc(i64));
        const p = percentiles(sorted);
        return std.fmt.bufPrint(buf, "p50={d:.3} p95={d:.3} p99={d:.3}", .{ p.p50, p.p95, p.p99 }) catch "";
    }

    /// Write and print the JSON summary. Safe to call once at shutdown.
    pub fn write(self: *Metrics) void {
        if (!self.enabled or self.written) return;
        self.written = true;
        const allocator = std.heap.page_allocator;
        const measured_frames: usize = self.intervals_ns.items.len;

        const frame_sorted = allocator.dupe(i64, self.intervals_ns.items) catch return;
        defer allocator.free(frame_sorted);
        std.mem.sort(i64, frame_sorted, {}, std.sort.asc(i64));
        const fp = percentiles(frame_sorted);

        const lat_sorted = allocator.dupe(i64, self.latency_ns.items) catch return;
        defer allocator.free(lat_sorted);
        std.mem.sort(i64, lat_sorted, {}, std.sort.asc(i64));
        const lp = percentiles(lat_sorted);

        var current_rss: u64 = 0;
        var peak_rss: u64 = 0;
        {
            const r = rssKb();
            current_rss = r.current;
            peak_rss = r.peak;
        }
        const cpu_delta_ns: i64 = @max(0, self.cpu_last_ns - self.cpu_first_ns);
        const cpu_ms_per_frame: f64 = if (measured_frames == 0) 0 else @as(f64, @floatFromInt(cpu_delta_ns)) / 1e6 / @as(f64, @floatFromInt(measured_frames));
        const startup_ms: f64 = if (self.first_present_ns == 0) 0 else @as(f64, @floatFromInt(self.first_present_ns - self.init_ns)) / 1e6;

        var buf = std.ArrayList(u8).empty;
        defer buf.deinit(allocator);
        buf.print(allocator, "{{\"tool\":\"phantom\",\"frames\":{d},\"startup_ms\":{d:.3},\"cpu_ms_per_frame\":{d:.4},", .{ self.frames, startup_ms, cpu_ms_per_frame }) catch return;
        buf.print(allocator, "\"rss_peak_kb\":{d},\"rss_current_kb\":{d},", .{ peak_rss, current_rss }) catch return;
        buf.print(allocator, "\"frame_ms\":{{\"p50\":{d:.3},\"p95\":{d:.3},\"p99\":{d:.3},\"min\":{d:.3},\"max\":{d:.3}}},", .{ fp.p50, fp.p95, fp.p99, fp.min, fp.max }) catch return;
        if (self.gpu_us.items.len == 0) {
            buf.appendSlice(allocator, "\"gpu_us\":null,") catch return;
        } else {
            const gpu_sorted = allocator.dupe(f64, self.gpu_us.items) catch return;
            defer allocator.free(gpu_sorted);
            std.mem.sort(f64, gpu_sorted, {}, std.sort.asc(f64));
            const gp50 = gpu_sorted[nearestIndex(gpu_sorted.len, 50)];
            const gp95 = gpu_sorted[nearestIndex(gpu_sorted.len, 95)];
            const gp99 = gpu_sorted[nearestIndex(gpu_sorted.len, 99)];
            var gsum: f64 = 0;
            for (gpu_sorted) |v| gsum += v;
            const gmean = gsum / @as(f64, @floatFromInt(gpu_sorted.len));
            buf.print(allocator, "\"gpu_us\":{{\"p50\":{d:.3},\"p95\":{d:.3},\"p99\":{d:.3},\"mean\":{d:.3},\"n\":{d}}},", .{ gp50, gp95, gp99, gmean, gpu_sorted.len }) catch return;
        }
        if (lat_sorted.len == 0) {
            buf.appendSlice(allocator, "\"latency_ms\":null") catch return;
        } else {
            buf.print(allocator, "\"latency_ms\":{{\"p50\":{d:.3},\"p95\":{d:.3},\"p99\":{d:.3},\"n\":{d},\"posted\":{d}}}", .{ lp.p50, lp.p95, lp.p99, lat_sorted.len, self.posted_total }) catch return;
        }
        buf.appendSlice(allocator, "}") catch return;

        if (self.path.len != 0) {
            const fd = std.posix.openat(std.posix.AT.FDCWD, self.path, .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true }, 0o644) catch null;
            if (fd) |f| {
                defer _ = std.c.close(f);
                _ = std.os.linux.write(f, buf.items.ptr, buf.items.len);
            }
        }
        std.debug.print("PHANTOM_METRICS {s}\n", .{buf.items});
    }
};

test "percentiles: known series" {
    var v = [_]i64{ 1_000_000, 2_000_000, 3_000_000, 4_000_000, 5_000_000, 6_000_000, 7_000_000, 8_000_000, 9_000_000, 10_000_000, 11_000_000 };
    const p = percentiles(&v);
    try std.testing.expectApproxEqAbs(@as(f64, 6.0), p.p50, 0.001);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), p.min, 0.001);
    try std.testing.expectApproxEqAbs(@as(f64, 11.0), p.max, 0.001);
    try std.testing.expectApproxEqAbs(@as(f64, 11.0), p.p99, 0.001);
}

test "metrics: gpu_us samples recorded only when enabled" {
    var off = Metrics{};
    defer off.deinit();
    off.recordGpuUs(12.5);
    try std.testing.expectEqual(@as(usize, 0), off.gpu_us.items.len);
    var m = Metrics{ .enabled = true, .init_ns = 0 };
    defer m.deinit();
    m.recordGpuUs(10.0);
    m.recordGpuUs(20.0);
    try std.testing.expectEqual(@as(usize, 2), m.gpu_us.items.len);
    try std.testing.expectApproxEqAbs(@as(f64, 20.0), m.gpu_us.items[1], 0.001);
}

test "metrics: disabled by default, records nothing" {
    var m = Metrics{};
    m.markPresent(1_000_000);
    m.markPosted(2_000_000);
    try std.testing.expectEqual(@as(u64, 0), m.frames);
    try std.testing.expectEqual(@as(usize, 0), m.intervals_ns.items.len);
}

test "metrics: intervals and posted latency" {
    var m = Metrics{ .enabled = true, .init_ns = 0 };
    defer m.deinit();
    m.markPresent(1_000_000);
    m.markPresent(17_000_000);
    m.markPosted(18_000_000);
    m.markPresent(35_000_000);
    try std.testing.expectEqual(@as(u64, 3), m.frames);
    try std.testing.expectEqual(@as(usize, 2), m.intervals_ns.items.len);
    try std.testing.expectEqual(@as(i64, 16_000_000), m.intervals_ns.items[0]);
    try std.testing.expectEqual(@as(i64, 18_000_000), m.intervals_ns.items[1]);
    try std.testing.expectEqual(@as(usize, 1), m.latency_ns.items.len);
    try std.testing.expectEqual(@as(i64, 17_000_000), m.latency_ns.items[0]);
    try std.testing.expectEqual(@as(u64, 1), m.posted_total);
}
