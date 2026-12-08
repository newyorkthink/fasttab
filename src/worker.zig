const std = @import("std");
const runtime = @import("runtime.zig");
const x11 = @import("x11.zig");
const window_icon = @import("window_icon.zig");
const thumbnail = @import("thumbnail.zig");
const window_scanner = @import("window_scanner.zig");

const log = std.log.scoped(.fasttab);
const DELAY_SECONDS: f32 = 0.05; // seconds between scans
const ICON_RETRY_INTERVAL_MS: i64 = 1000;

pub const UpdateTask = union(enum) {
    window_added: WindowAdded,
    window_removed: WindowRemoved,
    title_updated: TitleUpdated,
    icon_added: IconAdded,

    pub const WindowAdded = struct {
        window_id: x11.xcb.xcb_window_t,
        title: []const u8, // owned
        icon_id: []const u8, // owned (WM_CLASS instance + class)
        is_minimized: bool,
        workspace: ?u32 = null,
        allocator: std.mem.Allocator,
    };
    pub const WindowRemoved = struct { window_id: x11.xcb.xcb_window_t };
    pub const TitleUpdated = struct {
        window_id: x11.xcb.xcb_window_t,
        title: []const u8, // owned
        title_version: u32,
        allocator: std.mem.Allocator,
    };
    pub const IconAdded = struct {
        icon_id: []const u8, // owned (WM_CLASS instance + class)
        icon_data: []u8, // owned RGBA
        icon_width: u32,
        icon_height: u32,
        allocator: std.mem.Allocator,
    };

    pub fn deinit(self: *UpdateTask) void {
        switch (self.*) {
            .window_added => |*t| {
                if (t.title.len > 0) t.allocator.free(t.title);
                if (t.icon_id.len > 0) t.allocator.free(t.icon_id);
            },
            .window_removed => {},
            .title_updated => |*t| {
                if (t.title.len > 0) t.allocator.free(t.title);
            },
            .icon_added => |*t| {
                if (t.icon_data.len > 0) t.allocator.free(t.icon_data);
                if (t.icon_id.len > 0) t.allocator.free(t.icon_id);
            },
        }
    }
};

