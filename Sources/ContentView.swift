import AVFoundation
import SwiftUI
import UIKit

struct ContentView: View {
    @StateObject private var camera = CameraController()
    @StateObject private var dial = DialZoomController()
    @StateObject private var shutterInput = ShutterInputController()
    @StateObject private var levelController = LevelController()
    @AppStorage("showLevel") private var showLevel = false
    @ObservedObject private var log = EventLog.shared
    @State private var showLog = false
    @State private var isPinching = false
    @State private var pinchStartZoom: CGFloat = 1.0
    @State private var isDialActive = false
    @State private var dialIdleTask: Task<Void, Never>?
    @AppStorage("showGrid") private var showGrid = false
    @AppStorage(ViewSettings.guide) private var formatGuide = FormatGuide.off
    @State private var focusReticle: CGPoint?
    @State private var focusReticleTask: Task<Void, Never>?
    /// Posizione dal trascinamento in corso del riquadro "Zona"; `nil` tra un trascinamento e
    /// l'altro, quando si mostra invece `zoneScreenPoint` (derivata da `camera.focusZonePoint`).
    @State private var draggedZoneScreenPoint: CGPoint?
    @State private var isQuickTaking = false
    @State private var isPressingShutter = false
    @State private var shutterPressTask: Task<Void, Never>?
    @State private var showQualitySettings = false
    @State private var showLUTPicker = false
    @State private var openPanel: ManualPanel?
    /// In ripresa lo zoom mostra solo il valore attuale, finché non lo si tocca.
    @State private var isZoomExpanded = false
    @State private var flashOpacity: Double = 0
    @Environment(\.openURL) private var openURL
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @AppStorage(RingSettings.showZoom) private var showZoomRing = false
    /// Su iPhone l'altezza "compatta" significa telefono in orizzontale.
    private var isLandscape: Bool { verticalSizeClass == .compact }
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            SystemGestureDeferrer()
                .ignoresSafeArea()
                .allowsHitTesting(false)
            CaptureEventCatcher {
                EventLog.shared.add("Shutter", "AVCaptureEvent (tasto volume fisico)")
                camera.triggerShutter()
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            CameraPreviewView(session: camera.session, onLayerReady: camera.attachPreviewLayer) { layerPoint, devicePoint in
                // Con un pannello aperto il tocco sul mirino lo chiude soltanto.
                if openPanel != nil {
                    openPanel = nil
                    return
                }
                EventLog.shared.add("Focus", "tap layer=\(layerPoint) device=\(devicePoint) area=\(camera.focusAreaMode)")
                camera.focus(at: devicePoint)
                if camera.showsZoneBox {
                    // Il riquadro persistente è già il feedback visivo: nessun reticolo effimero.
                    camera.focusZonePoint = devicePoint
                } else {
                    showFocusReticle(at: layerPoint)
                }
            }
            .ignoresSafeArea()
            // Altrimenti il tocco sintetico di AssistiveTouch che accompagna la mezza pressione
            // (vedi `triggerHalfPressFocus`) arriverebbe comunque qui e, in Zona, sposterebbe il
            // riquadro dove capita invece di limitarsi a rimettere a fuoco quello già impostato.
            .allowsHitTesting(!isDialActive)
            .gesture(
                MagnificationGesture()
                    .onChanged { value in
                        if !isPinching {
                            pinchStartZoom = camera.zoomFactor
                            isPinching = true
                        }
                        camera.setZoom(to: pinchStartZoom * value)
                    }
                    .onEnded { _ in isPinching = false }
            )

            // Anteprima con LUT applicata via Core Image/Metal, sovrapposta a quella diretta
            // sopra: attiva solo quando c'è una LUT selezionata, e non intercetta i tocchi, cosi'
            // pinch/tap-to-focus continuano a funzionare sull'anteprima reale sottostante.
            if camera.activeLUTURL != nil {
                LUTPreviewView(renderer: camera.lutRenderer)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            if camera.mode == .video { FormatGuideView(guide: formatGuide, rotated: camera.isCaptureRotated).ignoresSafeArea() }

            if showGrid { GridOverlayView().ignoresSafeArea() }

            if camera.isZebraEnabled {
                ZebraOverlayView(cells: camera.zebraCells, cols: camera.zebraCols, rows: camera.zebraRows)
                    .ignoresSafeArea()
            }

            if showLevel {
                LevelOverlayView(angleDegrees: levelController.angleDegrees - camera.interfaceRotation, isLevel: levelController.isLevel)
            }

            if let focusReticle {
                Rectangle()
                    // In MF il tocco regola solo l'esposizione: riquadro bianco, non "a fuoco".
                    .stroke(camera.isManualFocus ? .white : .yellow, lineWidth: 1.5)
                    .frame(width: 80, height: 80)
                    .position(focusReticle)
                    // Stesse coordinate dell'anteprima, che copre anche le safe area.
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            if camera.showsZoneBox {
                // Bianco quando il riquadro non comanda il fuoco (MF, o solo misurazione).
                FocusZoneReticleView(isFocusTarget: camera.focusAreaMode == .zone && !camera.isManualFocus)
                    .position(draggedZoneScreenPoint ?? zoneScreenPoint)
                    .ignoresSafeArea()
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named("preview"))
                            .onChanged { value in draggedZoneScreenPoint = value.location }
                            .onEnded { value in commitZonePosition(screenPoint: value.location) }
                    )
                    .allowsHitTesting(!isDialActive)
            }

            if openPanel == nil {
                SideScopesView(camera: camera, height: isLandscape ? 230 : 260)
                    .padding(.trailing, isLandscape ? shutterColumnWidth : 0)
                    .offset(y: isLandscape ? 24 : -60)
            }

            // Sotto ai controlli: il pannello aperto dalla barra, quando aperto, ha la precedenza sui tocchi.
            SideRingsView(camera: camera, ringHeight: isLandscape ? 230 : 300)
                .padding(.trailing, isLandscape ? shutterColumnWidth : 0)
                .offset(y: isLandscape ? 24 : -60)
                .allowsHitTesting(!isDialActive)

            if isLandscape {
                landscapeControls
            } else {
                portraitControls
            }

            if let countdown = camera.countdownRemaining {
                Text("\(countdown)")
                    .font(.system(size: 96, weight: .bold))
                    .foregroundStyle(.white)
                    .allowsHitTesting(false)
            }

            if camera.isMeasuring {
                Text("Misura in corso: non toccare")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.yellow)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.75), in: Capsule())
                    // I tocchi falserebbero la misura.
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }

            Color.white
                .opacity(flashOpacity)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        // Spazio comune in cui `CameraPreviewView` converte i tocchi e il riquadro "Zona" si
        // trascina: stesse coordinate per entrambi, altrimenti il trascinamento salterebbe.
        .coordinateSpace(name: "preview")
        .onChange(of: camera.isRecordingVideo) { isZoomExpanded = false }
        // Il cursore di AssistiveTouch trascina sullo schermo: vicino ai bordi farebbe scorrere
        // via l'app. Si aggiunge a `SystemGestureDeferrer`.
        .defersSystemGestures(on: .all)
        .sensoryFeedback(.impact, trigger: camera.captureFlashTick)
        .onChange(of: camera.captureFlashTick) {
            flashOpacity = 1
            withAnimation(.easeOut(duration: 0.25)) { flashOpacity = 0 }
        }
        .onAppear {
            // Se l'onboarding è ancora da mostrare, rimandiamo la richiesta di permesso alla sua
            // chiusura (vedi `onChange` sotto): altrimenti il dialogo di sistema comparirebbe
            // impilato sopra la schermata di benvenuto.
            if hasCompletedOnboarding {
                camera.requestAccessAndConfigure()
            }
            dial.onZoomDelta = { delta in
                camera.adjustZoom(by: delta)
                markDialActive()
            }
            dial.onHalfPress = { triggerHalfPressFocus() }
            shutterInput.onTrigger = { camera.triggerShutter() }
            dial.start()
            camera.location.start()
            if showLevel { levelController.start() }
            shutterInput.start()
        }
        .onChange(of: hasCompletedOnboarding) { _, isCompleted in
            if isCompleted {
                camera.requestAccessAndConfigure()
            }
        }
        .alert("Errore fotocamera", isPresented: Binding(
            get: { camera.errorMessage != nil },
            set: { if !$0 { camera.errorMessage = nil } }
        )) {
            if camera.errorNeedsSettings {
                Button("Apri Impostazioni") {
                    camera.errorMessage = nil
                    openURL(URL(string: UIApplication.openSettingsURLString)!)
                }
            }
            Button("OK") { camera.errorMessage = nil }
        } message: {
            Text(camera.errorMessage ?? "")
        }
        .onChange(of: showLevel) { _, isShown in
            if isShown { levelController.start() } else { levelController.stop() }
        }
        .sheet(isPresented: $showLUTPicker) {
            NavigationStack { LUTPickerScreen(camera: camera) }
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showQualitySettings) {
            QualitySettingsSheet(camera: camera, location: camera.location)
                .presentationDetents([.medium, .large])
        }
    }

    private let shutterColumnWidth: CGFloat = 96

    private var portraitControls: some View {
        VStack {
            topControls
            if openPanel == nil {
                HStack {
                    audioMeters
                    Spacer()
                }
                .padding(.horizontal, 10)
            }
            quickMenu
            Spacer()
            statusMessages
            zoomOrPanel
                .padding(.bottom, 10)
            exposureControls
                .padding(.bottom, 4)
            modeSwitcher
                .padding(.bottom, 10)
                .hiddenWhileRecording(camera.isRecordingVideo)
                .allowsHitTesting(!isDialActive)

            HStack {
                galleryButton.padding(.leading)
                    .hiddenWhileRecording(camera.isRecordingVideo)
                Spacer()
                shutterButton
                Spacer()
                flipOrPauseButton.padding(.trailing)
            }
            .padding(.bottom, 24)
            .allowsHitTesting(!isDialActive)
        }
    }

    /// In orizzontale lo scatto va in una colonna a destra, il resto resta in basso al centro.
    private var landscapeControls: some View {
        HStack(spacing: 0) {
            VStack(spacing: 4) {
                topControls
                quickMenu
                Spacer(minLength: 0)
                // Con un pannello aperto resta solo ciò che serve a usarlo: tutto non ci sta.
                if openPanel == nil {
                    statusMessages
                } else {
                    criticalWarnings
                    if openPanel != .quick { manualPanel }
                }
                if openPanel != .quick {
                    HStack(spacing: 16) {
                        exposureControls
                        if openPanel == nil {
                            zoomButtons
                            modeSwitcher
                                .hiddenWhileRecording(camera.isRecordingVideo)
                                .allowsHitTesting(!isDialActive)
                        }
                    }
                    .padding(.bottom, 4)
                }
            }

            VStack {
                flipOrPauseButton
                Spacer()
                shutterButton
                Spacer()
                galleryButton
                    .hiddenWhileRecording(camera.isRecordingVideo)
            }
            .frame(width: shutterColumnWidth)
            .padding(.vertical, 12)
            .allowsHitTesting(!isDialActive)
        }
    }

    private var audioInputNote: String? {
        guard let info = camera.audioInputInfo else { return nil }
        if info.isExternal { return info.name }
        return camera.audioInputPreference == .external ? String(localized: "Nessun microfono esterno: uso l'iPhone") : nil
    }

    @ViewBuilder
    private var audioMeters: some View {
        if camera.mode == .video {
            AudioMeterView(meter: camera.audioMeter, disabled: camera.disabledAudioChannels, isMonitoring: camera.audioMonitor, inputNote: audioInputNote)
                // Scorciatoia per lo spettro, che si accende anche dal menu Q.
                .onTapGesture { camera.setSpectrumEnabled(!camera.isSpectrumEnabled) }
                .allowsHitTesting(!isDialActive)
        }
    }

    /// Gli avvisi che restano anche con un pannello aperto.
    @ViewBuilder
    private var criticalWarnings: some View {
        if camera.isSessionInterrupted {
            Button {
                camera.restartSession()
            } label: {
                Label("Fotocamera in pausa: tocca per riprendere", systemImage: "arrow.clockwise")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.yellow)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(.black.opacity(0.7), in: Capsule())
            }
        }

        if camera.thermalState == .serious || camera.thermalState == .critical {
            Label(
                camera.thermalState == .critical
                    ? String(localized: "Dispositivo troppo caldo: registrazione interrotta")
                    : String(localized: "Dispositivo caldo: le prestazioni potrebbero calare"),
                systemImage: "thermometer.high"
            )
            .font(.caption2.weight(.medium))
            .foregroundStyle(camera.thermalState == .critical ? .red : .yellow)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(.black.opacity(0.6), in: Capsule())
            .accessibilityLabel(
                camera.thermalState == .critical
                    ? String(localized: "Dispositivo troppo caldo, registrazione interrotta")
                    : String(localized: "Dispositivo caldo, le prestazioni potrebbero calare")
            )
        }
    }

    @ViewBuilder
    private var statusMessages: some View {
        if camera.isExposing {
            Text("Esposizione in corso, tieni fermo")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.yellow)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.black.opacity(0.6), in: Capsule())
        }

        if camera.mode == .video, !camera.isMicrophoneAuthorized {
            Text("Audio disattivato: permesso microfono negato")
                .font(.caption2)
                .foregroundStyle(.yellow)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.black.opacity(0.4), in: Capsule())
        }

        criticalWarnings

        if showLog {
            logOverlay
        }
    }

    @ViewBuilder
    private var quickMenu: some View {
        if openPanel == .quick {
            QuickMenuPanel(
                camera: camera,
                showGrid: $showGrid,
                showLevel: $showLevel,
                openLUT: { showLUTPicker = true },
                openSettings: { showQualitySettings = true }
            )
            .allowsHitTesting(!isDialActive)
        }
    }

    private var manualPanel: some View {
        ManualControlsPanel(camera: camera, openPanel: $openPanel)
            .allowsHitTesting(!isDialActive)
    }

    /// In verticale il pannello aperto prende il posto dei pulsanti zoom.
    @ViewBuilder
    private var zoomOrPanel: some View {
        if openPanel == nil || openPanel == .quick {
            zoomButtons
        } else {
            manualPanel
        }
    }

    /// Fuoco, esposizione e WB a portata di pollice.
    private var exposureControls: some View {
        HStack(spacing: 8) {
            ManualControlsButtons(camera: camera, openPanel: $openPanel)
        }
        .allowsHitTesting(!isDialActive)
    }

    /// Con la ghiera zoom le tacche non servono: valore e salti rapidi sono sulla ghiera.
    @ViewBuilder
    private var zoomButtons: some View {
        if !showZoomRing {
            Group {
                if camera.isRecordingVideo, !isZoomExpanded {
                    Button {
                        isZoomExpanded = true
                    } label: {
                        Text(String(format: "%.1f×", camera.zoomFactor))
                            .font(.footnote.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.yellow)
                            .frame(minWidth: 52, minHeight: 44)
                            .background(.black.opacity(0.4), in: Capsule())
                    }
                    .accessibilityLabel("Zoom")
                } else {
                    VStack(spacing: 6) {
                        // Il valore esatto va mostrato, se non è già una delle tacche.
                        if !camera.zoomStops.contains(where: { abs($0 - camera.zoomFactor) < 0.05 }) {
                            Text(String(format: "%.1f×", camera.zoomFactor))
                                .font(.footnote.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.yellow)
                        }
                        ZoomControlView(stops: camera.zoomStops, current: camera.zoomFactor) { stop in
                            camera.animateZoom(to: stop)
                            isZoomExpanded = false
                        }
                    }
                }
            }
            .allowsHitTesting(!isDialActive)
        }
    }

    /// Riquadro che apre l'app Foto reale (schema URL non ufficiale ma stabile da anni:
    /// PHPickerViewController è stato scartato perché il tocco su una foto la seleziona soltanto,
    /// non la apre). Il debug sul campo resta accessibile con una pressione lunga nello stesso
    /// punto, cosi' non serve un altro slot.
    private var galleryButton: some View {
        Button {
            openURL(URL(string: "photos-redirect://")!)
        } label: {
            Image(systemName: "photo.on.rectangle")
                .font(.title3)
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
        }
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 1.2).onEnded { _ in showLog.toggle() }
        )
        .accessibilityLabel("Galleria")
        .accessibilityHint("Apre l'app Foto")
    }

    /// In ripresa la fotocamera non si cambia: al suo posto la pausa, col nuovo registratore.
    @ViewBuilder
    private var flipOrPauseButton: some View {
        if camera.isRecordingVideo, camera.canPauseRecording {
            Button {
                camera.togglePauseRecording()
            } label: {
                Image(systemName: camera.isRecordingPaused ? "record.circle" : "pause.fill")
                    .font(.title2)
                    .foregroundStyle(camera.isRecordingPaused ? .red : .white)
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(0.4), in: Circle())
            }
            .accessibilityLabel(camera.isRecordingPaused ? String(localized: "Riprendi") : String(localized: "Pausa"))
        } else {
            flipButton
        }
    }

    private var flipButton: some View {
        Button {
            camera.toggleCameraPosition()
        } label: {
            Image(systemName: "arrow.triangle.2.circlepath.camera")
                .font(.title2)
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(.black.opacity(0.4), in: Circle())
        }
        .disabled(camera.isRecordingVideo)
        .accessibilityLabel("Cambia fotocamera")
    }

    /// La barra scorre; l'ingranaggio resta fisso a destra, così le impostazioni sono sempre a vista.
    private var topControls: some View {
        HStack(spacing: 0) {
            Button {
                camera.cycleFlashMode()
            } label: {
                Image(systemName: flashIconName)
                    .topBarTarget()
            }
            .accessibilityLabel("Flash")
            .accessibilityValue(flashAccessibilityValue)
            .background(.black.opacity(0.35), in: Capsule())
            // In ripresa il flash non cambia più: resta solo se la torcia è accesa.
            .disabled(camera.isRecordingVideo)
            .hiddenWhileRecording(camera.isRecordingVideo && !(camera.mode == .video && camera.isTorchOn))

            if isLandscape, openPanel == nil {
                audioMeters.padding(.leading, 8)
            }

            Spacer(minLength: 8)
            if camera.isRecordingVideo {
                recordingBadge
            } else {
                outputBadge
            }
            Spacer(minLength: 8)

            Button {
                openPanel = openPanel == .quick ? nil : .quick
            } label: {
                // A menu chiuso si deve sapere su quale profilo si sta scattando.
                Text(verbatim: camera.activeProfile.map { "Q \($0.label)\(camera.isProfileModified ? "•" : "")" } ?? "Q")
                    .fontWeight(.bold)
                    .foregroundStyle(openPanel == .quick ? .yellow : .white)
                    .topBarTarget()
            }
            .accessibilityLabel("Menu rapido")
            .accessibilityValue(camera.activeProfile.map { camera.isProfileModified ? String(localized: "\($0.label), modificato") : $0.label } ?? "")
            .accessibilityAddTraits(openPanel == .quick ? .isSelected : [])
            .background(.black.opacity(0.35), in: Capsule())
        }
        .font(.title3)
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.top, 12)
        .allowsHitTesting(!isDialActive)
    }

    /// Ciò che finisce nel file e che altrimenti si vedrebbe solo nelle Impostazioni.
    @ViewBuilder
    private var outputBadge: some View {
        let parts = outputSummary
        let minutes = camera.mode == .video ? camera.remainingMinutes : nil
        if !parts.isEmpty || minutes != nil {
            HStack(spacing: 6) {
                Text(verbatim: parts.joined(separator: " · "))
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.white)
                if let minutes {
                    Text("\(minutes) min")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(minutes < 5 ? .yellow : .white)
                        .fixedSize()
                        .accessibilityLabel("\(minutes) min liberi")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(.black.opacity(0.35), in: Capsule())
            .allowsHitTesting(false)
        }
    }

    private var outputSummary: [String] {
        var parts: [String] = []
        if camera.exposureProgram != .program {
            parts.append("ISO \(Int(camera.liveISO.rounded()))")
        }
        if camera.mode == .video {
            parts.append("\(camera.videoResolution.label) \(camera.videoFrameRate)")
        } else if camera.photoFormat != .auto, camera.photoFormat != .raw || camera.isRawSupported {
            // Un RAW salvato non vale dove il RAW non è offerto.
            parts.append(camera.photoFormat.label)
        }
        if camera.isHDRSupported, camera.isHDREnabled, !(camera.mode == .video && camera.isBurningLUT) {
            parts.append("HDR")
        }
        if camera.mode == .photo, camera.isLivePhotoSupported, camera.isLivePhotoEnabled {
            parts.append("Live")
        }
        if camera.mode == .photo, camera.timerSeconds > 0 {
            parts.append("⏱ \(camera.timerSeconds)s")
        }
        if let lut = camera.activeLUTURL {
            // Nei video la LUT si registra solo se richiesto.
            let name = "LUT \(lut.deletingPathExtension().lastPathComponent)"
            parts.append(camera.mode == .video && !camera.isBurningLUT ? String(localized: "\(name) (solo anteprima)") : name)
        }
        return parts
    }

    /// In Video il pulsante comanda la torcia.
    private var shownFlash: AVCaptureDevice.FlashMode {
        camera.mode == .video ? (camera.isTorchOn ? .on : .off) : camera.flashMode
    }

    private var flashIconName: String {
        switch shownFlash {
        case .auto: return "bolt.badge.automatic"
        case .on: return "bolt.fill"
        default: return "bolt.slash"
        }
    }

    private var flashAccessibilityValue: String {
        switch shownFlash {
        case .auto: return String(localized: "Automatico")
        case .on: return String(localized: "Attivo")
        default: return String(localized: "Disattivato")
        }
    }

    private var modeSwitcher: some View {
        HStack(spacing: 24) {
            modeButton("FOTO", mode: .photo)
            modeButton("VIDEO", mode: .video)
        }
        .disabled(camera.isRecordingVideo)
    }

    private func modeButton(_ title: LocalizedStringKey, mode: CaptureMode) -> some View {
        Button {
            camera.setMode(mode)
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(camera.mode == mode ? .yellow : .white.opacity(0.6))
                .padding(.horizontal, 10)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
        }
        .accessibilityAddTraits(camera.mode == mode ? .isSelected : [])
    }

    private var shutterButton: some View {
        ZStack {
            if camera.mode == .video {
                Circle()
                    .fill(.red)
                    .frame(width: camera.isRecordingVideo ? 32 : 60, height: camera.isRecordingVideo ? 32 : 60)
                    .animation(.easeInOut(duration: 0.15), value: camera.isRecordingVideo)
                Circle()
                    .strokeBorder(.white, lineWidth: 4)
                    .frame(width: 72, height: 72)
            } else {
                Circle()
                    .fill(isQuickTaking ? .red : .white)
                    .frame(width: isQuickTaking ? 32 : 60, height: isQuickTaking ? 32 : 60)
                    .animation(.easeInOut(duration: 0.15), value: isQuickTaking)
                Circle()
                    .strokeBorder(.white, lineWidth: 4)
                    .frame(width: 72, height: 72)
            }
        }
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !isPressingShutter else { return }
                    isPressingShutter = true
                    shutterPressTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 400_000_000)
                        guard !Task.isCancelled, isPressingShutter, camera.mode == .photo else { return }
                        isQuickTaking = true
                        camera.startVideoRecording()
                    }
                }
                .onEnded { _ in
                    isPressingShutter = false
                    shutterPressTask?.cancel()
                    if isQuickTaking {
                        isQuickTaking = false
                        camera.stopVideoRecording()
                    } else {
                        camera.triggerShutter()
                    }
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(shutterAccessibilityLabel)
        .accessibilityAction { camera.triggerShutter() }
    }

    /// Il bottone di scatto usa un `DragGesture` (serve per il QuickTake, tenere premuto per
    /// avviare un video), non un `Button`: senza queste etichette esplicite VoiceOver non lo
    /// esporrebbe affatto come elemento azionabile.
    private var shutterAccessibilityLabel: String {
        if camera.mode == .video {
            return camera.isRecordingVideo ? String(localized: "Ferma registrazione") : String(localized: "Avvia registrazione")
        }
        return String(localized: "Scatta foto")
    }

    /// Al posto del badge del formato; lo spazio libero compare solo quando sta per finire.
    private var recordingBadge: some View {
        let minutes = Int(camera.recordingDuration) / 60
        let seconds = Int(camera.recordingDuration) % 60
        return VStack(spacing: 2) {
            Text(String(format: "%@ %02d:%02d", camera.isRecordingPaused ? "❚❚" : "●", minutes, seconds))
                .font(.footnote.monospacedDigit().weight(.semibold))
                .foregroundStyle(camera.isRecordingPaused ? .black : .white)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(camera.isRecordingPaused ? .yellow : .red, in: Capsule())
            if let left = camera.remainingMinutes, left < 10 {
                Text("\(left) min liberi")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.yellow)
            }
        }
        .allowsHitTesting(false)
    }

    /// Mentre l'accessorio esterno genera movimento, disabilita il tocco sugli altri controlli: il cursore
    /// sintetico di AssistiveTouch, scorrendo sullo schermo, può altrimenti "toccare" per sbaglio
    /// un bottone (es. flip fotocamera) che attraversa durante la rotazione.
    private func markDialActive() {
        isDialActive = true
        dialIdleTask?.cancel()
        dialIdleTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            if !Task.isCancelled { isDialActive = false }
        }
    }

    /// La mezza pressione dell'accessorio non è un evento dedicato: arriva come lo stesso
    /// macro di movimento ampio che `DialZoomController` distingue dalla rotazione della ghiera
    /// (vedi commento lì). La si tratta come un tap-to-focus sul punto attivo (il centro in
    /// Ampia, il riquadro "Zona" altrimenti), e si blocca con `markDialActive()` il tocco
    /// sintetico di AssistiveTouch che la accompagna: altrimenti quel tocco può sfiorare
    /// controlli reali sullo schermo, osservato cambiare la modalità di fuoco da MF a AF-S senza
    /// che l'utente lo intendesse.
    private func triggerHalfPressFocus() {
        EventLog.shared.add("Focus", "mezza pressione point=\(camera.defaultFocusPoint) area=\(camera.focusAreaMode) isDialActive=\(isDialActive)")
        camera.focus(at: camera.defaultFocusPoint)
        if camera.focusAreaMode == .wide {
            showFocusReticle(at: CGPoint(x: UIScreen.main.bounds.midX, y: UIScreen.main.bounds.midY))
        }
        markDialActive()
    }

    /// Posizione a schermo del riquadro "Zona", derivata dal punto dispositivo persistito.
    private var zoneScreenPoint: CGPoint {
        guard let layer = camera.previewLayer else {
            return CGPoint(x: UIScreen.main.bounds.midX, y: UIScreen.main.bounds.midY)
        }
        return layer.layerPointConverted(fromCaptureDevicePoint: camera.focusZonePoint)
    }

    /// Fine trascinamento del riquadro "Zona": converte lo schermo in punto dispositivo, lo
    /// persiste e innesca subito fuoco/esposizione lì, come un tocco.
    private func commitZonePosition(screenPoint: CGPoint) {
        draggedZoneScreenPoint = nil
        guard let layer = camera.previewLayer else { return }
        let devicePoint = layer.captureDevicePointConverted(fromLayerPoint: screenPoint)
        EventLog.shared.add("Focus", "trascinamento screen=\(screenPoint) device=\(devicePoint)")
        camera.focusZonePoint = devicePoint
        // Con il fuoco in Ampia il riquadro è solo di misurazione: trascinarlo non mette a fuoco.
        if camera.focusAreaMode == .zone { camera.focus(at: devicePoint) }
    }

    private func showFocusReticle(at point: CGPoint) {
        focusReticle = point
        focusReticleTask?.cancel()
        focusReticleTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            if !Task.isCancelled { focusReticle = nil }
        }
    }

    private var logOverlay: some View {
        VStack(alignment: .leading, spacing: 0) {
            let diagnosticFiles = DiagnosticsReporter.shared.savedFiles
            if !diagnosticFiles.isEmpty {
                // Pannello di debug non raggiungibile dall'utente normale: come il resto del
                // log, resta volutamente solo in italiano (vedi Fase 2).
                ShareLink(items: diagnosticFiles) {
                    Label("Esporta diagnostica (\(diagnosticFiles.count))", systemImage: "square.and.arrow.up")
                        .font(.caption2.weight(.medium))
                }
                .padding(8)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(log.entries.suffix(40)) { e in
                        Text("[\(e.source)] \(e.text)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.white)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 220)
        }
        .background(.black.opacity(0.6))
        .padding(.horizontal)
    }
}

extension View {
    /// Invisibile ma al suo posto, così gli altri comandi non si spostano quando parte la ripresa.
    func hiddenWhileRecording(_ isHidden: Bool) -> some View {
        opacity(isHidden ? 0 : 1)
            .allowsHitTesting(!isHidden)
            .accessibilityHidden(isHidden)
    }

    /// Area di tocco minima (44 pt, linee guida Apple) per i comandi della barra in alto.
    func topBarTarget() -> some View {
        frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
    }
}
