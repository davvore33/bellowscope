import AVFoundation

/// Il nuovo registratore: riceve fotogrammi e audio dalle proprie uscite dati e li passa a
/// `MovieWriter`. La sessione resta di `CameraController`, che collega e scollega le uscite.
final class RecordingPipeline: NSObject {
    struct Parameters {
        var url: URL
        var videoSettings: [String: Any]?
        /// Letta quando parte la scrittura, col formato del primo blocco audio (se è arrivato).
        var audioSettings: (CMFormatDescription?) -> [String: Any]?
        var expectsAudio: Bool
        /// I canali del microfono da non registrare.
        var disabledChannels: Set<Int> = []
        /// Elabora il fotogramma prima di scriverlo (LUT); `nil` dal risultato = fotogramma perso.
        var processVideo: ((CMSampleBuffer) -> CMSampleBuffer?)?
        var transform: CGAffineTransform = .identity
        var metadata: [AVMetadataItem] = []
        var fps: Int
        /// L'orologio con cui sono datati i campioni, per sapere quando è stato premuto un tasto.
        var clock: () -> CMTime = { CMClockGetTime(CMClockGetHostTimeClock()) }
    }

    struct Result {
        var url: URL
        var error: Error?
        var report: RecordingReport
    }

    private static let maxPendingAudio = 64
    /// Quanto si aspettano, dopo lo stop, i fotogrammi ancora in viaggio.
    private static let drainTimeout: TimeInterval = 3

    private enum State {
        case idle
        /// Con l'audio arrivato nel frattempo: il video ha più latenza, e quei campioni possono
        /// appartenere già ai primi fotogrammi.
        case waiting(Parameters, WriterStartGate, [CMSampleBuffer])
        case writing(MovieWriter)
        case finishing
    }

    let videoOutput = AVCaptureVideoDataOutput()
    let audioOutput = AVCaptureAudioDataOutput()
    /// Chiamata una volta per ogni `start`, su una coda qualsiasi.
    var onFinish: ((Result) -> Void)?
    /// I livelli dei canali in arrivo, anche senza registrare (monitor). Circa 15 volte al secondo.
    var onLevels: (([ChannelLevel]) -> Void)?
    /// Le bande dello spettro, se acceso.
    var onSpectrum: (([Float]) -> Void)?
    /// Solo `queue`; `nil` = spettro spento.
    private var spectrum: SpectrumAnalyzer?
    private static let levelsInterval = 0.066
    private var lastLevels = 0.0
    private var pendingLevels: [ChannelLevel] = []
    private var disabledChannels: Set<Int> = []
    /// Tiene la traccia audio nel formato con cui è partita.
    private var conformer: AudioConformer?
    private var processVideo: ((CMSampleBuffer) -> CMSampleBuffer?)?

    private let queue = DispatchQueue(label: "local.rangefinder.Rangefinder.recording")
    /// Solo `queue`.
    private var state = State.idle
    private var report = RecordingReport()
    private var url: URL?
    private var frameDuration = CMTime(value: 1, timescale: 30)
    private var timeline = PauseTimeline()
    /// L'orologio della ripresa, letto da chi preme il tasto e non quando la coda ci arriva: sotto
    /// carico il taglio altrimenti cade in ritardo.
    private var clock: () -> CMTime = { .zero }
    private let clockLock = NSLock()
    private var stopTime: CMTime?
    /// L'ultimo fotogramma scritto: un orario non successivo farebbe fallire il writer.
    private var lastVideoTime = CMTime.negativeInfinity
    private var startClock = CMTime.zero
    private var take = 0

    var isActive: Bool {
        queue.sync {
            if case .idle = state { return false }
            return true
        }
    }

    override init() {
        super.init()
        // Vuoto = formato nativo del sensore, anche a 10 bit.
        videoOutput.videoSettings = [:]
        videoOutput.alwaysDiscardsLateVideoFrames = false
        // Senza, con una Live Photo attiva l'uscita può consegnare fotogrammi grandi quanto l'anteprima.
        videoOutput.automaticallyConfiguresOutputBufferDimensions = false
        videoOutput.deliversPreviewSizedOutputBuffers = false
        videoOutput.setSampleBufferDelegate(self, queue: queue)
        audioOutput.setSampleBufferDelegate(self, queue: queue)
    }

