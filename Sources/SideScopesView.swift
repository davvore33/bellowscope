import SwiftUI

/// Istogramma a sinistra e spettro a destra, disegnati lungo i bordi sotto le ghiere. Sono
/// indicatori da leggere a colpo d'occhio: non ricevono tocchi e non si spostano con le ghiere.
struct SideScopesView: View {
    @ObservedObject var camera: CameraController
    let height: CGFloat

    static let width: CGFloat = 60

    var body: some View {
        HStack {
            if camera.isHistogramEnabled {
                HistogramScope(histogram: camera.histogram).frame(width: Self.width, height: height)
            }
            Spacer()
            if camera.mode == .video, camera.isSpectrumEnabled {
                SpectrumScope(meter: camera.audioMeter).frame(width: Self.width, height: height)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Geometria comune: la scala corre dal basso in alto, il valore cresce dal bordo verso il centro.
enum ScopeShape {
    static func path(_ values: [CGFloat], size: CGSize, fromTrailing: Bool) -> Path {
        var path = Path()
        for (index, value) in values.enumerated() {
            let amount = min(max(value, 0), 1) * size.width
            let point = CGPoint(x: fromTrailing ? size.width - amount : amount,
                                y: size.height * (1 - CGFloat(index) / CGFloat(max(values.count - 1, 1))))
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }

    /// Lo stesso profilo chiuso sul bordo, per il riempimento.
    static func area(_ values: [CGFloat], size: CGSize, fromTrailing: Bool) -> Path {
        var area = path(values, size: size, fromTrailing: fromTrailing)
        let edge = fromTrailing ? size.width : 0
        area.addLine(to: CGPoint(x: edge, y: 0))
        area.addLine(to: CGPoint(x: edge, y: size.height))
        area.closeSubpath()
        return area
    }
}

/// Velatura che parte dal bordo, per leggere il disegno anche su un cielo chiaro, con le estremità
/// sfumate nell'immagine.
private struct ScopeBackground: ViewModifier {
    let edge: UnitPoint

    func body(content: Content) -> some View {
        content
            .background(LinearGradient(colors: [.black.opacity(0.3), .clear], startPoint: edge,
                                       endPoint: edge == .leading ? .trailing : .leading))
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.08),
                                         .init(color: .black, location: 0.92), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
    }
}

/// Ombre in basso, alte luci in alto.
struct HistogramScope: View {
    let histogram: ChannelHistogram

    /// Quanto deve essere alta l'ultima colonna, rispetto alla più alta, per segnalare il taglio.
    static let clippingThreshold: CGFloat = 0.2

    static func clips(_ histogram: ChannelHistogram) -> (shadows: Bool, highlights: Bool) {
        let channels = [histogram.red, histogram.green, histogram.blue]
        return (channels.contains { ($0.first ?? 0) > clippingThreshold },
                channels.contains { ($0.last ?? 0) > clippingThreshold })
    }

    var body: some View {
        Canvas { context, size in
            for (values, color) in [(histogram.red, Color.red), (histogram.green, .green), (histogram.blue, .blue)] where !values.isEmpty {
                context.fill(ScopeShape.area(values, size: size, fromTrailing: false), with: .color(color.opacity(0.18)))
                context.stroke(ScopeShape.path(values, size: size, fromTrailing: false), with: .color(color.opacity(0.8)), lineWidth: 1)
            }
        }
        .modifier(ScopeBackground(edge: .leading))
        // I segni del taglio stanno fuori dalla sfumatura, che li cancellerebbe.
        .overlay {
            let clips = Self.clips(histogram)
            VStack(alignment: .leading) {
                Rectangle().fill(.yellow).frame(width: 30, height: 3).opacity(clips.highlights ? 1 : 0)
                Spacer()
                Rectangle().fill(.yellow).frame(width: 30, height: 3).opacity(clips.shadows ? 1 : 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Basse in basso, acute in alto.
struct SpectrumScope: View {
    @ObservedObject var meter: AudioMeter

    private static let marks: [(Double, String)] = [(100, "100"), (1000, "1k"), (10_000, "10k")]

    var body: some View {
        if !meter.spectrum.values.isEmpty {
            let values = meter.spectrum.values.map { CGFloat($0) }
            Canvas { context, size in
                context.fill(ScopeShape.area(values, size: size, fromTrailing: true), with: .color(.gray.opacity(0.3)))
                context.stroke(ScopeShape.path(values, size: size, fromTrailing: true), with: .color(.white.opacity(0.6)),
                               style: StrokeStyle(lineWidth: 0.8, lineJoin: .round))
                for (frequency, label) in Self.marks {
                    let y = size.height * CGFloat(1 - SpectrumAnalyzer.position(of: frequency))
                    context.draw(Text(verbatim: label).font(.system(size: 9).monospacedDigit()).foregroundColor(.white.opacity(0.8)),
                                 at: CGPoint(x: size.width - 2, y: y), anchor: .trailing)
                }
            }
            .modifier(ScopeBackground(edge: .trailing))
        }
    }
}
