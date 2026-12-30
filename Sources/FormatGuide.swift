import SwiftUI

/// Guide di formato per inquadrare il video in vista di un ritaglio. Il file resta 16:9.
enum FormatGuide: String, CaseIterable {
    case off = "", scope, vertical, square

    var label: String {
        switch self {
        case .off: return String(localized: "No")
        case .scope: return "2.39"
        case .vertical: return "9:16"
        case .square: return "1:1"
        }
    }

    /// Larghezza su altezza, come si vede tenendo il telefono.
    var ratio: CGFloat? {
        switch self {
        case .off: return nil
        case .scope: return 2.39
        case .vertical: return 9.0 / 16
        case .square: return 1
        }
    }

    var next: FormatGuide {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }

    /// Il riquadro della guida in coordinate dello schermo. L'anteprima riempie `container`
    /// ritagliando il fotogramma 16:9: la guida si misura sul fotogramma registrato, non sullo schermo.
    /// Con `rotated` il file è girato di 90° rispetto allo schermo (blocco rotazione): il rapporto
    /// vale sul file, quindi a schermo si inverte.
    func rect(in container: CGSize, rotated: Bool = false) -> CGRect? {
        guard let ratio = ratio.map({ rotated ? 1 / $0 : $0 }), container.width > 0, container.height > 0 else { return nil }
        let frameAspect: CGFloat = container.width > container.height ? 16.0 / 9 : 9.0 / 16
        let scale = max(container.width / frameAspect, container.height)
        let frame = CGSize(width: frameAspect * scale, height: scale)
        let width = min(frame.width, frame.height * ratio)
        let height = width / ratio
        return CGRect(x: (container.width - width) / 2, y: (container.height - height) / 2, width: width, height: height)
    }
}

/// Fuori dal riquadro l'immagine si scurisce.
struct FormatGuideView: View {
    let guide: FormatGuide
    var rotated = false
    /// L'avviso sui lati tagliati dura poco: resterebbe sopra l'immagine.
    @State private var showsNote = false

    var body: some View {
        GeometryReader { geo in
            if let rect = guide.rect(in: geo.size, rotated: rotated) {
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: geo.size))
                    path.addRect(rect)
                }
                .fill(.black.opacity(0.45), style: FillStyle(eoFill: true))
                Path { $0.addRect(rect) }.stroke(.white.opacity(0.8), lineWidth: 1)
                // L'anteprima ritaglia il fotogramma: se il riquadro esce dallo schermo va detto.
                if showsNote, rect.width > geo.size.width + 1 || rect.height > geo.size.height + 1 {
                    Text("Guida \(guide.label): i lati vanno oltre lo schermo")
                        .font(.caption2)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .background(.black.opacity(0.5), in: Capsule())
                        .position(x: geo.size.width / 2, y: max(rect.minY, 0) + geo.size.height * 0.16)
                }
            }
        }
        .allowsHitTesting(false)
        .task(id: guide) {
            showsNote = true
            guard (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            showsNote = false
        }
    }
}
