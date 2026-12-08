const std = @import("std");
const runtime = @import("runtime.zig");
const fs = std.fs;
const mem = std.mem;

const c = @import("stb_image");

pub const IconResult = struct {
    width: i32,
    height: i32,
    pixels: []u8,

    pub fn deinit(self: *IconResult) void {
        c.stbi_image_free(self.pixels.ptr);
    }
};

const ICON_SIZES = [_][]const u8{ "16x16", "22x22", "24x24", "32x32", "36x36", "48x48", "64x64", "72x72", "96x96", "128x128", "192x192", "256x256", "512x512", "1024x1024" };
const MAX_PROC_ENV_BYTES = 1024 * 1024;

pub fn getAppIcon(allocator: mem.Allocator, app_names: []const []const u8, target_size: u32, pid: ?std.posix.pid_t) !IconResult {
    // Both WM_CLASS strings are useful; a custom instance must not hide the class.
    for (app_names) |app_name| {
        if (app_name.len == 0 or mem.eql(u8, app_name, "(unknown)")) continue;
        if (try findIconNameFromDesktop(allocator, app_name)) |icon_id| {
            defer allocator.free(icon_id);
            if (fs.path.isAbsolute(icon_id)) {
                if (loadPng(icon_id)) |icon| return icon else |_| {}
            } else if (try resolveIconPath(allocator, icon_id, target_size)) |icon_path| {
                defer allocator.free(icon_path);
                if (loadPng(icon_path)) |icon| return icon else |_| {}
            }
        }

        // AltTab also indexes host icon files directly by the lower-cased app/WM_CLASS
        // name before relying on desktop metadata. Keep desktop mapping preferred here,
        // but use the same generic direct-name fallback when metadata is absent or stale.
        const direct_icon_id = try normalizedAppIconName(allocator, app_name);
        defer allocator.free(direct_icon_id);
        if (direct_icon_id.len > 0) {
            if (try resolveIconPath(allocator, direct_icon_id, target_size)) |icon_path| {
                defer allocator.free(icon_path);
                if (loadPng(icon_path)) |icon| return icon else |_| {}
            }
        }
    }

    // The window PID identifies the AppImage, even with a custom WM_CLASS.
    // Never scan unrelated processes or require a matching desktop filename.
    if (pid) |process_id| {
        if (try getProcessAppImageIcon(allocator, process_id)) |icon| return icon;
        if (try getProcessRootIcon(allocator, process_id, app_names, target_size)) |icon| return icon;
    }
    return error.IconFileNotFound;
}

pub fn getDesktopAppName(
    allocator: mem.Allocator,
    app_names: []const []const u8,
    pid: ?std.posix.pid_t,
) !?[]const u8 {
    if (pid) |process_id| {
        if (try getProcessAppImageName(allocator, process_id)) |name| return name;
    }

    for (app_names) |app_name| {
        if (app_name.len == 0 or mem.eql(u8, app_name, "(unknown)")) continue;
        if (try findAppNameFromDesktop(allocator, app_name)) |name| return name;
    }

    return null;
}

fn getProcessAppImageName(allocator: mem.Allocator, pid: std.posix.pid_t) !?[]const u8 {
    if (pid <= 0) return null;
    const path = try std.fmt.allocPrint(allocator, "/proc/{d}/environ", .{pid});
    defer allocator.free(path);
    var file = std.Io.Dir.openFileAbsolute(runtime.io, path, .{}) catch return null;
    defer file.close(runtime.io);
    var buffer: [4096]u8 = undefined;
    var reader = file.readerStreaming(runtime.io, &buffer);
    const environment = reader.interface.allocRemaining(allocator, .limited(MAX_PROC_ENV_BYTES)) catch return null;
    defer allocator.free(environment);
    const appdir = appDirFromEnvironment(environment) orelse return null;
    return loadAppDirName(allocator, appdir);
}

fn loadAppDirName(allocator: mem.Allocator, appdir: []const u8) !?[]const u8 {
    var dir = std.Io.Dir.openDirAbsolute(runtime.io, appdir, .{}) catch return null;
    defer dir.close(runtime.io);

    for ([_][]const u8{ ".", "usr/share/applications" }) |subdir| {
        var desktop_dir = dir.openDir(runtime.io, subdir, .{ .iterate = true }) catch continue;
        defer desktop_dir.close(runtime.io);
        var iter = desktop_dir.iterate();
        while (iter.next(runtime.io) catch null) |entry| {
            if (!mem.endsWith(u8, entry.name, ".desktop")) continue;
            if (try scanDesktopForName(allocator, desktop_dir, entry.name, null)) |name| return name;
        }
    }
    return null;
}

