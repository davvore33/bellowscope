import SwiftUI

/// Ghiera orizzontale a tacche, stile obiettivo: si trascina per regolare un valore normalizzato
/// 0...1; l'indice giallo al centro resta fermo, scorre la scala.
struct RingControlView: View {
    let position: CGFloat
    let readout: String
    let accessibilityTitle: String
    let onChange: (CGFloat) -> Void

    /// Punti di trascinamento per percorrere l'intera corsa.
    private let travel: CGFloat = 480
    private let tickCount = 48
    @State private var dragStart: CGFloat?
    @State private var lastDetent = -1

    var body: some View {
        VStack(spacing: 4) {
            Text(readout)
                .font(.footnote.monospacedDigit().weight(.semibold))
                .foregroundStyle(.yellow)

            Canvas { context, size in
                let spacing = travel / CGFloat(tickCount)
                for tick in 0...tickCount {
                    let x = size.width / 2 + CGFloat(tick) * spacing - position * travel
                    guard x >= 0, x <= size.width else { continue }
                    let major = tick % 6 == 0
                    let height: CGFloat = major ? 18 : 10
                    let fade = 1 - abs(x - size.width / 2) / (size.width / 2)
                    context.fill(
                        Path(CGRect(x: x - 0.75, y: (size.height - height) / 2, width: 1.5, height: height)),
                        with: .color(.white.opacity(0.25 + 0.75 * fade))
                    )
                }
                context.fill(
                    Path(CGRect(x: size.width / 2 - 1.5, y: 0, width: 3, height: size.height)),
                    with: .color(.yellow)
                )
            }
            .frame(height: 30)
            .background(.black.opacity(0.4), in: Capsule())
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let start = dragStart ?? position
                        dragStart = start
                        // Trascinando a sinistra la scala avanza verso i valori alti.
                        set(start - value.translation.width / travel)
                    }
                    .onEnded { _ in dragStart = nil }
            )
        }
        .padding(.horizontal, 24)
        .sensoryFeedback(.selection, trigger: lastDetent)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(readout)
        .accessibilityAdjustableAction { direction in
            set(position + (direction == .increment ? 0.05 : -0.05))
        }
    }

    private func set(_ raw: CGFloat) {
        let clamped = min(max(raw, 0), 1)
        lastDetent = Int((clamped * CGFloat(tickCount)).rounded())
        onChange(clamped)
    }
}
