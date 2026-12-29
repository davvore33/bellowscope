import CoreMotion

/// Livella a bolla per inquadrare dritto, come l'omonima funzione dell'app Fotocamere di sistema.
/// Usa il vettore di gravità (non `attitude.roll`, pensato per un dispositivo appoggiato piatto)
/// per calcolare l'inclinazione col telefono in piedi, in qualunque orientamento.
@MainActor
final class LevelController: ObservableObject {
    @Published var angleDegrees: Double = 0
    @Published var isLevel = false

    private let motionManager = CMMotionManager()
    private let levelThreshold = 1.0

    func start() {
        guard motionManager.isDeviceMotionAvailable, !motionManager.isDeviceMotionActive else { return }
        motionManager.deviceMotionUpdateInterval = 1.0 / 20.0
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let gravity = motion.gravity
            let angle = atan2(gravity.x, -gravity.y) * 180 / .pi
            self.angleDegrees = angle
            self.isLevel = abs(Self.deviation(fromLevel: angle)) < self.levelThreshold
        }
    }

    /// Scarto dall'orientamento dritto più vicino (verticale o orizzontale).
    nonisolated static func deviation(fromLevel angle: Double) -> Double {
        angle - 90 * (angle / 90).rounded()
    }

    func stop() {
        motionManager.stopDeviceMotionUpdates()
    }
}