/// Read only the main Desktop Entry group's Name=, skipping Hidden=true entries.
fn scanDesktopForName(allocator: mem.Allocator, dir: std.Io.Dir, filename: []const u8, wm_class: ?[]const u8) !?[]const u8 {
    var file = dir.openFile(runtime.io, filename, .{}) catch return null;
    defer file.close(runtime.io);
    var name_val: ?[]const u8 = null;
    errdefer if (name_val) |v| allocator.free(v);
    var matches = wm_class == null;
    var hidden = false;
    var in_entry = false;
    var buf: [4096]u8 = undefined;
    var reader = file.reader(runtime.io, &buf);
    while (reader.interface.takeDelimiter('\n') catch null) |line| {
        const t = mem.trim(u8, line, " \r");
        if (mem.startsWith(u8, t, "[")) {
            in_entry = mem.eql(u8, t, "[Desktop Entry]");
            continue;
        }
        if (!in_entry) continue;
        if (mem.startsWith(u8, t, "Hidden=") and std.ascii.eqlIgnoreCase(mem.trim(u8, t[7..], " \t"), "true")) {
            hidden = true;
            break;
        }
        if (name_val == null and mem.startsWith(u8, t, "Name=") and t.len > 5) {
            const trimmed = mem.trim(u8, t[5..], " \t");
            if (trimmed.len > 0) name_val = try allocator.dupe(u8, trimmed);
        }
        if (wm_class) |name| {
            if (mem.startsWith(u8, t, "StartupWMClass=") and std.ascii.eqlIgnoreCase(mem.trim(u8, t[15..], " \t"), name)) matches = true;
        }
    }
    if (!hidden and matches) return name_val;
    if (name_val) |v| allocator.free(v);
    return null;
}

fn findAppNameFromDesktop(allocator: mem.Allocator, app_name: []const u8) !?[]const u8 {
    const data_home = try xdgDataHome(allocator);
    defer allocator.free(data_home);

    var search_dirs = std.array_list.Managed([]const u8).init(allocator);
    defer {
        for (search_dirs.items) |dir| allocator.free(dir);
        search_dirs.deinit();
    }

    try search_dirs.append(try fs.path.join(allocator, &.{ data_home, "applications" }));

    const xdg_dirs = runtime.getenv("XDG_DATA_DIRS") orelse "/usr/local/share:/usr/share";
    var it = mem.splitScalar(u8, xdg_dirs, ':');
    while (it.next()) |dir| {
        if (dir.len == 0) continue;
        try search_dirs.append(try fs.path.join(allocator, &.{ dir, "applications" }));
    }

    for (search_dirs.items) |base| {
        if (!fs.path.isAbsolute(base)) continue;
        var dir = std.Io.Dir.openDirAbsolute(runtime.io, base, .{ .iterate = true }) catch continue;
        defer dir.close(runtime.io);
        var dir_iter = dir.iterate();
        while (dir_iter.next(runtime.io) catch null) |entry| {
            if (!desktopFileMatchesAppName(entry.name, app_name)) continue;
            if (try scanDesktopForName(allocator, dir, entry.name, null)) |name| return name;
        }
    }

    for (search_dirs.items) |base| {
        if (!fs.path.isAbsolute(base)) continue;
        var dir = std.Io.Dir.openDirAbsolute(runtime.io, base, .{ .iterate = true }) catch continue;
        defer dir.close(runtime.io);
        var dir_iter = dir.iterate();
        while (dir_iter.next(runtime.io) catch null) |entry| {
            if (!mem.endsWith(u8, entry.name, ".desktop")) continue;
            if (try scanDesktopForName(allocator, dir, entry.name, app_name)) |name| return name;
        }
    }

    for (search_dirs.items) |base| {
        if (!fs.path.isAbsolute(base)) continue;
        var dir = std.Io.Dir.openDirAbsolute(runtime.io, base, .{ .iterate = true }) catch continue;
        defer dir.close(runtime.io);
        var dir_iter = dir.iterate();
        while (dir_iter.next(runtime.io) catch null) |entry| {
            if (!desktopFileQualifiedMatchesAppName(entry.name, app_name)) continue;
            if (try scanDesktopForName(allocator, dir, entry.name, null)) |name| return name;
        }
    }

    return null;
}

fn appDirFromEnvironment(environment: []const u8) ?[]const u8 {
    var entries = mem.splitScalar(u8, environment, 0);
    while (entries.next()) |entry| {
        if (!mem.startsWith(u8, entry, "APPDIR=")) continue;
        const path = entry[7..];
        return if (fs.path.isAbsolute(path)) path else null;
    }
    return null;
}

fn getProcessAppImageIcon(allocator: mem.Allocator, pid: std.posix.pid_t) !?IconResult {
    if (pid <= 0) return null;
    const path = try std.fmt.allocPrint(allocator, "/proc/{d}/environ", .{pid});
    defer allocator.free(path);
    var file = std.Io.Dir.openFileAbsolute(runtime.io, path, .{}) catch return null;
    defer file.close(runtime.io);
    var buffer: [4096]u8 = undefined;
    var reader = file.readerStreaming(runtime.io, &buffer);
    const environment = reader.interface.allocRemaining(allocator, .limited(MAX_PROC_ENV_BYTES)) catch return null;
    defer allocator.free(environment);
    const appdir = appDirFromEnvironment(environment) orelse return null;
    return loadAppDirIcon(allocator, appdir);
}

fn loadAppDirIcon(allocator: mem.Allocator, appdir: []const u8) !?IconResult {
    var dir = std.Io.Dir.openDirAbsolute(runtime.io, appdir, .{}) catch return null;
    defer dir.close(runtime.io);
    const diricon = try fs.path.join(allocator, &.{ appdir, ".DirIcon" });
    defer allocator.free(diricon);
    if (loadPng(diricon)) |icon| return icon else |_| {}

    // Some bundles use an absolute /usr/... symlink relative to their AppDir.
    var link_buf: [fs.max_path_bytes]u8 = undefined;
    if (dir.readLink(runtime.io, ".DirIcon", &link_buf)) |target_len| {
        const target = link_buf[0..target_len];
        if (try loadAppDirIconValue(allocator, appdir, target)) |icon| return icon;
    } else |_| {}

    for ([_][]const u8{ ".", "usr/share/applications" }) |subdir| {
        var desktop_dir = dir.openDir(runtime.io, subdir, .{ .iterate = true }) catch continue;
        defer desktop_dir.close(runtime.io);
        var iter = desktop_dir.iterate();
        while (iter.next(runtime.io) catch null) |entry| {
            if (!mem.endsWith(u8, entry.name, ".desktop")) continue;
            const icon_id = try scanDesktopForIcon(allocator, desktop_dir, entry.name, null) orelse continue;
            defer allocator.free(icon_id);
            if (try loadAppDirIconValue(allocator, appdir, icon_id)) |icon| return icon;
        }
    }
    return null;
}

