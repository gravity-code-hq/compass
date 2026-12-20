import AVFoundation
import CoreVideo
import Foundation
import ImageIO

/// One video file being written. Used on the recorder's own queue only,
/// never on the main thread.
protocol RecordingSink: AnyObject {
    /// One frame, as the JPEG that went to the brain, at its capture time
    /// (session clock, seconds).
    func append(jpeg: Data, at time: Double)
    /// Finalizes the file. False when there is nothing to keep (no frame
    /// came, or the writer failed): the caller removes what is left.
    func finish() -> Bool
}

/// An H.264 .mp4 of one task, written with AVAssetWriter. Frames come at
/// uneven times (capture sends a frame only when the screen changed, or once
/// a second), so each one is shown from its own capture time until the next;
/// the last one is written twice so the final state stays up for a second.
final class MP4Recording: RecordingSink {
    let url: URL
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    /// The first frame's size (sides rounded up to even, as H.264 wants).
    /// Every later frame is fitted into it.
    private(set) var canvas = (width: 0, height: 0)
    private var base = 0.0
    private var last: (time: CMTime, pixels: CVPixelBuffer)?
    private var failed = false
    private(set) var appended = 0
    private(set) var dropped = 0

    static let timescale: CMTimeScale = 1000
    /// How long the final picture stays up at the end (s).
    static let tail = 1.0
    /// How long one frame waits for a busy encoder before it is dropped (s).
    /// This runs on the recorder's queue, where a short wait holds up nothing
    /// but the recording.
    var readyWait = 0.25

    init(url: URL) { self.url = url }

    func append(jpeg: Data, at time: Double) {
        guard !failed, let image = Self.decode(jpeg) else { return }
        if writer == nil {
            guard start(width: image.width, height: image.height) else {
                failed = true
                return
            }
            base = time
        }
        guard let adaptor, waitUntilReady(), let pixels = draw(image) else {
            dropped += 1
            return
        }
        var at = CMTime(seconds: max(0, time - base), preferredTimescale: Self.timescale)
        // Presentation times must rise: a frame not after the last one goes right behind it.
        if let last, at <= last.time { at = last.time + CMTime(value: 1, timescale: Self.timescale) }
        guard adaptor.append(pixels, withPresentationTime: at) else {
            failed = true
            return
        }
        last = (at, pixels)
        appended += 1
    }

    func finish() -> Bool {
        guard let writer else { return false }  // no frame came: no file was made
        guard !failed, let input, let adaptor, writer.status == .writing, let last else {
            writer.cancelWriting()
            return false
        }
        var end = last.time + CMTime(seconds: Self.tail, preferredTimescale: Self.timescale)
        if waitUntilReady(), adaptor.append(last.pixels, withPresentationTime: end) {
            end = end + CMTime(value: 33, timescale: Self.timescale)  // the repeat itself is one frame long
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: end)
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        guard done.wait(timeout: .now() + 10) == .success else {
            writer.cancelWriting()
            return false
        }
        return writer.status == .completed
    }

    // MARK: Writer

    private func start(width: Int, height: Int) -> Bool {
        guard width > 0, height > 0 else { return false }
        let w = width + width % 2, h = height + height % 2
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: w,
            AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [
                // About 2 Mbit/s for a 1280 x 800 frame: ten minutes stay near 150 MB.
                AVVideoAverageBitRateKey: min(4_000_000, max(400_000, w * h * 2)),
                AVVideoMaxKeyFrameIntervalKey: 30,
                AVVideoAllowFrameReorderingKey: false,
            ] as [String: Any],
        ]
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4),
              // AVAssetWriterInput raises (it does not throw) on settings it cannot use.
              writer.canApply(outputSettings: settings, forMediaType: .video) else { return false }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        // Frames arrive as the task runs: never let the encoder hold them back.
        input.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w,
            kCVPixelBufferHeightKey as String: h,
        ])
        guard writer.canAdd(input) else { return false }
        writer.add(input)
        self.writer = writer  // kept even when it fails to start, so finish() cancels it
        guard writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        self.input = input
        self.adaptor = adaptor
        canvas = (w, h)
        return true
    }

    private func waitUntilReady() -> Bool {
        guard let input, let writer else { return false }
        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(readyWait * 1e9)
        while !input.isReadyForMoreMediaData {
            if writer.status != .writing || DispatchTime.now().uptimeNanoseconds >= deadline { return false }
            usleep(2_000)
        }
        return writer.status == .writing
    }

    // MARK: Pixels

    static func decode(_ jpeg: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Where a `width` x `height` frame goes on the canvas (CoreGraphics
    /// coordinates, origin bottom-left). The first frame's own size goes in
    /// untouched at the top-left (the canvas is at most one pixel larger, for
    /// the even sides). Any other size (the shared app's window was resized,
    /// or it moved to another display) is scaled to fit and centred, with
    /// black bars, so a size change never ends the recording.
    static func placement(width: Int, height: Int, canvas: (width: Int, height: Int)) -> CGRect {
        let cw = Double(canvas.width), ch = Double(canvas.height)
        guard width > 0, height > 0 else { return CGRect(x: 0, y: 0, width: cw, height: ch) }
        if canvas.width - width >= 0, canvas.width - width <= 1, canvas.height - height >= 0, canvas.height - height <= 1 {
            return CGRect(x: 0, y: canvas.height - height, width: width, height: height)
        }
        let scale = min(cw / Double(width), ch / Double(height))
        let w = (Double(width) * scale).rounded(), h = (Double(height) * scale).rounded()
        return CGRect(x: ((cw - w) / 2).rounded(), y: ((ch - h) / 2).rounded(), width: w, height: h)
    }

    private func draw(_ image: CGImage) -> CVPixelBuffer? {
        var made: CVPixelBuffer?
        if let pool = adaptor?.pixelBufferPool {
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        }
        if made == nil {
            CVPixelBufferCreate(nil, canvas.width, canvas.height, kCVPixelFormatType_32BGRA,
                                [kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &made)
        }
        guard let pixels = made else { return nil }
        CVPixelBufferLockBaseAddress(pixels, [])
        defer { CVPixelBufferUnlockBaseAddress(pixels, []) }
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue  // BGRA
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: canvas.width, height: canvas.height,
                                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixels),
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: info) else { return nil }
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
        ctx.draw(image, in: Self.placement(width: image.width, height: image.height, canvas: canvas))
        return pixels
    }
}
