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
        // Il monitor tiene il microfono collegato anche in anteprima, col nuovo registratore.
        let monitoring = wantsAudioMonitor && session.outputs.contains(recorder.videoOutput)
        let needed = !isAudioSuspended && (sessionMode == .video ? isRecordingRequested || monitoring : wantsLivePhotoAudio && photoOutput.isLivePhotoCaptureEnabled)
        // In registrazione non si tocca la sessione.
        guard !isCapturingMovie else { return }
        // Ingresso scelto a mano: solo in Video col nuovo registratore, tutto il resto resta com'era.
        var manual = needed && sessionMode == .video && sessionAudioInputPreference != .automatic
            && session.outputs.contains(recorder.videoOutput)
        // La sessione audio si configura prima di collegare il microfono.
        if manual {
            session.automaticallyConfiguresApplicationAudioSession = false
            manual = configureManualAudioSession()
        }
        if !manual { leaveManualAudioSession() }
        // Aprire e chiudere una configurazione costa circa 0,2 s anche se non cambia nulla: a ogni
        // cambio di modo si sentiva. Con l'ingresso scelto a mano si riconfigura sempre.
        var mixingChanges = false
        if #available(iOS 18.0, *) {
            // Conta solo col microfono collegato: senza, a ogni cambio di modo costava una riconfigurazione.
            mixingChanges = needed && session.configuresApplicationAudioSessionToMixWithOthers != (sessionMode == .photo)
        }
        guard needed != (audioInput != nil) || mixingChanges || sessionAudioInputPreference != .automatic else {
            if let audioInput { configureMicrophone(audioInput) }
            publishAudioInputInfo()
            return
        }
        session.beginConfiguration()
        if #available(iOS 18.0, *) {
            session.configuresApplicationAudioSessionToMixWithOthers = sessionMode == .photo
        }
        if needed, audioInput == nil, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
           let mic = AVCaptureDevice.default(for: .audio), let input = try? AVCaptureDeviceInput(device: mic), session.canAddInput(input) {
            session.addInput(input)
            audioInput = input
            Task { @MainActor in self.isMicrophoneAttached = true }
        } else if !needed, let input = audioInput {
            session.removeInput(input)
            audioInput = nil
            clearAudioMeter()
        }
        session.commitConfiguration()
        if let audioInput { configureMicrophone(audioInput) }
        publishAudioInputInfo()
    }

    /// Solo `sessionQueue`. `false` se non riesce: si torna alla configurazione automatica.
    private func configureManualAudioSession() -> Bool {
        let audio = AVAudioSession.sharedInstance()
        var options: AVAudioSession.CategoryOptions = [.allowBluetoothHFP]
        var mode = AVAudioSession.Mode.videoRecording
        if #available(iOS 26.0, *), sessionAudioInputPreference == .external {
            // L'alta qualità Bluetooth vale solo con la modalità predefinita.
            options.insert(.bluetoothHighQualityRecording)
            mode = .default
        }
        do {
            try audio.setCategory(.playAndRecord, mode: mode, options: options)
            try audio.setActive(true)
            isAudioSessionManual = true
            let port = sessionAudioInputPreference.choose(from: audio.availableInputs ?? []) { $0.portType == .builtInMic }
            try audio.setPreferredInput(port)
            return true
        } catch {
            Task { @MainActor in EventLog.shared.add("Audio", "ingresso non impostato: \(error.localizedDescription)") }
            isAudioSessionManual = true
            return false
        }
    }

    /// Solo `sessionQueue`. Annulla la scelta manuale: il microfono si stacca, così la fotocamera
    /// riconfigura la sessione audio quando lo ricollega.
    func leaveManualAudioSession() {
        session.automaticallyConfiguresApplicationAudioSession = true
        guard isAudioSessionManual else { return }
        isAudioSessionManual = false
        let audio = AVAudioSession.sharedInstance()
        try? audio.setPreferredInput(nil)
        if let input = audioInput {
            session.beginConfiguration()
            session.removeInput(input)
            session.commitConfiguration()
            audioInput = nil
            clearAudioMeter()
        }
        // La musica di altre app può ripartire.
        try? audio.setActive(false, options: .notifyOthersOnDeactivation)
    }

    func setAudioInputPreference(_ preference: AudioInputPreference) {
        Task { @MainActor in self.audioInputPreference = preference }
        sessionQueue.async {
            self.sessionAudioInputPreference = preference
            self.updateAudioInput()
        }
    }

    /// Solo `sessionQueue`.
    private func publishAudioInputInfo() {
        let attached = audioInput != nil
        Task { @MainActor in
            self.audioInputInfo = attached ? AudioInputInfo.current : nil
            if attached, self.audioChannelCount > 0 { self.audioRoute = Self.describeAudioRoute(channels: self.audioChannelCount) }
        }
    }

    /// Stereo e riduzione del vento (iOS 18, solo microfono interno). In Foto restano i default.
    private func configureMicrophone(_ input: AVCaptureDeviceInput) {
        guard #available(iOS 18.0, *) else { return }
        // Solo col nuovo registratore: con l'altro l'audio resta come è sempre stato.
        let stereo = sessionMode == .video && sessionAudioStereo && session.outputs.contains(recorder.videoOutput)
            && input.isMultichannelAudioModeSupported(.stereo)
        input.multichannelAudioMode = stereo ? .stereo : .none
        if input.isWindNoiseRemovalSupported {
            input.isWindNoiseRemovalEnabled = stereo && sessionWindReduction
        }
    }

    private func clearAudioMeter() {
        Task { @MainActor in
            self.isMicrophoneAttached = false
            self.audioInputInfo = nil
            self.audioMeter.update([], now: 0)
            self.audioMeter.updateSpectrum([])
        }
    }

    func setSpectrumEnabled(_ enabled: Bool) {
        Task { @MainActor in
            self.isSpectrumEnabled = enabled
            if !enabled { self.audioMeter.updateSpectrum([]) }
        }
        recorder.setSpectrumEnabled(enabled)
    }

    func setAudioMonitor(_ enabled: Bool) {
        Task { @MainActor in self.audioMonitor = enabled }
        sessionQueue.async {
            self.wantsAudioMonitor = enabled
            if enabled { self.isAudioSuspended = false }
            self.updateAudioInput()
        }
    }

    func setAudioStereo(_ stereo: Bool) {
        Task { @MainActor in self.audioStereo = stereo }
        sessionQueue.async {
            self.sessionAudioStereo = stereo
            self.updateAudioInput()
        }
    }

    func setWindReduction(_ enabled: Bool) {
        Task { @MainActor in self.windReduction = enabled }
        sessionQueue.async {
            self.sessionWindReduction = enabled
            self.updateAudioInput()
        }
    }

    func observeAudioLevels() {
        recorder.onSpectrum = { [weak self] bands in
            Task { @MainActor in
                guard let self, self.isSpectrumEnabled, self.isMicrophoneAttached else { return }
                self.audioMeter.updateSpectrum(bands)
            }
        }
        recorder.onLevels = { [weak self] levels in
            Task { @MainActor in
                guard let self, self.isMicrophoneAttached else { return }
                self.audioMeter.update(levels, now: ProcessInfo.processInfo.systemUptime)
                if self.audioChannelCount != levels.count {
                    self.audioChannelCount = levels.count
                    self.audioRoute = Self.describeAudioRoute(channels: levels.count)
                }
            }
        }
    }

    static func describeAudioRoute(channels: Int) -> String {
        let session = AVAudioSession.sharedInstance()
        let port = session.currentRoute.inputs.first
        let source = port?.selectedDataSource
        let orientations = ["nessuno", "verticale", "capovolto", "orizzontale destro", "orizzontale sinistro"]
        let orientation = orientations.indices.contains(session.inputOrientation.rawValue)
            ? orientations[session.inputOrientation.rawValue] : "?"
        return [
            "\(channels) canali", port?.portName, source?.dataSourceName, source?.selectedPolarPattern?.rawValue,
            "orientamento \(orientation)",
        ].compactMap { $0 }.joined(separator: " · ")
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
            // Cuffie o microfoni collegati e scollegati: si riapplica la scelta (non in ripresa, dove
            // `updateAudioInput` non tocca la sessione) e si aggiorna il nome mostrato.
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil) { [weak self] note in
                guard let self else { return }
                let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                let reason = raw.flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
                self.sessionQueue.async {
                    if reason == .newDeviceAvailable || reason == .oldDeviceUnavailable {
                        self.updateAudioInput()
                    }
                    // Anche in ripresa, dove la sessione non si tocca ma il microfono può cambiare.
                    self.publishAudioInputInfo()
                }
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
            // Il monitor si spegne: per riaverlo lo si riaccende.
            self.wantsAudioMonitor = false
            Task { @MainActor in self.audioMonitor = false }
            self.clearAudioMeter()
            // La registrazione in corso la chiude il sistema: il microfono si stacca comunque.
            if self.movieOutput.isRecording { self.movieOutput.stopRecording() }
            self.recorder.stop(drain: false)
            if let input = self.audioInput {
                self.session.beginConfiguration()
                self.session.removeInput(input)
                self.session.commitConfiguration()
                self.audioInput = nil
            }
            self.leaveManualAudioSession()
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
