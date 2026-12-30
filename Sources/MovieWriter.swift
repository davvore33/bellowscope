import AVFoundation

/// Un file in scrittura: `AVAssetWriter` con un ingresso video e, se c'è, uno audio.
/// Non è thread-safe: lo usa solo la coda di `RecordingPipeline`.
final class MovieWriter {
    struct Configuration {
        var url: URL
        var videoSettings: [String: Any]?
        var audioSettings: [String: Any]?
        var transform: CGAffineTransform = .identity
        var metadata: [AVMetadataItem] = []
    }

    enum WriterError: LocalizedError {
        case cannotAddInput, noFrames

        var errorDescription: String? {
            switch self {
            case .cannotAddInput: return "impostazioni di registrazione non accettate"
            case .noFrames: return "nessun fotogramma registrato"
            }
        }
    }

    let url: URL
    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let audioInput: AVAssetWriterInput?
    private let startTime: CMTime
    private var videoEnd: CMTime
    private var audioEnd: CMTime?

    var videoDuration: Double { (videoEnd - startTime).seconds }
    var audioDuration: Double? { audioEnd.map { ($0 - startTime).seconds } }
    var error: Error? { writer.status == .failed ? writer.error : nil }
    var isReadyForVideo: Bool { writer.status == .writing && videoInput.isReadyForMoreMediaData }

    init(configuration: Configuration, startTime: CMTime) throws {
        url = configuration.url
        writer = try AVAssetWriter(outputURL: configuration.url, fileType: .mov)
        // Se l'app muore a metà ripresa, il file resta leggibile fino all'ultimo frammento.
        writer.movieFragmentInterval = CMTime(seconds: 5, preferredTimescale: 600)
        writer.metadata = configuration.metadata

        guard writer.canApply(outputSettings: configuration.videoSettings, forMediaType: .video) else { throw WriterError.cannotAddInput }
        videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: configuration.videoSettings)
        videoInput.expectsMediaDataInRealTime = true
        videoInput.transform = configuration.transform
        guard writer.canAdd(videoInput) else { throw WriterError.cannotAddInput }
        writer.add(videoInput)

        // Audio atteso ma impostazioni rifiutate: meglio un errore di un filmato muto.
        if let settings = configuration.audioSettings {
            guard writer.canApply(outputSettings: settings, forMediaType: .audio) else { throw WriterError.cannotAddInput }
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { throw WriterError.cannotAddInput }
            writer.add(input)
            audioInput = input
        } else {
            audioInput = nil
        }

        guard writer.startWriting() else { throw writer.error ?? WriterError.cannotAddInput }
        writer.startSession(atSourceTime: startTime)
        self.startTime = startTime
        videoEnd = startTime
    }

    /// `false` se il fotogramma è andato perso.
    func appendVideo(_ sample: CMSampleBuffer, frameDuration: CMTime) -> Bool {
        guard writer.status == .writing, videoInput.isReadyForMoreMediaData, videoInput.append(sample) else { return false }
        videoEnd = CMSampleBufferGetPresentationTimeStamp(sample) + frameDuration
        return true
    }

    func appendAudio(_ sample: CMSampleBuffer) {
        guard writer.status == .writing, let audioInput else { return }
        for piece in AudioContinuity.pieces(for: sample, after: audioEnd ?? startTime) {
            // Un blocco perso qui diventa silenzio al prossimo giro.
            guard audioInput.isReadyForMoreMediaData, audioInput.append(piece) else { return }
            audioEnd = AudioContinuity.end(of: piece)
        }
    }

    func finish(_ completion: @escaping (Error?) -> Void) {
        guard writer.status == .writing else {
            completion(writer.error ?? WriterError.noFrames)
            return
        }
        videoInput.markAsFinished()
        audioInput?.markAsFinished()
        writer.finishWriting { [writer] in
            completion(writer.status == .completed ? nil : writer.error)
        }
    }
}