pub const TaskQueue = struct {
    mutex: std.Io.Mutex = .init,
    tasks: std.array_list.Managed(UpdateTask),
    dropped_windows: std.array_list.Managed(x11.xcb.xcb_window_t),
    should_stop: bool = false,
    window_visible: bool = true,
    first_scan_done: bool = false,

    pub fn init(allocator: std.mem.Allocator) TaskQueue {
        return .{
            .tasks = std.array_list.Managed(UpdateTask).init(allocator),
            .dropped_windows = std.array_list.Managed(x11.xcb.xcb_window_t).init(allocator),
        };
    }

    pub fn push(self: *TaskQueue, task: UpdateTask) void {
        self.mutex.lockUncancelable(runtime.io);
        defer self.mutex.unlock(runtime.io);
        self.tasks.append(task) catch {
            // On OOM, discard the task and free its data
            var t = task;
            t.deinit();
        };
    }

    pub fn drainAll(self: *TaskQueue, out: *std.array_list.Managed(UpdateTask)) usize {
        self.mutex.lockUncancelable(runtime.io);
        defer self.mutex.unlock(runtime.io);
        const count = self.tasks.items.len;
        out.appendSlice(self.tasks.items) catch {
            return 0;
        };
        self.tasks.clearRetainingCapacity();
        return count;
    }

    pub fn requestStop(self: *TaskQueue) void {
        self.mutex.lockUncancelable(runtime.io);
        defer self.mutex.unlock(runtime.io);
        self.should_stop = true;
    }

    pub fn shouldStop(self: *TaskQueue) bool {
        self.mutex.lockUncancelable(runtime.io);
        defer self.mutex.unlock(runtime.io);
        return self.should_stop;
    }

    pub fn setWindowVisible(self: *TaskQueue, visible: bool) void {
        self.mutex.lockUncancelable(runtime.io);
        defer self.mutex.unlock(runtime.io);
        self.window_visible = visible;
    }

    pub fn isWindowVisible(self: *TaskQueue) bool {
        self.mutex.lockUncancelable(runtime.io);
        defer self.mutex.unlock(runtime.io);
        return self.window_visible;
    }

    pub fn setFirstScanDone(self: *TaskQueue) void {
        self.mutex.lockUncancelable(runtime.io);
        defer self.mutex.unlock(runtime.io);
        self.first_scan_done = true;
    }

    pub fn waitForFirstScan(self: *TaskQueue, timeout_ms: u64) bool {
        const start = runtime.milliTimestamp();
        while (true) {
            self.mutex.lockUncancelable(runtime.io);
            const done = self.first_scan_done;
            const stopped = self.should_stop;
            self.mutex.unlock(runtime.io);

            if (done) return true;
            if (stopped) return false;

            const elapsed = runtime.milliTimestamp() - start;
            if (elapsed >= @as(i64, @intCast(timeout_ms))) return false;

            runtime.sleep(10 * std.time.ns_per_ms);
        }
    }

    /// Called by the main thread to report that a window was dropped
    /// (texture creation failed, damage/reacquire failed, etc.) so the
    /// worker can forget about it and re-discover it as new.
    pub fn reportDropped(self: *TaskQueue, window_id: x11.xcb.xcb_window_t) void {
        self.mutex.lockUncancelable(runtime.io);
        defer self.mutex.unlock(runtime.io);
        self.dropped_windows.append(window_id) catch {};
    }

    /// Called by the worker thread to drain the set of dropped window IDs.
    pub fn drainDropped(self: *TaskQueue, out: *std.array_list.Managed(x11.xcb.xcb_window_t)) void {
        self.mutex.lockUncancelable(runtime.io);
        defer self.mutex.unlock(runtime.io);
        out.appendSlice(self.dropped_windows.items) catch {};
        self.dropped_windows.clearRetainingCapacity();
    }

    pub fn deinit(self: *TaskQueue) void {
        self.mutex.lockUncancelable(runtime.io);
        defer self.mutex.unlock(runtime.io);
        for (self.tasks.items) |*task| {
            task.deinit();
        }
        self.tasks.deinit();
        self.dropped_windows.deinit();
    }
};

const TrackedWindow = struct {
    title: []const u8, // owned copy for comparison
    icon_id: []const u8, // owned copy (WM_CLASS instance + class)
    title_version: u32,
    next_icon_retry_ms: i64,
    allocator: std.mem.Allocator,

    fn deinit(self: *TrackedWindow) void {
        self.allocator.free(self.title);
        self.allocator.free(self.icon_id);
    }
};

/// Fetch icon using the same default fallback order as the verified AltTab setup,
/// process it, and store it in cache. Returns cached thumbnail on success.
fn evictUnusedIconCache(
    allocator: std.mem.Allocator,
    removed_icon_id: []const u8,
    tracked_windows: *const std.AutoHashMap(x11.xcb.xcb_window_t, TrackedWindow),
    icon_cache: *std.StringHashMap(thumbnail.Thumbnail),
    pushed_icons: *std.StringHashMap(void),
) void {
    var iter = tracked_windows.valueIterator();
    while (iter.next()) |tw| {
        if (std.mem.eql(u8, tw.icon_id, removed_icon_id)) return;
    }

    if (icon_cache.fetchRemove(removed_icon_id)) |ic_entry| {
        allocator.free(ic_entry.key);
        var thumb = ic_entry.value;
        thumb.deinit();
    }
    if (pushed_icons.fetchRemove(removed_icon_id)) |pi_entry| {
        allocator.free(pi_entry.key);
    }
}

fn fetchAndCacheIcon(
    allocator: std.mem.Allocator,
    conn: *x11.Connection,
    window_id: x11.xcb.xcb_window_t,
    icon_key: []const u8,
    icon_cache: *std.StringHashMap(thumbnail.Thumbnail),
) ?thumbnail.Thumbnail {
    var icon_raw = window_icon.getWindowIcon(allocator, conn, window_id, thumbnail.ICON_SIZE) orelse return null;
    defer icon_raw.deinit();

    const icon_thumb = thumbnail.processIconArgb(icon_raw.data, icon_raw.width, icon_raw.height, allocator) catch return null;

    // Dupe the key; icon_thumb transfers directly into the cache (no thumbnail copy)
    const cache_key = allocator.dupe(u8, icon_key) catch {
        var t = icon_thumb;
        t.deinit();
        return null;
    };

    icon_cache.put(cache_key, icon_thumb) catch {
        allocator.free(cache_key);
        var t = icon_thumb;
        t.deinit();
        return null;
    };

    // Return the cached entry (the cache now owns the data)
    return icon_cache.get(icon_key);
}

