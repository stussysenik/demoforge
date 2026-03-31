/// DemoForge Capture Bridge — Swift ScreenCaptureKit to C ABI.
///
/// Provides four C-callable functions that let the Zig CLI drive
/// macOS screen recording via ScreenCaptureKit. The bridge handles:
///   - Display enumeration and stream configuration
///   - Frame capture via SCStream + SCStreamOutput delegate
///   - Video encoding via AVAssetWriter + AVAssetWriterInput
///   - Cursor position tracking with timestamps
///   - Cursor trail JSON sidecar output on stop
///
/// Educational notes:
///   @_cdecl("name") exports a Swift function with C linkage so Zig
///   (or any C-ABI consumer) can call it without a Swift runtime bridge.
///   ScreenCaptureKit requires macOS 12.3+ and screen recording permission.

import Foundation
import CoreGraphics
import CoreMedia
import AVFoundation

#if canImport(ScreenCaptureKit)
import ScreenCaptureKit
#endif

// ---------------------------------------------------------------------------
// MARK: - Cursor tracking data
// ---------------------------------------------------------------------------

/// A single cursor position sample with a millisecond timestamp.
struct CursorSample {
    let x: Int
    let y: Int
    let timestampMs: UInt64
}

// ---------------------------------------------------------------------------
// MARK: - Global capture state
// ---------------------------------------------------------------------------

/// Thread-safe capture state. We use a simple class with a lock since
/// the capture engine runs callbacks on arbitrary dispatch queues.
final class CaptureState {
    private let lock = NSLock()

    private var _isCapturing = false
    private var _outputPath: String = ""
    private var _cursorTrail: [CursorSample] = []
    private var _startTime: UInt64 = 0

    #if canImport(ScreenCaptureKit)
    private var _stream: SCStream?
    #endif
    private var _assetWriter: AVAssetWriter?
    private var _writerInput: AVAssetWriterInput?
    private var _adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var _delegate: StreamOutputDelegate?
    private var _cursorTimer: DispatchSourceTimer?

    var isCapturing: Bool {
        lock.lock(); defer { lock.unlock() }
        return _isCapturing
    }

    var outputPath: String {
        lock.lock(); defer { lock.unlock() }
        return _outputPath
    }

    func setCapturing(_ value: Bool) {
        lock.lock(); defer { lock.unlock() }
        _isCapturing = value
    }

    func setOutputPath(_ path: String) {
        lock.lock(); defer { lock.unlock() }
        _outputPath = path
    }

    func appendCursorSample(_ sample: CursorSample) {
        lock.lock(); defer { lock.unlock() }
        _cursorTrail.append(sample)
    }

    func drainCursorTrail() -> [CursorSample] {
        lock.lock(); defer { lock.unlock() }
        let trail = _cursorTrail
        _cursorTrail.removeAll()
        return trail
    }

    var startTime: UInt64 {
        get { lock.lock(); defer { lock.unlock() }; return _startTime }
        set { lock.lock(); defer { lock.unlock() }; _startTime = newValue }
    }

    #if canImport(ScreenCaptureKit)
    var stream: SCStream? {
        get { lock.lock(); defer { lock.unlock() }; return _stream }
        set { lock.lock(); defer { lock.unlock() }; _stream = newValue }
    }
    #endif

    var assetWriter: AVAssetWriter? {
        get { lock.lock(); defer { lock.unlock() }; return _assetWriter }
        set { lock.lock(); defer { lock.unlock() }; _assetWriter = newValue }
    }

    var writerInput: AVAssetWriterInput? {
        get { lock.lock(); defer { lock.unlock() }; return _writerInput }
        set { lock.lock(); defer { lock.unlock() }; _writerInput = newValue }
    }

    var adaptor: AVAssetWriterInputPixelBufferAdaptor? {
        get { lock.lock(); defer { lock.unlock() }; return _adaptor }
        set { lock.lock(); defer { lock.unlock() }; _adaptor = newValue }
    }

    var delegate: StreamOutputDelegate? {
        get { lock.lock(); defer { lock.unlock() }; return _delegate }
        set { lock.lock(); defer { lock.unlock() }; _delegate = newValue }
    }

    var cursorTimer: DispatchSourceTimer? {
        get { lock.lock(); defer { lock.unlock() }; return _cursorTimer }
        set { lock.lock(); defer { lock.unlock() }; _cursorTimer = newValue }
    }
}

let gState = CaptureState()

// ---------------------------------------------------------------------------
// MARK: - SCStream output delegate
// ---------------------------------------------------------------------------

#if canImport(ScreenCaptureKit)

@available(macOS 12.3, *)
final class StreamOutputDelegate: NSObject, SCStreamOutput {
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        guard let writer = gState.assetWriter,
              let input = gState.writerInput,
              writer.status == .writing,
              input.isReadyForMoreMediaData else { return }

        // Append the sample buffer directly to the asset writer
        input.append(sampleBuffer)
    }
}

#endif

// ---------------------------------------------------------------------------
// MARK: - C-callable API
// ---------------------------------------------------------------------------

