import GameController

/// Mappa il movimento di un accessorio Bluetooth esterno compatibile (ricevuto come GCMouse,
/// richiede AssistiveTouch attivo) su uno zoom relativo. L'asse riportato da GCMouse varia a
/// seconda dell'accessorio: per robustezza si usa ad ogni evento l'asse (dx o dy) con modulo
/// maggiore, invece di assumerne uno fisso.
@MainActor
final class DialZoomController: ObservableObject {
    var onZoomDelta: ((CGFloat) -> Void)?

    private let sensitivity: CGFloat = 0.02

    func start() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: .GCMouseDidConnect, object: nil, queue: .main) { [weak self] n in
            guard let m = n.object as? GCMouse else { return }
            MainActor.assumeIsolated { self?.attach(m) }
        }
        nc.addObserver(forName: .GCMouseDidDisconnect, object: nil, queue: .main) { n in
            guard let m = n.object as? GCMouse else { return }
            MainActor.assumeIsolated { EventLog.shared.add("Dial", "GCMouse disconnesso: vendor=\(m.vendorName ?? "?")") }
        }
        GCMouse.mice().forEach { attach($0) }
    }

    private func attach(_ mouse: GCMouse) {
        EventLog.shared.add("Dial", "GCMouse connesso: vendor=\(mouse.vendorName ?? "?")")
        mouse.mouseInput?.mouseMovedHandler = { [weak self] _, dx, dy in
            MainActor.assumeIsolated { self?.handleMove(dx: dx, dy: dy) }
        }
    }

    /// Oltre questo modulo, un singolo evento è quasi certamente rumore/un report BLE perso e
    /// ricombinato (osservato: picchi come dx=-88 in mezzo a valori normali ~0.1-4), non una
    /// rotazione reale: va scartato invece di causare un salto di zoom istantaneo.
    private static let maxPlausibleDelta: Float = 6.0

    /// Accesso di default (non `private`) così i test possono chiamarla direttamente.
    func handleMove(dx: Float, dy: Float) {
        EventLog.shared.add("Dial", "move dx=\(dx) dy=\(dy)")
        let delta = abs(dx) >= abs(dy) ? dx : dy
        guard abs(delta) <= Self.maxPlausibleDelta else {
            EventLog.shared.add("Dial", "scartato delta anomalo: \(delta)")
            return
        }
        onZoomDelta?(CGFloat(delta) * sensitivity)
    }
}
