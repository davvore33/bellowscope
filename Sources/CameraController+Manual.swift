import AVFoundation

/// Fuoco e bilanciamento del bianco manuali.
///
/// Le fotocamere virtuali multi-obiettivo in genere non accettano una posizione lente o guadagni WB
/// personalizzati: in quel caso si passa all'obiettivo fisico che copre lo zoom corrente, e si torna
/// al device virtuale quando tutto è di nuovo automatico. Tutto quanto sotto il segno "sessionQueue"
/// va chiamato solo da lì.
extension CameraController {
    func setManualFocus(_ lensPosition: Float) {
        sessionQueue.async {
            self.manualLensPosition = min(max(lensPosition, 0), 1)
            self.applyManualSettings()
        }
    }

    func setAutoFocus() {
        sessionQueue.async {
            self.manualLensPosition = nil
            self.applyManualSettings()
        }
    }

    /// `kelvin` conta solo per il preset `.kelvin`; gli altri hanno la loro temperatura.
    func setWhiteBalance(_ preset: WhiteBalancePreset, kelvin: Float? = nil) {
        sessionQueue.async {
            self.wbPreset = preset
            if let temperature = preset.temperature {
                self.wbKelvin = temperature
                self.wbTint = 0
            } else if let kelvin {
                self.wbKelvin = kelvin
            }
            self.persistWhiteBalance()
            self.applyManualSettings()
        }
    }

    func setWhiteBalanceTint(_ tint: Float) {
        sessionQueue.async {
            self.wbPreset = .kelvin
            self.wbTint = tint
            self.persistWhiteBalance()
            self.applyManualSettings()
        }
    }

    /// Legge i guadagni "gray world" dalla scena inquadrata e li converte in temperatura/tinta.
    func measureGrayWorldWhiteBalance() {
        sessionQueue.async {
            guard let device = self.device else { return }
            let gains = self.clamped(device.grayWorldDeviceWhiteBalanceGains, for: device)
            let values = device.temperatureAndTintValues(for: gains)
            self.wbPreset = .kelvin
            self.wbKelvin = min(max(values.temperature, 2500), 10000)
            self.wbTint = min(max(values.tint, -50), 50)
            self.persistWhiteBalance()
            self.applyManualSettings()
        }
    }

    // MARK: - sessionQueue

    /// Device da usare per uno zoom "display": quello virtuale finché può fare da solo ciò che è
    /// richiesto, altrimenti l'obiettivo fisico corrispondente.
    func deviceForZoom(_ zoom: CGFloat) -> AVCaptureDevice? {
        guard let virtualDevice else { return device }
        let needsFocus = manualLensPosition != nil && !virtualDevice.isLockingFocusWithCustomLensPositionSupported
        let needsWhiteBalance = wbPreset != .auto && !virtualDevice.isLockingWhiteBalanceWithCustomDeviceGainsSupported
        let needsExposure = sessionExposureProgram != .program && !virtualDevice.isExposureModeSupported(.custom)
        guard needsFocus || needsWhiteBalance || needsExposure else { return virtualDevice }
        return physicalLens(forZoom: zoom)?.device ?? virtualDevice
    }

