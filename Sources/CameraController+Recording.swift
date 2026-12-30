import AVFoundation
import Photos
import UIKit

/// Quale registratore è in sessione: quello di sistema (`movieOutput`) o il nuovo, sperimentale.
extension CameraController {
    /// Solo `sessionQueue`: c'è una ripresa in corso o in chiusura.
    var isCapturingMovie: Bool { movieOutput.isRecording || recorder.isActive }

    /// ProRes e Apple Log restano sul registratore di sistema finché non si possono provare.
    private var wantsNewRecorder: Bool {
        usesNewRecorder && sessionMode == .video && videoCodec != .proRes && videoColorSpace != .appleLog
    }

    /// Solo `sessionQueue`. Non fa nulla se le uscite giuste ci sono già.
    func updateRecordingOutputs() {
        guard !isCapturingMovie else { return }
        let wanted = wantsNewRecorder
        let attached = session.outputs.contains(recorder.videoOutput)
        if wanted == attached, wanted || session.outputs.contains(movieOutput) { return }

        session.beginConfiguration()
        defer {
            configureLivePhoto()
            session.commitConfiguration()
        }
        if wanted {
            session.removeOutput(movieOutput)
            if session.canAddOutput(recorder.videoOutput), session.canAddOutput(recorder.audioOutput) {
                session.addOutput(recorder.videoOutput)
                session.addOutput(recorder.audioOutput)
                return
            }
            Task { @MainActor in EventLog.shared.add("Registratore", "la sessione non accetta le uscite nuove: uso quello di sistema") }
        }
        session.removeOutput(recorder.videoOutput)
        session.removeOutput(recorder.audioOutput)
        if session.canAddOutput(movieOutput), !session.outputs.contains(movieOutput) {
            session.addOutput(movieOutput)
        }
    }

    /// Solo `sessionQueue`. Con il nuovo registratore la Live Photo (solo modalità Foto) resta spenta.
    func configureLivePhoto() {
        let supported = photoOutput.isLivePhotoCaptureSupported && !session.outputs.contains(recorder.videoOutput)
        if photoOutput.isLivePhotoCaptureSupported { photoOutput.isLivePhotoCaptureEnabled = supported }
        Task { @MainActor in self.isLivePhotoSupported = supported }
    }

    /// Solo `sessionQueue`: codec da offrire. ProRes resta in elenco anche col nuovo registratore:
    /// sceglierlo riporta quello di sistema.
    var availableMovieCodecs: [AVVideoCodecType] {
        guard session.outputs.contains(recorder.videoOutput) else {
            systemMovieCodecs = movieOutput.availableVideoCodecTypes
            return systemMovieCodecs
        }
        let codecs = recorder.videoOutput.availableVideoCodecTypesForAssetWriter(writingTo: .mov)
        return codecs + systemMovieCodecs.filter { $0 == .proRes422 && !codecs.contains($0) }
    }

    func setUsesNewRecorder(_ enabled: Bool) {
        Task { @MainActor in
            self.usesNewRecorder = enabled
            self.sessionQueue.async { self.reapplyVideoFormat() }
        }
    }

    /// Solo `sessionQueue`, con le uscite nuove in sessione e il microfono già collegato.
    func startNewRecorder(url: URL) {
        let subtype = device.map { CMFormatDescriptionGetMediaSubType($0.activeFormat.formatDescription) }
        let tenBit = subtype == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            || subtype == kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange
        let writable = recorder.videoOutput.availableVideoCodecTypesForAssetWriter(writingTo: .mov)
        let codec = videoCodec.resolved(available: writable, tenBit: tenBit)
        // Chiedere impostazioni per un codec non in elenco solleva un'eccezione; `nil` scriverebbe
        // video non compresso.
        guard writable.contains(codec),
              let videoSettings = recorder.videoOutput.recommendedVideoSettings(forVideoCodecType: codec, assetWriterOutputFileType: .mov) else {
            Task { @MainActor in self.errorMessage = String(localized: "Impossibile avviare la registrazione.") }
            movieDidFinish(at: url, error: MovieWriter.WriterError.cannotAddInput)
            return
        }
        beginRecordingBackgroundTask()
        let audioOutput = recorder.audioOutput
        recorder.start(.init(
            url: url,
            videoSettings: videoSettings,
            audioSettings: { audioOutput.recommendedAudioSettingsForAssetWriter(writingTo: .mov) },
            expectsAudio: audioInput != nil,
            transform: CGAffineTransform(rotationAngle: captureAngle * .pi / 180),
            metadata: movieLocation.map { [Geotag.movieMetadata(for: $0)] } ?? [],
            fps: videoFrameRate
        ))
    }

    func observeRecorder() {
        recorder.onFinish = { [weak self] result in
            guard let self else { return }
            let summary = result.report.summary
            Task { @MainActor in
                EventLog.shared.add("Registratore", summary)
                self.lastRecordingReport = summary
            }
            // Il file è a frammenti: anche dopo un errore quello scritto si può salvare.
            self.movieDidFinish(at: result.url, error: result.error, salvage: result.report.framesWritten > 0)
        }
    }

    /// Fine registrazione, con entrambi i registratori (anche per errore). Con `salvage` un file
    /// incompiuto si prova comunque a salvare, e se non va si tiene.
    func movieDidFinish(at outputFileURL: URL, error: Error?, salvage: Bool = false) {
        sessionQueue.async {
            // Si scollega il microfono.
            self.isRecordingRequested = false
            self.updateAudioInput()
            Task { @MainActor in self.stopRecordingTimer() }
            if let error {
                Task { @MainActor in EventLog.shared.add("Camera", "errore video: \(error.localizedDescription)") }
                guard salvage else {
                    try? FileManager.default.removeItem(at: outputFileURL)
                    self.endRecordingBackgroundTask()
                    return
                }
            }
            let place = self.movieLocation
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCreationRequest.forAsset()
                request.location = place
                request.addResource(with: .video, fileURL: outputFileURL, options: nil)
            }, completionHandler: { success, saveError in
                let message = success ? "video salvato" : "errore salvataggio video: \(saveError?.localizedDescription ?? "?")"
                Task { @MainActor in EventLog.shared.add("Camera", message) }
                if success || !salvage {
                    try? FileManager.default.removeItem(at: outputFileURL)
                } else {
                    Self.keepUnsaved(outputFileURL)
                }
                self.endRecordingBackgroundTask()
            })
        }
    }

    /// Fuori da `tmp`, che il sistema può svuotare.
    private static func keepUnsaved(_ url: URL) {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? FileManager.default.moveItem(at: url, to: documents.appendingPathComponent(url.lastPathComponent))
        Task { @MainActor in EventLog.shared.add("Camera", "ripresa conservata in Documenti: \(url.lastPathComponent)") }
    }

    /// Chiudere il file e salvarlo richiede tempo anche se l'app va in background.
    private func beginRecordingBackgroundTask() {
        DispatchQueue.main.async {
            guard self.recordingBackgroundTask == .invalid else { return }
            self.recordingBackgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in
                self?.endRecordingBackgroundTask()
            }
        }
    }

    private func endRecordingBackgroundTask() {
        DispatchQueue.main.async {
            guard self.recordingBackgroundTask != .invalid else { return }
            UIApplication.shared.endBackgroundTask(self.recordingBackgroundTask)
            self.recordingBackgroundTask = .invalid
        }
    }
}
