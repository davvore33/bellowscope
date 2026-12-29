import AVFoundation

/// Misurazione dell'esposizione, blocco AE e compensazione EV.
///
/// La misurazione è sempre continua (salvo blocco AE): in Ampia su tutta la scena, in Zona sul
/// riquadro condiviso con il fuoco. Il tocco non blocca più l'esposizione, sposta solo il riquadro.
extension CameraController {
    /// Riapplica lo stato dell'esposizione al device. Chiamabile da qualsiasi thread: legge stato
    /// e anteprima sul main, poi configura il device su `sessionQueue`.
    func applyExposure() {
        DispatchQueue.main.async {
            let isZone = self.meteringMode == .zone
            let point = isZone ? self.focusZonePoint : CGPoint(x: 0.5, y: 0.5)
            let rect = isZone ? self.zoneDeviceRect() : nil
            let locked = self.isExposureLocked
            let bias = self.exposureBias
            self.sessionQueue.async {
                self.configureExposure(point: point, rect: rect, locked: locked, bias: bias)
            }
        }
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
    private func configureExposure(point: CGPoint, rect: CGRect?, locked: Bool, bias: Float) {
        guard let device else { return }
        do {
            try device.lockForConfiguration()
        } catch {
            return
        }
        defer { device.unlockForConfiguration() }

        device.setExposureTargetBias(min(max(bias, device.minExposureTargetBias), device.maxExposureTargetBias), completionHandler: nil)

        // Con il blocco AE il riquadro si può spostare senza che l'esposizione cambi.
        if locked {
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
        if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }
    }
}

enum ExposureMath {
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
