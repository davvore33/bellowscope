import GameController

/// Mappa il movimento di un accessorio Bluetooth esterno compatibile (ricevuto come GCMouse,
/// richiede AssistiveTouch attivo) su uno zoom relativo. L'asse riportato da GCMouse varia a
/// seconda dell'accessorio: per robustezza si usa ad ogni evento l'asse (dx o dy) con modulo
/// maggiore, invece di assumerne uno fisso.
@MainActor
final class DialZoomController: ObservableObject {
    var onZoomDelta: ((CGFloat) -> Void)?
    /// Chiamato quando un delta troppo ampio per essere la ghiera (vedi `maxPlausibleDelta`)
    /// viene riconosciuto come la macro di mezza pressione dell'accessorio.
    var onHalfPress: (() -> Void)?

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

    /// Oltre questo modulo, un singolo evento non è una rotazione reale della ghiera (osservata
    /// nell'ordine di 0.1-4 per scatto): è la macro di mezza pressione dell'accessorio, che
    /// muove il cursore di decine/centinaia di punti (fino a dx≈92, dy≈160 — vedi
    /// MG01-ReverseEngineering/findings/confirmed.md C-036). Va comunque escluso dallo zoom,
    /// per non causare un salto istantaneo.
    private static let maxPlausibleDelta: Float = 6.0

    /// La macro invia più report ravvicinati per una singola pressione fisica (C-036): senza
    /// debounce, `onHalfPress` scatterebbe più volte per un solo evento reale.
    private static let halfPressDebounce: TimeInterval = 0.5
    private var lastHalfPressFire: Date?

    /// Accesso di default (non `private`) così i test possono chiamarla direttamente.
    func handleMove(dx: Float, dy: Float) {
        EventLog.shared.add("Dial", "move dx=\(dx) dy=\(dy)")
        let delta = abs(dx) >= abs(dy) ? dx : dy
        guard abs(delta) <= Self.maxPlausibleDelta else {
            handleOversizedDelta(delta)
            return
        }
        onZoomDelta?(CGFloat(delta) * sensitivity)
    }

    private func handleOversizedDelta(_ delta: Float) {
        let now = Date()
        if let last = lastHalfPressFire, now.timeIntervalSince(last) < Self.halfPressDebounce {
            EventLog.shared.add("Dial", "delta oversize ignorato (debounce mezza pressione): \(delta)")
            return
        }
        lastHalfPressFire = now
        EventLog.shared.add("Dial", "delta oversize riconosciuto come mezza pressione: \(delta)")
        onHalfPress?()
    }
}
