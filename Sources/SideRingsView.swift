import SwiftUI

/// Chiavi delle preferenze sulle ghiere, condivise tra mirino e impostazioni.
enum RingSettings {
    static let showZoom = "showZoomRing"
    static let showFocus = "showFocusRing"
    static let swapSides = "swapRingSides"
}

/// Le ghiere laterali: di default zoom a sinistra e fuoco a destra. La ghiera fuoco compare solo in
/// MF: in autofocus sarebbe un doppione, e un trascinamento involontario cambierebbe modo.
struct SideRingsView: View {
    @ObservedObject var camera: CameraController
    let ringHeight: CGFloat
    @AppStorage(RingSettings.showZoom) private var showZoom = true
    @AppStorage(RingSettings.showFocus) private var showFocus = true
    @AppStorage(RingSettings.swapSides) private var swapSides = false

    private var showsFocusRing: Bool { showFocus && camera.isManualFocus }

    var body: some View {
        HStack(alignment: .top) {
            if swapSides {
                if showsFocusRing { focusRing(side: .leading) }
                Spacer()
                if showZoom { zoomRing(side: .trailing) }
            } else {
                if showZoom { zoomRing(side: .leading) }
                Spacer()
                if showsFocusRing { focusRing(side: .trailing) }
            }
        }
    }

    private func zoomRing(side: ArcRingView.Side) -> some View {
        let lower = camera.zoomStops.first ?? 1
        let upper = camera.zoomStops.last ?? 1
        let labels = ZoomControlView(stops: camera.zoomStops, current: camera.zoomFactor) { _ in }
        return ArcRingView(
            side: side,
            position: ZoomMath.ringPosition(forZoom: camera.zoomFactor, min: lower, max: upper),
            readout: String(format: "%.1f×", camera.zoomFactor),
            marks: camera.zoomStops.map { (ZoomMath.ringPosition(forZoom: $0, min: lower, max: upper), labels.label(for: $0)) },
            accessibilityTitle: "Zoom",
            onChange: { camera.setZoom(to: ZoomMath.zoom(forRingPosition: $0, min: lower, max: upper)) },
            height: ringHeight
        )
    }

    private func focusRing(side: ArcRingView.Side) -> some View {
        let enabled = camera.isManualFocusSupported && !camera.isManualFocusLocked
        return VStack(spacing: 8) {
            ArcRingView(
                side: side,
                position: CGFloat(camera.lensPosition),
                readout: String(format: "MF %.2f", camera.lensPosition),
                accessibilityTitle: String(localized: "Fuoco manuale"),
                onChange: { camera.setManualFocus(Float($0)) },
                height: ringHeight
            )
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.35)

            if !camera.isManualFocusLocked {
                Button {
                    camera.setAutoFocus()
                } label: {
                    Text(verbatim: "AF")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.yellow)
                        .frame(width: 40, height: 40)
                        .background(.black.opacity(0.6), in: Circle())
                }
                .accessibilityLabel("Torna in autofocus")
            }
        }
        .frame(width: ArcRingView.width)
    }
}