    func start(_ parameters: Parameters) {
        queue.sync {
            guard case .idle = state else { return }
            report = RecordingReport()
            report.fps = parameters.fps
            report.thermalStart = ProcessInfo.processInfo.thermalState.label
            url = parameters.url
            disabledChannels = parameters.disabledChannels
            conformer = nil
            processVideo = parameters.processVideo
            // Se l'elaborazione non tiene il passo, meglio perdere fotogrammi che accumularli.
            videoOutput.alwaysDiscardsLateVideoFrames = parameters.processVideo != nil
            timeline = PauseTimeline()
            clockLock.withLock { clock = parameters.clock }
            startClock = parameters.clock()
            stopTime = nil
            lastVideoTime = .negativeInfinity
            take += 1
            frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(parameters.fps, 1)))
            state = .waiting(parameters, WriterStartGate(expectsAudio: parameters.expectsAudio), [])
        }
    }

    /// Chiude il file dopo aver scritto tutto ciò che è stato catturato fin qui. Con `drain` a
    /// `false` (sessione interrotta: non arriverà altro) chiude subito.
    func stop(drain: Bool = true) {
        let pressed = now()
        queue.async {
            guard drain else {
                self.finish(error: nil)
                return
            }
            switch self.state {
            case .idle, .finishing: return
            case .waiting, .writing: break
            }
            guard self.stopTime == nil else { return }
            self.stopTime = pressed
            let take = self.take
            self.queue.asyncAfter(deadline: .now() + Self.drainTimeout) {
                if take == self.take { self.finish(error: nil) }
            }
        }
    }

    func setSpectrumEnabled(_ enabled: Bool) {
        queue.async { self.spectrum = enabled ? SpectrumAnalyzer() : nil }
    }

    func pause() {
        let pressed = now()
        queue.async { self.timeline.pause(at: pressed) }
    }

    func resume() {
        let pressed = now()
        queue.async { self.timeline.resume(at: pressed) }
    }

    private func now() -> CMTime {
        clockLock.withLock { clock() }
    }

    /// Solo `queue`.
    func appendVideo(_ captured: CMSampleBuffer) {
        if let stopTime, CMSampleBufferGetPresentationTimeStamp(captured) >= stopTime {
            finish(error: nil)
            return
        }
        guard CMSampleBufferGetPresentationTimeStamp(captured) >= startClock, let sample = retimed(captured) else { return }
        switch state {
        case .waiting(let parameters, var gate, let pending):
            let time = CMSampleBufferGetPresentationTimeStamp(sample)
            guard gate.videoArrived(at: time.seconds) else {
                state = .waiting(parameters, gate, pending)
                return
            }
            do {
                let writer = try MovieWriter(configuration: .init(
                    url: parameters.url, videoSettings: parameters.videoSettings,
                    audioSettings: parameters.expectsAudio ? parameters.audioSettings(pending.first.flatMap(CMSampleBufferGetFormatDescription)) : nil,
                    transform: parameters.transform, metadata: parameters.metadata
                ), startTime: time)
                if let format = CMSampleBufferGetFormatDescription(sample) {
                    let size = CMVideoFormatDescriptionGetDimensions(format)
                    report.width = Int(size.width)
                    report.height = Int(size.height)
                }
                state = .writing(writer)
                conformer = pending.first.flatMap(AudioSamples.format(of:)).map(AudioConformer.init(target:))
                write(sample, to: writer)
                pending.compactMap(conformed).forEach(writer.appendAudio)
            } catch {
                finish(error: error)
            }
        case .writing(let writer):
            write(sample, to: writer)
        case .idle, .finishing:
            break
        }
    }

    /// Solo `queue`.
    func appendAudio(_ delivered: CMSampleBuffer) {
        let captured = AudioSamples.normalized(delivered)
        publishLevels(captured)
        if let bands = spectrum?.add(AudioSamples.keeping(disabledChannels, of: captured)) { onSpectrum?(bands) }
        if let stopTime, CMSampleBufferGetPresentationTimeStamp(captured) >= stopTime { return }
        guard AudioContinuity.end(of: captured) > startClock else { return }
        if case .idle = state { return }
        guard let timed = retimed(captured) else { return }
        let sample = AudioSamples.keeping(disabledChannels, of: timed)
        switch state {
        case .waiting(let parameters, var gate, var pending):
            gate.audioArrived()
            pending.append(sample)
            if pending.count > Self.maxPendingAudio { pending.removeFirst() }
            state = .waiting(parameters, gate, pending)
        case .writing(let writer):
            if conformer == nil { conformer = AudioSamples.format(of: sample).map(AudioConformer.init(target:)) }
            if let sample = conformed(sample) { writer.appendAudio(sample) }
        case .idle, .finishing:
            break
        }
    }

    private func conformed(_ sample: CMSampleBuffer) -> CMSampleBuffer? {
        guard let conformer else { return sample }
        return conformer.conform(sample)
    }

    private func publishLevels(_ sample: CMSampleBuffer) {
        guard let onLevels else { return }
        pendingLevels = ChannelLevel.loudest(pendingLevels, AudioSamples.levels(of: sample))
        let now = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        guard abs(now - lastLevels) >= Self.levelsInterval else { return }
        lastLevels = now
        onLevels(pendingLevels)
        pendingLevels = []
    }

    /// Il campione con l'orario del filmato, al netto delle pause.
    private func retimed(_ sample: CMSampleBuffer) -> CMSampleBuffer? {
        let time = CMSampleBufferGetPresentationTimeStamp(sample)
        guard let adjusted = timeline.adjusted(time) else { return nil }
        let offset = time - adjusted
        guard offset != .zero else { return sample }
        var count = 0
        CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        var timing = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: count)
        CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: count, arrayToFill: &timing, entriesNeededOut: &count)
        for index in timing.indices {
            timing[index].presentationTimeStamp = timing[index].presentationTimeStamp - offset
            if timing[index].decodeTimeStamp.isValid {
                timing[index].decodeTimeStamp = timing[index].decodeTimeStamp - offset
            }
        }
        var copy: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sample, sampleTimingEntryCount: count,
                                              sampleTimingArray: &timing, sampleBufferOut: &copy)
        return copy
    }

    private func write(_ sample: CMSampleBuffer, to writer: MovieWriter) {
        let time = CMSampleBufferGetPresentationTimeStamp(sample)
        guard time > lastVideoTime else {
            report.framesDropped += 1
            return
        }
        lastVideoTime = time
        var frame = sample
        if let processVideo {
            // Inutile elaborare un fotogramma che il writer non può prendere.
            guard writer.isReadyForVideo, let processed = autoreleasepool(invoking: { processVideo(sample) }) else {
                if let error = writer.error { return finish(error: error) }
                report.framesDropped += 1
                return
            }
            frame = processed
        }
        if writer.appendVideo(frame, frameDuration: frameDuration) {
            report.framesWritten += 1
        } else if let error = writer.error {
            finish(error: error)
        } else {
            report.framesDropped += 1
        }
    }

    private func finish(error: Error?) {
        guard let url else { return }
        let writer: MovieWriter?
        switch state {
        case .idle, .finishing: return
        case .waiting: writer = nil
        case .writing(let current): writer = current
        }
        state = .finishing
        let complete: (Error?) -> Void = { [weak self] finishError in
            guard let self else { return }
            self.queue.async {
                var report = self.report
                report.videoDuration = writer?.videoDuration ?? 0
                report.audioDuration = writer?.audioDuration
                report.thermalEnd = ProcessInfo.processInfo.thermalState.label
                self.state = .idle
                self.url = nil
                self.onFinish?(Result(url: url, error: error ?? finishError, report: report))
            }
        }
        if let writer {
            writer.finish(complete)
        } else {
            complete(MovieWriter.WriterError.noFrames)
        }
    }

    /// Per i test: consegna un campione come farebbe la sessione.
    func deliver(_ sample: CMSampleBuffer, isVideo: Bool) {
        queue.sync { isVideo ? appendVideo(sample) : appendAudio(sample) }
    }
}

extension RecordingPipeline: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === videoOutput {
            PerfLog.shared.tick("registratore")
            appendVideo(sampleBuffer)
        } else {
            appendAudio(sampleBuffer)
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard output === videoOutput, case .writing = state, !timeline.isPaused else { return }
        report.framesDropped += 1
    }
}
