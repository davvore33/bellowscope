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

    /// Solo `sessionQueue`: il prossimo video avrà la LUT dentro.
    var burnsLUT: Bool {
        burnLUTInVideo && activeLUT != nil && sessionMode == .video && session.outputs.contains(recorder.videoOutput)
    }

    func setBurnLUTInVideo(_ enabled: Bool) {
        Task { @MainActor in
            self.burnLUTInVideo = enabled
            self.sessionQueue.async { self.reapplyVideoFormat() }
        }
    }

    /// Solo `sessionQueue`: scegliere o togliere la LUT può cambiare il formato di ripresa.
    func reapplyForLUT() {
        if burnLUTInVideo, sessionMode == .video { reapplyVideoFormat() }
    }

    /// Solo `sessionQueue`. Non fa nulla se le uscite giuste ci sono già.
    func updateRecordingOutputs() {
        guard !isCapturingMovie else { return }
        let wanted = wantsNewRecorder
        let attached = session.outputs.contains(recorder.videoOutput)
        if wanted == attached, wanted || session.outputs.contains(movieOutput) { return }

        session.beginConfiguration()
        defer {
            session.commitConfiguration()
            // Dopo il commit: prima il supporto letto può essere quello vecchio.
            configureLivePhoto()
            let canPause = session.outputs.contains(recorder.videoOutput)
            Task { @MainActor in self.canPauseRecording = canPause }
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

    func togglePauseRecording() {
        sessionQueue.async {
            guard self.recorder.isActive else { return }
            Task { @MainActor in
                let paused = !self.isRecordingPaused
                self.setRecordingPaused(paused)
                paused ? self.recorder.pause() : self.recorder.resume()
            }
        }
    }

    func setVideoStabilization(_ value: VideoStabilization) {
        Task { @MainActor in
            self.videoStabilization = value
            self.sessionQueue.async { self.reapplyVideoFormat() }
        }
    }

    /// Solo `sessionQueue`, dopo un cambio di formato. In Foto resta spenta.
    func applyStabilization(on format: AVCaptureDevice.Format) {
        let available = VideoStabilization.allCases.filter { $0 == .off || format.isVideoStabilizationModeSupported($0.captureMode) }
        let wanted = sessionMode == .video && available.contains(videoStabilization) ? videoStabilization : .off
        let output: AVCaptureOutput = session.outputs.contains(recorder.videoOutput) ? recorder.videoOutput : movieOutput
        if let connection = output.connection(with: .video), connection.isVideoStabilizationSupported {
            connection.preferredVideoStabilizationMode = wanted.captureMode
        }
        Task { @MainActor in self.availableStabilizations = available }
    }

    /// Solo `sessionQueue`.
    func updateRemainingMinutes() {
        var minutes: Int?
        if sessionMode == .video,
           let free = try? FileManager.default.temporaryDirectory
               .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage {
            minutes = RecordingSpace.minutes(freeBytes: free, bitsPerSecond: videoBitsPerSecond)
        }
        Task { @MainActor in self.remainingMinutes = minutes }
    }

    /// Solo `sessionQueue`, ogni secondo di ripresa: chiude il file prima che il disco sia pieno.
    func checkRemainingSpace() {
        updateRemainingMinutes()
        guard recorder.isActive,
              let free = try? FileManager.default.temporaryDirectory
                  .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
              free < RecordingSpace.reserve / 2 else { return }
        Task { @MainActor in EventLog.shared.add("Registratore", "spazio esaurito: chiudo la ripresa") }
        recorder.stop(drain: false)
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
            turnTorchOff()
            movieDidFinish(at: url, error: MovieWriter.WriterError.cannotAddInput)
            return
        }
        beginRecordingBackgroundTask(for: url)
        let audioOutput = recorder.audioOutput
        let quality = audioQuality
        // Solo se il formato in uso è stato scelto per questo: su uno HDR la LUT verrebbe sbagliata.
        let eightBit = subtype.map(VideoBurner.canBurn(formatSubtype:)) ?? false
        let burner = burnsLUT && formatIsForBurning && eightBit ? activeLUT.flatMap(VideoBurner.init(lut:)) : nil
        recorder.start(.init(
            url: url,
            videoSettings: videoSettings,
            audioSettings: { format in
                guard let stream = format.flatMap(CMAudioFormatDescriptionGetStreamBasicDescription)?.pointee else {
                    return audioOutput.recommendedAudioSettingsForAssetWriter(writingTo: .mov)
                }
                return quality.writerSettings(sampleRate: stream.mSampleRate, channels: Int(stream.mChannelsPerFrame))
            },
            expectsAudio: audioInput != nil,
            disabledChannels: disabledAudioChannels,
            processVideo: burner.map { burner in { burner.burn($0) } },
            transform: CGAffineTransform(rotationAngle: captureAngle * .pi / 180),
            metadata: movieLocation.map { [Geotag.movieMetadata(for: $0)] } ?? [],
            fps: videoFrameRate,
            clock: { [session] in session.synchronizationClock.map(CMClockGetTime) ?? CMClockGetTime(CMClockGetHostTimeClock()) }
        ))
    }

    func observeRecorder() {
        recorder.onFinish = { [weak self] result in
            guard let self else { return }
            let summary = result.report.summary
            Task { @MainActor in
                EventLog.shared.add("Registratore", summary)
                self.lastRecordingReport = summary
                // Nulla di scritto e non è solo una ripresa troppo breve: va detto.
                if let error = result.error, result.report.framesWritten == 0,
                   (error as? MovieWriter.WriterError) != .noFrames {
                    self.errorMessage = String(localized: "Impossibile avviare la registrazione.")
                }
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
            // Anche quando il writer non parte.
            self.turnTorchOff()
            self.setLensLocked(false)
            // La LUT cambiata durante la ripresa: ora il formato si può riscegliere.
            if self.formatIsForBurning != self.burnsLUT { self.reapplyVideoFormat() }
            Task { @MainActor in self.stopRecordingTimer() }
            if let error {
                Task { @MainActor in EventLog.shared.add("Camera", "errore video: \(error.localizedDescription)") }
                guard salvage else {
                    try? FileManager.default.removeItem(at: outputFileURL)
                    self.endRecordingBackgroundTask(for: outputFileURL)
                    return
                }
            }
            let place = self.movieLocation
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCreationRequest.forAsset()
                request.location = place
                let options = PHAssetResourceCreationOptions()
                // Spostare invece di copiare: con il disco quasi pieno una copia non ci sta.
                options.shouldMoveFile = salvage
                request.addResource(with: .video, fileURL: outputFileURL, options: options)
            }, completionHandler: { success, saveError in
                let message = success ? "video salvato" : "errore salvataggio video: \(saveError?.localizedDescription ?? "?")"
                Task { @MainActor in EventLog.shared.add("Camera", message) }
                if success || !salvage {
                    try? FileManager.default.removeItem(at: outputFileURL)
                } else {
                    Self.keepUnsaved(outputFileURL)
                }
                self.endRecordingBackgroundTask(for: outputFileURL)
            })
        }
    }

    private static var unsavedFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Unsaved", isDirectory: true)
    }

    /// Fuori da `tmp`, che il sistema può svuotare. Si riprova a salvarla al prossimo avvio.
    private static func keepUnsaved(_ url: URL) {
        try? FileManager.default.createDirectory(at: unsavedFolder, withIntermediateDirectories: true)
        try? FileManager.default.moveItem(at: url, to: unsavedFolder.appendingPathComponent(url.lastPathComponent))
        Task { @MainActor in EventLog.shared.add("Camera", "ripresa conservata: \(url.lastPathComponent)") }
    }

    func saveUnsavedRecordings() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.unsavedFolder, includingPropertiesForKeys: nil)) ?? []
        for url in files {
            PHPhotoLibrary.shared().performChanges({
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = true
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: options)
            }, completionHandler: { success, error in
                let message = success ? "ripresa recuperata" : "ripresa non recuperata: \(error?.localizedDescription ?? "?")"
                Task { @MainActor in EventLog.shared.add("Camera", message) }
            })
        }
    }

    /// Chiudere il file e salvarlo richiede tempo anche se l'app va in background. Una ripresa,
    /// un'attività: la successiva può partire mentre la precedente si sta ancora salvando.
    private func beginRecordingBackgroundTask(for url: URL) {
        DispatchQueue.main.async {
            self.recordingBackgroundTasks[url] = UIApplication.shared.beginBackgroundTask { [weak self] in
                self?.endRecordingBackgroundTask(for: url)
            }
        }
    }

    private func endRecordingBackgroundTask(for url: URL) {
        DispatchQueue.main.async {
            guard let task = self.recordingBackgroundTasks.removeValue(forKey: url), task != .invalid else { return }
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    /// Solo `sessionQueue`. Vale per la fotocamera multi-obiettivo; con un obiettivo singolo non
    /// c'è nulla da bloccare.
    func setLensLocked(_ locked: Bool) {
        // Su un device che non lo supporta l'impostazione solleva un'eccezione.
        guard let device, device.primaryConstituentDeviceSwitchingBehavior != .unsupported,
              (try? device.lockForConfiguration()) != nil else { return }
        device.setPrimaryConstituentDeviceSwitchingBehavior(locked ? .locked : .auto, restrictedSwitchingBehaviorConditions: [])
        device.unlockForConfiguration()
        // Il registratore di sistema, in ripresa, altrimenti applica il proprio comportamento.
        if session.outputs.contains(movieOutput) {
            movieOutput.isPrimaryConstituentDeviceSwitchingBehaviorForRecordingEnabled = !locked
        }
    }

    /// Solo `sessionQueue`.
    func turnTorchOff() {
        guard let device, device.hasTorch, device.torchMode == .on, (try? device.lockForConfiguration()) != nil else { return }
        device.torchMode = .off
        device.unlockForConfiguration()
    }
}
