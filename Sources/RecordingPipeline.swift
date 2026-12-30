import AVFoundation

/// Il nuovo registratore: riceve fotogrammi e audio dalle proprie uscite dati e li passa a
/// `MovieWriter`. La sessione resta di `CameraController`, che collega e scollega le uscite.
final class RecordingPipeline: NSObject {
    struct Parameters {
        var url: URL
        var videoSettings: [String: Any]?
        /// Letta quando parte la scrittura, con il microfono ormai collegato.
        var audioSettings: () -> [String: Any]?
        var expectsAudio: Bool
        var transform: CGAffineTransform = .identity
        var metadata: [AVMetadataItem] = []
        var fps: Int
    }

    struct Result {
        var url: URL
        var error: Error?
        var report: RecordingReport
    }

    private static let maxPendingAudio = 64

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

    private let queue = DispatchQueue(label: "local.rangefinder.Rangefinder.recording")
    /// Solo `queue`.
    private var state = State.idle
    private var report = RecordingReport()
    private var url: URL?
    private var frameDuration = CMTime(value: 1, timescale: 30)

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
            frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(parameters.fps, 1)))
            state = .waiting(parameters, WriterStartGate(expectsAudio: parameters.expectsAudio), [])
        }
    }

    func stop() {
        queue.async { self.finish(error: nil) }
    }

    /// Solo `queue`.
    func appendVideo(_ sample: CMSampleBuffer) {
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
                    audioSettings: parameters.expectsAudio ? parameters.audioSettings() : nil,
                    transform: parameters.transform, metadata: parameters.metadata
                ), startTime: time)
                if let format = CMSampleBufferGetFormatDescription(sample) {
                    let size = CMVideoFormatDescriptionGetDimensions(format)
                    report.width = Int(size.width)
                    report.height = Int(size.height)
                }
                state = .writing(writer)
                write(sample, to: writer)
                pending.forEach(writer.appendAudio)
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
    func appendAudio(_ sample: CMSampleBuffer) {
        switch state {
        case .waiting(let parameters, var gate, var pending):
            gate.audioArrived()
            pending.append(sample)
            if pending.count > Self.maxPendingAudio { pending.removeFirst() }
            state = .waiting(parameters, gate, pending)
        case .writing(let writer):
            writer.appendAudio(sample)
        case .idle, .finishing:
            break
        }
    }

    private func write(_ sample: CMSampleBuffer, to writer: MovieWriter) {
        if writer.appendVideo(sample, frameDuration: frameDuration) {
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
            appendVideo(sampleBuffer)
        } else {
            appendAudio(sampleBuffer)
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard output === videoOutput, case .writing = state else { return }
        report.framesDropped += 1
    }
}
