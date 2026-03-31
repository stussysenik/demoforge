/// Background generation for the compositing pipeline.
///
/// Generates the FFmpeg filter string that creates a solid-color background
/// at the target canvas resolution. The background serves as the base layer
/// onto which the framed recording is composited.

const std = @import("std");

/// Parse a hex color string like "#1a1a2e" or "1a1a2e" into an FFmpeg-
/// compatible hex format "0x1a1a2e".
pub fn hexToFfmpeg(hex: []const u8) [8]u8 {
    var out: [8]u8 = "0x000000".*;
    const raw = if (hex.len > 0 and hex[0] == '#') hex[1..] else hex;
    const len = @min(raw.len, 6);
    for (0..len) |i| {
        out[2 + i] = raw[i];
    }
    return out;
}

/// Write the FFmpeg filter fragment that creates a solid background.
///
/// Produces: `color=c=0xRRGGBB:s=WxH:d=DURATION:r=FPS[bg]`
pub fn writeFilter(
    writer: anytype,
    hex: []const u8,
    width: u32,
    height: u32,
    duration_secs: f64,
    fps: f64,
) !void {
    const color = hexToFfmpeg(hex);
    try writer.print(
        "color=c={s}:s={d}x{d}:d={d:.3}:r={d:.2}[bg]",
        .{ color, width, height, duration_secs, fps },
    );
}

test "hex conversion with hash prefix" {
    const result = hexToFfmpeg("#1a1a2e");
    try std.testing.expectEqualStrings("0x1a1a2e", &result);
}

test "hex conversion without hash prefix" {
    const no_hash = hexToFfmpeg("0f0f23");
    try std.testing.expectEqualStrings("0x0f0f23", &no_hash);
}

test "hex conversion short string pads with zeros" {
    const short = hexToFfmpeg("abc");
    try std.testing.expectEqualStrings("0xabc000", &short);
}

test "hex conversion empty string returns default" {
    const empty = hexToFfmpeg("");
    try std.testing.expectEqualStrings("0x000000", &empty);
}

test "hex conversion hash-only returns default" {
    const hash_only = hexToFfmpeg("#");
    try std.testing.expectEqualStrings("0x000000", &hash_only);
}

test "writeFilter produces correct FFmpeg filter syntax" {
    var buf: [256]u8 = undefined;
    var fbs = std.io.fixedBufferStream(&buf);
    const writer = fbs.writer();

    try writeFilter(writer, "1a1a2e", 1920, 1080, 10.0, 30.0);
    const output = fbs.getWritten();

    // Should contain the color, dimensions, duration, and fps
    try std.testing.expect(std.mem.indexOf(u8, output, "0x1a1a2e") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "1920") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "1080") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "[bg]") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "color=") != null);
}
