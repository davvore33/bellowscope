import SwiftUI

/// Riquadro persistente dell'area di fuoco "Zona": a differenza del reticolo effimero del tocco
/// (sempre visibile, non sparisce da solo) e si sposta trascinandolo, vedi
/// `ContentView.commitZonePosition`.
struct FocusZoneReticleView: View {
    let isManual: Bool

    /// Verde evidenziatore: più visibile del giallo del reticolo effimero su un riquadro che
    /// resta sullo schermo in modo permanente, invece di sparire dopo un tocco.
    private static let highlighterGreen = Color(red: 0.72, green: 1.0, blue: 0.05)

    var body: some View {
        ZStack {
            // Area di tocco più larga del riquadro visibile: più facile da afferrare col dito.
            Color.clear
                .frame(width: 88, height: 88)
            RoundedRectangle(cornerRadius: 4)
                // In MF il punto regola solo l'esposizione: riquadro bianco, non "a fuoco".
                .stroke(isManual ? .white : Self.highlighterGreen, lineWidth: 2)
                .frame(width: 64, height: 64)
        }
        .contentShape(Rectangle())
        .accessibilityLabel(String(localized: "Punto di fuoco"))
    }
}
