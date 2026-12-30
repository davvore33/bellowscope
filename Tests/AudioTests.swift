import AVFoundation
import XCTest
@testable import Rangefinder

final class AudioTests: XCTestCase {
    /// Un blocco stereo con un'ampiezza costante diversa per canale.
    private func stereo(at seconds: Double, left: Int16, right: Int16) throws -> CMSampleBuffer {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48000, channels: 2, interleaved: true))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600))
        buffer.frameLength = 1600
        let data = try XCTUnwrap(buffer.int16ChannelData)
        for frame in 0..<1600 {
            data[0][frame * 2] = left
            data[1][frame * 2] = right
        }
        return try XCTUnwrap(AudioSamples.sample(from: buffer, at: CMTime(seconds: seconds, preferredTimescale: 48000)))
    }

    func testChannelSelectionNeverLeavesNone() {
        XCTAssertEqual(AudioSamples.selected(count: 4, disabled: [1, 2]), [0, 3])
        XCTAssertEqual(AudioSamples.selected(count: 2, disabled: [0, 1]), [0, 1])
        XCTAssertEqual(AudioSamples.selected(count: 2, disabled: [5]), [0, 1])
    }

    func testLevelsPerChannel() throws {
        let levels = AudioSamples.levels(of: try stereo(at: 0, left: 16384, right: 0))
        XCTAssertEqual(levels.count, 2)
        XCTAssertEqual(levels[0].peak, -6.02, accuracy: 0.1)
        XCTAssertEqual(levels[1].peak, ChannelLevel.floor)
    }

    func testKeepingDropsTheDisabledChannel() throws {
        let kept = AudioSamples.keeping([0], of: try stereo(at: 1, left: 1000, right: 2000))
        let buffer = try XCTUnwrap(AudioSamples.pcm(kept))
        XCTAssertEqual(buffer.format.channelCount, 1)
        XCTAssertEqual(buffer.int16ChannelData?[0][100], 2000)
        XCTAssertEqual(CMSampleBufferGetPresentationTimeStamp(kept).seconds, 1, accuracy: 0.0001)
    }

    func testMoreThanTwoChannelsAreWrittenAsPCM() {
        let two = AudioQuality.high.writerSettings(sampleRate: 48000, channels: 2)
        XCTAssertEqual(two[AVFormatIDKey] as? AudioFormatID, kAudioFormatMPEG4AAC)
        XCTAssertEqual(two[AVEncoderBitRateKey] as? Int, 256_000)
        let four = AudioQuality.high.writerSettings(sampleRate: 48000, channels: 4)
        XCTAssertEqual(four[AVFormatIDKey] as? AudioFormatID, kAudioFormatLinearPCM)
        XCTAssertNotNil(four[AVChannelLayoutKey])
        XCTAssertNil(AudioQuality.standard.writerSettings(sampleRate: 16000, channels: 1)[AVEncoderBitRateKey])
    }

    func testPeakIsHeldThenReleased() {
        let meter = AudioMeter()
        meter.update([ChannelLevel(rms: -10, peak: -5)], now: 0)
        meter.update([ChannelLevel(rms: -40, peak: -30)], now: 1)
        XCTAssertEqual(meter.held, [-5])
        meter.update([ChannelLevel(rms: -40, peak: -30)], now: 2)
        XCTAssertEqual(meter.held, [-30])
    }

    /// Stereo con un canale escluso, scritto in PCM: la traccia ha un canale solo.
    func testPipelineRecordsOnlySelectedChannelsInEachQuality() throws {
        for quality in AudioQuality.allCases {
            let pipeline = RecordingPipeline()
            let finished = expectation(description: "file chiuso \(quality)")
            var result: RecordingPipeline.Result?
            var channels = 0
            pipeline.onLevels = { channels = $0.count }
            pipeline.onFinish = { result = $0; finished.fulfill() }
            var parameters = RecordingPipeline.Parameters.testParameters(expectsAudio: true)
            parameters.disabledChannels = [1]
            parameters.audioSettings = { format in
                let stream = format.flatMap(CMAudioFormatDescriptionGetStreamBasicDescription)?.pointee
                return stream.map { quality.writerSettings(sampleRate: $0.mSampleRate, channels: Int($0.mChannelsPerFrame)) }
            }
            pipeline.start(parameters)
            for frame in 0..<30 {
                pipeline.deliver(try stereo(at: Double(frame) / 30, left: 3000, right: 100), isVideo: false)
                pipeline.deliver(try Samples.video(at: Double(frame) / 30), isVideo: true)
                Thread.sleep(forTimeInterval: 0.01)
            }
            pipeline.stop(drain: false)
            wait(for: [finished], timeout: 10)

            let done = try XCTUnwrap(result)
            defer { try? FileManager.default.removeItem(at: done.url) }
            XCTAssertNil(done.error)
            XCTAssertEqual(channels, 2, "i livelli mostrano tutti i canali")
            let track = try XCTUnwrap(AVURLAsset(url: done.url).tracks(withMediaType: .audio).first)
            let description = try XCTUnwrap(track.formatDescriptions.first) as! CMAudioFormatDescription
            let stream = try XCTUnwrap(CMAudioFormatDescriptionGetStreamBasicDescription(description)).pointee
            XCTAssertEqual(stream.mChannelsPerFrame, 1)
            XCTAssertEqual(stream.mFormatID, quality == .pcm ? kAudioFormatLinearPCM : kAudioFormatMPEG4AAC)
            XCTAssertEqual(track.timeRange.duration.seconds, 1, accuracy: 0.1)
        }
    }

    func testProfileSavedWithoutMonitorStillLoads() throws {
        var old = CameraProfile.base
        old.zoom = 2
        let data = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("monitor"))
        XCTAssertNil(try JSONDecoder().decode(CameraProfile.self, from: data).monitor)
    }
}
