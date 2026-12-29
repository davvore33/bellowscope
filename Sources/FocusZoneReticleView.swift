import SwiftUI

/// Riquadro persistente dell'area di fuoco "Zona": a differenza del reticolo effimero del tocco
/// (sempre visibile, non sparisce da solo) e si sposta trascinandolo, vedi
/// `ContentView.commitZonePosition`.
struct FocusZoneReticleView: View {
    let isFocusTarget: Bool
    /// Lato del riquadro visibile, usato anche per l'area di misurazione.
    static let boxSide: CGFloat = 64

    /// Verde neon puro (come il mirino delle fotocamere Sony: campionato da un fermo immagine
    /// di riferimento, ~#00FF11), non il verde-giallo tenue di `Color.green`.
    private static let highlighterGreen = Color(red: 0, green: 1.0, blue: 0.07)

    var body: some View {
        ZStack {
            // Area di tocco più larga del riquadro visibile: più facile da afferrare col dito.
            Color.clear
                .frame(width: 88, height: 88)
            RoundedRectangle(cornerRadius: 4)
                .stroke(isFocusTarget ? Self.highlighterGreen : .white, lineWidth: 2)
                .frame(width: Self.boxSide, height: Self.boxSide)
        }
        .contentShape(Rectangle())
        .accessibilityLabel(String(localized: "Riquadro di fuoco ed esposizione"))
    }
}
