/// DemoForge Capture Bridge — C header for Zig FFI.
///
/// These functions are implemented in Swift (capture_bridge.swift) and
/// compiled into a static library. Zig imports this header to call
/// ScreenCaptureKit-based screen recording from the CLI.

#ifndef DEMOFORGE_CAPTURE_BRIDGE_H
#define DEMOFORGE_CAPTURE_BRIDGE_H

#include <stdbool.h>
#include <stdint.h>

/// Start screen capture. Writes video frames to `output_path` as a MOV file.
/// `fps` controls the capture frame rate (typically 30 or 60).
/// `display_id` selects the display (0 = main display).
/// Returns true if capture started successfully, false on error (e.g. permissions).
bool df_start_capture(const char *output_path, int fps, uint32_t display_id);

/// Stop an active capture session. Finalizes the MOV file and writes
/// cursor trail data to a `.cursor.json` sidecar file next to the output.
void df_stop_capture(void);

/// Check whether a capture session is currently active.
bool df_is_capturing(void);

/// Get the current cursor position on screen.
/// Writes the x and y coordinates into the provided pointers.
void df_get_cursor_pos(int *out_x, int *out_y);

#endif // DEMOFORGE_CAPTURE_BRIDGE_H
