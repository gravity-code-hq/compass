import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import CompassClient
@testable import CompassCore

/// The real writer: small synthetic JPEG frames in, an H.264 .mp4 in a
/// temporary folder out, read back with AVFoundation. No screen is captured.
@Suite struct RecordingWriterTests {
    /// A virtual Mac (GitHub's runners) has no working H.264 encoder: the
    /// writer cannot finish a file there, so the tests that read one back run
    /// on real Macs only.
    static let onVirtualMac: Bool = {
        var present: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.hv_vmm_present", &present, &size, nil, 0) == 0 && present == 1
    }()

    /// A `width` x `height` JPEG of one gray level (0 black ... 1 white).
    static func jpeg(_ width: Int, _ height: Int, gray: CGFloat) throws -> Data {
        let ctx = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.setFillColor(CGColor(gray: gray, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(ctx.makeImage())
        let out = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        #expect(CGImageDestinationFinalize(dest))
        return out as Data
    }

    func tempDir() throws -> (URL, () -> Void) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("recording-writer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (dir, { try? FileManager.default.removeItem(at: dir) })
    }

    /// Presentation times of every sample in the file's video track, in file order.
    func sampleTimes(_ asset: AVURLAsset, _ track: AVAssetTrack) throws -> [Double] {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        #expect(reader.startReading())
        var times: [Double] = []
        while let sample = output.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(sample) > 0 { times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds) }
        }
        return times
    }

    /// Average luma (0...255) around (x, y), top-left origin.
    func luma(_ image: CGImage, x: Int, y: Int) -> Int {
        var px = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        // Draw the image so that pixel (x, y) lands on the context's one pixel.
        ctx.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return (Int(px[0]) * 77 + Int(px[1]) * 150 + Int(px[2]) * 29) >> 8
    }