/// Read only the main Desktop Entry group, never an action's Icon/WMClass.
fn scanDesktopForIcon(allocator: mem.Allocator, dir: std.Io.Dir, filename: []const u8, wm_class: ?[]const u8) !?[]const u8 {
    var file = dir.openFile(runtime.io, filename, .{}) catch return null;
    defer file.close(runtime.io);
    var icon_val: ?[]const u8 = null;
    errdefer if (icon_val) |v| allocator.free(v);
    var matches = wm_class == null;
    var in_entry = false;
    var buf: [4096]u8 = undefined;
    var reader = file.reader(runtime.io, &buf);
    while (reader.interface.takeDelimiter('\n') catch null) |line| {
        const t = mem.trim(u8, line, " \r");
        if (mem.startsWith(u8, t, "[")) {
            in_entry = mem.eql(u8, t, "[Desktop Entry]");
            continue;
        }
        if (!in_entry) continue;
        if (icon_val == null and mem.startsWith(u8, t, "Icon=") and t.len > 5)
            icon_val = try allocator.dupe(u8, t[5..]);
        if (wm_class) |name| {
            if (mem.startsWith(u8, t, "StartupWMClass=") and std.ascii.eqlIgnoreCase(t[15..], name)) matches = true;
        }
    }
    if (matches) return icon_val;
    if (icon_val) |v| allocator.free(v);
    return null;
}

fn appDirPath(allocator: mem.Allocator, appdir: []const u8, path: []const u8) ![]const u8 {
    const root = mem.trimEnd(u8, appdir, "/");
    if (fs.path.isAbsolute(path) and mem.startsWith(u8, path, root) and
        (path.len == root.len or path[root.len] == '/')) return allocator.dupe(u8, path);
    return fs.path.join(allocator, &.{ appdir, mem.trimStart(u8, path, "/") });
}

fn loadAppDirIconValue(allocator: mem.Allocator, appdir: []const u8, icon_id: []const u8) !?IconResult {
    const candidate = try appDirPath(allocator, appdir, icon_id);
    defer allocator.free(candidate);

    if (loadPng(candidate)) |icon| {
        return icon;
    } else |_| {}

    if (!mem.endsWith(u8, candidate, ".png")) {
        const png_candidate = if (mem.endsWith(u8, candidate, ".svg"))
            try std.fmt.allocPrint(allocator, "{s}.png", .{candidate[0 .. candidate.len - 4]})
        else
            try std.fmt.allocPrint(allocator, "{s}.png", .{candidate});
        defer allocator.free(png_candidate);

        if (loadPng(png_candidate)) |icon| {
            return icon;
        } else |_| {}
    }

    // A bare Icon= name can live in the bundle's standard icon tree.
    if (!fs.path.isAbsolute(icon_id) and mem.indexOfScalar(u8, icon_id, '/') == null) {
        const filename = if (mem.endsWith(u8, icon_id, ".png"))
            try allocator.dupe(u8, icon_id)
        else
            try std.fmt.allocPrint(allocator, "{s}.png", .{icon_id});
        defer allocator.free(filename);
        for (ICON_SIZES) |size| {
            const path = try fs.path.join(allocator, &.{ appdir, "usr/share/icons/hicolor", size, "apps", filename });
            defer allocator.free(path);
            if (loadPng(path)) |icon| return icon else |_| {}
        }
        const path = try fs.path.join(allocator, &.{ appdir, "usr/share/pixmaps", filename });
        defer allocator.free(path);
        if (loadPng(path)) |icon| return icon else |_| {}
    }

    return null;
}

/// Returns an owned copy of the XDG data home directory path.
fn xdgDataHome(allocator: mem.Allocator) ![]const u8 {
    if (runtime.getenv("XDG_DATA_HOME")) |v| return allocator.dupe(u8, v);
    const home = runtime.getenv("HOME") orelse "";
    return fs.path.join(allocator, &.{ home, ".local/share" });
}

fn appNameStem(app_name: []const u8) []const u8 {
    const suffix = ".desktop";
    if (app_name.len > suffix.len and
        std.ascii.eqlIgnoreCase(app_name[app_name.len - suffix.len ..], suffix))
    {
        return app_name[0 .. app_name.len - suffix.len];
    }
    return app_name;
}

fn normalizedAppIconName(allocator: mem.Allocator, app_name: []const u8) ![]u8 {
    const stem = appNameStem(app_name);
    const normalized = try allocator.alloc(u8, stem.len);
    for (stem, 0..) |ch, i| {
        normalized[i] = if (ch >= 'A' and ch <= 'Z') ch + ('a' - 'A') else ch;
    }
    return normalized;
}

