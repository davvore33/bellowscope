import AVFoundation
import SwiftUI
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

    /// 24 bit impacchettati, come da certe interfacce USB: si converte, e la scelta dei canali vale.
    func testPacked24BitInputIsConvertedAndSelectable() throws {
        var stream = AudioStreamBasicDescription(
            mSampleRate: 96000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 6, mFramesPerPacket: 1, mBytesPerFrame: 6, mChannelsPerFrame: 2, mBitsPerChannel: 24, mReserved: 0)
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &stream, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                       magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: 6000, blockAllocator: nil,
                                           customBlockSource: nil, offsetToData: 0, dataLength: 6000,
                                           flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        let data = try XCTUnwrap(block)
        CMBlockBufferFillDataBytes(with: 0x10, blockBuffer: data, offsetIntoDestination: 0, dataLength: 6000)
        var created: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: data, formatDescription: try XCTUnwrap(format), sampleCount: 1000,
            presentationTimeStamp: .zero, packetDescriptions: nil, sampleBufferOut: &created)

        let converted = AudioSamples.normalized(try XCTUnwrap(created))
        XCTAssertEqual(AudioSamples.pcm(converted)?.format.commonFormat, .pcmFormatFloat32)
        XCTAssertEqual(AudioSamples.levels(of: converted).first?.peak ?? 0, -18, accuracy: 1)
        XCTAssertEqual(AudioSamples.pcm(AudioSamples.keeping([0], of: converted))?.format.channelCount, 1)
    }

    func testAACStaysWithinWhatTheEncoderAccepts() {
        XCTAssertEqual(AudioQuality.high.writerSettings(sampleRate: 96000, channels: 2)[AVSampleRateKey] as? Double, 48000)
        XCTAssertNil(AudioQuality.high.writerSettings(sampleRate: 32000, channels: 1)[AVEncoderBitRateKey])
        XCTAssertEqual(AudioQuality.pcm.writerSettings(sampleRate: 96000, channels: 2)[AVSampleRateKey] as? Double, 96000)
    }

    /// Ai campionamenti insoliti il file deve comunque avere l'audio.
    func testUnusualSampleRatesStillRecordSound() throws {
        for rate in [32000.0, 96000.0] {
            for quality in AudioQuality.allCases {
                let parameters = RecordingPipeline.Parameters.testParameters(expectsAudio: true)
                let writer = try MovieWriter(configuration: .init(
                    url: parameters.url, videoSettings: parameters.videoSettings,
                    audioSettings: quality.writerSettings(sampleRate: rate, channels: 1)), startTime: .zero)
                defer { try? FileManager.default.removeItem(at: parameters.url) }
                let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate, channels: 1, interleaved: true))
                let frames = AVAudioFrameCount(rate / 10)
                let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
                buffer.frameLength = frames
                for index in 0..<10 {
                    let time = CMTime(value: CMTimeValue(index), timescale: 10)
                    _ = writer.appendVideo(try Samples.video(at: time.seconds), frameDuration: CMTime(value: 1, timescale: 10))
                    writer.appendAudio(try XCTUnwrap(AudioSamples.sample(from: buffer, at: time)))
                    Thread.sleep(forTimeInterval: 0.02)
                }
                let finished = expectation(description: "\(rate) \(quality)")
                writer.finish { XCTAssertNil($0, "\(rate) \(quality)"); finished.fulfill() }
                wait(for: [finished], timeout: 10)
                XCTAssertEqual(AVURLAsset(url: parameters.url).tracks(withMediaType: .audio).count, 1)
            }
        }
    }

    func testLoudestKeepsPeaksBetweenUpdates() {
        let loud = [ChannelLevel(rms: -20, peak: -1)]
        let quiet = [ChannelLevel(rms: -40, peak: -30)]
        XCTAssertEqual(ChannelLevel.loudest(loud, quiet), loud)
        XCTAssertEqual(ChannelLevel.loudest([], quiet), quiet)
    }

    func testProfileSavedWithoutMonitorStillLoads() throws {
        var old = CameraProfile.base
        old.zoom = 2
        let data = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("monitor"))
        XCTAssertNil(try JSONDecoder().decode(CameraProfile.self, from: data).monitor)
    }
}

