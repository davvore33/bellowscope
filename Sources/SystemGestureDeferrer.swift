import SwiftUI
import UIKit

/// Chiede a iOS di ignorare i gesti di bordo (es. swipe per cambiare app), che il cursore
/// di AssistiveTouch generato da un accessorio esterno sembra innescare quando sfiora un bordo schermo.
private final class GestureDeferringViewController: UIViewController {
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }

    override func viewDidLoad() {
        super.viewDidLoad()
        // Il sistema può "dimenticare" la preferenza di deferral (es. dopo lo sblocco schermo):
        // va ridichiarata ogni volta che l'app torna attiva.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(refreshDeferral),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
    }

    @objc private func refreshDeferral() {
        setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
    }
}

struct SystemGestureDeferrer: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        let vc = GestureDeferringViewController()
        vc.view.backgroundColor = .clear
        vc.view.isUserInteractionEnabled = false
        return vc
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        uiViewController.setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
    }
}