fn desktopFileMatchesAppName(filename: []const u8, app_name: []const u8) bool {
    const suffix = ".desktop";
    if (filename.len <= suffix.len) return false;
    if (!std.ascii.eqlIgnoreCase(filename[filename.len - suffix.len ..], suffix)) return false;

    const file_id = filename[0 .. filename.len - suffix.len];
    return std.ascii.eqlIgnoreCase(file_id, appNameStem(app_name));
}

fn desktopFileQualifiedMatchesAppName(filename: []const u8, app_name: []const u8) bool {
    const suffix = ".desktop";
    if (filename.len <= suffix.len) return false;
    if (!std.ascii.eqlIgnoreCase(filename[filename.len - suffix.len ..], suffix)) return false;

    const file_id = filename[0 .. filename.len - suffix.len];
    const app_id = appNameStem(app_name);
    if (app_id.len == 0 or file_id.len <= app_id.len) return false;

    const start = file_id.len - app_id.len;
    if (!std.ascii.eqlIgnoreCase(file_id[start..], app_id)) return false;
    return switch (file_id[start - 1]) {
        '.', '-', '_' => true,
        else => false,
    };
}

fn findIconNameFromDesktop(allocator: mem.Allocator, app_name: []const u8) !?[]const u8 {
    const data_home = try xdgDataHome(allocator);
    defer allocator.free(data_home);

    // Build search dirs per XDG Base Directory spec:
    // $XDG_DATA_HOME/applications, then each $XDG_DATA_DIRS entry/applications
    var search_dirs = std.array_list.Managed([]const u8).init(allocator);
    defer {
        for (search_dirs.items) |dir| allocator.free(dir);
        search_dirs.deinit();
    }

    try search_dirs.append(try fs.path.join(allocator, &.{ data_home, "applications" }));

    const xdg_dirs = runtime.getenv("XDG_DATA_DIRS") orelse "/usr/local/share:/usr/share";
    var it = mem.splitScalar(u8, xdg_dirs, ':');
    while (it.next()) |dir| {
        if (dir.len == 0) continue;
        try search_dirs.append(try fs.path.join(allocator, &.{ dir, "applications" }));
    }

    // Pass 1: match desktop file IDs case-insensitively. WM_CLASS capitalization
    // does not have to match the package's lowercase desktop filename.
    for (search_dirs.items) |base| {
        if (!fs.path.isAbsolute(base)) continue;
        var dir = std.Io.Dir.openDirAbsolute(runtime.io, base, .{ .iterate = true }) catch continue;
        defer dir.close(runtime.io);
        var dir_iter = dir.iterate();
        while (dir_iter.next(runtime.io) catch null) |entry| {
            if (!desktopFileMatchesAppName(entry.name, app_name)) continue;
            if (try scanDesktopForIcon(allocator, dir, entry.name, null)) |icon| return icon;
        }
    }

    // Pass 2: scan all .desktop files for StartupWMClass= match.
    // Handles apps like JetBrains Toolbox that append UUIDs to desktop filenames.
    for (search_dirs.items) |base| {
        if (!fs.path.isAbsolute(base)) continue;
        var dir = std.Io.Dir.openDirAbsolute(runtime.io, base, .{ .iterate = true }) catch continue;
        defer dir.close(runtime.io);
        var dir_iter = dir.iterate();
        while (dir_iter.next(runtime.io) catch null) |entry| {
            if (!mem.endsWith(u8, entry.name, ".desktop")) continue;
            if (try scanDesktopForIcon(allocator, dir, entry.name, app_name)) |icon| {
                return icon;
            }
        }
    }

    // Pass 3: some launchers qualify desktop IDs (for example package, vendor,
    // reverse-DNS, or sandbox prefixes). Only accept a delimited final component,
    // and keep this after exact ID/StartupWMClass so existing mappings win.
    for (search_dirs.items) |base| {
        if (!fs.path.isAbsolute(base)) continue;
        var dir = std.Io.Dir.openDirAbsolute(runtime.io, base, .{ .iterate = true }) catch continue;
        defer dir.close(runtime.io);
        var dir_iter = dir.iterate();
        while (dir_iter.next(runtime.io) catch null) |entry| {
            if (!desktopFileQualifiedMatchesAppName(entry.name, app_name)) continue;
            if (try scanDesktopForIcon(allocator, dir, entry.name, null)) |icon| return icon;
        }
    }

    return null;
}

fn pngIconFilename(allocator: mem.Allocator, icon_id: []const u8) ![]const u8 {
    const suffix = ".png";
    if (icon_id.len >= suffix.len and std.ascii.eqlIgnoreCase(icon_id[icon_id.len - suffix.len ..], suffix)) {
        return allocator.dupe(u8, icon_id);
    }
    return std.fmt.allocPrint(allocator, "{s}.png", .{icon_id});
}

