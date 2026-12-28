import SwiftUI

/// Riga di tacche di zoom in stile Fotocamere di sistema: un pulsante per fattore
/// (es. ".5", "1", "3"), quello attivo evidenziato in giallo con la "×".
struct ZoomControlView: View {
    let stops: [CGFloat]
    let current: CGFloat
    let onSelect: (CGFloat) -> Void

    var body: some View {
        HStack(spacing: 14) {
            ForEach(stops, id: \.self) { stop in
                let active = isActive(stop)
                Button {
                    onSelect(stop)
                } label: {
                    Text(active ? "\(label(for: stop))×" : label(for: stop))
                        .font(active ? .callout.weight(.semibold) : .caption)
                        .foregroundStyle(active ? .yellow : .white)
                        .frame(width: active ? 36 : 26, height: active ? 36 : 26)
                        .background(.black.opacity(0.4), in: Circle())
                }
                .animation(.easeOut(duration: 0.2), value: current)
                .accessibilityLabel("Zoom \(label(for: stop))×")
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.black.opacity(0.35), in: Capsule())
    }

    /// Accesso di default (non `private`) così i test possono chiamarla senza istanziare una
    /// sessione camera: è pura, non tocca nient'altro della view.
    func isActive(_ stop: CGFloat) -> Bool {
        abs(stop - current) < 0.05
    }

    func label(for stop: CGFloat) -> String {
        let rounded = (stop * 10).rounded() / 10
        if rounded == rounded.rounded() {
            return String(format: "%.0f", rounded)
        }
        return String(format: "%.1f", rounded).replacingOccurrences(of: "0.", with: ".")
    }
}
