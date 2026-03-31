/// Cursor trail reader for the `.cursor.json` sidecar files.
///
/// When DemoForge records the screen, the Swift capture bridge samples
/// the cursor position at ~60 Hz and writes the trail as a JSON array
/// next to the MOV file. This module reads that sidecar so the
/// compositor can use cursor data for auto-zoom and highlighting.
///
/// Sidecar format (array of objects):
/// ```json
/// [
///   { "x": 512, "y": 384, "t": 0 },
///   { "x": 515, "y": 380, "t": 16 },
///   ...
/// ]
/// ```
///
/// `t` is milliseconds from recording start.

const std = @import("std");

/// A single cursor position sample.
pub const CursorPoint = struct {
    x: i32,
    y: i32,
    /// Milliseconds from the start of the recording.
    timestamp_ms: u64,
};

/// Read cursor trail data from a `.cursor.json` sidecar file.
///
/// The caller owns the returned slice and must free it with `alloc.free()`.
pub fn readTrailFile(alloc: std.mem.Allocator, path: []const u8) ![]CursorPoint {
    const file = try std.fs.cwd().openFile(path, .{});
    defer file.close();

    const contents = try file.readToEndAlloc(alloc, 64 * 1024 * 1024); // 64MB max
    defer alloc.free(contents);

    return parseTrailJson(alloc, contents);
}

/// Derive the cursor sidecar path from a video path.
///
/// `recording.mov` -> `recording.cursor.json`
pub fn sidecarPath(alloc: std.mem.Allocator, video_path: []const u8) ![]u8 {
    // Find the last dot for the extension
    const dot_pos = std.mem.lastIndexOfScalar(u8, video_path, '.') orelse video_path.len;
    const base = video_path[0..dot_pos];

    return std.fmt.allocPrint(alloc, "{s}.cursor.json", .{base});
}

/// Parse the JSON cursor trail into a slice of CursorPoint.
fn parseTrailJson(alloc: std.mem.Allocator, json_bytes: []const u8) ![]CursorPoint {
    const parsed = try std.json.parseFromSlice(std.json.Value, alloc, json_bytes, .{});
    defer parsed.deinit();

    const root = parsed.value;
    if (root != .array) return error.InvalidFormat;

    const items = root.array.items;
    const points = try alloc.alloc(CursorPoint, items.len);
    errdefer alloc.free(points);

    for (items, 0..) |item, i| {
        if (item != .object) return error.InvalidFormat;
        const obj = item.object;

        points[i] = .{
            .x = intFromJsonValue(obj.get("x") orelse return error.InvalidFormat),
            .y = intFromJsonValue(obj.get("y") orelse return error.InvalidFormat),
            .timestamp_ms = uintFromJsonValue(obj.get("t") orelse return error.InvalidFormat),
        };
    }

    return points;
}

fn intFromJsonValue(val: std.json.Value) i32 {
    return switch (val) {
        .integer => |n| @intCast(n),
        .float => |f| @intFromFloat(f),
        else => 0,
    };
}

fn uintFromJsonValue(val: std.json.Value) u64 {
    return switch (val) {
        .integer => |n| @intCast(n),
        .float => |f| @intFromFloat(f),
        else => 0,
    };
}

// ---------------------------------------------------------------
// Tests
// ---------------------------------------------------------------

test "parse cursor trail json" {
    const alloc = std.testing.allocator;

    const json =
        \\[
        \\  {"x": 100, "y": 200, "t": 0},
        \\  {"x": 110, "y": 195, "t": 16},
        \\  {"x": 120, "y": 190, "t": 33}
        \\]
    ;

    const points = try parseTrailJson(alloc, json);
    defer alloc.free(points);

    try std.testing.expectEqual(@as(usize, 3), points.len);
    try std.testing.expectEqual(@as(i32, 100), points[0].x);
    try std.testing.expectEqual(@as(i32, 200), points[0].y);
    try std.testing.expectEqual(@as(u64, 0), points[0].timestamp_ms);
    try std.testing.expectEqual(@as(i32, 120), points[2].x);
    try std.testing.expectEqual(@as(u64, 33), points[2].timestamp_ms);
}

test "sidecar path derivation" {
    const alloc = std.testing.allocator;

    const path = try sidecarPath(alloc, "recording.mov");
    defer alloc.free(path);
    try std.testing.expectEqualStrings("recording.cursor.json", path);

    const path2 = try sidecarPath(alloc, "/tmp/my-demo.mp4");
    defer alloc.free(path2);
    try std.testing.expectEqualStrings("/tmp/my-demo.cursor.json", path2);
}

test "parseTrailJson with empty array" {
    const alloc = std.testing.allocator;
    const points = try parseTrailJson(alloc, "[]");
    defer alloc.free(points);
    try std.testing.expectEqual(@as(usize, 0), points.len);
}

test "sidecarPath with no file extension" {
    const alloc = std.testing.allocator;
    const path = try sidecarPath(alloc, "recording");
    defer alloc.free(path);
    try std.testing.expectEqualStrings("recording.cursor.json", path);
}