fn resolveIconPath(allocator: mem.Allocator, icon_id: []const u8, target_size: u32) !?[]const u8 {
    const data_home = try xdgDataHome(allocator);
    defer allocator.free(data_home);

    // Build hicolor roots per XDG spec:
    // $XDG_DATA_HOME/icons/hicolor, then each $XDG_DATA_DIRS entry/icons/hicolor
    var hicolor_roots = std.array_list.Managed([]const u8).init(allocator);
    defer {
        for (hicolor_roots.items) |dir| allocator.free(dir);
        hicolor_roots.deinit();
    }

    try hicolor_roots.append(try fs.path.join(allocator, &.{ data_home, "icons/hicolor" }));

    const xdg_dirs = runtime.getenv("XDG_DATA_DIRS") orelse "/usr/local/share:/usr/share";
    var it = mem.splitScalar(u8, xdg_dirs, ':');
    while (it.next()) |dir| {
        if (dir.len == 0) continue;
        try hicolor_roots.append(try fs.path.join(allocator, &.{ dir, "icons/hicolor" }));
    }

    // Find starting index for target size
    var start_idx: usize = 0;
    const target_str = try std.fmt.allocPrint(allocator, "{d}x{d}", .{ target_size, target_size });
    defer allocator.free(target_str);
    for (ICON_SIZES, 0..) |size_str, i| {
        if (mem.eql(u8, size_str, target_str)) {
            start_idx = i;
            break;
        }
    }

    const icon_filename = try pngIconFilename(allocator, icon_id);
    defer allocator.free(icon_filename);

    // Strategy: Check requested size, then crawl UP for higher fidelity.
    for (ICON_SIZES[start_idx..]) |size_dir| {
        for (hicolor_roots.items) |root| {
            const path = try fs.path.join(allocator, &.{ root, size_dir, "apps", icon_filename });
            std.Io.Dir.accessAbsolute(runtime.io, path, .{}) catch {
                allocator.free(path);
                continue;
            };
            return path;
        }
    }

    // If only a smaller raster exists, use it rather than dropping the icon.
    var lower_idx = start_idx;
    while (lower_idx > 0) {
        lower_idx -= 1;
        const size_dir = ICON_SIZES[lower_idx];
        for (hicolor_roots.items) |root| {
            const path = try fs.path.join(allocator, &.{ root, size_dir, "apps", icon_filename });
            std.Io.Dir.accessAbsolute(runtime.io, path, .{}) catch {
                allocator.free(path);
                continue;
            };
            return path;
        }
    }

    // Last resort: check pixmaps in each XDG data dir (common for non-themed apps)
    var it2 = mem.splitScalar(u8, xdg_dirs, ':');
    while (it2.next()) |dir| {
        if (dir.len == 0) continue;
        const path = try fs.path.join(allocator, &.{ dir, "pixmaps", icon_filename });
        std.Io.Dir.accessAbsolute(runtime.io, path, .{}) catch {
            allocator.free(path);
            continue;
        };
        return path;
    }

    return null;
}

fn loadPng(path: []const u8) !IconResult {
    var width: i32 = 0;
    var height: i32 = 0;
    var channels: i32 = 0;

    // stb_image expects a null-terminated C string. fs.path.join returns a normal slice,
    // so copying into a sentinel buffer avoids random icon-load failures or over-read.
    var path_buf: [std.fs.max_path_bytes:0]u8 = undefined;
    const zpath = try std.fmt.bufPrintSentinel(&path_buf, "{s}", .{path}, 0);

    // We force 4 channels to ensure we get RGBA/ARGB consistently
    const data = c.stbi_load(zpath.ptr, &width, &height, &channels, 4);
    if (data == null) return error.StbLoadError;

    return IconResult{
        .width = width,
        .height = height,
        .pixels = data[0..@intCast(width * height * 4)],
    };
}

test "desktop filename matching is case-insensitive" {
    try std.testing.expect(desktopFileMatchesAppName("mailclient.desktop", "MailClient"));
    try std.testing.expect(desktopFileMatchesAppName("MailClient.desktop", "mailclient.desktop"));
    try std.testing.expect(!desktopFileMatchesAppName("other.desktop", "MailClient"));
    try std.testing.expect(!desktopFileMatchesAppName("mailclient.txt", "MailClient"));
}

test "qualified desktop IDs match only a delimited app suffix" {
    try std.testing.expect(desktopFileQualifiedMatchesAppName("package_mailclient.desktop", "MailClient"));
    try std.testing.expect(desktopFileQualifiedMatchesAppName("org.example.MailClient.desktop", "mailclient"));
    try std.testing.expect(desktopFileQualifiedMatchesAppName("vendor-MailClient.desktop", "MailClient.desktop"));
    try std.testing.expect(!desktopFileQualifiedMatchesAppName("notmailclient.desktop", "MailClient"));
    try std.testing.expect(!desktopFileQualifiedMatchesAppName("mailclient.desktop", "MailClient"));
}

test "direct host icon lookup normalizes WM_CLASS like alttab" {
    const allocator = std.testing.allocator;
    const mixed = try normalizedAppIconName(allocator, "MailClient");
    defer allocator.free(mixed);
    try std.testing.expectEqualStrings("mailclient", mixed);

    const desktop = try normalizedAppIconName(allocator, "MailClient.desktop");
    defer allocator.free(desktop);
    try std.testing.expectEqualStrings("mailclient", desktop);
}

test "PNG icon filename preserves an existing extension" {
    const allocator = std.testing.allocator;
    const plain = try pngIconFilename(allocator, "mailclient");
    defer allocator.free(plain);
    try std.testing.expectEqualStrings("mailclient.png", plain);

    const existing = try pngIconFilename(allocator, "mailclient.PNG");
    defer allocator.free(existing);
    try std.testing.expectEqualStrings("mailclient.PNG", existing);
}

test "hicolor sizes include large application icons" {
    try std.testing.expectEqualStrings("1024x1024", ICON_SIZES[ICON_SIZES.len - 1]);
}

test "APPDIR parsing rejects unrelated variables and relative paths" {
    try std.testing.expectEqualStrings("/bundle", appDirFromEnvironment("OTHER=value\x00APPDIR=/bundle\x00TAIL=value\x00").?);
    try std.testing.expect(appDirFromEnvironment("APPDIR=relative\x00") == null);
    try std.testing.expect(appDirFromEnvironment("APPDIR=\x00") == null);
    try std.testing.expect(appDirFromEnvironment("OTHER_APPDIR=/bundle\x00") == null);
}

