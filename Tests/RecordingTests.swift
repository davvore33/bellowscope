import AVFoundation
import XCTest
@testable import Rangefinder

final class RecordingTests: XCTestCase {
    func testGateWaitsForAudioThenGivesUp() {
        var gate = WriterStartGate(expectsAudio: true)
        XCTAssertFalse(gate.videoArrived(at: 10))
        XCTAssertFalse(gate.videoArrived(at: 10.5))
        XCTAssertTrue(gate.videoArrived(at: 11))
    }

    func testGateStartsOnFirstFrameAfterAudio() {
        var gate = WriterStartGate(expectsAudio: true)
        gate.audioArrived()
        XCTAssertTrue(gate.videoArrived(at: 3))
    }

    func testGateWithoutAudioStartsAtOnce() {
        var gate = WriterStartGate(expectsAudio: false)
        XCTAssertTrue(gate.videoArrived(at: 0))
    }

    func testTailDifference() {
        var report = RecordingReport()
        XCTAssertNil(report.tailDifferenceMilliseconds)
        report.videoDuration = 10
        report.audioDuration = 10.012
        XCTAssertEqual(report.tailDifferenceMilliseconds, 12)
    }

    func testPipelineWritesVideoAndAudio() throws {
        let pipeline = RecordingPipeline()
        let finished = expectation(description: "file chiuso")
        var result: RecordingPipeline.Result?
        pipeline.onFinish = { result = $0; finished.fulfill() }
        pipeline.start(.testParameters(expectsAudio: true))
        pipeline.deliver(try Samples.audio(at: 0), isVideo: false)
        for frame in 0..<30 {
            pipeline.deliver(try Samples.video(at: Double(frame) / 30), isVideo: true)
            pipeline.deliver(try Samples.audio(at: Double(frame) / 30), isVideo: false)
            Thread.sleep(forTimeInterval: 0.01)
        }
        XCTAssertTrue(pipeline.isActive)
        pipeline.stop()
        wait(for: [finished], timeout: 10)

        let done = try XCTUnwrap(result)
        defer { try? FileManager.default.removeItem(at: done.url) }
        XCTAssertNil(done.error)
        XCTAssertFalse(pipeline.isActive)
        XCTAssertEqual(done.report.framesWritten + done.report.framesDropped, 30)
        XCTAssertEqual(done.report.width, 320)
        let asset = AVURLAsset(url: done.url)
        XCTAssertEqual(asset.tracks(withMediaType: .video).count, 1)
        XCTAssertEqual(asset.tracks(withMediaType: .audio).count, 1)
        XCTAssertEqual(asset.duration.seconds, 1, accuracy: 0.1)
    }

    func testStopBeforeAnyFrameReportsAnError() {
        let pipeline = RecordingPipeline()
        let finished = expectation(description: "chiuso")
        var error: Error?
        pipeline.onFinish = { error = $0.error; finished.fulfill() }
        pipeline.start(.testParameters(expectsAudio: false))
        pipeline.stop()
        wait(for: [finished], timeout: 5)
        XCTAssertNotNil(error)
        XCTAssertFalse(pipeline.isActive)
    }
}

extension RecordingPipeline.Parameters {
    static func testParameters(expectsAudio: Bool) -> Self {
        .init(
            url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov"),
            videoSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240],
            audioSettings: { [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1] },
            expectsAudio: expectsAudio,
            fps: 30
        )
    }
}

/// Campioni sintetici, come quelli che consegnerebbe la sessione.
enum Samples {
    struct Failure: Error {}

    static func video(at seconds: Double) throws -> CMSampleBuffer {
        var pixels: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32BGRA, nil, &pixels)
        guard let pixels else { throw Failure() }
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixels, formatDescriptionOut: &format)
        guard let format else { throw Failure() }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                                        presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 600),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixels, formatDescription: format,
                                                 sampleTiming: &timing, sampleBufferOut: &sample)
        guard let sample else { throw Failure() }
        return sample
    }

    /// Silenzio: 1/30 di secondo, mono 16 bit a 48 kHz.
    static func audio(at seconds: Double, channels: Int = 1) throws -> CMSampleBuffer {
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48000, channels: AVAudioChannelCount(channels), interleaved: true)
        guard let format, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600) else { throw Failure() }
        buffer.frameLength = 1600
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48000),
                                        presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 48000),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
                             formatDescription: format.formatDescription, sampleCount: 1600, sampleTimingEntryCount: 1,
                             sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample)
        guard let sample else { throw Failure() }
        CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
                                                       flags: 0, bufferList: buffer.audioBufferList)
        return sample
    }
}
