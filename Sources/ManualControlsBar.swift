import SwiftUI

enum ManualPanel { case quick, exposure, focus, whiteBalance }

/// Pulsanti fuoco, esposizione e WB sopra lo scatto; aprono i pannelli di `ManualControlsPanel`.
struct ManualControlsButtons: View {
    @ObservedObject var camera: CameraController
    @Binding var openPanel: ManualPanel?

    var body: some View {
        if camera.isAutoFocusSupported || camera.isManualFocusSupported {
            panelButton(.focus, title: camera.focusMode.label, value: camera.focusAreaMode.label, highlighted: camera.focusMode != .continuous)
                .accessibilityLabel("Modo di messa a fuoco")
                .accessibilityValue("\(camera.focusMode.label), \(camera.focusAreaMode.label)")
        }
        panelButton(.exposure, title: exposureTitle, value: exposureValue, highlighted: camera.exposureProgram != .program || camera.isExposureLocked || camera.exposureBias != 0)
            .accessibilityLabel("Esposizione")
            .accessibilityValue("\(exposureTitle) \(exposureValue)")
        if camera.isManualWhiteBalanceSupported {
            panelButton(.whiteBalance, title: "WB", value: whiteBalanceReadout, highlighted: camera.whiteBalancePreset != .auto)
                .accessibilityLabel("Bilanciamento del bianco")
                .accessibilityValue("\(camera.whiteBalancePreset.label) \(whiteBalanceReadout)")
        }
    }

    private var exposureTitle: String {
        if camera.exposureProgram != .program { return camera.exposureProgram.label }
        return camera.isExposureLocked ? "AE-L" : "EV"
    }

    private var exposureValue: String {
        camera.exposureProgram == .program
            ? String(format: "%+.1f", camera.exposureBias)
            : ExposureMath.shutterLabel(camera.shutterSeconds)
    }

    private var whiteBalanceReadout: String {
        camera.whiteBalancePreset == .auto
            ? String(localized: "Auto")
            : String(format: "%.0fK", camera.whiteBalanceKelvin)
    }

    private func panelButton(_ panel: ManualPanel, title: String, value: String? = nil, highlighted: Bool) -> some View {
        Button {
            openPanel = openPanel == panel ? nil : panel
        } label: {
            // Valore sotto il nome: si legge lo stato senza allargare la barra.
            VStack(spacing: 0) {
                Text(verbatim: title)
                    .font(.caption.weight(.bold))
                if let value {
                    Text(verbatim: value)
                        .font(.caption2.monospacedDigit())
                }
            }
            .foregroundStyle(highlighted || openPanel == panel ? .yellow : .white)
            .frame(minWidth: 60, minHeight: 44)
            .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(openPanel == panel ? .isSelected : [])
    }
}

/// Il pannello aperto dai pulsanti in basso, subito sopra di essi. Zoom e fuoco manuale hanno le
/// ghiere laterali.
struct ManualControlsPanel: View {
    @ObservedObject var camera: CameraController
    @Binding var openPanel: ManualPanel?

    private let kelvinRange: ClosedRange<Float> = 2500...10000

    var body: some View {
        if openPanel == .exposure || openPanel == .focus || (openPanel == .whiteBalance && camera.isManualWhiteBalanceSupported) {
            VStack(spacing: 8) {
                switch openPanel {
                case .exposure: exposurePanel
                case .focus: focusPanel
                default: whiteBalancePanel
                }
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            // Sta sopra le ghiere: senza sfondo le loro scritte si confondono con i suoi pulsanti.
            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 10)
        }
    }

