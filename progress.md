# DemoForge — Development Progress

## Timeline

### Phase 1: CLI Compositor (2026-03-31) — COMPLETE

Built the core compositing pipeline: Zig CLI that generates FFmpeg filter chains to transform raw screen recordings into polished product demos.

**Delivered:**
- CLI with arg parsing (`--format`, `--bg`, `--chrome`, `--shadow`, `-o`)
- 3 output format presets (stories/landscape/square) + `--format all`
- macOS-style window chrome (dark/light/none) with traffic light dots
- Drop shadow compositing with configurable intensity
- 138 KB release binary, zero runtime dependencies

**Files:** `main.zig`, `compositor.zig`, `chrome.zig`, `background.zig`, `format.zig`, `build.zig`

### Phase 2: Capture Engine (2026-03-31) — COMPLETE

Added real-time screen capture via Swift ScreenCaptureKit bridge.

**Delivered:**
- Swift bridge (~350 LOC) wrapping ScreenCaptureKit + AVAssetWriter
- C header for Zig FFI interop
- `record` subcommand with `--fps` and `-o` flags
- Cursor position tracking at ~60Hz with JSON sidecar output
- Cursor trail reader in Zig for future auto-zoom feature
- 103 KB dylib for capture bridge

**Files:** `capture_bridge.swift`, `capture_bridge.h`, `capture.zig`, `cursor.zig`

### Production Validation (2026-03-31) — COMPLETE

Comprehensive testing pass with parallel validation agents.

**Results:**
- 61 unit tests across 6 source files — ALL PASS
- 32 integration tests (4 resolutions x 3 formats x chrome/bg/shadow variants) — ALL PASS
- Error handling hardened: file existence checks, flag-specific error messages
- Binary size verified: 138 KB (ReleaseSmall)

## Test Matrix

| Category | Tests | Status |
|----------|-------|--------|
| Unit: format.zig | 6 | PASS |
| Unit: background.zig | 6 | PASS |
| Unit: chrome.zig | 10 | PASS |
| Unit: compositor.zig | 19 | PASS |
| Unit: cursor.zig | 4 | PASS |
| Unit: main.zig | 16 | PASS |
| Integration: multi-resolution | 12 | PASS |
| Integration: chrome styles | 4 | PASS |
| Integration: background colors | 4 | PASS |
| Integration: shadow levels | 4 | PASS |
| Integration: format all | 5 | PASS |
| Integration: edge cases | 3 | PASS |
| **Total** | **93** | **ALL PASS** |

## Roadmap

### Phase 3: Auto-zoom + Polish (planned)
- Smooth cursor-following zoom using cursor trail data
- Scene transitions (fade, slide)
- Text overlays via ffmpeg drawtext
- Per-project templates (MathViz branding, carousel branding)

### Phase 4: GUI (planned)
- Embedded web UI served from the Zig binary
- Timeline, preview, drag-to-trim
- Template browser
- Export settings panel

## Architecture Decisions

| Decision | Rationale |
|----------|-----------|
| Shell out to FFmpeg (not C API) | Smallest possible binary, no linking complexity, FFmpeg handles all codec work |
| Swift dylib (not static lib) | Swift runtime is in macOS dyld cache, can't link individual Swift libs with Zig's linker |
| Unmanaged ArrayList | Zig 0.15 pattern — allocator passed per call, not stored in struct |
| Traffic lights via drawtext | Unicode bullet character avoids needing external PNG assets |
| yuv420p + faststart | Maximum compatibility across all players and social platforms |
