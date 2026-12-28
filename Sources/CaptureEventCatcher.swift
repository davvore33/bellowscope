import AVKit
import SwiftUI
import UIKit

/// Intercetta la pressione fisica del tasto volume (incl. accessori Bluetooth compatibili
/// che la usano per lo scatto) senza toccare il volume di sistema. Richiede iOS 17.2+.
private final class CaptureEventView: UIView {
    var onTrigger: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        let interaction = AVCaptureEventInteraction(
            primary: { [weak self] event in
                if event.phase == .began { self?.onTrigger?() }
            },
            secondary: { [weak self] event in
                if event.phase == .began { self?.onTrigger?() }
            }
        )
        addInteraction(interaction)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not implemented") }
}

struct CaptureEventCatcher: UIViewRepresentable {
    var onTrigger: () -> Void

    func makeUIView(context: Context) -> UIView {
        let view = CaptureEventView()
        view.onTrigger = onTrigger
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        (uiView as? CaptureEventView)?.onTrigger = onTrigger
    }
}
