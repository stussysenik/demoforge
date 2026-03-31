/// Frame compositing pipeline.
///
/// Orchestrates the full FFmpeg filter chain that transforms a raw screen
/// recording into a polished product demo. The pipeline:
///
///   1. Probes input video for resolution, duration, and frame rate
///   2. Builds a complex FFmpeg filter graph:
///      - Creates a solid background at target resolution
///      - Scales the recording to fit inside the frame
///      - Adds window chrome (title bar + traffic lights)
///      - Creates a drop shadow via blur + offset
///      - Composites all layers: background → shadow → framed recording
///   3. Executes ffmpeg and streams progress to stderr
///
/// The entire pipeline runs as a single ffmpeg invocation -- no temp files,
/// no intermediate frames, no multi-pass encoding.

const std = @import("std");
const format = @import("format.zig");
const background = @import("background.zig");
const chrome = @import("chrome.zig");

/// Configuration for a single compositing job.
pub const Config = struct {
    input_path: []const u8,
    output_path: []const u8,
    fmt: format.Format,
    bg_color: []const u8,
    chrome_style: chrome.Style,
    shadow_intensity: u32, // 0-100, controls blur radius and opacity
};

/// Probe result from ffmpeg -show_streams.
const ProbeInfo = struct {
    width: u32,
    height: u32,
    duration: f64,
    fps: f64,
};

/// Run the full compositing pipeline. Returns the ffmpeg exit code.
pub fn run(alloc: std.mem.Allocator, config: Config) !u8 {
    // Step 1: Probe input
    const info = try probe(alloc, config.input_path);

    // Step 2: Build the filter graph
    var filter_buf: std.ArrayList(u8) = .empty;
    defer filter_buf.deinit(alloc);
    try buildFilterGraph(filter_buf.writer(alloc), config, info);

    // Step 3: Execute ffmpeg
    return execute(alloc, config, filter_buf.items);
}

/// Probe input video for dimensions, duration, and frame rate.
fn probe(alloc: std.mem.Allocator, path: []const u8) !ProbeInfo {
    const result = try std.process.Child.run(.{
        .allocator = alloc,
        .argv = &.{
            "ffprobe",
            "-v",
            "quiet",
            "-print_format",
            "flat",
            "-show_streams",
            "-select_streams",
            "v:0",
            path,
        },
    });
    defer alloc.free(result.stdout);
    defer alloc.free(result.stderr);

    var info = ProbeInfo{
        .width = 1920,
        .height = 1080,
        .duration = 10.0,
        .fps = 30.0,
    };

    // Parse the flat-format output line by line
    var lines = std.mem.splitScalar(u8, result.stdout, '\n');
    while (lines.next()) |line| {
        if (parseFlatInt(line, "streams.stream.0.width=")) |v| {
            info.width = @intCast(v);
        } else if (parseFlatInt(line, "streams.stream.0.height=")) |v| {
            info.height = @intCast(v);
        } else if (parseFlatFloat(line, "streams.stream.0.duration=")) |v| {
            info.duration = v;
        } else if (parseFlatFraction(line, "streams.stream.0.r_frame_rate=")) |v| {
            info.fps = v;
        }
    }

    return info;
}

/// Parse an integer value from ffprobe flat output: `key=value`
fn parseFlatInt(line: []const u8, prefix: []const u8) ?i64 {
    if (!std.mem.startsWith(u8, line, prefix)) return null;
    const raw = stripQuotes(line[prefix.len..]);
    return std.fmt.parseInt(i64, raw, 10) catch null;
}

/// Parse a float from ffprobe flat output: `key="value"`
fn parseFlatFloat(line: []const u8, prefix: []const u8) ?f64 {
    if (!std.mem.startsWith(u8, line, prefix)) return null;
    const raw = stripQuotes(line[prefix.len..]);
    return std.fmt.parseFloat(f64, raw) catch null;
}

/// Parse a fraction like "30000/1001" from ffprobe flat output.
fn parseFlatFraction(line: []const u8, prefix: []const u8) ?f64 {
    if (!std.mem.startsWith(u8, line, prefix)) return null;
    const raw = stripQuotes(line[prefix.len..]);
    if (std.mem.indexOfScalar(u8, raw, '/')) |slash| {
        const num = std.fmt.parseFloat(f64, raw[0..slash]) catch return null;
        const den = std.fmt.parseFloat(f64, raw[slash + 1 ..]) catch return null;
        return if (den != 0) num / den else null;
    }
    return std.fmt.parseFloat(f64, raw) catch null;
}

