import AVFoundation

/// Esposizione: modi P/S/M, misurazione, blocco AE e compensazione EV.
///
/// La misurazione è sempre continua (salvo blocco AE): in Ampia su tutta la scena, in Zona sul
/// riquadro condiviso con il fuoco. Il tocco non blocca più l'esposizione, sposta solo il riquadro.
/// iOS non ha la priorità di tempi: in S l'app usa l'esposizione manuale e regola gli ISO
/// seguendo l'esposimetro (`exposureTargetOffset`).
///
/// Con tempi lunghi il sensore darebbe un fotogramma al secondo e ogni modifica arriverebbe con
/// secondi di ritardo: l'anteprima non scende sotto `previewShutterLimit` e compensa con gli ISO,
/// il tempo vero si applica solo allo scatto (`applyCaptureExposure`).
extension CameraController {
    /// Riapplica lo stato dell'esposizione al device. Chiamabile da qualsiasi thread: legge stato
    /// e anteprima sul main, poi configura il device su `sessionQueue`.
    func applyExposure() {
        DispatchQueue.main.async {
            let isZone = self.meteringMode == .zone
            let point = isZone ? self.focusZonePoint : CGPoint(x: 0.5, y: 0.5)
            let rect = isZone ? self.zoneDeviceRect() : nil
            let settings = ExposureSettings(
                program: self.exposureProgram, shutter: self.shutterSeconds, iso: self.manualISO,
                locked: self.isExposureLocked, bias: self.exposureBias,
                maxShutter: self.mode == .video ? 1 / Double(self.videoFrameRate) : .infinity
            )
            self.sessionQueue.async {
                self.configureExposure(point: point, rect: rect, settings: settings)
            }
        }
    }

    /// Cambio di modo, come la ghiera PSM. Passando in S o M si parte da tempo e ISO attuali,
    /// per non avere salti di luminosità.
    func setExposureProgram(_ program: ExposureProgram, shutter: Double? = nil) {
        sessionQueue.async {
            let current = self.device.map { (CMTimeGetSeconds($0.exposureDuration), $0.iso) }
            let wasAutomatic = self.sessionExposureProgram == .program
            self.sessionExposureProgram = program
            // Può richiedere il passaggio all'obiettivo fisico (o il ritorno a quello virtuale).
            self.applyManualSettings()
            Task { @MainActor in
                if program != .program {
                    self.isExposureLocked = false
                    if wasAutomatic, let (seconds, iso) = current {
                        self.shutterSeconds = ExposureMath.nearest(seconds, in: ExposureMath.shutterStops)
                        self.manualISO = ExposureMath.nearest(iso, in: ExposureMath.isoStops)
                    }
                }
                if let shutter { self.shutterSeconds = shutter }
                self.exposureProgram = program
            }
        }
    }

    /// Otturatore a 180°: tempo pari a metà del fotogramma. Da P si passa in S.
    func apply180DegreeShutter() {
        let shutter = ExposureMath.halfFrameShutter(fps: videoFrameRate, stops: availableShutterStops)
        setExposureProgram(exposureProgram == .program ? .shutter : exposureProgram, shutter: shutter)
    }