test "AppDir absolute paths require a directory boundary" {
    const allocator = std.testing.allocator;
    const cases = [_][2][]const u8{
        .{ "/bundle/icon.png", "/bundle/icon.png" },
        .{ "/bundle-other/icon.png", "/bundle/bundle-other/icon.png" },
        .{ "/usr/share/icon.png", "/bundle/usr/share/icon.png" },
        .{ "icon.png", "/bundle/icon.png" },
    };
    for (cases) |case| {
        const actual = try appDirPath(allocator, "/bundle", case[0]);
        defer allocator.free(actual);
        try std.testing.expectEqualStrings(case[1], actual);
    }
}

test "desktop lookup uses application class and ignores desktop actions" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(runtime.io, .{ .sub_path = "terminal.desktop", .data = "[Desktop Action Other]\nIcon=wrong\nStartupWMClass=wrong\n" ++
        "[Desktop Entry]\nIcon=terminal\nStartupWMClass=TerminalApp\n" ++
        "[Desktop Action New]\nIcon=also-wrong\n" });
    const allocator = std.testing.allocator;
    const icon = (try scanDesktopForIcon(allocator, tmp.dir, "terminal.desktop", "terminalapp")).?;
    defer allocator.free(icon);
    try std.testing.expectEqualStrings("terminal", icon);
    try std.testing.expect((try scanDesktopForIcon(allocator, tmp.dir, "terminal.desktop", "wrong")) == null);
}

// One opaque red pixel, decoded through the same STB path as application icons.
const test_png = "\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x06\x00\x00\x00\x1f\x15\xc4\x89\x00\x00\x00\x0dIDAT\x08\xd7\x63\xf8\xcf\xc0\xf0\x1f\x00\x05\x00\x01\xff\x89\x99\x3d\x1d\x00\x00\x00\x00IEND\xaeB\x60\x82";

test "AppDir icon works without desktop metadata or matching WM_CLASS" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(runtime.io, .{ .sub_path = ".DirIcon", .data = test_png });
    const path = try tmp.dir.realPathFileAlloc(runtime.io, ".", std.testing.allocator);
    defer std.testing.allocator.free(path);
    var icon = (try loadAppDirIcon(std.testing.allocator, path)).?;
    defer icon.deinit();
    try std.testing.expectEqual(@as(i32, 1), icon.width);
    try std.testing.expectEqualSlices(u8, &.{ 255, 0, 0, 255 }, icon.pixels);
}

test "AppDir resolves root-relative DirIcon symlinks" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(runtime.io, "usr/share/pixmaps");
    try tmp.dir.writeFile(runtime.io, .{ .sub_path = "usr/share/pixmaps/fasttab-test-icon.png", .data = test_png });
    try tmp.dir.symLink(runtime.io, "/usr/share/pixmaps/fasttab-test-icon.png", ".DirIcon", .{});
    const path = try tmp.dir.realPathFileAlloc(runtime.io, ".", std.testing.allocator);
    defer std.testing.allocator.free(path);
    var icon = (try loadAppDirIcon(std.testing.allocator, path)).?;
    defer icon.deinit();
    try std.testing.expectEqualSlices(u8, &.{ 255, 0, 0, 255 }, icon.pixels);
}

test "AppDir resolves nested desktop and themed PNG with extension" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(runtime.io, "usr/share/applications");
    try tmp.dir.createDirPath(runtime.io, "usr/share/icons/hicolor/32x32/apps");
    try tmp.dir.writeFile(runtime.io, .{ .sub_path = "usr/share/applications/unrelated.desktop", .data = "[Desktop Entry]\nIcon=embedded.png\n" });
    try tmp.dir.writeFile(runtime.io, .{ .sub_path = "usr/share/icons/hicolor/32x32/apps/embedded.png", .data = test_png });
    const path = try tmp.dir.realPathFileAlloc(runtime.io, ".", std.testing.allocator);
    defer std.testing.allocator.free(path);
    var icon = (try loadAppDirIcon(std.testing.allocator, path)).?;
    defer icon.deinit();
    try std.testing.expectEqualSlices(u8, &.{ 255, 0, 0, 255 }, icon.pixels);
}

test "AppImage fallback reads only the supplied process APPDIR" {
    const allocator = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(runtime.io, .{ .sub_path = ".DirIcon", .data = test_png });
    const path = try tmp.dir.realPathFileAlloc(runtime.io, ".", allocator);
    defer allocator.free(path);
    var environment = std.process.Environ.Map.init(allocator);
    defer environment.deinit();
    try environment.put("APPDIR", path);
    var child = try std.process.spawn(runtime.io, .{
        .argv = &.{ "/bin/sleep", "30" },
        .environ_map = &environment,
    });
    defer child.kill(runtime.io);
    var icon = (try getProcessAppImageIcon(allocator, child.id.?)).?;
    defer icon.deinit();
    try std.testing.expectEqualSlices(u8, &.{ 255, 0, 0, 255 }, icon.pixels);
    try std.testing.expect((try getProcessAppImageIcon(allocator, 0)) == null);
}

fn getProcessRootIcon(
    allocator: mem.Allocator,
    pid: std.posix.pid_t,
    app_names: []const []const u8,
    target_size: u32,
) !?IconResult {
    if (pid <= 0) return null;
    const root_path = try std.fmt.allocPrint(allocator, "/proc/{d}/root", .{pid});
    defer allocator.free(root_path);
    return loadRootedAppIcon(allocator, root_path, app_names, target_size);
}