/// Strip surrounding double quotes from ffprobe values.
fn stripQuotes(s: []const u8) []const u8 {
    var result = s;
    if (result.len > 0 and result[0] == '"') result = result[1..];
    if (result.len > 0 and result[result.len - 1] == '"') result = result[0 .. result.len - 1];
    return result;
}

/// Build the complete FFmpeg filter graph string.
fn buildFilterGraph(writer: anytype, config: Config, info: ProbeInfo) !void {
    const fmt = config.fmt;

    // Calculate how large the recording should be inside the frame.
    // Scale to fit max_recording_w while maintaining aspect ratio.
    const scale_w = fmt.max_recording_w;

    // --- Layer 1: Solid background ---
    // Duration and FPS match the input so -shortest works correctly
    try background.writeFilter(writer, config.bg_color, fmt.canvas_w, fmt.canvas_h, info.duration, info.fps);

    // --- Layer 2: Scale the input recording ---
    // scale to fit width, maintain aspect ratio (-2 keeps height even for codecs)
    try writer.print(
        ";[0:v]scale={d}:-2[scaled]",
        .{scale_w},
    );

    // --- Layer 3: Add window chrome (title bar + traffic lights) ---
    try writer.writeAll(";");
    try chrome.writeFilter(writer, config.chrome_style, scale_w);

    // --- Layer 4: Drop shadow ---
    // Duplicate the chromed video. One copy becomes a blurred, darkened shadow
    // offset behind the original. Higher shadow_intensity = more blur + opacity.
    const shadow_blur = @max(config.shadow_intensity / 4, 4); // 4-25 blur radius
    const shadow_offset: u32 = @max(config.shadow_intensity / 10, 2); // 2-10px offset
    // Shadow opacity scales with intensity: 30-80% range
    const shadow_alpha = 30 + @min(config.shadow_intensity, 100) / 2;
    try writer.print(
        ";[chromed]split[shadow_src][main]" ++
            ";[shadow_src]format=yuva420p,colorchannelmixer=aa=0.{d:0>2},boxblur={d}:{d}[shadow]",
        .{ shadow_alpha, shadow_blur, shadow_blur },
    );

    // --- Layer 5: Composite everything ---
    // Stack: background -> shadow (offset below+right) -> main (centered)
    try writer.print(
        ";[bg][shadow]overlay=(W-w)/2+{d}:(H-h)/2+{d}[bg_s]" ++
            ";[bg_s][main]overlay=(W-w)/2:(H-h)/2[out]",
        .{ shadow_offset, shadow_offset },
    );
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

test "stripQuotes removes surrounding quotes" {
    try std.testing.expectEqualStrings("hello", stripQuotes("\"hello\""));
}

test "stripQuotes no quotes unchanged" {
    try std.testing.expectEqualStrings("hello", stripQuotes("hello"));
}

test "stripQuotes empty quoted string" {
    try std.testing.expectEqualStrings("", stripQuotes("\"\""));
}

test "stripQuotes single quote" {
    try std.testing.expectEqualStrings("", stripQuotes("\""));
}

test "parseFlatInt matching prefix" {
    const result = parseFlatInt("streams.stream.0.width=1920", "streams.stream.0.width=");
    try std.testing.expectEqual(@as(i64, 1920), result.?);
}

test "parseFlatInt non-matching prefix" {
    const result = parseFlatInt("streams.stream.0.height=1080", "streams.stream.0.width=");
    try std.testing.expect(result == null);
}

test "parseFlatInt with quoted value" {
    const result = parseFlatInt("streams.stream.0.width=\"1920\"", "streams.stream.0.width=");
    try std.testing.expectEqual(@as(i64, 1920), result.?);
}

test "parseFlatFloat matching prefix" {
    const result = parseFlatFloat("streams.stream.0.duration=\"12.5\"", "streams.stream.0.duration=");
    try std.testing.expect(result != null);
    try std.testing.expectApproxEqAbs(@as(f64, 12.5), result.?, 0.001);
}

test "parseFlatFloat non-matching prefix" {
    const result = parseFlatFloat("streams.stream.0.other=\"12.5\"", "streams.stream.0.duration=");
    try std.testing.expect(result == null);
}

test "parseFlatFraction typical fps" {
    const result = parseFlatFraction("streams.stream.0.r_frame_rate=\"30000/1001\"", "streams.stream.0.r_frame_rate=");
    try std.testing.expect(result != null);
    try std.testing.expectApproxEqAbs(@as(f64, 29.97), result.?, 0.01);
}

test "parseFlatFraction no slash" {
    const result = parseFlatFraction("streams.stream.0.r_frame_rate=\"30.0\"", "streams.stream.0.r_frame_rate=");
    try std.testing.expect(result != null);
    try std.testing.expectApproxEqAbs(@as(f64, 30.0), result.?, 0.001);
}

test "parseFlatFraction zero denominator" {
    const result = parseFlatFraction("streams.stream.0.r_frame_rate=\"30/0\"", "streams.stream.0.r_frame_rate=");
    try std.testing.expect(result == null);
}

test "buildFilterGraph produces valid filter chain" {
    const config = Config{
        .input_path = "test.mov",
        .output_path = "out.mp4",
        .fmt = format.landscape,
        .bg_color = "0f0f23",
        .chrome_style = .dark,
        .shadow_intensity = 60,
    };
    const info = ProbeInfo{
        .width = 2560,
        .height = 1440,
        .duration = 10.0,
        .fps = 30.0,
    };

    var filter_buf: std.ArrayList(u8) = .empty;
    defer filter_buf.deinit(std.testing.allocator);

    try buildFilterGraph(filter_buf.writer(std.testing.allocator), config, info);
    const output = filter_buf.items;

    // Should start with background color filter
    try std.testing.expect(std.mem.indexOf(u8, output, "color=") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "[bg]") != null);
    // Should have scale
    try std.testing.expect(std.mem.indexOf(u8, output, "[0:v]scale=") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "[scaled]") != null);
    // Should have chrome
    try std.testing.expect(std.mem.indexOf(u8, output, "[chromed]") != null);
    // Should have shadow
    try std.testing.expect(std.mem.indexOf(u8, output, "[shadow]") != null);
    // Should have final output
    try std.testing.expect(std.mem.indexOf(u8, output, "[out]") != null);
}