    /// Solo `sessionQueue`: l'esposimetro si è mosso. In S insegue il valore corretto con gli ISO.
    func meterChanged(_ offset: Float, on device: AVCaptureDevice) {
        guard sessionExposureProgram != .program, !isExposingLong, device == self.device,
              let settings = sessionExposureSettings else { return }
        // In M l'esposimetro deve riferirsi allo scatto, non all'anteprima (che a ISO massimi
        // può restare più scura).
        let shot = sessionExposureProgram == .manual
            ? offset + ExposureMath.stopsBetween(shutter: settings.shutter, iso: settings.iso,
                                                 previewShutter: CMTimeGetSeconds(device.exposureDuration), previewISO: device.iso)
            : offset
        if abs(shot - publishedMeterOffset) >= 0.1 {
            publishedMeterOffset = shot
            Task { @MainActor in self.meterOffset = shot }
        }
        guard sessionExposureProgram == .shutter, !isAdjustingISO, device.exposureMode == .custom else { return }
        let format = device.activeFormat
        // Sotto questo valore lo scatto richiederebbe meno ISO del minimo.
        let ratio = Float(max(settings.shutter / CMTimeGetSeconds(device.exposureDuration), 1))
        let lowest = min(format.minISO * ratio, format.maxISO)
        let iso = ExposureMath.autoISO(current: device.iso, offset: offset, range: lowest...format.maxISO)
        let shotISO = autoShotISO(on: device, previewISO: iso, offset: offset, shutter: settings.shutter)
        Task { @MainActor in self.liveISO = shotISO }
        guard abs(iso - device.iso) / device.iso > 0.02, (try? device.lockForConfiguration()) != nil else { return }
        isAdjustingISO = true
        device.setExposureModeCustom(duration: AVCaptureDevice.currentExposureDuration, iso: iso) { [weak self] _ in
            self?.sessionQueue.async { self?.isAdjustingISO = false }
        }
        device.unlockForConfiguration()
    }

    /// Gli ISO dello scatto in S, ricavati da quelli dell'anteprima.
    private func autoShotISO(on device: AVCaptureDevice, previewISO: Float, offset: Float, shutter: Double) -> Float {
        let format = device.activeFormat
        return ExposureMath.shotISO(previewISO: previewISO, previewShutter: CMTimeGetSeconds(device.exposureDuration),
                                    shutter: shutter, offset: offset, range: format.minISO...format.maxISO)
    }

    /// Solo `sessionQueue`. `true` se lo scatto ha un tempo più lungo di quello dell'anteprima.
    var needsLongExposureCapture: Bool {
        sessionExposureProgram != .program && (sessionExposureSettings.map { $0.shutter > ExposureMath.previewShutterLimit && $0.maxShutter == .infinity } ?? false)
    }

    /// Solo `sessionQueue`: porta il device a tempo e ISO dello scatto, poi chiama `completion`.
    /// Fino a `endLongExposure` l'anteprima e l'esposimetro non toccano più nulla.
    func applyCaptureExposure(completion: @escaping () -> Void) {
        guard let device, let settings = sessionExposureSettings, (try? device.lockForConfiguration()) != nil else {
            completion()
            return
        }
        defer { device.unlockForConfiguration() }
        let format = device.activeFormat
        let iso = settings.program == .shutter
            ? autoShotISO(on: device, previewISO: device.iso, offset: device.exposureTargetOffset, shutter: settings.shutter)
            : min(max(settings.iso, format.minISO), format.maxISO)
        isExposingLong = true
        Task { @MainActor in self.isExposing = true }
        device.setExposureModeCustom(duration: clampedDuration(settings.shutter, for: format), iso: iso) { [weak self] _ in
            self?.sessionQueue.async { completion() }
        }
    }

    /// Solo `sessionQueue`: torna all'anteprima veloce dopo lo scatto.
    func endLongExposure() {
        guard isExposingLong else { return }
        isExposingLong = false
        Task { @MainActor in self.isExposing = false }
        applyExposure()
    }

    private func clampedDuration(_ seconds: Double, for format: AVCaptureDevice.Format) -> CMTime {
        let duration = CMTime(seconds: seconds, preferredTimescale: 1_000_000)
        return CMTimeMaximum(format.minExposureDuration, CMTimeMinimum(duration, format.maxExposureDuration))
    }

    /// Il riquadro visibile in coordinate del device; `nil` finché l'anteprima non è collegata.
    /// Solo main thread.
    private func zoneDeviceRect() -> CGRect? {
        guard let layer = previewLayer, layer.connection != nil else { return nil }
        let center = layer.layerPointConverted(fromCaptureDevicePoint: focusZonePoint)
        let side = FocusZoneReticleView.boxSide
        let frame = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
        return layer.metadataOutputRectConverted(fromLayerRect: frame)
    }

