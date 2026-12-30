import SwiftUI

/// Ghiera curva laterale, come quella della Fotocamera di sistema: arco con la pancia verso il
/// centro dello schermo, indice giallo fisso a metà, la scala scorre sotto il dito. Trascinando
/// verso l'alto il valore (normalizzato 0...1) aumenta.
struct ArcRingView: View {
    enum Side { case leading, trailing }

    let side: Side
    let position: CGFloat
    let readout: String
    /// Etichette sulla scala (es. le tacche di zoom), con la loro posizione 0...1.
    var marks: [(position: CGFloat, label: String)] = []
    let accessibilityTitle: String
    let onChange: (CGFloat) -> Void
    /// Tocco su un'etichetta della scala, con il suo indice in `marks`.
    var onSelectMark: ((Int) -> Void)?

    var height: CGFloat = 300
    static let width: CGFloat = 76
    private let radius: CGFloat = 250
    private let apex: CGFloat = 62
    /// Angolo (radianti) coperto dall'intera corsa del valore.
    private let sweep: CGFloat = 1.75
    private var visibleHalfAngle: CGFloat { asin(min(1, (height / 2 - 6) / radius)) }
    private let tickCount = 40

    @State private var dragStart: CGFloat?
    @State private var detent = 0

    var body: some View {
        VStack(spacing: 4) {
            Text(readout)
                .font(.caption2.monospacedDigit().weight(.bold))
                .foregroundStyle(.yellow)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.black.opacity(0.5), in: Capsule())

            Canvas { context, _ in draw(in: context) }
                .frame(width: Self.width, height: height)
                // Le estremità sfumano fino a sparire nell'immagine.
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.35),
                            .init(color: .black, location: 0.65),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .contentShape(Rectangle())
                .onTapGesture { location in
                    if let index = markIndex(at: location) { onSelectMark?(index) }
                }
                .gesture(
                    // Distanza minima: la ghiera è sempre a schermo, un tocco non deve muoverla.
                    DragGesture(minimumDistance: 8)
                        .onChanged { value in
                            // Solo trascinamenti verticali: quelli orizzontali sono tipicamente il
                            // cursore di un accessorio esterno, e porterebbero il fuoco in manuale.
                            guard dragStart != nil || abs(value.translation.height) > abs(value.translation.width) else { return }
                            let start = dragStart ?? position
                            dragStart = start
                            set(start - value.translation.height / (radius * sweep))
                        }
                        .onEnded { _ in dragStart = nil }
                )
        }
        .sensoryFeedback(.selection, trigger: detent)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(readout)
        .accessibilityAdjustableAction { direction in
            set(position + (direction == .increment ? 0.05 : -0.05))
        }
    }

    /// Punto a distanza `r` dal centro della circonferenza, all'angolo `angle` (0 = verso il centro
    /// dello schermo, positivo = in basso). A destra il disegno è specchiato.
    private func point(angle: CGFloat, r: CGFloat) -> CGPoint {
        let x = apex - radius + r * cos(angle)
        return CGPoint(x: side == .leading ? x : Self.width - x, y: height / 2 + r * sin(angle))
    }

    /// L'etichetta disegnata più vicina al punto toccato, entro il raggio di un dito.
    func markIndex(at location: CGPoint) -> Int? {
        let distances = marks.indices.compactMap { index -> (index: Int, distance: CGFloat)? in
            let angle = (marks[index].position - position) * sweep
            guard abs(angle) <= visibleHalfAngle else { return nil }
            let center = point(angle: angle, r: radius - 26)
            return (index, hypot(center.x - location.x, center.y - location.y))
        }
        return distances.filter { $0.distance <= 22 }.min { $0.distance < $1.distance }?.index
    }

    private func line(angle: CGFloat, from: CGFloat, to: CGFloat) -> Path {
        Path { path in
            path.move(to: point(angle: angle, r: from))
            path.addLine(to: point(angle: angle, r: to))
        }
    }

    private func draw(in context: GraphicsContext) {
        let band = Path { path in
            for step in 0...40 {
                let angle = -visibleHalfAngle + CGFloat(step) / 40 * visibleHalfAngle * 2
                let p = point(angle: angle, r: radius - 14)
                if step == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
        }
        context.stroke(band, with: .color(.black.opacity(0.35)), style: StrokeStyle(lineWidth: 42, lineCap: .round))

        for tick in 0...tickCount {
            let angle = (CGFloat(tick) / CGFloat(tickCount) - position) * sweep
            guard abs(angle) <= visibleHalfAngle else { continue }
            let fade = 1 - abs(angle) / visibleHalfAngle
            context.stroke(
                line(angle: angle, from: radius - (tick % 5 == 0 ? 14 : 8), to: radius),
                with: .color(.white.opacity(0.25 + 0.75 * fade)),
                lineWidth: 1.5
            )
        }

        for mark in marks {
            let angle = (mark.position - position) * sweep
            // Vicino all'indice l'etichetta si sovrapporrebbe: il valore è già scritto sopra.
            guard abs(angle) <= visibleHalfAngle, abs(angle) > 0.06 else { continue }
            context.draw(
                Text(mark.label).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white),
                at: point(angle: angle, r: radius - 26)
            )
        }

        context.stroke(line(angle: 0, from: radius - 22, to: radius + 8), with: .color(.yellow), lineWidth: 3)
    }

    private func set(_ raw: CGFloat) {
        let clamped = min(max(raw, 0), 1)
        detent = Int((clamped * CGFloat(tickCount)).rounded())
        onChange(clamped)
    }
}
