import GameController

/// Scatto via pulsanti GCMouse. Non sappiamo ancora se il Front Button arrivi qui (è il test
/// aperto, U-020/EXP-006): ogni pulsante è agganciato e loggato per nome, così se il Front
/// Button genera un evento lo si riconosce subito dal log invece di scoprirlo solo a posteriori.
@MainActor
final class ShutterInputController: ObservableObject {
    var onTrigger: (() -> Void)?

    func start() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: .GCMouseDidConnect, object: nil, queue: .main) { [weak self] n in
            guard let m = n.object as? GCMouse else { return }
            MainActor.assumeIsolated { self?.attach(m) }
        }
        nc.addObserver(forName: .GCMouseDidDisconnect, object: nil, queue: .main) { n in
            guard let m = n.object as? GCMouse else { return }
            MainActor.assumeIsolated { EventLog.shared.add("Shutter", "GCMouse disconnesso: vendor=\(m.vendorName ?? "?")") }
        }
        GCMouse.mice().forEach { attach($0) }
    }

    private func attach(_ mouse: GCMouse) {
        guard let mi = mouse.mouseInput else { return }
        mi.leftButton.pressedChangedHandler = { [weak self] _, _, pressed in
            MainActor.assumeIsolated { self?.handle("leftButton", pressed) }
        }
        mi.rightButton?.pressedChangedHandler = { [weak self] _, _, pressed in
            MainActor.assumeIsolated { self?.handle("rightButton", pressed) }
        }
        mi.middleButton?.pressedChangedHandler = { [weak self] _, _, pressed in
            MainActor.assumeIsolated { self?.handle("middleButton", pressed) }
        }
        for (i, b) in (mi.auxiliaryButtons ?? []).enumerated() {
            b.pressedChangedHandler = { [weak self] _, _, pressed in
                MainActor.assumeIsolated { self?.handle("aux\(i)", pressed) }
            }
        }
    }

    private func handle(_ name: String, _ pressed: Bool) {
        EventLog.shared.add("Shutter", "\(name) pressed=\(pressed)")
        if pressed { onTrigger?() }
    }
}
