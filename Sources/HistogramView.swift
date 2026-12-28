import SwiftUI

/// Istogramma RGB (32 bin per canale) in stile app Foto: tre curve riempite sovrapposte
/// con blend additivo, cosi' le zone dove i canali si sovrappongono schiariscono verso il bianco.
struct HistogramView: View {
    let histogram: ChannelHistogram

    var body: some View {
        Canvas { context, size in
            context.blendMode = .screen
            draw(histogram.red, color: .red, in: &context, size: size)
            draw(histogram.green, color: .green, in: &context, size: size)
            draw(histogram.blue, color: .blue, in: &context, size: size)
        }
        .frame(width: 120, height: 48)
        .padding(6)
        .background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
        .allowsHitTesting(false)
    }

    private func draw(_ bins: [CGFloat], color: Color, in context: inout GraphicsContext, size: CGSize) {
        guard !bins.isEmpty else { return }
        let stepX = size.width / CGFloat(bins.count - 1)
        var path = Path()
        path.move(to: CGPoint(x: 0, y: size.height))
        for (i, value) in bins.enumerated() {
            let x = CGFloat(i) * stepX
            let y = size.height - max(0, value) * size.height
            path.addLine(to: CGPoint(x: x, y: y))
        }
        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.closeSubpath()
        context.fill(path, with: .color(color.opacity(0.75)))
    }
}