/// Queue one icon update if the identity has not been published yet.
/// Some clients publish _NET_WM_ICON shortly after they are first mapped, so
/// callers may retry this helper without duplicating an already-published icon.
fn queueIconIfAvailable(
    allocator: std.mem.Allocator,
    queue: *TaskQueue,
    conn: *x11.Connection,
    window_id: x11.xcb.xcb_window_t,
    icon_key: []const u8,
    icon_cache: *std.StringHashMap(thumbnail.Thumbnail),
    pushed_icons: *std.StringHashMap(void),
) bool {
    if (pushed_icons.contains(icon_key)) return true;

    const cached_icon = icon_cache.get(icon_key) orelse
        fetchAndCacheIcon(allocator, conn, window_id, icon_key, icon_cache) orelse return false;

    const icon_data_copy = allocator.dupe(u8, cached_icon.data) catch return false;
    const icon_id_owned = allocator.dupe(u8, icon_key) catch {
        allocator.free(icon_data_copy);
        return false;
    };
    const pushed_key = allocator.dupe(u8, icon_key) catch {
        allocator.free(icon_id_owned);
        allocator.free(icon_data_copy);
        return false;
    };

    queue.push(.{ .icon_added = .{
        .icon_id = icon_id_owned,
        .icon_data = icon_data_copy,
        .icon_width = cached_icon.width,
        .icon_height = cached_icon.height,
        .allocator = allocator,
    } });

    pushed_icons.put(pushed_key, {}) catch {
        allocator.free(pushed_key);
        return false;
    };
    return true;
}