final class SpectrumTests: XCTestCase {
    func testSpectrumPeaksAtTheToneFrequency() throws {
        let analyzer = SpectrumAnalyzer()
        let peakBand = { (frequency: Double) -> Int in
            let tone = (0..<SpectrumAnalyzer.size).map { Float(sin(2 * .pi * frequency * Double($0) / 48000)) }
            let bands = analyzer.bands(of: tone, sampleRate: 48000)
            return bands.indices.max { bands[$0] < bands[$1] }!
        }
        let expected = { (frequency: Double) in Int(SpectrumAnalyzer.position(of: frequency) * Double(SpectrumAnalyzer.bandCount)) }
        XCTAssertEqual(peakBand(100), expected(100), accuracy: 2)
        XCTAssertEqual(peakBand(1000), expected(1000), accuracy: 1)
        XCTAssertEqual(peakBand(10000), expected(10000), accuracy: 1)
    }

    func testFullScaleToneReadsNearZeroDecibels() {
        let tone = (0..<SpectrumAnalyzer.size).map { Float(sin(2 * .pi * 1031.25 * Double($0) / 48000)) }
        let peak = SpectrumAnalyzer().bands(of: tone, sampleRate: 48000).max() ?? 0
        XCTAssertEqual((1 - peak) * SpectrumAnalyzer.floor, 0, accuracy: 0.5)
    }

    @MainActor func testSpectrumScopeDrawsOnlyWithATrace() {
        let meter = AudioMeter()
        let scope = SpectrumScope(meter: meter).frame(width: 60, height: 260)
        meter.updateSpectrum([0.2, 0.8, 0.4])
        XCTAssertEqual(ImageRenderer(content: scope).uiImage?.size, CGSize(width: 60, height: 260))
    }

    func testTraceRisesAtOnceAndFallsSlowly() {
        var trace = SpectrumTrace()
        trace.update([0.2])
        trace.update([1])
        XCTAssertEqual(trace.values[0], 1)
        trace.update([0])
        XCTAssertEqual(trace.values[0], 1 - SpectrumTrace.release, accuracy: 0.0001)
        trace.update([])
        XCTAssertTrue(trace.values.isEmpty)
    }

    func testPreferredInputPicksPhoneOrExternal() {
        let ports = ["builtin", "headset"]
        let isBuiltIn = { (port: String) in port == "builtin" }
        XCTAssertNil(AudioInputPreference.automatic.choose(from: ports, isBuiltIn: isBuiltIn))
        XCTAssertEqual(AudioInputPreference.phone.choose(from: ports, isBuiltIn: isBuiltIn), "builtin")
        XCTAssertEqual(AudioInputPreference.external.choose(from: ports, isBuiltIn: isBuiltIn), "headset")
        XCTAssertNil(AudioInputPreference.external.choose(from: ["builtin"], isBuiltIn: isBuiltIn))
    }

    /// Cuffie staccate o collegate a metà ripresa: da stereo si passa a mono e viceversa.
    func testPipelineSurvivesAChangeOfAudioInput() throws {
        for (first, second) in [(2, 1), (1, 2)] {
            let pipeline = RecordingPipeline()
            let finished = expectation(description: "file chiuso \(first)→\(second)")
            var result: RecordingPipeline.Result?
            pipeline.onFinish = { result = $0; finished.fulfill() }
            var parameters = RecordingPipeline.Parameters.testParameters(expectsAudio: true)
            parameters.audioSettings = { format in
                let stream = format.flatMap(CMAudioFormatDescriptionGetStreamBasicDescription)?.pointee
                return stream.map { AudioQuality.standard.writerSettings(sampleRate: $0.mSampleRate, channels: Int($0.mChannelsPerFrame)) }
            }
            pipeline.start(parameters)
            for frame in 0..<60 {
                pipeline.deliver(try Samples.audio(at: Double(frame) / 30, channels: frame < 30 ? first : second), isVideo: false)
                pipeline.deliver(try Samples.video(at: Double(frame) / 30), isVideo: true)
                Thread.sleep(forTimeInterval: 0.01)
            }
            pipeline.stop(drain: false)
            wait(for: [finished], timeout: 10)

            let done = try XCTUnwrap(result)
            defer { try? FileManager.default.removeItem(at: done.url) }
            XCTAssertNil(done.error)
            let track = try XCTUnwrap(AVURLAsset(url: done.url).tracks(withMediaType: .audio).first)
            XCTAssertEqual(track.timeRange.duration.seconds, 2, accuracy: 0.1)
        }
    }