fn loadRootedAppIcon(
    allocator: mem.Allocator,
    root_path: []const u8,
    app_names: []const []const u8,
    target_size: u32,
) !?IconResult {
    var root = std.Io.Dir.openDirAbsolute(runtime.io, root_path, .{}) catch return null;
    defer root.close(runtime.io);

    for (app_names) |app_name| {
        if (app_name.len == 0 or mem.eql(u8, app_name, "(unknown)")) continue;

        if (try findRootedIconNameFromDesktop(allocator, root, app_name)) |icon_id| {
            defer allocator.free(icon_id);
            if (fs.path.isAbsolute(icon_id)) {
                if (try loadRootedPng(allocator, root, root_path, icon_id)) |icon| return icon;
            } else if (try resolveRootedIcon(allocator, root, root_path, icon_id, target_size)) |icon| {
                return icon;
            }
        }

        const direct_icon_id = try normalizedAppIconName(allocator, app_name);
        defer allocator.free(direct_icon_id);
        if (direct_icon_id.len > 0) {
            if (try resolveRootedIcon(allocator, root, root_path, direct_icon_id, target_size)) |icon| return icon;
        }
    }

    return null;
}

fn findRootedIconNameFromDesktop(
    allocator: mem.Allocator,
    root: std.Io.Dir,
    app_name: []const u8,
) !?[]const u8 {
    const search_dirs = [_][]const u8{ "usr/local/share/applications", "usr/share/applications" };

    for (search_dirs) |base| {
        var dir = root.openDir(runtime.io, base, .{ .iterate = true }) catch continue;
        defer dir.close(runtime.io);
        var dir_iter = dir.iterate();
        while (dir_iter.next(runtime.io) catch null) |entry| {
            if (!desktopFileMatchesAppName(entry.name, app_name)) continue;
            if (try scanDesktopForIcon(allocator, dir, entry.name, null)) |icon| return icon;
        }
    }

    for (search_dirs) |base| {
        var dir = root.openDir(runtime.io, base, .{ .iterate = true }) catch continue;
        defer dir.close(runtime.io);
        var dir_iter = dir.iterate();
        while (dir_iter.next(runtime.io) catch null) |entry| {
            if (!mem.endsWith(u8, entry.name, ".desktop")) continue;
            if (try scanDesktopForIcon(allocator, dir, entry.name, app_name)) |icon| return icon;
        }
    }

    for (search_dirs) |base| {
        var dir = root.openDir(runtime.io, base, .{ .iterate = true }) catch continue;
        defer dir.close(runtime.io);
        var dir_iter = dir.iterate();
        while (dir_iter.next(runtime.io) catch null) |entry| {
            if (!desktopFileQualifiedMatchesAppName(entry.name, app_name)) continue;
            if (try scanDesktopForIcon(allocator, dir, entry.name, null)) |icon| return icon;
        }
    }

    return null;
}

fn resolveRootedIcon(
    allocator: mem.Allocator,
    root: std.Io.Dir,
    root_path: []const u8,
    icon_id: []const u8,
    target_size: u32,
) !?IconResult {
    const icon_filename = try pngIconFilename(allocator, icon_id);
    defer allocator.free(icon_filename);

    var start_idx: usize = 0;
    const target_str = try std.fmt.allocPrint(allocator, "{d}x{d}", .{ target_size, target_size });
    defer allocator.free(target_str);
    for (ICON_SIZES, 0..) |size_str, i| {
        if (mem.eql(u8, size_str, target_str)) {
            start_idx = i;
            break;
        }
    }

    const data_roots = [_][]const u8{ "usr/local/share", "usr/share" };

    for (ICON_SIZES[start_idx..]) |size_dir| {
        for (data_roots) |data_root| {
            const logical = try fs.path.join(allocator, &.{ data_root, "icons/hicolor", size_dir, "apps", icon_filename });
            defer allocator.free(logical);
            if (try loadRootedPng(allocator, root, root_path, logical)) |icon| return icon;
        }
    }

    var lower_idx = start_idx;
    while (lower_idx > 0) {
        lower_idx -= 1;
        const size_dir = ICON_SIZES[lower_idx];
        for (data_roots) |data_root| {
            const logical = try fs.path.join(allocator, &.{ data_root, "icons/hicolor", size_dir, "apps", icon_filename });
            defer allocator.free(logical);
            if (try loadRootedPng(allocator, root, root_path, logical)) |icon| return icon;
        }
    }

    for (data_roots) |data_root| {
        const logical = try fs.path.join(allocator, &.{ data_root, "pixmaps", icon_filename });
        defer allocator.free(logical);
        if (try loadRootedPng(allocator, root, root_path, logical)) |icon| return icon;
    }

    return null;
}

fn loadRootedPng(
    allocator: mem.Allocator,
    root: std.Io.Dir,
    root_path: []const u8,
    logical_path: []const u8,
) !?IconResult {
    return loadRootedPngDepth(allocator, root, root_path, logical_path, 0);
}

