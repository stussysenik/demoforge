/// DemoForge -- Screen Studio-style product demo compositor.
///
/// Takes a raw screen recording and transforms it into a polished,
/// consistently branded demo clip. Wraps the recording in macOS-style
/// window chrome, adds a drop shadow, composites onto a solid background,
/// and exports at platform-specific aspect ratios.
///
/// Usage:
///   demoforge input.mov -o demo.mp4
///   demoforge input.mov --format stories -o story.mp4
///   demoforge input.mov --format all -o prefix
///   demoforge record -o recording.mov
///
/// Architecture:
///   This binary generates and executes FFmpeg filter chains.
///   No frame-level processing in Zig -- FFmpeg does all the heavy lifting.
///   Zig's job is to be the smartest possible FFmpeg command builder.
///   Screen capture uses a Swift bridge to macOS ScreenCaptureKit.

const std = @import("std");
const compositor = @import("compositor.zig");
const format = @import("format.zig");
const chrome = @import("chrome.zig");
const capture = @import("capture.zig");
const cursor = @import("cursor.zig");

const version = "0.2.0";

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const alloc = gpa.allocator();

    const args = try std.process.argsAlloc(alloc);
    defer std.process.argsFree(alloc, args);

    // Check for `record` subcommand before parsing compose flags
    if (args.len > 1 and std.mem.eql(u8, args[1], "record")) {
        return runRecord(args);
    }

    const config = parseArgs(args) catch |err| {
        if (err == error.ShowHelp) {
            printUsage();
            return;
        }
        printUsage();
        std.process.exit(1);
    };

    // Verify input file exists before invoking ffmpeg
    std.fs.cwd().access(config.input_path, .{}) catch {
        std.debug.print("error: cannot open '{s}': file not found\n", .{config.input_path});
        std.process.exit(1);
    };

    // Handle --format all: run all three presets
    if (config.run_all) {
        const presets = [_]format.Format{ format.stories, format.landscape, format.square };
        for (presets) |preset| {
            var name_buf: [256]u8 = undefined;
            const out_name = std.fmt.bufPrint(&name_buf, "{s}-{s}.mp4", .{
                config.output_prefix, preset.name,
            }) catch "output.mp4";

            const exit_code = compositor.run(alloc, .{
                .input_path = config.input_path,
                .output_path = out_name,
                .fmt = preset,
                .bg_color = config.bg_color,
                .chrome_style = config.chrome_style,
                .shadow_intensity = config.shadow_intensity,
            }) catch |e| {
                std.debug.print("error: {}\n", .{e});
                std.process.exit(1);
            };
            if (exit_code != 0) {
                std.debug.print("ffmpeg exited with code {d}\n", .{exit_code});
                std.process.exit(exit_code);
            }
        }
        return;
    }

    const exit_code = compositor.run(alloc, .{
        .input_path = config.input_path,
        .output_path = config.output_path,
        .fmt = config.fmt,
        .bg_color = config.bg_color,
        .chrome_style = config.chrome_style,
        .shadow_intensity = config.shadow_intensity,
    }) catch |err| {
        std.debug.print("error: {}\n", .{err});
        std.process.exit(1);
    };

    if (exit_code != 0) {
        std.process.exit(exit_code);
    }

    std.debug.print("  done: {s}\n", .{if (config.run_all) config.output_prefix else config.output_path});
}

const ParsedConfig = struct {
    input_path: []const u8,
    output_path: []const u8,
    output_prefix: []const u8,
    fmt: format.Format,
    bg_color: []const u8,
    chrome_style: chrome.Style,
    shadow_intensity: u32,
    run_all: bool,
};

fn parseArgs(args: []const []const u8) !ParsedConfig {
    var config = ParsedConfig{
        .input_path = "",
        .output_path = "output.mp4",
        .output_prefix = "output",
        .fmt = format.landscape,
        .bg_color = "0f0f23",
        .chrome_style = .dark,
        .shadow_intensity = 60,
        .run_all = false,
    };

    var i: usize = 1; // skip argv[0]
    while (i < args.len) : (i += 1) {
        const arg = args[i];

        if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            return error.ShowHelp;
        } else if (std.mem.eql(u8, arg, "--version") or std.mem.eql(u8, arg, "-v")) {
            std.debug.print("demoforge {s}\n", .{version});
            std.process.exit(0);
        } else if (std.mem.eql(u8, arg, "--format") or std.mem.eql(u8, arg, "-f")) {
            i += 1;
            if (i >= args.len) {
                std.debug.print("error: {s} requires a value\n\n", .{arg});
                return error.MissingValue;
            }
            const name = args[i];
            if (std.mem.eql(u8, name, "all")) {
                config.run_all = true;
            } else {
                config.fmt = format.fromName(name);
            }
        } else if (std.mem.eql(u8, arg, "--bg")) {
            i += 1;
            if (i >= args.len) {
                std.debug.print("error: {s} requires a value\n\n", .{arg});
                return error.MissingValue;
            }
            config.bg_color = args[i];
        } else if (std.mem.eql(u8, arg, "--chrome")) {
            i += 1;
            if (i >= args.len) {
                std.debug.print("error: {s} requires a value\n\n", .{arg});
                return error.MissingValue;
            }
            config.chrome_style = chrome.fromName(args[i]);
        } else if (std.mem.eql(u8, arg, "--shadow")) {
            i += 1;
            if (i >= args.len) {
                std.debug.print("error: {s} requires a value\n\n", .{arg});
                return error.MissingValue;
            }
            config.shadow_intensity = std.fmt.parseInt(u32, args[i], 10) catch 60;
        } else if (std.mem.eql(u8, arg, "-o") or std.mem.eql(u8, arg, "--output")) {
            i += 1;
            if (i >= args.len) {
                std.debug.print("error: {s} requires a value\n\n", .{arg});
                return error.MissingValue;
            }
            config.output_path = args[i];
            config.output_prefix = args[i];
        } else if (arg.len > 0 and arg[0] != '-') {
            config.input_path = arg;
        }
    }

    if (config.input_path.len == 0) {
        std.debug.print("error: no input file specified\n\n", .{});
        return error.MissingInput;
    }

    return config;
}