    /// Più blocchi di seguito a frequenza diversa: niente campioni in più né in meno.
    func testConformerKeepsTheDurationAcrossBlocks() throws {
        for (rate, channels) in [(24000.0, 2), (16000.0, 1), (44100.0, 1)] {
            let target = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate,
                                                     channels: AVAudioChannelCount(channels), interleaved: true))
            let conformer = AudioConformer(target: target)
            var frames = 0
            var end: Double?
            for index in 0..<30 {
                let sample = try XCTUnwrap(conformer.conform(try Samples.audio(at: Double(index) / 30)))
                if let end { XCTAssertEqual(CMSampleBufferGetPresentationTimeStamp(sample).seconds, end, accuracy: 0.001) }
                frames += CMSampleBufferGetNumSamples(sample)
                end = AudioContinuity.end(of: sample).seconds
                XCTAssertEqual(AudioSamples.format(of: sample)?.channelCount, AVAudioChannelCount(channels))
            }
            XCTAssertEqual(Double(frames), rate, accuracy: rate * 0.003)
        }
    }

    func testAudioRouteDescriptionSaysChannelsAndOrientation() {
        let text = CameraController.describeAudioRoute(channels: 2)
        XCTAssertTrue(text.hasPrefix("2 canali"), text)
        XCTAssertTrue(text.contains("orientamento"), text)
    }

    func testSpectrumNeedsAFullWindow() throws {
        let analyzer = SpectrumAnalyzer()
        XCTAssertNil(analyzer.add(try Samples.audio(at: 0)))
        XCTAssertEqual(analyzer.add(try Samples.audio(at: 1))?.count, SpectrumAnalyzer.bandCount)
    }

    @MainActor func testFormatGuideViewDraws() {
        let view = FormatGuideView(guide: .scope).frame(width: 390, height: 844)
        XCTAssertEqual(ImageRenderer(content: view).uiImage?.size, CGSize(width: 390, height: 844))
    }

    func testFormatGuideIsCenteredInTheRecordedFrame() throws {
        let portrait = CGSize(width: 390, height: 844)
        let scope = try XCTUnwrap(FormatGuide.scope.rect(in: portrait))
        // Il fotogramma 9:16 alto 844 è largo 474,75: la guida non va oltre.
        XCTAssertEqual(scope.width, 474.75, accuracy: 0.01)
        XCTAssertEqual(scope.width / scope.height, 2.39, accuracy: 0.001)
        XCTAssertEqual(scope.midY, 422, accuracy: 0.01)
        let vertical = try XCTUnwrap(FormatGuide.vertical.rect(in: CGSize(width: 844, height: 390)))
        XCTAssertEqual(vertical.width / vertical.height, 9.0 / 16, accuracy: 0.001)
        XCTAssertEqual(vertical.midX, 422, accuracy: 0.01)
        let turned = try XCTUnwrap(FormatGuide.scope.rect(in: portrait, rotated: true))
        XCTAssertEqual(turned.height / turned.width, 2.39, accuracy: 0.001)
        XCTAssertNil(FormatGuide.off.rect(in: portrait))
        XCTAssertEqual(FormatGuide.square.next, .off)
    }
}
