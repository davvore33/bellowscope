import SwiftUI

/// Linea orizzontale che resta visivamente livellata rispetto alla gravità reale, come la livella
/// dell'app Fotocamere di sistema: diventa gialla quando l'inquadratura è dritta.
struct LevelOverlayView: View {
    let angleDegrees: Double
    let isLevel: Bool

    var body: some View {
        Rectangle()
            .fill(isLevel ? .yellow : .white.opacity(0.8))
            .frame(width: 90, height: 1.5)
            .rotationEffect(.degrees(-angleDegrees))
            .animation(.easeOut(duration: 0.1), value: angleDegrees)
            .allowsHitTesting(false)
    }
}