    /// Solo `sessionQueue`.
    private func configureExposure(point: CGPoint, rect: CGRect?, settings: ExposureSettings) {
        sessionExposureSettings = settings
        // Durante uno scatto lungo si aspetta `endLongExposure`, che riapplica tutto.
        guard let device, !isExposingLong else { return }
        do {
            try device.lockForConfiguration()
        } catch {
            return
        }
        defer { device.unlockForConfiguration() }

        device.setExposureTargetBias(min(max(settings.bias, device.minExposureTargetBias), device.maxExposureTargetBias), completionHandler: nil)

        // Con il blocco AE il riquadro si può spostare senza che l'esposizione cambi.
        if settings.program == .program, settings.locked {
            if device.isExposureModeSupported(.locked) { device.exposureMode = .locked }
            return
        }
        // Il punto va impostato per primo: riporta il rettangolo alla dimensione di default.
        if device.isExposurePointOfInterestSupported {
            device.exposurePointOfInterest = point
        }
        if #available(iOS 26.0, *), let rect, device.isExposureRectOfInterestSupported,
           let fitted = ExposureMath.fit(rect, minSize: device.minExposureRectOfInterestSize) {
            device.exposureRectOfInterest = fitted
        }
        publishExposureRange(of: device, maxShutter: settings.maxShutter)
        if settings.program != .program, device.isExposureModeSupported(.custom) {
            setCustomExposure(on: device, settings: settings)
        } else if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }
    }

    /// Con il device già bloccato. Valori fuori dai limiti del formato lanciano un'eccezione.
    private func setCustomExposure(on device: AVCaptureDevice, settings: ExposureSettings) {
        let format = device.activeFormat
        // In video un tempo più lungo del fotogramma abbasserebbe gli fps.
        let shot = min(settings.shutter, settings.maxShutter)
        let duration = clampedDuration(min(shot, ExposureMath.previewShutterLimit), for: format)
        let preview = CMTimeGetSeconds(duration)
        // In S gli ISO li decide l'esposimetro: si riparte da quelli che il device ha adesso.
        let wanted = settings.program == .shutter ? device.iso : settings.iso * Float(max(shot / preview, 1))
        let iso = min(max(wanted, format.minISO), format.maxISO)
        device.setExposureModeCustom(duration: duration, iso: iso, completionHandler: nil)
        let shown = settings.program == .shutter
            ? ExposureMath.shotISO(previewISO: iso, previewShutter: preview, shutter: shot, offset: 0, range: format.minISO...format.maxISO)
            : min(max(settings.iso, format.minISO), format.maxISO)
        Task { @MainActor in self.liveISO = shown }
    }

    private func publishExposureRange(of device: AVCaptureDevice, maxShutter: Double) {
        let format = device.activeFormat
        let shortest = CMTimeGetSeconds(format.minExposureDuration)
        let longest = min(CMTimeGetSeconds(format.maxExposureDuration), maxShutter)
        let shutters = ExposureMath.stops(ExposureMath.shutterStops, from: shortest, to: longest)
        let isos = ExposureMath.stops(ExposureMath.isoStops, from: format.minISO, to: format.maxISO)
        Task { @MainActor in
            self.availableShutterStops = shutters
            self.availableISOStops = isos
        }
    }
}

/// Modi di esposizione, come la ghiera di una fotocamera.
enum ExposureProgram: String, CaseIterable {
    case program, shutter, manual

    var label: String {
        switch self {
        case .program: return "P"
        case .shutter: return "S"
        case .manual: return "M"
        }
    }
}

/// Stato letto sul main e passato a `sessionQueue`.
struct ExposureSettings {
    let program: ExposureProgram
    let shutter: Double
    let iso: Float
    let locked: Bool
    let bias: Float
    let maxShutter: Double
}

