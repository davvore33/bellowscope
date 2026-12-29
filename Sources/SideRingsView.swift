import SwiftUI

/// Le due ghiere sempre attive: zoom a sinistra, fuoco a destra.
struct SideRingsView: View {
    @ObservedObject var camera: CameraController

    var body: some View {
        HStack(alignment: .top) {
            zoomRing
            Spacer()
            focusRing
        }
    }

    private var zoomRing: some View {
        let lower = camera.zoomStops.first ?? 1
        let upper = camera.zoomStops.last ?? 1
        let labels = ZoomControlView(stops: camera.zoomStops, current: camera.zoomFactor) { _ in }
        return ArcRingView(
            side: .leading,
            position: ZoomMath.ringPosition(forZoom: camera.zoomFactor, min: lower, max: upper),
            readout: String(format: "%.1f×", camera.zoomFactor),
            marks: camera.zoomStops.map { (ZoomMath.ringPosition(forZoom: $0, min: lower, max: upper), labels.label(for: $0)) },
            accessibilityTitle: "Zoom"
        ) { position in
            camera.setZoom(to: ZoomMath.zoom(forRingPosition: position, min: lower, max: upper))
        }
    }

    private var focusRing: some View {
        let enabled = camera.isManualFocusSupported && !camera.isManualFocusLocked
        return VStack(spacing: 8) {
            ArcRingView(
                side: .trailing,
                position: CGFloat(camera.lensPosition),
                readout: camera.isManualFocus ? String(format: "MF %.2f", camera.lensPosition) : "AF",
                accessibilityTitle: String(localized: "Fuoco manuale")
            ) { camera.setManualFocus(Float($0)) }
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.35)

            if camera.isManualFocus, !camera.isManualFocusLocked {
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
