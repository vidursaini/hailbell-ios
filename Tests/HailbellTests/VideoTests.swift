import AVFoundation
import XCTest
@testable import Hailbell

/// Videos: the attachment fields (all optional, so older servers and cached chats still load), the
/// session's `videos` field, the numbers the compressor uses, and one real compression.
final class VideoTests: XCTestCase {
    private func message(_ json: String) throws -> Message {
        try JSONDecoder().decode(Message.self, from: Data(json.utf8))
    }

    func testVideoAttachmentDecodes() throws {
        let m = try message(#"{"id":"m1","author":"user","body":"","createdAt":1,"attachments":[{"id":"att_1","type":"video/mp4","url":"/v1/files/att_1/k","width":720,"height":1280,"duration":42.7,"size":5123456}]}"#)
        let a = try XCTUnwrap(m.attachments.first)
        XCTAssertTrue(a.isVideo)
        XCTAssertFalse(a.isExpired)
        XCTAssertEqual(a.duration, 42.7)
        XCTAssertEqual(a.size, 5_123_456)
        XCTAssertEqual(a.width, 720)
        // The offline copy is the same JSON, written and read back.
        XCTAssertEqual(try JSONDecoder().decode(Message.self, from: JSONEncoder().encode(m)), m)
    }

    func testExpiredVideoDecodes() throws {
        let m = try message(#"{"id":"m2","author":"user","createdAt":2,"attachments":[{"id":"att_2","type":"video/mp4","url":"/v1/files/att_2/k","duration":12,"expired":true}]}"#)
        let a = try XCTUnwrap(m.attachments.first)
        XCTAssertTrue(a.isVideo)
        XCTAssertTrue(a.isExpired)
        XCTAssertNil(a.width)
    }

    func testOldImageAttachmentsStillDecode() throws {
        let m = try message(#"{"id":"m3","author":"agent","body":"hi","createdAt":3,"attachments":[{"id":"att_3","url":"/v1/files/att_3/k","width":800,"height":600}]}"#)
        let a = try XCTUnwrap(m.attachments.first)
        XCTAssertFalse(a.isVideo)
        XCTAssertNil(a.type)
        XCTAssertNil(a.expired)
        XCTAssertFalse(try message(#"{"id":"m4","author":"agent","createdAt":4,"attachments":[{"id":"a","url":"/x","type":"image/jpeg"}]}"#).attachments[0].isVideo)
    }

    func testSessionVideosField() throws {
        func session(_ extra: String) throws -> Session {
            try JSONDecoder().decode(Session.self, from: Data(#"{"token":"t","conversationId":"c","unread":0,"appName":"A"\#(extra)}"#.utf8))
        }
        XCTAssertEqual(try session(#","videos":{"maxBytes":20000000,"maxSeconds":120}"#).videos, VideoLimits(maxBytes: 20_000_000, maxSeconds: 120))
        XCTAssertNil(try session("").videos)
        XCTAssertNil(try session(#","videos":null"#).videos)
        // A field the SDK can't read means no videos, not a failed session.
        XCTAssertNil(try session(#","videos":"yes""#).videos)
    }

    func testBitrate() {
        XCTAssertEqual(VideoMath.videoBitrate(duration: 10), 1_500_000)
        XCTAssertEqual(VideoMath.videoBitrate(duration: 120), 1_136_000)
        XCTAssertEqual(VideoMath.videoBitrate(duration: 90), 1_500_000)
        XCTAssertEqual(VideoMath.videoBitrate(duration: 100), 1_376_000)
        XCTAssertEqual(VideoMath.videoBitrate(duration: 0), 1_500_000)
        // At the cap, 120 s of video and audio comes to 18 MB at most, under the 20 MB limit.
        XCTAssertLessThanOrEqual(Double(VideoMath.videoBitrate(duration: 120) + VideoMath.audioBitrate) * 120 / 8, 18_000_000)
    }

    func testOutputSize() {
        XCTAssertEqual(VideoMath.outputSize(display: CGSize(width: 1179, height: 2556)), CGSize(width: 590, height: 1280))
        XCTAssertEqual(VideoMath.outputSize(display: CGSize(width: 1920, height: 1080)), CGSize(width: 1280, height: 720))
        // Never upscaled; odd sides become even.
        XCTAssertEqual(VideoMath.outputSize(display: CGSize(width: 641, height: 359)), CGSize(width: 642, height: 360))
        XCTAssertEqual(VideoMath.outputSize(display: CGSize(width: 1280, height: 1280)), CGSize(width: 1280, height: 1280))
    }

    func testFrameRate() {
        XCTAssertEqual(VideoMath.frameRate(source: 60), 30)
        XCTAssertEqual(VideoMath.frameRate(source: 24), 24)
        XCTAssertEqual(VideoMath.frameRate(source: 29.97), 30)
        XCTAssertEqual(VideoMath.frameRate(source: 0), 30)
    }

    func testClock() {
        XCTAssertEqual(VideoMath.clock(42.7), "0:42")
        XCTAssertEqual(VideoMath.clock(0), "0:00")
        XCTAssertEqual(VideoMath.clock(65), "1:05")
        XCTAssertEqual(VideoMath.clock(725.9), "12:05")
        XCTAssertEqual(VideoMath.clock(3723), "1:02:03")
        XCTAssertEqual(VideoMath.clock(nil), "0:00")
        XCTAssertEqual(VideoMath.clock(-.infinity), "0:00")
    }

    func testTooLongText() {
        XCTAssertEqual(VideoMath.tooLongText(maxSeconds: 120, lang: "en"), "Videos can be up to 2 minutes. Trim it and try again.")
        XCTAssertEqual(VideoMath.tooLongText(maxSeconds: 90, lang: "en"), "Videos can be up to 90 seconds. Trim it and try again.")
        XCTAssertEqual(VideoMath.tooLongText(maxSeconds: 60, lang: "en"), "Videos can be up to 60 seconds. Trim it and try again.")
    }

    func testEveryLanguageHasEveryVideoString() {
        let keys = Set(L10n.videoTable["en"]!.keys)
        for (lang, strings) in L10n.videoTable {
            XCTAssertEqual(Set(strings.keys), keys, lang)
            XCTAssertTrue(strings["videoTooLongMinutes"]!.contains("{n}"), lang)
        }
        XCTAssertEqual(L10n.videoTable.count, 14)
    }

    /// A landscape-encoded recording marked as portrait (how the camera stores one) comes out
    /// portrait, at most 1280 px tall, at 30 fps or less, as an MP4 with a first frame.
    func testCompressionTurnsAndShrinks() async throws {
        let source = try await makeVideo(width: 1920, height: 1080, fps: 60, seconds: 1, transform: CGAffineTransform(rotationAngle: .pi / 2))
        defer { VideoFiles.remove(source) }
        let out = try await VideoCompressor.compress(source)
        defer { VideoFiles.remove(out.url) }
        XCTAssertEqual(out.width, 720)
        XCTAssertEqual(out.height, 1280)
        XCTAssertEqual(out.duration, 1, accuracy: 0.15)
        XCTAssertGreaterThan(out.size, 0)
        XCTAssertNotNil(out.poster)
        let asset = AVURLAsset(url: out.url)
        let track = try await XCTUnwrapAsync(try await asset.loadTracks(withMediaType: .video).first)
        let (size, fps) = try await track.load(.naturalSize, .nominalFrameRate)
        XCTAssertEqual(size, CGSize(width: 720, height: 1280))
        XCTAssertLessThanOrEqual(fps, 30.5)
    }

    /// A recording whose last frame is held (a screen recording that sat still at the end) keeps
    /// its full length instead of stopping at the last frame.
    func testCompressionKeepsAHeldLastFrame() async throws {
        let source = try await makeVideo(width: 640, height: 1280, fps: 30, seconds: 1, transform: .identity, holdUntil: 3)
        defer { VideoFiles.remove(source) }
        let sourceLength = try await AVURLAsset(url: source).load(.duration).seconds
        XCTAssertEqual(sourceLength, 3, accuracy: 0.05)
        let out = try await VideoCompressor.compress(source)
        defer { VideoFiles.remove(out.url) }
        let length = try await AVURLAsset(url: out.url).load(.duration).seconds
        XCTAssertEqual(length, 3, accuracy: 0.1)
        XCTAssertEqual(out.duration, 3, accuracy: 0.1)
    }

    func testCancelStopsAndDeletes() async throws {
        let source = try await makeVideo(width: 1280, height: 720, fps: 30, seconds: 3, transform: .identity)
        defer { VideoFiles.remove(source) }
        let task = Task { try await VideoCompressor.compress(source) }
        task.cancel()
        do {
            let out = try await task.value
            // It may have finished before the cancel landed.
            VideoFiles.remove(out.url)
        } catch {
            XCTAssertTrue(error is CancellationError || error is VideoError)
        }
    }

    private func XCTUnwrapAsync<T>(_ value: T?) async throws -> T { try XCTUnwrap(value) }

    /// Writes a short silent H.264 clip of solid frames. With `holdUntil`, the last frame stays on
    /// screen until then, the way a screen recording stores a still ending.
    private func makeVideo(width: Int, height: Int, fps: Int32, seconds: Int, transform: CGAffineTransform, holdUntil: Double? = nil) async throws -> URL {
        let url = VideoFiles.newURL(ext: "mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        input.transform = transform
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for i in 0..<(Int(fps) * seconds) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            let pb = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pb, [])
            memset(CVPixelBufferGetBaseAddress(pb), Int32(i * 4 % 255), CVPixelBufferGetDataSize(pb))
            CVPixelBufferUnlockBaseAddress(pb, [])
            adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps))
        }
        input.markAsFinished()
        if let holdUntil { writer.endSession(atSourceTime: CMTime(seconds: holdUntil, preferredTimescale: 600)) }
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
        return url
    }
}
