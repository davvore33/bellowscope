import AVFoundation
import Photos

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
        defer { session.commitConfiguration() }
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

    /// Solo `sessionQueue`: codec che il registratore in sessione può scrivere.
    var availableMovieCodecs: [AVVideoCodecType] {
        session.outputs.contains(recorder.videoOutput)
            ? recorder.videoOutput.availableVideoCodecTypesForAssetWriter(writingTo: .mov)
            : movieOutput.availableVideoCodecTypes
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
        let codec = videoCodec.resolved(available: availableMovieCodecs, tenBit: tenBit)
        let audioOutput = recorder.audioOutput
        recorder.start(.init(
            url: url,
            videoSettings: recorder.videoOutput.recommendedVideoSettings(forVideoCodecType: codec, assetWriterOutputFileType: .mov),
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
            self.movieDidFinish(at: result.url, error: result.error)
        }
    }

    /// Fine registrazione, con entrambi i registratori (anche per errore).
    func movieDidFinish(at outputFileURL: URL, error: Error?) {
        sessionQueue.async {
            // Si scollega il microfono.
            self.isRecordingRequested = false
            self.updateAudioInput()
            Task { @MainActor in self.stopRecordingTimer() }
            guard error == nil else {
                Task { @MainActor in EventLog.shared.add("Camera", "errore video: \(error!.localizedDescription)") }
                try? FileManager.default.removeItem(at: outputFileURL)
                return
            }
            let place = self.movieLocation
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCreationRequest.forAsset()
                request.location = place
                request.addResource(with: .video, fileURL: outputFileURL, options: nil)
            }, completionHandler: { success, error in
                let message = success ? "video salvato" : "errore salvataggio video: \(error?.localizedDescription ?? "?")"
                Task { @MainActor in EventLog.shared.add("Camera", message) }
                try? FileManager.default.removeItem(at: outputFileURL)
            })
        }
    }
}