test "buildFilterGraph with no chrome" {
    const config = Config{
        .input_path = "test.mov",
        .output_path = "out.mp4",
        .fmt = format.square,
        .bg_color = "ffffff",
        .chrome_style = .none,
        .shadow_intensity = 0,
    };
    const info = ProbeInfo{
        .width = 1920,
        .height = 1080,
        .duration = 5.0,
        .fps = 60.0,
    };

    var filter_buf: std.ArrayList(u8) = .empty;
    defer filter_buf.deinit(std.testing.allocator);

    try buildFilterGraph(filter_buf.writer(std.testing.allocator), config, info);
    const output = filter_buf.items;

    // With chrome=none, should have copy passthrough
    try std.testing.expect(std.mem.indexOf(u8, output, "copy") != null);
    // Should still produce [out]
    try std.testing.expect(std.mem.indexOf(u8, output, "[out]") != null);
}

test "buildFilterGraph shadow_intensity=0 produces minimal blur" {
    const config = Config{
        .input_path = "test.mov",
        .output_path = "out.mp4",
        .fmt = format.landscape,
        .bg_color = "0f0f23",
        .chrome_style = .dark,
        .shadow_intensity = 0,
    };
    const info = ProbeInfo{
        .width = 1920,
        .height = 1080,
        .duration = 5.0,
        .fps = 30.0,
    };

    var filter_buf: std.ArrayList(u8) = .empty;
    defer filter_buf.deinit(std.testing.allocator);

    try buildFilterGraph(filter_buf.writer(std.testing.allocator), config, info);
    const output = filter_buf.items;

    // shadow_blur = @max(0/4, 4) = 4 (minimum blur radius)
    // shadow_offset = @max(0/10, 2) = 2 (minimum offset)
    // The boxblur should use the minimum value of 4
    try std.testing.expect(std.mem.indexOf(u8, output, "boxblur=4:4") != null);
    // shadow_alpha = 30 + 0/2 = 30, so aa=0.30
    try std.testing.expect(std.mem.indexOf(u8, output, "aa=0.30") != null);
    // Offset should be the minimum of 2
    try std.testing.expect(std.mem.indexOf(u8, output, "overlay=(W-w)/2+2:(H-h)/2+2") != null);
}

test "buildFilterGraph shadow_intensity=100 produces max blur" {
    const config = Config{
        .input_path = "test.mov",
        .output_path = "out.mp4",
        .fmt = format.landscape,
        .bg_color = "0f0f23",
        .chrome_style = .dark,
        .shadow_intensity = 100,
    };
    const info = ProbeInfo{
        .width = 1920,
        .height = 1080,
        .duration = 5.0,
        .fps = 30.0,
    };

    var filter_buf: std.ArrayList(u8) = .empty;
    defer filter_buf.deinit(std.testing.allocator);

    try buildFilterGraph(filter_buf.writer(std.testing.allocator), config, info);
    const output = filter_buf.items;

    // shadow_blur = @max(100/4, 4) = 25 (maximum blur radius)
    try std.testing.expect(std.mem.indexOf(u8, output, "boxblur=25:25") != null);
    // shadow_offset = @max(100/10, 2) = 10 (maximum offset)
    try std.testing.expect(std.mem.indexOf(u8, output, "overlay=(W-w)/2+10:(H-h)/2+10") != null);
    // shadow_alpha = 30 + 100/2 = 80, so aa=0.80
    try std.testing.expect(std.mem.indexOf(u8, output, "aa=0.80") != null);
}

