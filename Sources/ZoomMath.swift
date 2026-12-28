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
}