    @Test(.enabled(if: !onVirtualMac, "needs an H.264 encoder")) func aHandfulOfFramesBecomeAPlayableH264Movie() async throws {
        let (dir, done) = try tempDir()
        defer { done() }
        let url = dir.appendingPathComponent("take.partial.mp4")
        let recording = MP4Recording(url: url)
        // Uneven capture times on the session clock, as change-gated capture gives them.
        let times = [10.0, 10.5, 11.0, 12.0]
        for (i, t) in times.enumerated() {
            recording.append(jpeg: try Self.jpeg(320, 240, gray: CGFloat(i + 1) / 4), at: t)
        }
        #expect(recording.appended == 4 && recording.dropped == 0)
        #expect(recording.finish())
        #expect((try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600)

        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try #require(tracks.first, "the file has a video track")
        let size = try await track.load(.naturalSize)
        #expect(size == CGSize(width: 320, height: 240))
        let formats = try await track.load(.formatDescriptions)
        #expect(formats.first.map { CMFormatDescriptionGetMediaSubType($0) } == kCMVideoCodecType_H264)
        // 2.0 s between the first and last frame, then the last one held for a second.
        let duration = try await asset.load(.duration).seconds
        #expect(abs(duration - 3.03) < 0.15, "duration \(duration)")
        // Each frame at its own capture time (from the first), and the last one repeated.
        let stamps = try sampleTimes(asset, track)
        #expect(stamps.count == 5, "\(stamps)")
        for (got, want) in zip(stamps, [0, 0.5, 1.0, 2.0, 3.0]) { #expect(abs(got - want) < 0.01, "\(stamps)") }
    }

    @Test(.enabled(if: !onVirtualMac, "needs an H.264 encoder")) func aFrameOfAnotherSizeIsFittedIntoTheFirstFramesSize() async throws {
        let (dir, done) = try tempDir()
        defer { done() }
        let url = dir.appendingPathComponent("resize.partial.mp4")
        let recording = MP4Recording(url: url)
        recording.append(jpeg: try Self.jpeg(320, 240, gray: 0.5), at: 0)
        recording.append(jpeg: try Self.jpeg(200, 300, gray: 1), at: 1)  // taller: the window was resized
        recording.append(jpeg: try Self.jpeg(640, 100, gray: 1), at: 2)  // wider: another display
        #expect(recording.appended == 3 && recording.dropped == 0, "a size change never ends the recording")
        #expect(recording.canvas.width == 320 && recording.canvas.height == 240)
        #expect(recording.finish())

        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try #require(tracks.first)
        let size = try await track.load(.naturalSize)
        #expect(size == CGSize(width: 320, height: 240))
        // The tall frame: 160 x 240 in the middle, black bars left and right.
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let tall = try await generator.image(at: CMTime(seconds: 1.4, preferredTimescale: 1000)).image
        #expect(tall.width == 320 && tall.height == 240)
        #expect(luma(tall, x: 160, y: 120) > 200, "the frame itself, in the middle")
        #expect(luma(tall, x: 20, y: 120) < 40 && luma(tall, x: 300, y: 120) < 40, "black bars at the sides")
        // The wide frame: 320 x 50 in the middle, black above and below.
        let wide = try await generator.image(at: CMTime(seconds: 2.4, preferredTimescale: 1000)).image
        #expect(luma(wide, x: 160, y: 120) > 200)
        #expect(luma(wide, x: 160, y: 20) < 40 && luma(wide, x: 160, y: 220) < 40)
    }

    @Test(.enabled(if: !onVirtualMac, "needs an H.264 encoder")) func oddSidesAreRoundedUpForH264() async throws {
        let (dir, done) = try tempDir()
        defer { done() }
        let url = dir.appendingPathComponent("odd.partial.mp4")
        let recording = MP4Recording(url: url)
        recording.append(jpeg: try Self.jpeg(321, 241, gray: 0.8), at: 5)
        recording.append(jpeg: try Self.jpeg(321, 241, gray: 0.2), at: 5.4)
        #expect(recording.canvas.width == 322 && recording.canvas.height == 242)
        #expect(recording.finish())
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try #require(tracks.first)
        let size = try await track.load(.naturalSize)
        #expect(size == CGSize(width: 322, height: 242))
        let duration = try await asset.load(.duration).seconds
        #expect(abs(duration - 1.43) < 0.15, "duration \(duration)")
    }

    @Test func framesGoWhereTheyFit() {
        // The first frame's own size: untouched, top-left (CoreGraphics counts from the bottom).
        #expect(MP4Recording.placement(width: 320, height: 240, canvas: (320, 240)) == CGRect(x: 0, y: 0, width: 320, height: 240))
        #expect(MP4Recording.placement(width: 321, height: 241, canvas: (322, 242)) == CGRect(x: 0, y: 1, width: 321, height: 241))
        // Another size: scaled to fit, centred.
        #expect(MP4Recording.placement(width: 200, height: 300, canvas: (320, 240)) == CGRect(x: 80, y: 0, width: 160, height: 240))
        #expect(MP4Recording.placement(width: 640, height: 100, canvas: (320, 240)) == CGRect(x: 0, y: 95, width: 320, height: 50))
        #expect(MP4Recording.placement(width: 160, height: 120, canvas: (320, 240)) == CGRect(x: 0, y: 0, width: 320, height: 240))
    }

    @Test(.enabled(if: !onVirtualMac, "needs an H.264 encoder")) func timesThatDoNotRiseStillMakeAValidFile() async throws {
        let (dir, done) = try tempDir()
        defer { done() }
        let url = dir.appendingPathComponent("order.partial.mp4")
        let recording = MP4Recording(url: url)
        for t in [3.0, 3.5, 3.5, 3.2, 4.0] { recording.append(jpeg: try Self.jpeg(64, 64, gray: 0.5), at: t) }
        #expect(recording.appended == 5)
        #expect(recording.finish())
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try #require(tracks.first)
        let stamps = try sampleTimes(asset, track)
        #expect(stamps == stamps.sorted() && Set(stamps).count == stamps.count, "\(stamps)")
    }

    @Test func nothingToKeepMeansNoFile() throws {
        let (dir, done) = try tempDir()
        defer { done() }
        let empty = MP4Recording(url: dir.appendingPathComponent("empty.partial.mp4"))
        #expect(!empty.finish(), "no frame came")
        let garbage = MP4Recording(url: dir.appendingPathComponent("garbage.partial.mp4"))
        garbage.append(jpeg: Data([1, 2, 3, 4]), at: 0)  // not a picture
        #expect(garbage.appended == 0 && !garbage.finish())
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
    }

    /// The whole path with the real writer: a task's frames through the
    /// recorder, on its own queue, into a file named by the start time.
    @Test(.enabled(if: !onVirtualMac, "needs an H.264 encoder")) func aRecordedTaskIsAPlayableFileNamedByItsStartTime() async throws {
        let (dir, done) = try tempDir()
        defer { done() }
        let folder = dir.appendingPathComponent("Recordings")
        let recorder = TaskRecorder(directory: folder)
        recorder.date = { Date(timeIntervalSince1970: 1_797_775_401) }
        recorder.timeZone = { TimeZone(identifier: "UTC")! }
        recorder.scheduleCap = { _, _ in {} }
        recorder.setEnabled(true)
        let display = DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 320, heightPt: 240, scale: 1)
        recorder.task("s/1", state: "active")
        for (i, t) in [20.0, 20.4, 21.5].enumerated() {
            recorder.frame(CapturedFrame(jpeg: try Self.jpeg(320, 240, gray: CGFloat(i) / 3), seq: UInt32(i + 1), ts: t + 0.05,
                                         width: 320, height: 240, display: display, captured: t))
            recorder.flush()  // one at a time, so none is dropped as "behind"
        }
        recorder.task("s/1", state: "done")
        #expect(recorder.flush())
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["2026-12-20 14.03.21.mp4"])
        #expect(recorder.framesDropped == 0)

        let asset = AVURLAsset(url: folder.appendingPathComponent("2026-12-20 14.03.21.mp4"))
        let tracks = try await asset.loadTracks(withMediaType: .video)
        #expect(tracks.count == 1)
        let duration = try await asset.load(.duration).seconds
        #expect(abs(duration - 2.53) < 0.15, "1.5 s of frames and a second on the last one: \(duration)")
    }
}
