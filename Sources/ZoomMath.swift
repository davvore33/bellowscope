import CoreGraphics

/// Conversioni pure tra lo zoom "display" (.5/1/2/5/10×, quello mostrato in UI) e il
/// `videoZoomFactor` reale del device, più la scelta delle tacche di zoom in UI. Isolate qui
/// (invece che come metodi privati di `CameraController`) per essere testabili senza istanziare
/// una sessione AVCaptureSession.
enum ZoomMath {
    /// Converte un valore "display" nel `videoZoomFactor` reale da passare al device.
    static func deviceZoom(fromDisplay display: CGFloat, base: CGFloat) -> CGFloat {
        display * base
    }

    /// Converte il `videoZoomFactor` reale del device nel valore "display" mostrato in UI.
    static func displayZoom(fromDevice device: CGFloat, base: CGFloat) -> CGFloat {
        device / base
    }

    /// Le tacche ".5×/1×/2×/..." della UI, in stile Fotocamere di sistema, distribuite
    /// nell'intervallo consentito per la posizione corrente (0.5–10× dietro se c'è l'ultra-wide,
    /// 1–2× davanti).
    static func zoomStops(minZoom: CGFloat, maxZoom: CGFloat) -> [CGFloat] {
        let candidates: [CGFloat] = [minZoom, 1.0, 2.0, 5.0, maxZoom]
        var stops: [CGFloat] = []
        for c in candidates where c >= minZoom && c <= maxZoom && c > (stops.last ?? minZoom - 1) {
            stops.append(c)
        }
        return stops
    }

    /// Zoom "display" a cui ogni obiettivo fisico di un device virtuale mostra il suo campo pieno
    /// (es. dual-wide con switch-over [2] e base 2: ultra-wide 0.5×, grandangolo 1×).
    static func lensStarts(switchOvers: [CGFloat], base: CGFloat) -> [CGFloat] {
        ([1.0] + switchOvers).map { $0 / base }
    }

    /// Indice dell'obiettivo fisico da usare per uno zoom "display": il più lungo che lo copre.
    static func lensIndex(forDisplayZoom zoom: CGFloat, starts: [CGFloat]) -> Int {
        starts.lastIndex { $0 <= zoom + 0.001 } ?? 0
    }

    /// Posizione 0...1 sulla ghiera zoom. Scala logaritmica: ogni raddoppio occupa lo stesso arco,
    /// come sulla ghiera di un obiettivo.
    static func ringPosition(forZoom zoom: CGFloat, min minZoom: CGFloat, max maxZoom: CGFloat) -> CGFloat {
        guard maxZoom > minZoom, minZoom > 0 else { return 0 }
        let clamped = Swift.min(Swift.max(zoom, minZoom), maxZoom)
        return log(clamped / minZoom) / log(maxZoom / minZoom)
    }

    static func zoom(forRingPosition position: CGFloat, min minZoom: CGFloat, max maxZoom: CGFloat) -> CGFloat {
        guard maxZoom > minZoom, minZoom > 0 else { return minZoom }
        return minZoom * pow(maxZoom / minZoom, Swift.min(Swift.max(position, 0), 1))
    }
}