@_cdecl("df_start_capture")
public func df_start_capture(
    _ outputPath: UnsafePointer<CChar>,
    _ fps: Int32,
    _ displayId: UInt32
) -> Bool {
    #if !canImport(ScreenCaptureKit)
    print("demoforge: ScreenCaptureKit not available on this system")
    return false
    #else

    if #unavailable(macOS 12.3) {
        print("demoforge: ScreenCaptureKit requires macOS 12.3+")
        return false
    }

    let path = String(cString: outputPath)
    let url = URL(fileURLWithPath: path)

    gState.setOutputPath(path)
    gState.startTime = mach_absolute_time()

    // --- Set up AVAssetWriter ---
    let writer: AVAssetWriter
    do {
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    } catch {
        print("demoforge: failed to create AVAssetWriter: \(error)")
        return false
    }

    // Get main display dimensions for video settings
    let mainDisplay = displayId == 0 ? CGMainDisplayID() : displayId
    let displayWidth = CGDisplayPixelsWide(mainDisplay)
    let displayHeight = CGDisplayPixelsHigh(mainDisplay)

    let videoSettings: [String: Any] = [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: displayWidth,
        AVVideoHeightKey: displayHeight,
    ]

    let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    input.expectsMediaDataInRealTime = true
    writer.add(input)

    gState.assetWriter = writer
    gState.writerInput = input

    // Start writing
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)

    // --- Set up ScreenCaptureKit stream ---
    let semaphore = DispatchSemaphore(value: 0)
    var captureStarted = false

    if #available(macOS 12.3, *) {
        SCShareableContent.getWithCompletionHandler { content, error in
            guard let content = content else {
                print("demoforge: cannot get shareable content: \(error?.localizedDescription ?? "unknown")")
                semaphore.signal()
                return
            }

            guard let display = content.displays.first(where: {
                displayId == 0 ? $0.displayID == CGMainDisplayID() : $0.displayID == displayId
            }) ?? content.displays.first else {
                print("demoforge: no displays found")
                semaphore.signal()
                return
            }

            let config = SCStreamConfiguration()
            config.width = displayWidth
            config.height = displayHeight
            config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
            config.showsCursor = true

            let filter = SCContentFilter(display: display, excludingWindows: [])
            let stream = SCStream(filter: filter, configuration: config, delegate: nil)

            let delegate = StreamOutputDelegate()
            do {
                try stream.addStreamOutput(delegate, type: .screen, sampleHandlerQueue: DispatchQueue(label: "com.demoforge.capture"))
            } catch {
                print("demoforge: failed to add stream output: \(error)")
                semaphore.signal()
                return
            }

            gState.stream = stream
            gState.delegate = delegate

            stream.startCapture { error in
                if let error = error {
                    print("demoforge: capture failed to start: \(error)")
                } else {
                    captureStarted = true
                }
                semaphore.signal()
            }
        }
    }

    // Wait for async capture setup (timeout 10s)
    let result = semaphore.wait(timeout: .now() + 10)
    if result == .timedOut {
        print("demoforge: capture setup timed out")
        return false
    }

    if !captureStarted {
        return false
    }

    gState.setCapturing(true)

    // --- Start cursor tracking timer ---
    let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
    timer.schedule(deadline: .now(), repeating: .milliseconds(16)) // ~60Hz
    timer.setEventHandler {
        let pos = NSEvent.mouseLocation
        let elapsed = (mach_absolute_time() - gState.startTime) / 1_000_000 // rough ms
        gState.appendCursorSample(CursorSample(x: Int(pos.x), y: Int(pos.y), timestampMs: elapsed))
    }
    timer.resume()
    gState.cursorTimer = timer

    print("demoforge: capture started -> \(path)")
    return true
    #endif
}

@_cdecl("df_stop_capture")
public func df_stop_capture() {
    guard gState.isCapturing else { return }

    // Stop cursor tracking
    gState.cursorTimer?.cancel()
    gState.cursorTimer = nil

    // Stop the stream
    #if canImport(ScreenCaptureKit)
    if #available(macOS 12.3, *) {
        let sem = DispatchSemaphore(value: 0)
        gState.stream?.stopCapture { _ in sem.signal() }
        sem.wait()
        gState.stream = nil
    }
    #endif

    // Finalize the asset writer
    if let input = gState.writerInput {
        input.markAsFinished()
    }
    if let writer = gState.assetWriter, writer.status == .writing {
        let sem = DispatchSemaphore(value: 0)
        writer.finishWriting { sem.signal() }
        sem.wait()
    }
    gState.assetWriter = nil
    gState.writerInput = nil
    gState.delegate = nil

    // Write cursor trail JSON sidecar
    let trail = gState.drainCursorTrail()
    let outputPath = gState.outputPath
    if !trail.isEmpty {
        let jsonPath = (outputPath as NSString).deletingPathExtension + ".cursor.json"
        var jsonArray: [[String: Any]] = []
        for sample in trail {
            jsonArray.append([
                "x": sample.x,
                "y": sample.y,
                "t": sample.timestampMs,
            ])
        }
        if let data = try? JSONSerialization.data(withJSONObject: jsonArray, options: [.prettyPrinted]) {
            try? data.write(to: URL(fileURLWithPath: jsonPath))
            print("demoforge: cursor trail -> \(jsonPath) (\(trail.count) samples)")
        }
    }

    gState.setCapturing(false)
    print("demoforge: capture stopped -> \(outputPath)")
}

@_cdecl("df_is_capturing")
public func df_is_capturing() -> Bool {
    return gState.isCapturing
}

@_cdecl("df_get_cursor_pos")
public func df_get_cursor_pos(_ outX: UnsafeMutablePointer<Int32>, _ outY: UnsafeMutablePointer<Int32>) {
    let pos = NSEvent.mouseLocation
    outX.pointee = Int32(pos.x)
    outY.pointee = Int32(pos.y)
}
