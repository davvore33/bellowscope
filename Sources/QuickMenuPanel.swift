import SwiftUI

/// Menu rapido "Q", come sulle fotocamere: riquadri a posizione fissa con nome e stato. Un
/// comando non disponibile resta al suo posto, spento, così gli altri non si spostano.
struct QuickMenuPanel: View {
    @ObservedObject var camera: CameraController
    @Binding var showGrid: Bool
    @Binding var showLevel: Bool
    let openLUT: () -> Void
    let openSettings: () -> Void
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        // 12 riquadri: 3×4 in verticale, 6×2 in orizzontale.
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: verticalSizeClass == .compact ? 6 : 3), spacing: 6) {
            tile(String(localized: "Area AF"), camera.focusAreaMode.label) {
                camera.focusAreaMode = camera.focusAreaMode == .wide ? .zone : .wide
                camera.focus(at: camera.defaultFocusPoint)
            }
            tile(String(localized: "Misurazione"), camera.meteringMode.label) {
                camera.meteringMode = camera.meteringMode == .wide ? .zone : .wide
            }
            tile(String(localized: "Autoscatto"), camera.timerSeconds == 0 ? "Off" : "\(camera.timerSeconds)s", isOn: camera.timerSeconds > 0, enabled: camera.mode == .photo) {
                camera.timerSeconds = [0, 3, 10].first { $0 > camera.timerSeconds } ?? 0
            }

            // In video il posto di Live Photo è degli fps.
            if camera.mode == .photo {
                tile("Live Photo", onOff(camera.isLivePhotoEnabled), isOn: camera.isLivePhotoEnabled, enabled: camera.isLivePhotoSupported) {
                    camera.isLivePhotoEnabled.toggle()
                }
            } else {
                tile("FPS", "\(camera.videoFrameRate)", enabled: !camera.isRecordingVideo) {
                    camera.setVideoFrameRate(next(after: camera.videoFrameRate, in: camera.availableFrameRates))
                }
            }
            tile("HDR", onOff(camera.isHDREnabled), isOn: camera.isHDREnabled, enabled: camera.isHDRSupported && !camera.isRecordingVideo) {
                camera.setHDREnabled(!camera.isHDREnabled)
            }
            if camera.mode == .photo {
                tile(String(localized: "Formato"), photoFormat.label) {
                    camera.setPhotoFormat(next(after: photoFormat, in: PhotoFormat.allCases.filter { $0 != .raw || camera.isRawSupported }))
                }
            } else {
                tile(String(localized: "Risoluzione"), camera.videoResolution.label, enabled: !camera.isRecordingVideo) {
                    camera.setVideoResolution(next(after: camera.videoResolution, in: camera.availableVideoResolutions))
                }
            }

            tile("LUT", camera.activeLUTURL.map(LUTLibrary.title(for:)) ?? String(localized: "Originale"), isOn: camera.activeLUTURL != nil, action: openLUT)
            tile(String(localized: "Griglia"), onOff(showGrid), isOn: showGrid) { showGrid.toggle() }
            tile(String(localized: "Livella"), onOff(showLevel), isOn: showLevel) { showLevel.toggle() }

            tile(String(localized: "Istogramma"), onOff(camera.isHistogramEnabled), isOn: camera.isHistogramEnabled) {
                camera.setHistogramEnabled(!camera.isHistogramEnabled)
            }
            tile("Zebra", onOff(camera.isZebraEnabled), isOn: camera.isZebraEnabled) {
                camera.setZebraEnabled(!camera.isZebraEnabled)
            }
            tile(String(localized: "Impostazioni"), String(localized: "Tutte"), action: openSettings)
        }
        .padding(8)
        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 10)
    }

    /// Il formato davvero usato: un RAW salvato non vale dove il RAW non è offerto.
    private var photoFormat: PhotoFormat {
        camera.photoFormat == .raw && !camera.isRawSupported ? .auto : camera.photoFormat
    }

    private func onOff(_ value: Bool) -> String { value ? "On" : "Off" }

    private func next<T: Equatable>(after current: T, in values: [T]) -> T {
        guard let index = values.firstIndex(of: current) else { return values.first ?? current }
        return values[(index + 1) % values.count]
    }

    private func tile(_ title: String, _ value: String, isOn: Bool = false, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(verbatim: title)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.7))
                Text(verbatim: value)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(isOn ? .yellow : .white)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}
