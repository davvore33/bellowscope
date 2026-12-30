import AVFoundation

/// Orientamento di anteprima e scatto. L'interfaccia ruota col telefono, quindi l'anteprima (diretta,
/// LUT e zebra) segue l'orientamento dell'interfaccia; foto e video seguono invece la gravità, così
/// escono dritti anche con il blocco rotazione attivo.
extension CameraController {
    /// Da chiamare sul main thread.
    func attachPreviewLayer(_ layer: AVCaptureVideoPreviewLayer) {
        previewLayer = layer
        if let rotationDevice { trackRotation(of: rotationDevice) }
    }

    /// Da chiamare sul main thread, dopo ogni cambio di input (che ricrea le connessioni).
    func trackRotation(of device: AVCaptureDevice) {
        rotationDevice = device
        guard let previewLayer else { return }
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
        let isFront = device.position == .front
        rotationCoordinator = coordinator
        rotationObservations = [
            coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak self] coordinator, _ in
                let angle = coordinator.videoRotationAngleForHorizonLevelPreview
                DispatchQueue.main.async { self?.applyPreviewRotation(angle, isFront: isFront) }
            },
            coordinator.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.initial, .new]) { [weak self] coordinator, _ in
                let angle = coordinator.videoRotationAngleForHorizonLevelCapture
                self?.sessionQueue.async {
                    self?.captureAngle = angle
                    self?.publishCaptureRotation()
                }
            },
        ]
    }

    private func applyPreviewRotation(_ angle: CGFloat, isFront: Bool) {
        if let connection = previewLayer?.connection, connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
        // Di quanto è ruotata l'interfaccia rispetto al verticale (serve alla livella).
        interfaceRotation = Double(isFront ? 90 - angle : angle - 90)
        sessionQueue.async {
            self.previewAngle = angle
            self.publishCaptureRotation()
            self.applyDataOutputRotation()
        }
    }

    /// Solo su `sessionQueue`: con il blocco rotazione il file può risultare girato di 90° rispetto
    /// all'interfaccia.
    func publishCaptureRotation() {
        let rotated = Int(abs(captureAngle - previewAngle).rounded()) % 180 != 0
        Task { @MainActor in self.isCaptureRotated = rotated }
    }

    /// Solo su `sessionQueue`.
    func applyDataOutputRotation() {
        rotate(frameAnalyzer.output, to: previewAngle)
        rotate(lutRenderer.output, to: previewAngle)
    }

    /// Solo su `sessionQueue`.
    func rotate(_ output: AVCaptureOutput, to angle: CGFloat) {
        guard let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(angle) else { return }
        connection.videoRotationAngle = angle
    }
}
