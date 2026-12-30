import AVFoundation
import CoreImage
import CoreLocation
import XCTest
@testable import Rangefinder

@_silgen_name("proc_pid_rusage")
private func processUsage(_ pid: Int32, _ flavor: Int32, _ buffer: UnsafeMutableRawPointer) -> Int32

/// Contatori hardware del processo dei test.
private func counters() -> (cycles: UInt64, instructions: UInt64) {
    var info = rusage_info_v4()
    _ = withUnsafeMutablePointer(to: &info) { processUsage(getpid(), RUSAGE_INFO_V4, $0) }
    return (info.ri_cycles, info.ri_instructions)
}

/// Tempo, cicli e istruzioni per chiamata di ogni funzione che gira senza fotocamera.
/// Stampa righe `PERF nome ns cicli istruzioni`; il confronto con la base lo fa `scripts/perf.py`,
/// che compila in Release. I numeri sono del Mac che esegue il simulatore, non dell'iPhone.
final class PerformanceTests: XCTestCase {
    /// Mediana di 9 campioni; ogni campione ripete la funzione finché dura almeno 2 ms.
    private func bench<T>(_ name: String, _ work: () throws -> T) rethrows {
        func sample(_ count: Int) throws -> (ns: Double, cycles: Double, instructions: Double) {
            let before = counters()
            let start = PerfLog.now()
            for _ in 0..<count {
                try autoreleasepool { withExtendedLifetime(try work()) {} }
            }
            let elapsed = PerfLog.now() - start
            let after = counters()
            let n = Double(count)
            return (elapsed * 1e9 / n, Double(after.cycles - before.cycles) / n,
                    Double(after.instructions - before.instructions) / n)
        }
        let once = try sample(1)
        let count = min(max(Int(2e6 / max(once.ns, 1)), 1), 100_000)
        let samples = try (0..<9).map { _ in try sample(count) }
        print(String(format: "PERF %@ %.1f %.0f %.0f", name,
                     PerfLog.median(samples.map(\.ns)), PerfLog.median(samples.map(\.cycles)),
                     PerfLog.median(samples.map(\.instructions))))
    }

    // MARK: Video

    func testFrameAnalysis() throws {
        let analyzer = FrameAnalyzer()
        let frame = try pixelBuffer(width: 3840, height: 2160, format: kCVPixelFormatType_32BGRA)
        analyzer.isHistogramEnabled = true
        bench("FrameAnalyzer.analyze/istogramma_4k") { analyzer.analyze(frame) }
        analyzer.isZebraEnabled = true
        bench("FrameAnalyzer.analyze/istogramma+zebra_4k") { analyzer.analyze(frame) }
    }

