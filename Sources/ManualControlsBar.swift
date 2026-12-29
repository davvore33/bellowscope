import SwiftUI

/// Selettore ZOOM / MF / WB sopra le tacche di zoom, con la ghiera del controllo scelto.
struct ManualControlsBar: View {
    enum Panel { case zoom, focus, whiteBalance }

    @ObservedObject var camera: CameraController
    @Binding var panel: Panel?

    private let kelvinRange: ClosedRange<Float> = 2500...10000

    var body: some View {
        VStack(spacing: 8) {
            switch panel {
            case .zoom: zoomRing
            case .focus: focusPanel
            case .whiteBalance: whiteBalancePanel
            case nil: EmptyView()
            }

            HStack(spacing: 10) {
                toggle(.zoom, title: "ZOOM", highlighted: false)
                if camera.isManualFocusSupported || camera.isManualFocus {
                    toggle(.focus, title: "MF", highlighted: camera.isManualFocus)
                }
                if camera.isManualWhiteBalanceSupported {
                    toggle(.whiteBalance, title: "WB", highlighted: camera.whiteBalancePreset != .auto)
                }
            }
        }
    }

    private func toggle(_ target: Panel, title: String, highlighted: Bool) -> some View {
        Button {
            panel = panel == target ? nil : target
        } label: {
            Text(verbatim: title)
                .font(.caption2.weight(.bold))
                .foregroundStyle(highlighted ? .yellow : .white)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.black.opacity(panel == target ? 0.7 : 0.35), in: Capsule())
        }
        .accessibilityAddTraits(panel == target ? .isSelected : [])
    }

    private var zoomRing: some View {
        let lower = camera.zoomStops.first ?? 1
        let upper = camera.zoomStops.last ?? 1
        return RingControlView(
            position: ZoomMath.ringPosition(forZoom: camera.zoomFactor, min: lower, max: upper),
            readout: String(format: "%.1f×", camera.zoomFactor),
            accessibilityTitle: "Zoom"
        ) { position in
            camera.setZoom(to: ZoomMath.zoom(forRingPosition: position, min: lower, max: upper))
        }
    }

    @ViewBuilder
    private var focusPanel: some View {
        if camera.isManualFocusLocked {
            hint("Ferma la registrazione per passare al fuoco manuale")
        } else if !camera.isManualFocusSupported {
            hint("Fuoco manuale non disponibile su questo obiettivo")
            if camera.isManualFocus {
                chip(String(localized: "Torna in autofocus"), selected: false) { camera.setAutoFocus() }
            }
        } else {
            RingControlView(
                position: CGFloat(camera.lensPosition),
                readout: camera.isManualFocus ? String(format: "MF %.2f", camera.lensPosition) : "AF",
                accessibilityTitle: String(localized: "Fuoco manuale")
            ) { camera.setManualFocus(Float($0)) }
            .onAppear { camera.refreshManualState() }

            if camera.isManualFocus {
                chip(String(localized: "Torna in autofocus"), selected: false) { camera.setAutoFocus() }
            }
        }
    }

    @ViewBuilder
    private var whiteBalancePanel: some View {
        if camera.isWhiteBalanceLocked {
            hint("Ferma la registrazione per cambiare il bilanciamento del bianco")
        } else {
            if camera.whiteBalancePreset != .auto {
                let span = kelvinRange.upperBound - kelvinRange.lowerBound
                RingControlView(
                    position: CGFloat((camera.whiteBalanceKelvin - kelvinRange.lowerBound) / span),
                    readout: String(format: "%.0f K", camera.whiteBalanceKelvin),
                    accessibilityTitle: String(localized: "Temperatura colore")
                ) { position in
                    let kelvin = kelvinRange.lowerBound + Float(position) * span
                    camera.setWhiteBalance(.kelvin, kelvin: (kelvin / 100).rounded() * 100)
                }

                HStack {
                    Text("Tinta")
                    Slider(
                        value: Binding(
                            get: { camera.whiteBalanceTint },
                            set: { camera.setWhiteBalanceTint($0) }
                        ),
                        in: -50...50
                    )
                    .accessibilityLabel("Tinta")
                    Text(String(format: "%+.0f", camera.whiteBalanceTint))
                        .monospacedDigit()
                        .frame(width: 32, alignment: .trailing)
                }
                .font(.caption2)
                .foregroundStyle(.white)
                .padding(.horizontal, 28)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(WhiteBalancePreset.allCases, id: \.self) { preset in
                        chip(preset.label, icon: preset.icon, selected: camera.whiteBalancePreset == preset) {
                            camera.setWhiteBalance(preset)
                        }
                    }
                    // Come il "bianco personalizzato" delle fotocamere: si inquadra un foglio
                    // bianco o un cartoncino grigio e si misura.
                    chip(String(localized: "Misura sul grigio"), icon: "eyedropper", selected: false) {
                        camera.measureGrayWorldWhiteBalance()
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func chip(_ title: String, icon: String? = nil, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon { Image(systemName: icon) }
                Text(title)
            }
            .font(.caption2.weight(.medium))
            .foregroundStyle(selected ? .yellow : .white)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(.black.opacity(selected ? 0.7 : 0.4), in: Capsule())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func hint(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(.yellow)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(.black.opacity(0.5), in: Capsule())
    }
}