fn loadRootedPngDepth(
    allocator: mem.Allocator,
    root: std.Io.Dir,
    root_path: []const u8,
    logical_path: []const u8,
    depth: u8,
) !?IconResult {
    if (depth >= 8) return null;
    // Resolve each component before continuing, including directory symlinks.
    // Apply .. after symlink expansion and clamp it at the process root.
    var resolved = std.array_list.Managed(u8).init(allocator);
    defer resolved.deinit();
    var components = mem.splitScalar(u8, logical_path, '/');
    while (components.next()) |component| {
        if (component.len == 0 or mem.eql(u8, component, ".")) continue;
        if (mem.eql(u8, component, "..")) {
            const parent = fs.path.dirname(resolved.items) orelse "";
            resolved.shrinkRetainingCapacity(parent.len);
            continue;
        }
        const parent_len = resolved.items.len;
        if (parent_len > 0) try resolved.append('/');
        try resolved.appendSlice(component);
        var link_buf: [fs.max_path_bytes]u8 = undefined;
        if (root.readLink(runtime.io, resolved.items, &link_buf)) |target_len| {
            const target = link_buf[0..target_len];
            const parent = if (fs.path.isAbsolute(target)) "" else resolved.items[0..parent_len];
            const next_path = try fs.path.join(allocator, &.{ parent, target, components.rest() });
            defer allocator.free(next_path);
            return loadRootedPngDepth(allocator, root, root_path, next_path, depth + 1);
        } else |err| switch (err) {
            error.NotLink => {},
            else => return null,
        }
    }
    if (resolved.items.len == 0) return null;
    const candidate = try fs.path.join(allocator, &.{ root_path, resolved.items });
    defer allocator.free(candidate);
    if (loadPng(candidate)) |icon| return icon else |_| {}
    return null;
}

test "rooted desktop lookup keeps absolute icon symlinks inside the target root" {
    const allocator = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(runtime.io, "usr/share/applications");
    try tmp.dir.createDirPath(runtime.io, "usr/share/icons/hicolor/64x64/apps");
    try tmp.dir.createDirPath(runtime.io, "opt/container-app/browser/chrome/icons/default");
    try tmp.dir.writeFile(runtime.io, .{
        .sub_path = "usr/share/applications/container-app.desktop",
        .data = "[Desktop Entry]\nIcon=container-app-icon\nStartupWMClass=ContainerApp\n",
    });
    try tmp.dir.writeFile(runtime.io, .{
        .sub_path = "opt/container-app/browser/chrome/icons/default/default64.png",
        .data = test_png,
    });
    try tmp.dir.symLink(
        runtime.io,
        "/opt/container-app/browser/chrome/icons/default/default64.png",
        "usr/share/icons/hicolor/64x64/apps/container-app-icon.png",
        .{},
    );

    const root_path = try tmp.dir.realPathFileAlloc(runtime.io, ".", allocator);
    defer allocator.free(root_path);
    var icon = (try loadRootedAppIcon(allocator, root_path, &.{"ContainerApp"}, 64)).?;
    defer icon.deinit();
    try std.testing.expectEqualSlices(u8, &.{ 255, 0, 0, 255 }, icon.pixels);
}

test "rooted icon resolves directory symlinks relative links and root parent traversal" {
    const allocator = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(runtime.io, "assets/nested");
    try tmp.dir.createDirPath(runtime.io, "usr/share");
    try tmp.dir.writeFile(runtime.io, .{ .sub_path = "assets/icon.png", .data = test_png });
    try tmp.dir.symLink(runtime.io, "/assets/nested", "icons", .{ .is_directory = true });
    try tmp.dir.symLink(runtime.io, "../../icons", "usr/share/icons", .{ .is_directory = true });
    try tmp.dir.symLink(runtime.io, "cycle", "cycle", .{});
    const root_path = try tmp.dir.realPathFileAlloc(runtime.io, ".", allocator);
    defer allocator.free(root_path);
    for ([_][]const u8{ "icons/../icon.png", "usr/share/icons/../icon.png", "../../assets/icon.png" }) |path| {
        var icon = (try loadRootedPng(allocator, tmp.dir, root_path, path)) orelse return error.TestUnexpectedResult;
        defer icon.deinit();
        try std.testing.expectEqualSlices(u8, &.{ 255, 0, 0, 255 }, icon.pixels);
    }
    try std.testing.expect((try loadRootedPng(allocator, tmp.dir, root_path, "cycle")) == null);
}

test "desktop name fallback prefers AppDir Name and skips hidden entries" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(runtime.io, .{
        .sub_path = "hidden.desktop",
        .data = "[Desktop Entry]\nHidden=true\nName=Wrong Hidden\n",
    });
    try tmp.dir.writeFile(runtime.io, .{
        .sub_path = "cc-switch.desktop",
        .data = "[Desktop Entry]\nName=CC Switch\nStartupWMClass=cc-switch\n[Desktop Action New]\nName=New Window\n",
    });

    const hidden_name = try scanDesktopForName(std.testing.allocator, tmp.dir, "hidden.desktop", null);
    try std.testing.expect(hidden_name == null);

    const matched = try scanDesktopForName(std.testing.allocator, tmp.dir, "cc-switch.desktop", "Cc-switch") orelse
        return error.TestUnexpectedResult;
    defer std.testing.allocator.free(matched);
    try std.testing.expectEqualStrings("CC Switch", matched);

    const appdir = try tmp.dir.realPathFileAlloc(runtime.io, ".", std.testing.allocator);
    defer std.testing.allocator.free(appdir);
    const loaded = try loadAppDirName(std.testing.allocator, appdir) orelse return error.TestUnexpectedResult;
    defer std.testing.allocator.free(loaded);
    try std.testing.expectEqualStrings("CC Switch", loaded);
}