enum ExposureMath {
    /// Tempi in secondi, a terzi di stop, dal più breve.
    static let shutterStops: [Double] = [8000, 6400, 5000, 4000, 3200, 2500, 2000, 1600, 1250, 1000, 800, 640, 500, 400, 320, 250,
                                         200, 160, 125, 100, 80, 60, 50, 40, 30, 25, 20, 15, 13, 10, 8, 6, 5, 4].map { 1.0 / Double($0) }
        + [0.3, 0.4, 0.5, 0.6, 0.8, 1]
    static let isoStops: [Float] = [25, 32, 40, 50, 64, 80, 100, 125, 160, 200, 250, 320, 400, 500, 640, 800,
                                    1000, 1250, 1600, 2000, 2500, 3200, 4000, 5000, 6400, 8000, 10000, 12800]

    static func stops<T: BinaryFloatingPoint>(_ all: [T], from lower: T, to upper: T) -> [T] {
        // Un filo di margine: i limiti del device non sono numeri tondi.
        all.filter { $0 >= lower * 0.99 && $0 <= upper * 1.01 }
    }

    /// Lo stop più vicino in scala logaritmica, come si contano gli stop.
    static func nearest<T: BinaryFloatingPoint>(_ value: T, in all: [T]) -> T {
        all.min { abs(log2(Double($0) / Double(value))) < abs(log2(Double($1) / Double(value))) } ?? value
    }

    static func shutterLabel(_ seconds: Double) -> String {
        if seconds < 0.29 { return "1/\(Int((1 / seconds).rounded()))" }
        return String(format: "%g s", (seconds * 10).rounded() / 10)
    }

    static func halfFrameShutter(fps: Int, stops: [Double]) -> Double {
        nearest(1.0 / Double(2 * max(fps, 1)), in: stops)
    }

    /// Il tempo più lungo usato per l'anteprima.
    static let previewShutterLimit = 1.0 / 15

    /// ISO che, al tempo `shutter`, danno la luminosità dell'anteprima. Se l'anteprima è già agli
    /// ISO massimi e ancora scura, lo scatto recupera la parte mancante con il tempo più lungo.
    static func shotISO(previewISO: Float, previewShutter: Double, shutter: Double, offset: Float, range: ClosedRange<Float>) -> Float {
        var iso = previewISO * Float(previewShutter / shutter)
        if previewISO >= range.upperBound * 0.99, offset.isFinite, offset < -0.15 {
            iso *= pow(2, -offset)
        }
        return min(max(iso, range.lowerBound), range.upperBound)
    }

    /// Stop di luce in più dello scatto rispetto all'anteprima.
    static func stopsBetween(shutter: Double, iso: Float, previewShutter: Double, previewISO: Float) -> Float {
        let ratio = Float(shutter / previewShutter) * iso / previewISO
        return ratio > 0 && ratio.isFinite ? log2(ratio) : 0
    }

    /// Nuovi ISO per annullare lo scarto dell'esposimetro. Si corregge solo metà per volta, e
    /// sotto 0.15 EV non si tocca nulla, per non oscillare.
    static func autoISO(current: Float, offset: Float, range: ClosedRange<Float>) -> Float {
        guard offset.isFinite, abs(offset) > 0.15 else { return current }
        return min(max(current * pow(2, -offset / 2), range.lowerBound), range.upperBound)
    }

    /// Compensazione offerta in UI, in stop.
    static let biasRange: ClosedRange<Float> = -3...3

    /// Allarga `rect` almeno a `minSize` mantenendone il centro e lo tiene dentro 0...1, come
    /// richiede `exposureRectOfInterest` (che altrimenti lancia un'eccezione).
    static func fit(_ rect: CGRect, minSize: CGSize) -> CGRect? {
        guard !rect.isNull, !rect.isInfinite, rect.width > 0, rect.height > 0 else { return nil }
        let width = min(max(rect.width, minSize.width), 1)
        let height = min(max(rect.height, minSize.height), 1)
        let x = min(max(rect.midX - width / 2, 0), 1 - width)
        let y = min(max(rect.midY - height / 2, 0), 1 - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// Compensazione a terzi di stop, come le ghiere EV.
    static func snap(_ bias: Float) -> Float {
        let snapped = (min(max(bias, biasRange.lowerBound), biasRange.upperBound) * 3).rounded() / 3
        return snapped == 0 ? 0 : snapped
    }
}
