/// Output format presets for different platforms.
///
/// Each preset defines a canvas size and how the recording fits inside it.
/// The recording is scaled to fill `max_recording_width` while maintaining
/// aspect ratio, then centered on the canvas with padding.

/// A complete output format specification.
pub const Format = struct {
    name: []const u8,
    canvas_w: u32,
    canvas_h: u32,
    max_recording_w: u32,
    padding: u32,
};

/// Instagram/TikTok Stories: 1080x1920 (9:16 portrait)
pub const stories = Format{
    .name = "stories",
    .canvas_w = 1080,
    .canvas_h = 1920,
    .max_recording_w = 920,
    .padding = 80,
};

/// YouTube/Portfolio: 1920x1080 (16:9 landscape)
pub const landscape = Format{
    .name = "landscape",
    .canvas_w = 1920,
    .canvas_h = 1080,
    .max_recording_w = 1680,
    .padding = 60,
};

/// Twitter/X, LinkedIn: 1080x1080 (1:1 square)
pub const square = Format{
    .name = "square",
    .canvas_w = 1080,
    .canvas_h = 1080,
    .max_recording_w = 920,
    .padding = 80,
};

/// Look up a format by name, defaulting to landscape.
pub fn fromName(name: []const u8) Format {
    if (eql(name, "stories")) return stories;
    if (eql(name, "square")) return square;
    if (eql(name, "landscape")) return landscape;
    return landscape;
}

fn eql(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

const std = @import("std");

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

test "stories preset values" {
    try std.testing.expectEqual(@as(u32, 1080), stories.canvas_w);
    try std.testing.expectEqual(@as(u32, 1920), stories.canvas_h);
    try std.testing.expectEqual(@as(u32, 920), stories.max_recording_w);
    try std.testing.expectEqual(@as(u32, 80), stories.padding);
    try std.testing.expectEqualStrings("stories", stories.name);
}

test "landscape preset values" {
    try std.testing.expectEqual(@as(u32, 1920), landscape.canvas_w);
    try std.testing.expectEqual(@as(u32, 1080), landscape.canvas_h);
    try std.testing.expectEqual(@as(u32, 1680), landscape.max_recording_w);
    try std.testing.expectEqual(@as(u32, 60), landscape.padding);
    try std.testing.expectEqualStrings("landscape", landscape.name);
}

test "square preset values" {
    try std.testing.expectEqual(@as(u32, 1080), square.canvas_w);
    try std.testing.expectEqual(@as(u32, 1080), square.canvas_h);
    try std.testing.expectEqual(@as(u32, 920), square.max_recording_w);
    try std.testing.expectEqual(@as(u32, 80), square.padding);
    try std.testing.expectEqualStrings("square", square.name);
}

test "fromName valid names" {
    const s = fromName("stories");
    try std.testing.expectEqualStrings("stories", s.name);

    const l = fromName("landscape");
    try std.testing.expectEqualStrings("landscape", l.name);

    const sq = fromName("square");
    try std.testing.expectEqualStrings("square", sq.name);
}

test "fromName invalid name defaults to landscape" {
    const f = fromName("unknown");
    try std.testing.expectEqualStrings("landscape", f.name);
}

test "fromName empty string defaults to landscape" {
    const f = fromName("");
    try std.testing.expectEqualStrings("landscape", f.name);
}