// ---------------------------------------------------------------------------
// Record subcommand
// ---------------------------------------------------------------------------

/// Parse record-specific args and run the capture session.
///
/// The record flow:
///   1. Parse --output, --fps, --format flags
///   2. Start ScreenCaptureKit capture via Swift bridge
///   3. Wait for the user to press Enter (SIGINT also works)
///   4. Stop capture, finalize MOV + cursor JSON
///   5. Optionally auto-compose if --format was specified
fn runRecord(args: []const []const u8) void {
    var output_path: [*:0]const u8 = "recording.mov";
    var fps: u32 = 30;
    var i: usize = 2; // skip argv[0] and "record"
    while (i < args.len) : (i += 1) {
        const arg = args[i];

        if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            printRecordUsage();
            return;
        } else if (std.mem.eql(u8, arg, "-o") or std.mem.eql(u8, arg, "--output")) {
            i += 1;
            if (i >= args.len) {
                std.debug.print("error: --output requires a value\n", .{});
                std.process.exit(1);
            }
            // Convert the slice to a null-terminated pointer.
            // args[i] is valid for the lifetime of the process.
            output_path = @ptrCast(args[i].ptr);
        } else if (std.mem.eql(u8, arg, "--fps")) {
            i += 1;
            if (i >= args.len) {
                std.debug.print("error: --fps requires a value\n", .{});
                std.process.exit(1);
            }
            fps = std.fmt.parseInt(u32, args[i], 10) catch 30;
        }
    }

    std.debug.print("\n  demoforge record\n", .{});
    std.debug.print("  output: {s}\n", .{std.mem.span(output_path)});
    std.debug.print("  fps: {d}\n", .{fps});
    std.debug.print("  press Enter to stop recording...\n\n", .{});

    // Start capture via Swift bridge
    const started = capture.startCapture(output_path, fps, 0);
    if (!started) {
        std.debug.print("error: failed to start capture\n", .{});
        std.debug.print("  hint: grant Screen Recording permission in System Settings > Privacy\n", .{});
        std.process.exit(1);
    }

    // Wait for Enter key to stop
    const stdin: std.fs.File = .{ .handle = std.posix.STDIN_FILENO };
    var buf: [1]u8 = undefined;
    _ = stdin.read(&buf) catch {};

    // Stop capture
    capture.stopCapture();

    std.debug.print("\n  recording complete.\n", .{});
}