pub fn backgroundWorker(queue: *TaskQueue, allocator: std.mem.Allocator) void {
    // Create our own X11 connection (X11 is not thread-safe)
    // Use XCB-only mode (no GLX needed for worker)
    var conn = x11.Connection.initXcbOnly() catch |err| {
        log.err("Background worker: Failed to connect to X11: {}", .{err});
        return;
    };
    defer conn.deinit();

    log.debug("Background worker started", .{});

    var known_windows = std.AutoHashMap(x11.xcb.xcb_window_t, void).init(allocator);
    defer known_windows.deinit();

    var tracked_windows = std.AutoHashMap(x11.xcb.xcb_window_t, TrackedWindow).init(allocator);
    defer {
        var iter = tracked_windows.iterator();
        while (iter.next()) |entry| {
            entry.value_ptr.deinit();
        }
        tracked_windows.deinit();
    }

    var known_list = std.array_list.Managed(x11.xcb.xcb_window_t).init(allocator);
    defer known_list.deinit();

    var dropped_list = std.array_list.Managed(x11.xcb.xcb_window_t).init(allocator);
    defer dropped_list.deinit();

    var is_first_scan = true;
    var pidCache = x11.PidCache.init(allocator);
    defer pidCache.deinit();

    // Icon cache: full WM_CLASS identity -> processed icon thumbnail (raw RGBA data)
    var icon_cache = std.StringHashMap(thumbnail.Thumbnail).init(allocator);
    defer {
        var ic_iter = icon_cache.iterator();
        while (ic_iter.next()) |entry| {
            allocator.free(entry.key_ptr.*);
            var thumb = entry.value_ptr.*;
            thumb.deinit();
        }
        icon_cache.deinit();
    }

    var pushed_icons = std.StringHashMap(void).init(allocator);
    defer pushed_icons.deinit();

    const ourPid = std.os.linux.getpid();
    log.debug("Background worker: Our PID is {d}", .{ourPid});

    while (!queue.shouldStop()) {
        // For first scan, don't wait - produce results immediately
        if (!is_first_scan) {
            runtime.sleep(DELAY_SECONDS * std.time.ns_per_s);
        }

        if (queue.shouldStop()) break;

        known_list.clearRetainingCapacity();
        var known_iter = known_windows.keyIterator();
        while (known_iter.next()) |key| {
            known_list.append(key.*) catch {};
        }

        // Process windows that the main thread dropped (texture failure, etc.)
        // Removing them from tracked_windows and known_windows ensures the scanner
        // will treat them as new, triggering a fresh window_added event.
        dropped_list.clearRetainingCapacity();
        queue.drainDropped(&dropped_list);
        for (dropped_list.items) |dropped_wid| {
            if (tracked_windows.fetchRemove(dropped_wid)) |entry| {
                var tw = entry.value;
                tw.deinit();
                log.debug("Re-discovering dropped window {x}", .{dropped_wid});
            }
            _ = known_windows.remove(dropped_wid);
        }
        if (dropped_list.items.len > 0) {
            known_list.clearRetainingCapacity();
            var known_iter2 = known_windows.keyIterator();
            while (known_iter2.next()) |key| {
                known_list.append(key.*) catch {};
            }
        }

        const window_visible = queue.isWindowVisible();
        const capture_only_new = !is_first_scan and !window_visible;

        var scan_result = window_scanner.scanAndProcess(allocator, &conn, .{
            .known_windows = if (known_list.items.len > 0) known_list.items else null,
            .capture_only_new = capture_only_new,
        }, &pidCache) catch |err| {
            log.debug("Background worker: Scan failed: {}", .{err});
            continue;
        };
        defer scan_result.deinit();

        var tracked_ids = std.array_list.Managed(x11.xcb.xcb_window_t).init(allocator);
        // Collect keys first to avoid modification during iteration issues
        var tracked_iter = tracked_windows.keyIterator();
        while (tracked_iter.next()) |key| {
            tracked_ids.append(key.*) catch {};
        }
        defer tracked_ids.deinit();

        for (tracked_ids.items) |wid| {
            var found = false;
            for (scan_result.window_ids.items) |swid| {
                if (swid == wid) {
                    found = true;
                    break;
                }
            }
            if (!found) {
                queue.push(.{ .window_removed = .{ .window_id = wid } });
                if (tracked_windows.fetchRemove(wid)) |entry| {
                    var tw = entry.value;
                    evictUnusedIconCache(allocator, tw.icon_id, &tracked_windows, &icon_cache, &pushed_icons);
                    tw.deinit();
                }
            }
        }

        for (scan_result.items.items) |*item| {
            if (tracked_windows.getPtr(item.window_id)) |existing| {
                if (!std.mem.eql(u8, item.title, existing.title)) {
                    existing.title_version += 1;

                    // Handle ownership of item.title
                    const new_title = if (std.mem.eql(u8, item.title, "(unknown)"))
                        allocator.dupe(u8, "(unknown)") catch continue
                    else
                        allocator.dupe(u8, item.title) catch continue;

                    allocator.free(existing.title);
                    existing.title = new_title; // Transfer ownership to tracked

                    // Send update with copy
                    const title_update = allocator.dupe(u8, existing.title) catch continue;
                    queue.push(.{ .title_updated = .{
                        .window_id = item.window_id,
                        .title = title_update,
                        .title_version = existing.title_version,
                        .allocator = allocator,
                    } });
                }

                const now_ms = runtime.milliTimestamp();
                if (!pushed_icons.contains(existing.icon_id) and now_ms >= existing.next_icon_retry_ms) {
                    if (queueIconIfAvailable(allocator, queue, &conn, item.window_id, existing.icon_id, &icon_cache, &pushed_icons)) {
                        existing.next_icon_retry_ms = std.math.maxInt(i64);
                    } else {
                        existing.next_icon_retry_ms = now_ms + ICON_RETRY_INTERVAL_MS;
                    }
                }
            } else {
                const icon_key = x11.getWindowIconCacheKey(allocator, conn.conn, item.window_id, conn.atoms) catch continue;
                defer allocator.free(icon_key);

                const icon_ready = queueIconIfAvailable(allocator, queue, &conn, item.window_id, icon_key, &icon_cache, &pushed_icons);

                const title_owned = if (std.mem.eql(u8, item.title, "(unknown)"))
                    allocator.dupe(u8, "(unknown)") catch continue
                else
                    allocator.dupe(u8, item.title) catch continue;

                const icon_id_owned = allocator.dupe(u8, icon_key) catch {
                    allocator.free(title_owned);
                    continue;
                };

                const tracked = TrackedWindow{
                    .title = title_owned, // Takes ownership
                    .icon_id = icon_id_owned, // Takes ownership
                    .title_version = 1,
                    .next_icon_retry_ms = if (icon_ready) std.math.maxInt(i64) else runtime.milliTimestamp() + ICON_RETRY_INTERVAL_MS,
                    .allocator = allocator,
                };
                tracked_windows.put(item.window_id, tracked) catch {
                    // Cleanup
                    var t = tracked;
                    t.deinit();
                    continue;
                };

                const title_send = allocator.dupe(u8, title_owned) catch continue;
                const icon_id_send = allocator.dupe(u8, icon_id_owned) catch {
                    allocator.free(title_send);
                    continue;
                };

                const is_minimized = x11.isWindowMinimized(conn.conn, item.window_id, conn.atoms);
                const workspace = x11.getWindowDesktop(conn.conn, item.window_id, conn.atoms);

                queue.push(.{ .window_added = .{
                    .window_id = item.window_id,
                    .title = title_send,
                    .icon_id = icon_id_send,
                    .is_minimized = is_minimized,
                    .workspace = workspace,
                    .allocator = allocator,
                } });
            }
        }

        known_windows.clearRetainingCapacity();
        for (scan_result.window_ids.items) |wid| {
            known_windows.put(wid, {}) catch {};
        }

        if (is_first_scan) {
            queue.setFirstScanDone();
            is_first_scan = false;
        }
    }

    // Cleanup pushed_icons keys
    var pi_iter = pushed_icons.keyIterator();
    while (pi_iter.next()) |key| {
        allocator.free(key.*);
    }

    log.debug("Background worker stopped", .{});
}