    @ViewBuilder
    private var exposurePanel: some View {
        if camera.isExposureProgramLocked {
            hint("Ferma la registrazione per cambiare modo di esposizione")
        }
        // Programmi e 180° sulla stessa riga: in orizzontale l'altezza è poca.
        if camera.isManualExposureSupported {
            HStack(spacing: 8) {
                ForEach(ExposureProgram.allCases, id: \.self) { program in
                    chip(program.label, selected: camera.exposureProgram == program) {
                        camera.setExposureProgram(program)
                    }
                    .disabled(camera.isExposureProgramLocked)
                }
                if camera.mode == .video {
                    chip(String(localized: "Otturatore 180°"), icon: "timer", selected: camera.exposureProgram != .program
                         && camera.shutterSeconds == ExposureMath.halfFrameShutter(fps: camera.videoFrameRate, stops: camera.availableShutterStops)) {
                        camera.apply180DegreeShutter()
                    }
                    .disabled(camera.isExposureProgramLocked)
                }
            }
        }

        if camera.exposureProgram != .program {
            stopSlider(
                title: String(localized: "Tempo"), stops: camera.availableShutterStops,
                value: camera.shutterSeconds, label: ExposureMath.shutterLabel
            ) { camera.shutterSeconds = $0 }
        }
        if camera.exposureProgram == .manual {
            stopSlider(
                title: "ISO", stops: camera.availableISOStops,
                value: camera.manualISO, label: { String(format: "%.0f", $0) }
            ) { camera.manualISO = $0 }
            Text("Esposimetro \(String(format: "%+.1f", camera.meterOffset)) EV")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(abs(camera.meterOffset) < 0.35 ? .white : .yellow)
        } else {
            HStack {
                Text(verbatim: "EV")
                Slider(
                    value: Binding(
                        get: { camera.exposureBias },
                        set: { camera.exposureBias = ExposureMath.snap($0) }
                    ),
                    in: ExposureMath.biasRange
                )
                .accessibilityLabel("Compensazione esposizione")
                Text(String(format: "%+.1f", camera.exposureBias))
                    .monospacedDigit()
                    .frame(width: 52, alignment: .trailing)
            }
            .font(.caption2)
            .foregroundStyle(.white)
            .padding(.horizontal, 28)

            HStack(spacing: 8) {
                if camera.exposureProgram == .program {
                    chip(String(localized: "Blocco AE"), icon: camera.isExposureLocked ? "lock.fill" : "lock.open", selected: camera.isExposureLocked) {
                        camera.isExposureLocked.toggle()
                    }
                }
                chip(String(localized: "Azzera EV"), icon: "arrow.counterclockwise", selected: false) {
                    camera.exposureBias = 0
                }
            }
        }
    }

    /// Cursore a scatti, uno per stop della scala.
    @ViewBuilder
    private func stopSlider<T: BinaryFloatingPoint>(title: String, stops: [T], value: T, label: @escaping (T) -> String, set: @escaping (T) -> Void) -> some View {
        if stops.count > 1 {
            let index = stops.firstIndex(of: ExposureMath.nearest(value, in: stops)) ?? 0
            HStack {
                Text(verbatim: title)
                Slider(
                    value: Binding(
                        get: { Double(index) },
                        set: {
                            let new = stops[min(max(Int($0.rounded()), 0), stops.count - 1)]
                            if new != value { set(new) }
                        }
                    ),
                    in: 0...Double(stops.count - 1),
                    step: 1
                )
                .accessibilityLabel(title)
                .accessibilityValue(label(stops[index]))
                Text(verbatim: label(stops[index]))
                    .monospacedDigit()
                    .frame(width: 52, alignment: .trailing)
            }
            .font(.caption2)
            .foregroundStyle(.white)
            .padding(.horizontal, 28)
        }
    }

    @ViewBuilder
    private var focusPanel: some View {
        if camera.isManualFocusLocked {
            hint("Ferma la registrazione per passare al fuoco manuale")
        }
        HStack(spacing: 8) {
            ForEach(availableFocusModes, id: \.self) { mode in
                chip(mode.label, selected: camera.focusMode == mode) {
                    camera.setFocusMode(mode)
                    openPanel = nil
                }
                .disabled(mode == .manual && camera.isManualFocusLocked)
                .opacity(mode == .manual && camera.isManualFocusLocked ? 0.35 : 1)
            }
        }
    }

    /// MF si comanda dalla ghiera fuoco: senza lente regolabile non si offre.
    private var availableFocusModes: [FocusMode] {
        FocusMode.allCases.filter { $0 != .manual || camera.isManualFocusSupported }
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
