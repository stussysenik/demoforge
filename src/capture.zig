/// Screen capture bindings for the Swift ScreenCaptureKit bridge.
///
/// This module provides Zig-friendly wrappers around the C functions
/// exported by `swift/capture_bridge.swift`. The Swift code does the
/// heavy lifting (ScreenCaptureKit, AVAssetWriter, cursor tracking),
/// while this module translates between C types and Zig idioms.
///
/// The capture flow:
///   1. `startCapture()` — begins recording the screen to a MOV file
///   2. Poll `isCapturing()` — check if still recording
///   3. `stopCapture()` — finishes the MOV and writes cursor trail JSON
///
/// Cursor positions are tracked at ~60 Hz inside Swift and written as a
/// `.cursor.json` sidecar file next to the output MOV.

const std = @import("std");

// ---------------------------------------------------------------
// FFI declarations — these map to the C functions in capture_bridge.h
// ---------------------------------------------------------------

extern "c" fn df_start_capture(output_path: [*:0]const u8, fps: c_int, display_id: u32) bool;
extern "c" fn df_stop_capture() void;
extern "c" fn df_is_capturing() bool;
extern "c" fn df_get_cursor_pos(out_x: *c_int, out_y: *c_int) void;

// ---------------------------------------------------------------
// Public Zig API
// ---------------------------------------------------------------

/// Start screen capture, writing video to `output_path`.
///
/// Returns `true` if capture started successfully.
/// Returns `false` if permissions are denied or setup fails.
pub fn startCapture(output_path: [*:0]const u8, fps: u32, display_id: u32) bool {
    return df_start_capture(output_path, @intCast(fps), display_id);
}

/// Stop an active capture session.
/// Finalizes the MOV file and writes the cursor trail sidecar.
pub fn stopCapture() void {
    df_stop_capture();
}

/// Check whether a capture session is currently in progress.
pub fn isCapturing() bool {
    return df_is_capturing();
}

/// Current cursor position on screen.
pub const CursorPos = struct {
    x: i32,
    y: i32,
};

/// Get the current cursor position.
/// This queries NSEvent.mouseLocation via the Swift bridge.
pub fn getCursorPos() CursorPos {
    var x: c_int = 0;
    var y: c_int = 0;
    df_get_cursor_pos(&x, &y);
    return .{
        .x = @intCast(x),
        .y = @intCast(y),
    };
}
