import SwiftUI

/// Pulsante WB sopra le tacche di zoom, con il suo pannello. Zoom e fuoco hanno le ghiere laterali.
struct ManualControlsBar: View {
    @ObservedObject var camera: CameraController
    @Binding var isOpen: Bool

    private let kelvinRange: ClosedRange<Float> = 2500...10000

    var body: some View {
        if camera.isManualWhiteBalanceSupported {
            VStack(spacing: 8) {
                if isOpen { whiteBalancePanel }

                Button {
                    isOpen.toggle()
                } label: {
                    Text(verbatim: "WB")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(camera.whiteBalancePreset != .auto ? .yellow : .white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.black.opacity(isOpen ? 0.7 : 0.35), in: Capsule())
                }
                .accessibilityAddTraits(isOpen ? .isSelected : [])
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