test "evictUnusedIconCache keeps shared icon and drops unreferenced icon" {
    const alloc = std.testing.allocator;
    var tracked = std.AutoHashMap(x11.xcb.xcb_window_t, TrackedWindow).init(alloc);
    defer {
        var it = tracked.valueIterator();
        while (it.next()) |tw| tw.deinit();
        tracked.deinit();
    }
    var icon_cache = std.StringHashMap(thumbnail.Thumbnail).init(alloc);
    defer {
        var it = icon_cache.iterator();
        while (it.next()) |e| {
            alloc.free(e.key_ptr.*);
            var t = e.value_ptr.*;
            t.deinit();
        }
        icon_cache.deinit();
    }
    var pushed_icons = std.StringHashMap(void).init(alloc);
    defer {
        var it = pushed_icons.keyIterator();
        while (it.next()) |k| alloc.free(k.*);
        pushed_icons.deinit();
    }

    const shared_key = "gemini\x1fgemini";
    try icon_cache.put(try alloc.dupe(u8, shared_key), .{
        .data = try alloc.alloc(u8, 4),
        .width = 1,
        .height = 1,
        .allocator = alloc,
    });
    try pushed_icons.put(try alloc.dupe(u8, shared_key), {});

    try tracked.put(1, .{
        .title = try alloc.dupe(u8, "Gemini"),
        .icon_id = try alloc.dupe(u8, shared_key),
        .title_version = 1,
        .next_icon_retry_ms = 0,
        .allocator = alloc,
    });

    // Another window with the same icon_id is still alive -> keep cache
    evictUnusedIconCache(alloc, shared_key, &tracked, &icon_cache, &pushed_icons);
    try std.testing.expect(icon_cache.contains(shared_key));
    try std.testing.expect(pushed_icons.contains(shared_key));

    // Remove last window -> cache must be evicted so updated AppImage icons reload
    var removed = tracked.fetchRemove(1).?.value;
    evictUnusedIconCache(alloc, removed.icon_id, &tracked, &icon_cache, &pushed_icons);
    removed.deinit();

    try std.testing.expect(!icon_cache.contains(shared_key));
    try std.testing.expect(!pushed_icons.contains(shared_key));
}
