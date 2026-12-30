import AVFoundation

/// Il microfono entra in sessione solo quando serve, perché collegarlo ferma la musica di altre
/// app: in Video dall'avvio alla fine della registrazione (la musica va in pausa), in Foto con
/// Live Photo accesa (da iOS 18 si registra insieme alla musica).
///
/// Se un'altra app si riprende l'audio, iOS interrompe tutta la sessione: si stacca il microfono
/// perché l'anteprima riparta, e lo si ricollega all'inizio della registrazione successiva.
extension CameraController {
    /// Solo `sessionQueue`.
    func updateAudioInput() {
        let needed = !isAudioSuspended && (sessionMode == .video ? isRecordingRequested : wantsLivePhotoAudio && photoOutput.isLivePhotoCaptureEnabled)
        // In registrazione non si tocca la sessione.
        guard !isCapturingMovie else { return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if #available(iOS 18.0, *) {
            session.configuresApplicationAudioSessionToMixWithOthers = sessionMode == .photo
        }
        if needed, audioInput == nil, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
           let mic = AVCaptureDevice.default(for: .audio), let input = try? AVCaptureDeviceInput(device: mic), session.canAddInput(input) {
            session.addInput(input)
            audioInput = input
        } else if !needed, let input = audioInput {
            session.removeInput(input)
            audioInput = nil
        }
    }

    /// Ricollega il microfono dopo una sospensione. Solo `sessionQueue`.
    func resumeAudio() {
        guard isAudioSuspended else { return }
        isAudioSuspended = false
        updateAudioInput()
    }

    func observeSessionInterruptions() {
        let center = NotificationCenter.default
        sessionObserverTokens = [
            center.addObserver(forName: .AVCaptureSessionWasInterrupted, object: session, queue: nil) { [weak self] note in
                let raw = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int
                self?.sessionWasInterrupted(raw.flatMap(AVCaptureSession.InterruptionReason.init(rawValue:)))
            },
            center.addObserver(forName: .AVCaptureSessionInterruptionEnded, object: session, queue: nil) { [weak self] _ in
                Task { @MainActor in self?.isSessionInterrupted = false }
            },
            center.addObserver(forName: .AVCaptureSessionRuntimeError, object: session, queue: nil) { [weak self] note in
                let error = note.userInfo?[AVCaptureSessionErrorKey] as? Error
                Task { @MainActor in EventLog.shared.add("Camera", "errore sessione: \(error?.localizedDescription ?? "?")") }
                // La ripresa del nuovo registratore si chiude con quello che ha.
                self?.recorder.stop(drain: false)
                self?.restartSession()
            },
        ]
    }

    private func sessionWasInterrupted(_ reason: AVCaptureSession.InterruptionReason?) {
        Task { @MainActor in EventLog.shared.add("Camera", "sessione interrotta, motivo \(reason?.rawValue ?? -1)") }
        guard reason == .audioDeviceInUseByAnotherClient else {
            // Il nuovo registratore non si ferma da sé quando la sessione si interrompe.
            recorder.stop(drain: false)
            Task { @MainActor in self.isSessionInterrupted = true }
            return
        }
        sessionQueue.async {
            self.isAudioSuspended = true
            // La registrazione in corso la chiude il sistema: il microfono si stacca comunque.
            if self.movieOutput.isRecording { self.movieOutput.stopRecording() }
            self.recorder.stop(drain: false)
            if let input = self.audioInput {
                self.session.beginConfiguration()
                self.session.removeInput(input)
                self.session.commitConfiguration()
                self.audioInput = nil
            }
            self.restartSession()
        }
    }

    /// Anche dal tocco sull'avviso "Fotocamera in pausa".
    func restartSession() {
        sessionQueue.async {
            guard self.device != nil else { return }
            if !self.session.isRunning { self.session.startRunning() }
            let isRunning = self.session.isRunning && !self.session.isInterrupted
            Task { @MainActor in self.isSessionInterrupted = !isRunning }
        }
    }
}