    func testLUT() throws {
        var values: [String] = []
        for index in 0..<(33 * 33 * 33) {
            values.append("\(Float(index % 33) / 32) \(Float(index / 33 % 33) / 32) \(Float(index / 1089) / 32)")
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("perf.cube")
        try ("LUT_3D_SIZE 33\n" + values.joined(separator: "\n")).write(to: url, atomically: true, encoding: .utf8)
        try bench("LUTParser.parse/33") { try LUTParser.parse(contentsOf: url, title: "perf") }
        let lut = try LUTParser.parse(contentsOf: url, title: "perf")
        bench("LUT3D.makeFilter") { lut.makeFilter() }
        bench("VideoBurner.init") { VideoBurner(lut: lut) }
        let burner = try XCTUnwrap(VideoBurner(lut: lut))
        let frame = try videoSample(width: 3840, height: 2160)
        XCTAssertNotNil(burner.burn(frame))
        bench("VideoBurner.burn/4k") { burner.burn(frame) }
        bench("VideoBurner.canBurn") { VideoBurner.canBurn(formatSubtype: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) }

        let context = CIContext()
        let image = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 4032, height: 3024))
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let photo = try XCTUnwrap(context.jpegRepresentation(of: image, colorSpace: space))
        bench("PhotoProcessor.process/nulla_da_fare") { PhotoProcessor.process(photo, lut: nil, target: nil, context: context) }
        bench("PhotoProcessor.process/LUT_12MP") { PhotoProcessor.process(photo, lut: lut, target: nil, context: context) }
    }

    /// Il lavoro fatto su ogni fotogramma e blocco audio quando non si sta registrando.
    func testRecorderWhileIdle() throws {
        let pipeline = RecordingPipeline()
        let video = try videoSample(width: 3840, height: 2160)
        let audio = try XCTUnwrap(Samples.audio(at: .zero, channels: 2))
        bench("RecordingPipeline.appendVideo/a_riposo") { pipeline.deliver(video, isVideo: true) }
        bench("RecordingPipeline.appendAudio/a_riposo") { pipeline.deliver(audio, isVideo: false) }
    }

    // MARK: Audio

    func testAudio() throws {
        let stereo = try XCTUnwrap(Samples.audio(at: .zero, channels: 2))
        let buffer = try XCTUnwrap(AudioSamples.pcm(stereo))
        let time = CMSampleBufferGetPresentationTimeStamp(stereo)
        let end = AudioContinuity.end(of: stereo)
        bench("AudioSamples.format") { AudioSamples.format(of: stereo) }
        bench("AudioSamples.pcm") { AudioSamples.pcm(stereo) }
        bench("AudioSamples.sample") { AudioSamples.sample(from: buffer, at: time) }
        bench("AudioSamples.normalized") { AudioSamples.normalized(stereo) }
        bench("AudioSamples.keeping/un_canale") { AudioSamples.keeping([0], of: stereo) }
        bench("AudioSamples.levels") { AudioSamples.levels(of: stereo) }
        bench("AudioSamples.selected") { AudioSamples.selected(count: 8, disabled: [1, 3]) }
        bench("AudioSamples.decibels") { AudioSamples.decibels(0.3) }
        bench("AudioContinuity.end") { AudioContinuity.end(of: stereo) }
        bench("AudioContinuity.pieces/continuo") { AudioContinuity.pieces(for: stereo, after: time) }
        bench("AudioContinuity.pieces/buco") { AudioContinuity.pieces(for: stereo, after: time - CMTime(value: 1, timescale: 10)) }
        XCTAssertGreaterThan(end, time)
        let conformer = AudioConformer(target: try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100,
                                                                           channels: 1, interleaved: true)))
        bench("AudioConformer.conform/ricampiona") { conformer.conform(stereo) }
        bench("AudioQuality.writerSettings") { AudioQuality.high.writerSettings(sampleRate: 48_000, channels: 2) }
        let levels = [ChannelLevel(rms: -20, peak: -10), ChannelLevel(rms: -30, peak: -15)]
        bench("ChannelLevel.loudest") { ChannelLevel.loudest(levels, levels) }
        bench("AudioInputPreference.choose") { AudioInputPreference.external.choose(from: ["a", "b"]) { $0 == "a" } }
    }

    func testSpectrum() throws {
        let analyzer = SpectrumAnalyzer()
        let samples = (0..<SpectrumAnalyzer.size).map { sin(Float($0) * 0.13) }
        XCTAssertFalse(analyzer.bands(of: samples, sampleRate: 48_000).isEmpty)
        bench("SpectrumAnalyzer.bands") { analyzer.bands(of: samples, sampleRate: 48_000) }
        let block = try XCTUnwrap(Samples.audio(at: .zero, channels: 2))
        bench("SpectrumAnalyzer.add") { analyzer.add(block) }
        bench("SpectrumAnalyzer.position") { SpectrumAnalyzer.position(of: 1_000) }
        var trace = SpectrumTrace()
        let bands = analyzer.bands(of: samples, sampleRate: 48_000)
        bench("SpectrumTrace.update") { trace.update(bands) }
    }

    // MARK: Ripresa

    func testRecordingSupport() {
        var gate = WriterStartGate(expectsAudio: true)
        bench("WriterStartGate.videoArrived") { gate.videoArrived(at: 1) }
        var timeline = PauseTimeline()
        for second in 0..<10 {
            timeline.pause(at: CMTime(value: CMTimeValue(second * 10), timescale: 1))
            timeline.resume(at: CMTime(value: CMTimeValue(second * 10 + 2), timescale: 1))
        }
        bench("PauseTimeline.adjusted/10_pause") { timeline.adjusted(CMTime(value: 200, timescale: 1)) }
        bench("RecordingSpace.estimatedBitsPerSecond") {
            RecordingSpace.estimatedBitsPerSecond(width: 3840, height: 2160, fps: 30, codec: .hevc, tenBit: true)
        }
        bench("RecordingSpace.minutes") { RecordingSpace.minutes(freeBytes: 50_000_000_000, bitsPerSecond: 45_000_000) }
        let report = RecordingReport(width: 3840, height: 2160, fps: 30, framesWritten: 900, videoDuration: 30, audioDuration: 30)
        bench("RecordingReport.summary") { report.summary }
    }

    // MARK: Comandi e interfaccia

    func testExposureAndZoom() {
        let range: ClosedRange<Float> = 32...6400
        let stops = ExposureMath.shutterStops
        bench("ExposureMath.stops") { ExposureMath.stops(stops, from: 0.001, to: 0.5) }
        bench("ExposureMath.nearest") { ExposureMath.nearest(0.019, in: stops) }
        bench("ExposureMath.shutterLabel") { ExposureMath.shutterLabel(0.008) }
        bench("ExposureMath.halfFrameShutter") { ExposureMath.halfFrameShutter(fps: 30, stops: stops) }
        bench("ExposureMath.shotISO") { ExposureMath.shotISO(previewISO: 200, previewShutter: 0.02, shutter: 0.5, offset: -0.2, range: range) }
        bench("ExposureMath.stopsBetween") { ExposureMath.stopsBetween(shutter: 0.5, iso: 100, previewShutter: 0.02, previewISO: 200) }
        bench("ExposureMath.autoISO") { ExposureMath.autoISO(current: 200, offset: 0.5, range: range) }
        bench("ExposureMath.fit") { ExposureMath.fit(CGRect(x: 0.4, y: 0.4, width: 0.01, height: 0.01), minSize: CGSize(width: 0.1, height: 0.1)) }
        bench("ExposureMath.snap") { ExposureMath.snap(1.23) }
        bench("ZoomMath.deviceZoom") { ZoomMath.deviceZoom(fromDisplay: 2, base: 2) }
        bench("ZoomMath.displayZoom") { ZoomMath.displayZoom(fromDevice: 4, base: 2) }
        bench("ZoomMath.zoomStops") { ZoomMath.zoomStops(minZoom: 0.5, maxZoom: 10) }
        bench("ZoomMath.lensStarts") { ZoomMath.lensStarts(switchOvers: [2, 6], base: 2) }
        bench("ZoomMath.lensIndex") { ZoomMath.lensIndex(forDisplayZoom: 2, starts: [0.5, 1, 3]) }
        bench("ZoomMath.ringPosition") { ZoomMath.ringPosition(forZoom: 2, min: 0.5, max: 10) }
        bench("ZoomMath.zoom") { ZoomMath.zoom(forRingPosition: 0.4, min: 0.5, max: 10) }
    }

    func testViewMath() {
        let values = (0..<96).map { CGFloat($0 % 17) / 17 }
        let size = CGSize(width: 60, height: 500)
        let histogram = ChannelHistogram(red: values, green: values, blue: values)
        bench("ScopeShape.path") { ScopeShape.path(values, size: size, fromTrailing: false) }
        bench("ScopeShape.area") { ScopeShape.area(values, size: size, fromTrailing: false) }
        bench("HistogramScope.clips") { HistogramScope.clips(histogram) }
        bench("FormatGuide.rect") { FormatGuide.scope.rect(in: CGSize(width: 393, height: 852)) }
        bench("FocusMode.deviceModeToApply") { FocusMode.single.deviceModeToApply(current: .continuousAutoFocus) }
        bench("VideoColorSpace.resolved") { VideoColorSpace.hlg.resolved(supported: [.sRGB, .P3_D65, .HLG_BT2020], hdrPreferred: true) }
        bench("VideoCodec.resolved") { VideoCodec.auto.resolved(available: [.h264, .hevc], tenBit: true) }
        bench("LevelController.deviation") { LevelController.deviation(fromLevel: 93) }
    }

    // MARK: Posizione, profili, libreria LUT

    func testLocation() {
        let location = CLLocation(latitude: 45.4642, longitude: 9.19)
        bench("Geotag.isUsable") { Geotag.isUsable(location) }
        bench("Geotag.exif") { Geotag.exif(for: location) }
        bench("Geotag.iso6709") { Geotag.iso6709(for: location) }
        bench("Geotag.movieMetadata") { Geotag.movieMetadata(for: location) }
    }

    func testStorage() throws {
        let suite = "perf.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let profile = CameraProfile()
        bench("CameraProfile.matches") { profile.matches(profile, in: .video) }
        bench("ProfileSlot.save") { ProfileSlot.c1.save(profile, for: .video, to: defaults) }
        bench("ProfileSlot.load") { ProfileSlot.c1.load(for: .video, from: defaults) }
        bench("ViewSettings.reset") { ViewSettings.reset(defaults) }
        let file = URL(fileURLWithPath: "/a/LUTs/Importate/x.cube")
        bench("LUTLibrary.buildTree") { LUTLibrary.buildTree() }
        bench("LUTLibrary.relativePath") { LUTLibrary.relativePath(of: file) }
        bench("LUTLibrary.url") { LUTLibrary.url(forRelativePath: "Importate/x.cube") }
        bench("LUTLibrary.title") { LUTLibrary.title(for: file) }
        let log = PerfLog()
        bench("PerfLog.tick") { log.tick("a") }
        bench("PerfLog.cpuUsage") { PerfLog.cpuUsage() }
    }

    func testPerfLog() {
        let log = PerfLog()
        log.tick("a")
        log.tick("a")
        XCTAssertEqual(log.frameCount("a"), 2)
        XCTAssertEqual(log.takeFrames(), ["a": 2])
        XCTAssertEqual(log.frameCount("a"), 0)
        log.measure("passo") {}
        XCTAssertEqual(log.takeSteps().map(\.name), ["passo"])
        XCTAssertTrue(log.takeSteps().isEmpty)
        XCTAssertEqual(PerfLog.median([3, 1, 2]), 2)
        XCTAssertEqual(PerfLog.median([4, 1, 2, 3]), 2.5)
        XCTAssertGreaterThanOrEqual(PerfLog.cpuUsage(), 0)
    }

    // MARK: Campioni

    private func pixelBuffer(width: Int, height: Int, format: OSType) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, format,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        return try XCTUnwrap(buffer)
    }

    /// Un fotogramma 4:2:0 a 8 bit, come quelli che arrivano al registratore.
    private func videoSample(width: Int, height: Int) throws -> CMSampleBuffer {
        let pixels = try pixelBuffer(width: width, height: height, format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixels, formatDescriptionOut: &format)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: .zero,
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixels,
                                                 formatDescription: try XCTUnwrap(format),
                                                 sampleTiming: &timing, sampleBufferOut: &sample)
        return try XCTUnwrap(sample)
    }
}