    /// `base` è il fattore che converte lo zoom "display" nel `videoZoomFactor` di quel device.
    func physicalLens(forZoom zoom: CGFloat) -> (device: AVCaptureDevice, base: CGFloat)? {
        guard let virtualDevice else { return nil }
        let lenses = virtualDevice.constituentDevices
        guard !lenses.isEmpty else { return (virtualDevice, 1.0) }
        let switchOvers = virtualDevice.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat($0.doubleValue) }
        let starts = ZoomMath.lensStarts(switchOvers: switchOvers, base: virtualZoomBase)
        let index = min(ZoomMath.lensIndex(forDisplayZoom: zoom, starts: starts), lenses.count - 1)
        return (lenses[index], 1 / starts[index])
    }

    func applyManualSettings() {
        guard let current = device, let target = deviceForZoom(requestedZoom) else { return }
        // Cambiare input interrompe la registrazione: in quel caso si resta sul device attuale.
        if target != current, !movieOutput.isRecording {
            install(target, position: current.position, zoom: requestedZoom)
            return
        }
        configureFocusAndWhiteBalance(on: current)
        publishManualState(for: current)
    }

    func configureFocusAndWhiteBalance(on device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
        } catch {
            return
        }
        defer { device.unlockForConfiguration() }

        if let manualLensPosition {
            if device.isLockingFocusWithCustomLensPositionSupported {
                device.setFocusModeLocked(lensPosition: manualLensPosition, completionHandler: nil)
            }
        } else if let mode = autoFocusMode.deviceModeToApply(current: device.focusMode), device.isFocusModeSupported(mode) {
            // Il punto dell'ultimo tocco in AF-S non deve restare al passaggio in continuo.
            if mode == .continuousAutoFocus, device.isFocusPointOfInterestSupported {
                device.focusPointOfInterest = CGPoint(x: 0.5, y: 0.5)
            }
            device.focusMode = mode
        }

        if wbPreset == .auto {
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }
        } else if device.isLockingWhiteBalanceWithCustomDeviceGainsSupported {
            let values = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: wbKelvin, tint: wbTint)
            let gains = clamped(device.deviceWhiteBalanceGains(for: values), for: device)
            device.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
        }
    }

    /// Guadagni fuori da 1...max fanno lanciare un'eccezione ad AVFoundation.
    private func clamped(_ gains: AVCaptureDevice.WhiteBalanceGains, for device: AVCaptureDevice) -> AVCaptureDevice.WhiteBalanceGains {
        var result = gains
        let limit = device.maxWhiteBalanceGain
        result.redGain = min(max(gains.redGain, 1), limit)
        result.greenGain = min(max(gains.greenGain, 1), limit)
        result.blueGain = min(max(gains.blueGain, 1), limit)
        return result
    }

    func publishManualState(for device: AVCaptureDevice) {
        let lens = physicalLens(forZoom: requestedZoom)?.device ?? device
        let focusSupported = lens.isLockingFocusWithCustomLensPositionSupported
        let wbSupported = lens.isLockingWhiteBalanceWithCustomDeviceGainsSupported
        let lensPosition = manualLensPosition ?? device.lensPosition
        let focusMode = manualLensPosition != nil ? FocusMode.manual : autoFocusMode
        let autoFocusSupported = device.isFocusPointOfInterestSupported
        let exposureSupported = lens.isExposureModeSupported(.custom)
        let exposureNeedsSwap = device == virtualDevice && virtualDevice?.isExposureModeSupported(.custom) == false
        let preset = wbPreset
        let kelvin = wbKelvin
        let tint = wbTint
        // Entrare in manuale dal device virtuale richiede un cambio di input, vietato in registrazione.
        let canSwap = device != virtualDevice
        let focusNeedsSwap = !canSwap && virtualDevice?.isLockingFocusWithCustomLensPositionSupported == false
        let wbNeedsSwap = !canSwap && virtualDevice?.isLockingWhiteBalanceWithCustomDeviceGainsSupported == false
        Task { @MainActor in
            self.isManualFocusSupported = focusSupported
            self.isManualExposureSupported = exposureSupported
            self.exposureNeedsLensSwap = exposureNeedsSwap
            self.isManualWhiteBalanceSupported = wbSupported
            self.lensPosition = lensPosition
            self.focusMode = focusMode
            self.isAutoFocusSupported = autoFocusSupported
            self.whiteBalancePreset = preset
            self.whiteBalanceKelvin = kelvin
            self.whiteBalanceTint = tint
            self.focusNeedsLensSwap = focusNeedsSwap
            self.whiteBalanceNeedsLensSwap = wbNeedsSwap
        }
    }

    private func persistWhiteBalance() {
        let d = UserDefaults.standard
        d.set(wbPreset.rawValue, forKey: "whiteBalancePreset")
        d.set(wbKelvin, forKey: "whiteBalanceKelvin")
        d.set(wbTint, forKey: "whiteBalanceTint")
    }

    func loadWhiteBalance() {
        let d = UserDefaults.standard
        guard let raw = d.string(forKey: "whiteBalancePreset"), let preset = WhiteBalancePreset(rawValue: raw) else { return }
        wbPreset = preset
        wbKelvin = d.float(forKey: "whiteBalanceKelvin")
        wbTint = d.float(forKey: "whiteBalanceTint")
    }
}