fn printRecordUsage() void {
    const help =
        \\
        \\  demoforge record - Capture screen via ScreenCaptureKit
        \\
        \\  USAGE:
        \\    demoforge record [options]
        \\
        \\  OPTIONS:
        \\    -o, --output <path>     Output file (default: recording.mov)
        \\    --fps <rate>            Capture frame rate (default: 30)
        \\    -f, --format <name>     Auto-compose after recording
        \\    -h, --help              Show this help
        \\
        \\  EXAMPLES:
        \\    demoforge record -o screen.mov
        \\    demoforge record --fps 60 -o high-fps.mov
        \\    demoforge record --format stories -o story.mp4
        \\
    ;
    std.debug.print("{s}", .{help});
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

test "parseArgs with input only" {
    const args = &[_][]const u8{ "demoforge", "recording.mov" };
    const config = try parseArgs(args);
    try std.testing.expectEqualStrings("recording.mov", config.input_path);
    try std.testing.expectEqualStrings("output.mp4", config.output_path);
    try std.testing.expectEqual(false, config.run_all);
}

test "parseArgs with output flag" {
    const args = &[_][]const u8{ "demoforge", "input.mov", "-o", "demo.mp4" };
    const config = try parseArgs(args);
    try std.testing.expectEqualStrings("input.mov", config.input_path);
    try std.testing.expectEqualStrings("demo.mp4", config.output_path);
}

test "parseArgs with --output long flag" {
    const args = &[_][]const u8{ "demoforge", "input.mov", "--output", "demo.mp4" };
    const config = try parseArgs(args);
    try std.testing.expectEqualStrings("demo.mp4", config.output_path);
}

test "parseArgs with format stories" {
    const args = &[_][]const u8{ "demoforge", "input.mov", "--format", "stories" };
    const config = try parseArgs(args);
    try std.testing.expectEqualStrings("stories", config.fmt.name);
}

test "parseArgs with format short flag" {
    const args = &[_][]const u8{ "demoforge", "input.mov", "-f", "square" };
    const config = try parseArgs(args);
    try std.testing.expectEqualStrings("square", config.fmt.name);
}

test "parseArgs with format all" {
    const args = &[_][]const u8{ "demoforge", "input.mov", "--format", "all" };
    const config = try parseArgs(args);
    try std.testing.expectEqual(true, config.run_all);
}

test "parseArgs missing input returns error" {
    const args = &[_][]const u8{"demoforge"};
    const result = parseArgs(args);
    try std.testing.expectError(error.MissingInput, result);
}

test "parseArgs --help returns error" {
    const args = &[_][]const u8{ "demoforge", "--help" };
    const result = parseArgs(args);
    try std.testing.expectError(error.ShowHelp, result);
}

test "parseArgs -h returns error" {
    const args = &[_][]const u8{ "demoforge", "-h" };
    const result = parseArgs(args);
    try std.testing.expectError(error.ShowHelp, result);
}

test "parseArgs with --bg sets background color" {
    const args = &[_][]const u8{ "demoforge", "input.mov", "--bg", "#1a1a2e" };
    const config = try parseArgs(args);
    try std.testing.expectEqualStrings("#1a1a2e", config.bg_color);
}

test "parseArgs with --chrome light" {
    const args = &[_][]const u8{ "demoforge", "input.mov", "--chrome", "light" };
    const config = try parseArgs(args);
    try std.testing.expectEqual(chrome.Style.light, config.chrome_style);
}

test "parseArgs with --shadow sets intensity" {
    const args = &[_][]const u8{ "demoforge", "input.mov", "--shadow", "80" };
    const config = try parseArgs(args);
    try std.testing.expectEqual(@as(u32, 80), config.shadow_intensity);
}

test "parseArgs default values" {
    const args = &[_][]const u8{ "demoforge", "input.mov" };
    const config = try parseArgs(args);
    try std.testing.expectEqualStrings("0f0f23", config.bg_color);
    try std.testing.expectEqual(chrome.Style.dark, config.chrome_style);
    try std.testing.expectEqual(@as(u32, 60), config.shadow_intensity);
    try std.testing.expectEqualStrings("landscape", config.fmt.name);
}

test "parseArgs missing value after --format" {
    const args = &[_][]const u8{ "demoforge", "input.mov", "--format" };
    const result = parseArgs(args);
    try std.testing.expectError(error.MissingValue, result);
}

test "parseArgs missing value after --bg" {
    const args = &[_][]const u8{ "demoforge", "input.mov", "--bg" };
    const result = parseArgs(args);
    try std.testing.expectError(error.MissingValue, result);
}

test "parseArgs with all options combined" {
    const args = &[_][]const u8{
        "demoforge", "input.mov", "-f", "stories", "-o", "out.mp4",
        "--bg",      "#ff0000",   "--chrome", "light", "--shadow", "80",
    };
    const config = try parseArgs(args);
    try std.testing.expectEqualStrings("input.mov", config.input_path);
    try std.testing.expectEqualStrings("out.mp4", config.output_path);
    try std.testing.expectEqualStrings("stories", config.fmt.name);
    try std.testing.expectEqualStrings("#ff0000", config.bg_color);
    try std.testing.expectEqual(chrome.Style.light, config.chrome_style);
    try std.testing.expectEqual(@as(u32, 80), config.shadow_intensity);
}

fn printUsage() void {
    const help =
        \\
        \\  demoforge - Screen Studio-style product demo compositor
        \\
        \\  USAGE:
        \\    demoforge <input.mov> [options]
        \\    demoforge record [options]
        \\
        \\  COMPOSE OPTIONS:
        \\    -o, --output <path>     Output file (default: output.mp4)
        \\    -f, --format <name>     stories | landscape | square | all
        \\    --bg <hex>              Background color (default: #0f0f23)
        \\    --chrome <style>        dark | light | none (default: dark)
        \\    --shadow <0-100>        Shadow intensity (default: 60)
        \\    -h, --help              Show this help
        \\    -v, --version           Show version
        \\
        \\  RECORD OPTIONS:
        \\    -o, --output <path>     Output file (default: recording.mov)
        \\    --fps <rate>            Capture frame rate (default: 30)
        \\    -f, --format <name>     Auto-compose after recording
        \\
        \\  EXAMPLES:
        \\    demoforge recording.mov -o demo.mp4
        \\    demoforge recording.mov --format stories -o story.mp4
        \\    demoforge recording.mov --format all -o mathviz
        \\    demoforge recording.mov --bg "#1a1a2e" --chrome dark
        \\    demoforge record -o screen.mov
        \\    demoforge record --fps 60 -o high-fps.mov
        \\
    ;
    std.debug.print("{s}", .{help});
}
