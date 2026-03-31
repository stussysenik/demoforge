/// Window chrome rendering for the compositing pipeline.
///
/// Generates FFmpeg filter fragments that add macOS-style window decoration:
///   - Title bar (dark or light strip at the top)
///   - Traffic light buttons (red/yellow/green circles)
///
/// The chrome is purely cosmetic -- it makes raw screen recordings look
/// like they were captured from a real application window.

const std = @import("std");

pub const Style = enum { dark, light, none };

/// Title bar height in pixels. 44px matches macOS Sonoma proportions.
pub const title_bar_h: u32 = 44;

/// Traffic light button sizing -- fontsize controls the rendered dot diameter.
const dot_font: u32 = 24;
const dot_y: u32 = title_bar_h / 2; // vertically centered in title bar
const dot_x_start: u32 = 20; // left margin to first dot center
const dot_spacing: u32 = 26; // center-to-center distance

/// Write FFmpeg filter fragments that add window chrome to a scaled video.
///
/// Expects the input label `[scaled]` and produces `[chromed]`.
/// The filter:
///   1. Pads the top with title bar space
///   2. Draws three traffic light circles (red/yellow/green)
pub fn writeFilter(writer: anytype, style: Style, video_w: u32) !void {
    if (style == .none) {
        try writer.writeAll("[scaled]copy[chromed]");
        return;
    }

    const bar_color = switch (style) {
        .dark => "0x2d2d2d",
        .light => "0xe8e8e8",
        .none => unreachable,
    };

    // Text color for traffic lights adapts to theme
    const dot_colors = .{
        .red = "0xff5f57",
        .yellow = "0xfebc2e",
        .green = "0x28c840",
    };
    _ = video_w;

    // Step 1: Pad top for title bar
    try writer.print(
        "[scaled]pad=iw:ih+{d}:0:{d}:color={s}[padded]",
        .{ title_bar_h, title_bar_h, bar_color },
    );

    // Step 2: Draw traffic light dots using drawtext with Unicode bullet.
    // Each dot is a filled circle character at the right size and color.
    const x1 = dot_x_start;
    const x2 = dot_x_start + dot_spacing;
    const x3 = dot_x_start + dot_spacing * 2;

    try writer.print(
        ";[padded]" ++
            "drawtext=text='\\●':fontsize={d}:fontcolor={s}:x={d}:y={d}-th/2," ++
            "drawtext=text='\\●':fontsize={d}:fontcolor={s}:x={d}:y={d}-th/2," ++
            "drawtext=text='\\●':fontsize={d}:fontcolor={s}:x={d}:y={d}-th/2" ++
            "[chromed]",
        .{
            dot_font, dot_colors.red,    x1, dot_y,
            dot_font, dot_colors.yellow, x2, dot_y,
            dot_font, dot_colors.green,  x3, dot_y,
        },
    );
}

pub fn fromName(name: []const u8) Style {
    if (std.mem.eql(u8, name, "light")) return .light;
    if (std.mem.eql(u8, name, "none")) return .none;
    return .dark;
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

test "fromName dark" {
    try std.testing.expectEqual(Style.dark, fromName("dark"));
}

test "fromName light" {
    try std.testing.expectEqual(Style.light, fromName("light"));
}

test "fromName none" {
    try std.testing.expectEqual(Style.none, fromName("none"));
}

test "fromName unknown defaults to dark" {
    try std.testing.expectEqual(Style.dark, fromName("unknown"));
}

test "fromName empty defaults to dark" {
    try std.testing.expectEqual(Style.dark, fromName(""));
}

test "title_bar_h is 44" {
    try std.testing.expectEqual(@as(u32, 44), title_bar_h);
}

test "writeFilter none style passes through" {
    var buf: [256]u8 = undefined;
    var fbs = std.io.fixedBufferStream(&buf);
    try writeFilter(fbs.writer(), .none, 920);
    try std.testing.expectEqualStrings("[scaled]copy[chromed]", fbs.getWritten());
}

test "writeFilter dark style adds title bar and traffic lights" {
    var buf: [1024]u8 = undefined;
    var fbs = std.io.fixedBufferStream(&buf);
    try writeFilter(fbs.writer(), .dark, 920);
    const output = fbs.getWritten();

    // Should contain dark bar color
    try std.testing.expect(std.mem.indexOf(u8, output, "0x2d2d2d") != null);
    // Should pad for title bar
    try std.testing.expect(std.mem.indexOf(u8, output, "[scaled]pad=") != null);
    // Should produce [chromed] label
    try std.testing.expect(std.mem.indexOf(u8, output, "[chromed]") != null);
    // Should have traffic light colors
    try std.testing.expect(std.mem.indexOf(u8, output, "0xff5f57") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "0xfebc2e") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "0x28c840") != null);
}

test "writeFilter light style uses light bar color" {
    var buf: [1024]u8 = undefined;
    var fbs = std.io.fixedBufferStream(&buf);
    try writeFilter(fbs.writer(), .light, 920);
    const output = fbs.getWritten();

    // Should contain light bar color
    try std.testing.expect(std.mem.indexOf(u8, output, "0xe8e8e8") != null);
    // Should still have traffic lights
    try std.testing.expect(std.mem.indexOf(u8, output, "0xff5f57") != null);
}

test "dot_font constant is reasonable" {
    try std.testing.expect(dot_font > 0);
    try std.testing.expect(dot_font < title_bar_h * 2);
}
