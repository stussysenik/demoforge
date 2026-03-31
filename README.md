# DemoForge

Screen Studio-style product demo compositor. Takes raw screen recordings and transforms them into polished, consistently branded demo clips with macOS window chrome, drop shadows, and platform-specific aspect ratios.

**138 KB binary. Zero dependencies. One command.**

```
         raw recording              DemoForge                polished demo
    ┌─────────────────┐     ┌─────────────────────┐     ┌─────────────────┐
    │                 │     │  scale + chrome +    │     │  ● ● ●          │
    │   your product  │ ──▶ │  shadow + background │ ──▶ │  ┌───────────┐ │
    │                 │     │  + format            │     │  │ your app  │ │
    └─────────────────┘     └─────────────────────┘     │  └───────────┘ │
                                                        └─────────────────┘
```

## Install

```bash
# Build from source (requires Zig 0.15+ and FFmpeg)
cd demoforge
zig build -Doptimize=ReleaseSmall

# Add to PATH
echo 'alias demoforge="$HOME/Desktop/demoforge/zig-out/bin/demoforge"' >> ~/.zshrc
```

## Usage

### Compose a demo

```bash
# Record your screen with Cmd+Shift+5, then:
demoforge recording.mov -o demo.mp4

# Instagram Stories (9:16)
demoforge recording.mov --format stories -o story.mp4

# All formats at once
demoforge recording.mov --format all -o my-demo
# → my-demo-stories.mp4   (1080x1920)
# → my-demo-landscape.mp4 (1920x1080)
# → my-demo-square.mp4    (1080x1080)

# Custom styling
demoforge recording.mov --bg "#6366f1" --chrome light --shadow 80 -o fancy.mp4
```

### Record screen (Phase 2)

```bash
# Capture via ScreenCaptureKit
demoforge record -o screen.mov
demoforge record --fps 60 -o high-fps.mov
```

## Output Formats

| Format | Resolution | Aspect | Platform |
|--------|-----------|--------|----------|
| `stories` | 1080x1920 | 9:16 | Instagram Stories, TikTok, Reels |
| `landscape` | 1920x1080 | 16:9 | YouTube, portfolio, pitches |
| `square` | 1080x1080 | 1:1 | Twitter/X, LinkedIn |
| `all` | All three | — | Generate all at once |

## Options

| Flag | Default | Description |
|------|---------|-------------|
| `-o, --output` | `output.mp4` | Output file path |
| `-f, --format` | `landscape` | `stories` / `landscape` / `square` / `all` |
| `--bg` | `#0f0f23` | Background color (hex) |
| `--chrome` | `dark` | Window chrome: `dark` / `light` / `none` |
| `--shadow` | `60` | Shadow intensity (0-100) |
| `--fps` | `30` | Capture frame rate (record mode) |

## Architecture

```
┌─────────────────────────────────────┐
│          demoforge CLI              │
│  (single Zig binary, 138 KB)       │
├─────────────┬───────────────────────┤
│ Swift Bridge│  Zig Core             │
│ (capture)   │  (compositor + CLI)   │
│             │                       │
│ ScreenCap   │  main.zig ─── CLI     │
│ Kit API     │  compositor.zig ─ FFmpeg filter chains
│             │  chrome.zig ─── window decoration
│ Cursor      │  background.zig ─ background color
│ Tracking    │  format.zig ─── output presets
│             │  capture.zig ── Swift FFI bindings
│             │  cursor.zig ─── cursor trail reader
├─────────────┴───────────────────────┤
│  FFmpeg (shell out to ffmpeg binary) │
│  VideoToolbox HW acceleration        │
└─────────────────────────────────────┘
```

**How it works:** DemoForge generates FFmpeg filter chains — it doesn't process frames directly. The Zig binary is a smart ffmpeg command builder. This keeps the binary tiny and leverages FFmpeg's battle-tested video pipeline.

The compositing pipeline per frame:
1. Create solid background at target canvas resolution
2. Scale recording to fit inside the frame
3. Add 44px macOS-style title bar with traffic light dots
4. Create drop shadow (blur + opacity offset)
5. Composite: background → shadow → framed recording (centered)
6. Encode with libx264, yuv420p, faststart

## Stack

- **Zig 0.15** — CLI, arg parsing, filter chain generation
- **Swift** — ScreenCaptureKit bridge for screen recording
- **FFmpeg 8.0** — video decode/encode via shell
- **VideoToolbox** — hardware-accelerated encoding on Apple Silicon

## Tests

61 unit tests + 32 integration tests. Run with:

```bash
zig build test
```

## License

MIT
