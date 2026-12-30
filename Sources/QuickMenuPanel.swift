import SwiftUI

/// Menu rapido "Q", come sulle fotocamere: riquadri a posizione fissa con nome e stato. Un
/// comando non disponibile resta al suo posto, spento, così gli altri non si spostano.
struct QuickMenuPanel: View {
    @ObservedObject var camera: CameraController
    @Binding var showGrid: Bool
    @Binding var showLevel: Bool
    @AppStorage(ViewSettings.guide) private var formatGuide = FormatGuide.off
    let openLUT: () -> Void
    let openSettings: () -> Void
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// Riscontro sotto la riga dei profili dopo un salvataggio o un tocco su uno slot vuoto.
    @State private var profileNote: String?
    /// Slot pieno in attesa di conferma prima di essere sovrascritto.
    @State private var overwriteSlot: ProfileSlot?
    @State private var pressedChip: String?

    var body: some View {
        VStack(spacing: 6) {
            profileRow
            grid
        }
        .padding(8)
        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 10)
    }

    private var usageHint: String {
        camera.mode == .photo
            ? String(localized: "Profili Foto: tocca per caricare, tieni premuto per salvare.")
            : String(localized: "Profili Video: tocca per caricare, tieni premuto per salvare.")
    }

    private var profileRow: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                profileChip("Base", slot: nil, isEmpty: false)
                ForEach(ProfileSlot.allCases, id: \.self) { slot in
                    profileChip(slot.label, slot: slot, isEmpty: slot.load(for: camera.mode) == nil)
                }
            }
            // L'istruzione serve finché non c'è nessun profilo; poi resta solo il riscontro.
            let isFirstUse = ProfileSlot.allCases.allSatisfy { $0.load(for: camera.mode) == nil }
            if let note = profileNote ?? (isFirstUse ? usageHint : nil) {
                Text(verbatim: note)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .disabled(camera.isRecordingVideo)
        .opacity(camera.isRecordingVideo ? 0.35 : 1)
        // Il riscontro lascia di nuovo il posto all'istruzione.
        .task(id: profileNote) {
            guard profileNote != nil, (try? await Task.sleep(for: .seconds(3))) != nil else { return }
            profileNote = nil
        }
        .confirmationDialog(
            String(localized: "Sovrascrivi \(overwriteSlot?.label ?? "")?"),
            isPresented: Binding(get: { overwriteSlot != nil }, set: { if !$0 { overwriteSlot = nil } }),
            titleVisibility: .visible, presenting: overwriteSlot
        ) { slot in
            Button("Sovrascrivi", role: .destructive) { save(slot) }
            Button("Annulla", role: .cancel) {}
        }
    }

    private func profileChip(_ title: String, slot: ProfileSlot?, isEmpty: Bool) -> some View {
        let isActive = camera.activeProfile == slot
        let isModified = isActive && camera.isProfileModified
        let shape = RoundedRectangle(cornerRadius: 8)
        return Text(verbatim: isEmpty ? "\(title) +" : isModified ? "\(title) •" : title)
            .font(.caption.weight(.bold))
            .foregroundStyle(isActive ? .black : .white)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(isActive ? AnyShapeStyle(.yellow) : AnyShapeStyle(.white.opacity(isEmpty ? 0 : 0.12)), in: shape)
            .overlay {
                if isEmpty, !isActive {
                    shape.strokeBorder(.white.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
            .contentShape(Rectangle())
            .scaleEffect(pressedChip == title ? 0.93 : 1)
            .animation(.easeOut(duration: 0.15), value: pressedChip)
            .onTapGesture {
                if let slot, isEmpty {
                    show(String(localized: "\(slot.label) è vuoto: tieni premuto per salvare."))
                } else {
                    let missingLUT = camera.applyProfile(slot)
                    profileNote = nil
                    if let missingLUT { show(String(localized: "La LUT \(missingLUT) non c'è più.")) }
                }
            }
            .onLongPressGesture {
                if let slot { requestSave(slot, isEmpty: isEmpty) }
            } onPressingChanged: { pressing in
                pressedChip = pressing ? title : nil
            }
            .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
            .accessibilityValue(isEmpty ? String(localized: "vuoto") : isModified ? String(localized: "modificato") : "")
            .accessibilityActions {
                if let slot {
                    Button("Salva le impostazioni attuali") { requestSave(slot, isEmpty: isEmpty) }
                }
            }
    }

    private func requestSave(_ slot: ProfileSlot, isEmpty: Bool) {
        if isEmpty {
            save(slot)
        } else {
            overwriteSlot = slot
        }
    }

    private func save(_ slot: ProfileSlot) {
        camera.saveProfile(slot)
        show(String(localized: "Salvato in \(slot.label)."))
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    private func show(_ note: String) {
        profileNote = note
        AccessibilityNotification.Announcement(note).post()
    }

    private var grid: some View {
        // 11 riquadri: 3 colonne in verticale, 6 in orizzontale.
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: verticalSizeClass == .compact ? 6 : 3), spacing: 6) {
            tile(String(localized: "Area AF"), camera.focusAreaMode.label) {
                camera.focusAreaMode = camera.focusAreaMode == .wide ? .zone : .wide
                camera.focus(at: camera.defaultFocusPoint)
            }
            tile(String(localized: "Misurazione"), camera.meteringMode.label) {
                camera.meteringMode = camera.meteringMode == .wide ? .zone : .wide
            }
            // In video il posto dell'autoscatto è dello spettro audio (serve il nuovo registratore).
            if camera.mode == .photo {
                tile(String(localized: "Autoscatto"), camera.timerSeconds == 0 ? "Off" : "\(camera.timerSeconds)s", isOn: camera.timerSeconds > 0) {
                    camera.timerSeconds = [0, 3, 10].first { $0 > camera.timerSeconds } ?? 0
                }
            } else {
                tile(String(localized: "Spettro"), onOff(camera.isSpectrumEnabled), isOn: camera.isSpectrumEnabled, enabled: camera.canPauseRecording && !camera.isRecordingVideo) {
                    camera.setSpectrumEnabled(!camera.isSpectrumEnabled)
                }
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
            if camera.mode == .video {
                tile(String(localized: "Guide"), formatGuide.label, isOn: formatGuide != .off) { formatGuide = formatGuide.next }
            }

            tile(String(localized: "Istogramma"), onOff(camera.isHistogramEnabled), isOn: camera.isHistogramEnabled) {
                camera.setHistogramEnabled(!camera.isHistogramEnabled)
            }
            tile(String(localized: "Impostazioni"), String(localized: "Tutte"), action: openSettings)
        }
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