test "buildFilterGraph contains correct dimensions for stories preset" {
    const config = Config{
        .input_path = "test.mov",
        .output_path = "out.mp4",
        .fmt = format.stories,
        .bg_color = "0f0f23",
        .chrome_style = .dark,
        .shadow_intensity = 60,
    };
    const info = ProbeInfo{
        .width = 1920,
        .height = 1080,
        .duration = 5.0,
        .fps = 30.0,
    };

    var filter_buf: std.ArrayList(u8) = .empty;
    defer filter_buf.deinit(std.testing.allocator);

    try buildFilterGraph(filter_buf.writer(std.testing.allocator), config, info);
    const output = filter_buf.items;

    // stories: canvas 1080x1920, max_recording_w 920
    // Background should have stories canvas dimensions
    try std.testing.expect(std.mem.indexOf(u8, output, "s=1080x1920") != null);
    // Scale should use stories max_recording_w
    try std.testing.expect(std.mem.indexOf(u8, output, "[0:v]scale=920:-2") != null);
}

test "buildFilterGraph contains correct dimensions for square preset" {
    const config = Config{
        .input_path = "test.mov",
        .output_path = "out.mp4",
        .fmt = format.square,
        .bg_color = "ffffff",
        .chrome_style = .light,
        .shadow_intensity = 50,
    };
    const info = ProbeInfo{
        .width = 2560,
        .height = 1440,
        .duration = 8.0,
        .fps = 60.0,
    };

    var filter_buf: std.ArrayList(u8) = .empty;
    defer filter_buf.deinit(std.testing.allocator);

    try buildFilterGraph(filter_buf.writer(std.testing.allocator), config, info);
    const output = filter_buf.items;

    // square: canvas 1080x1080, max_recording_w 920
    try std.testing.expect(std.mem.indexOf(u8, output, "s=1080x1080") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "[0:v]scale=920:-2") != null);
}

test "buildFilterGraph contains correct dimensions for landscape preset" {
    const config = Config{
        .input_path = "test.mov",
        .output_path = "out.mp4",
        .fmt = format.landscape,
        .bg_color = "0f0f23",
        .chrome_style = .dark,
        .shadow_intensity = 60,
    };
    const info = ProbeInfo{
        .width = 1920,
        .height = 1080,
        .duration = 10.0,
        .fps = 30.0,
    };

    var filter_buf: std.ArrayList(u8) = .empty;
    defer filter_buf.deinit(std.testing.allocator);

    try buildFilterGraph(filter_buf.writer(std.testing.allocator), config, info);
    const output = filter_buf.items;

    // landscape: canvas 1920x1080, max_recording_w 1680
    try std.testing.expect(std.mem.indexOf(u8, output, "s=1920x1080") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "[0:v]scale=1680:-2") != null);
}

/// Execute the ffmpeg command with the built filter graph.
fn execute(alloc: std.mem.Allocator, config: Config, filter_graph: []const u8) !u8 {
    // Print the command for debugging/learning
    std.debug.print("\n  demoforge: compositing {s} -> {s}\n", .{ config.input_path, config.output_path });
    std.debug.print("  format: {s} ({d}x{d})\n", .{ config.fmt.name, config.fmt.canvas_w, config.fmt.canvas_h });
    std.debug.print("  filter: {s}\n\n", .{filter_graph});

    var child = std.process.Child.init(
        &.{
            "ffmpeg",
            "-y", // overwrite output
            "-i",
            config.input_path,
            "-filter_complex",
            filter_graph,
            "-map",
            "[out]",
            "-c:v",
            "libx264",
            "-preset",
            "fast",
            "-crf",
            "23",
            "-pix_fmt",
            "yuv420p",
            "-movflags",
            "+faststart", // web-optimized mp4
            "-shortest", // match shortest input duration
            config.output_path,
        },
        alloc,
    );
    child.stderr_behavior = .Inherit;
    child.stdout_behavior = .Inherit;

    try child.spawn();
    const term = try child.wait();

    return switch (term) {
        .Exited => |code| code,
        else => 1,
    };
}
