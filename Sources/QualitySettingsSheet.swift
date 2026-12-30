import SwiftUI
import UniformTypeIdentifiers

/// Foglio impostazioni qualità: formato foto (JPEG/HEIF/RAW) in modalità Foto,
/// risoluzione/fps video in modalità Video, LUT.
struct QualitySettingsSheet: View {
    @ObservedObject var camera: CameraController
    @ObservedObject var location: LocationTagger
    @AppStorage(RingSettings.showZoom) private var showZoomRing = false
    @AppStorage(RingSettings.swapSides) private var swapRingSides = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        LUTPickerScreen(camera: camera)
                    } label: {
                        HStack {
                            Text("LUT")
                            Spacer()
                            Text(camera.activeLUTURL.map(LUTLibrary.title(for:)) ?? String(localized: "Originale"))
                                .foregroundStyle(.secondary)
                        }
                    }
                    if camera.mode == .photo {
                        Picker("Formato", selection: Binding(
                            get: { camera.photoFormat == .raw && !camera.isRawSupported ? .auto : camera.photoFormat },
                            set: { camera.setPhotoFormat($0) }
                        )) {
                            ForEach(PhotoFormat.allCases.filter { $0 != .raw || camera.isRawSupported }, id: \.self) { format in
                                Text(label(for: format)).tag(format)
                            }
                        }
                        Picker("Spazio colore", selection: Binding(
                            get: { camera.photoColorSpace },
                            set: { camera.setPhotoColorSpace($0) }
                        )) {
                            ForEach(PhotoColorSpace.allCases, id: \.self) { space in
                                Text(verbatim: space.label).tag(space)
                            }
                        }
                        .disabled(camera.photoFormat == .raw && camera.isRawSupported)
                    }
                } header: {
                    Text("Immagine")
                } footer: {
                    if camera.mode == .photo {
                        Text("Vale per JPEG e HEIF. La fotocamera acquisisce in Display P3; sRGB e Adobe RGB sono convertiti al salvataggio. Il RAW non ha uno spazio colore fisso.")
                    }
                }

                if camera.mode == .video {
                    Section {
                        Picker("Risoluzione", selection: Binding(
                            get: { camera.videoResolution },
                            set: { camera.setVideoResolution($0) }
                        )) {
                            ForEach(camera.availableVideoResolutions, id: \.self) { res in
                                Text("\(res.label) (\(res.dimensions.height)p)").tag(res)
                            }
                        }
                        Picker("Fotogrammi al secondo", selection: Binding(
                            get: { camera.videoFrameRate },
                            set: { camera.setVideoFrameRate($0) }
                        )) {
                            ForEach(camera.availableFrameRates, id: \.self) { fps in
                                Text("\(fps) fps").tag(fps)
                            }
                        }
                        Picker("Spazio colore", selection: Binding(
                            get: { camera.videoColorSpace },
                            set: { camera.setVideoColorSpace($0) }
                        )) {
                            ForEach(camera.availableVideoColorSpaces, id: \.self) { space in
                                Text(camera.unavailableVideoColorSpaces.contains(space) ? String(localized: "\(space.label) (non disponibile)") : space.label).tag(space)
                            }
                        }
                        Picker("Codec", selection: Binding(
                            get: { camera.videoCodec },
                            set: { camera.setVideoCodec($0) }
                        )) {
                            ForEach(camera.availableVideoCodecs, id: \.self) { codec in
                                Text(camera.unavailableVideoCodecs.contains(codec) ? String(localized: "\(codec.label) (non disponibile)") : codec.label).tag(codec)
                            }
                        }
                        Toggle("LUT nel video", isOn: Binding(
                            get: { camera.burnLUTInVideo },
                            set: { camera.setBurnLUTInVideo($0) }
                        ))
                        .disabled(!camera.canPauseRecording || camera.isRecordingVideo)
                        Toggle("Blocca obiettivo in ripresa", isOn: $camera.lockLensWhileRecording)
                            .disabled(camera.isRecordingVideo)
                        Picker("Stabilizzazione", selection: Binding(
                            get: { camera.availableStabilizations.contains(camera.videoStabilization) ? camera.videoStabilization : .off },
                            set: { camera.setVideoStabilization($0) }
                        )) {
                            ForEach(camera.availableStabilizations, id: \.self) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .disabled(camera.isRecordingVideo)
                        HStack {
                            Text("HDR 10-bit")
                            Spacer()
                            Text(camera.isVideo10BitActive ? "Attivo" : "Non attivo")
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("Video")
                    } footer: {
                        Text("Compaiono solo le opzioni che questo iPhone supporta con la risoluzione e gli fps scelti. ProRes e Apple Log richiedono un modello Pro. HDR 10-bit dipende anche da HDR nel menu Q. La LUT nel video registra in SDR e non è disponibile con ProRes e Apple Log.")
                    }
                }

                if camera.mode == .video {
                    audioSection
                }

                Section {
                    Picker("Area fuoco", selection: Binding(
                        get: { camera.focusAreaMode },
                        set: { camera.focusAreaMode = $0 }
                    )) {
                        ForEach(FocusAreaMode.allCases, id: \.self) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    Picker("Misurazione", selection: Binding(
                        get: { camera.meteringMode },
                        set: { camera.meteringMode = $0 }
                    )) {
                        ForEach(FocusAreaMode.allCases, id: \.self) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                } header: {
                    Text("Fuoco ed esposizione")
                } footer: {
                    Text("In Zona un riquadro sull'anteprima, lo stesso per fuoco ed esposizione, resta dove lo trascini. In Ampia l'esposizione considera tutta la scena.")
                }

                Section {
                    Toggle("Posizione GPS", isOn: Binding(
                        get: { location.isEnabled },
                        set: { location.setEnabled($0) }
                    ))
                } header: {
                    Text("Metadati")
                } footer: {
                    Text("Scrive la posizione in foto e video. Chi riceve i file può leggerla.")
                }

                Section {
                    Toggle("Ghiera zoom", isOn: $showZoomRing)
                    Toggle("Inverti i lati", isOn: $swapRingSides)
                } header: {
                    Text("Comandi")
                } footer: {
                    Text("La ghiera fuoco compare da sola in MF. La ghiera zoom parte spenta a ogni avvio: per tenerla, salvala in un profilo.")
                }

                Section {
                    NavigationLink("Sperimentale") {
                        Form {
                            Section {
                                Toggle("Zebra", isOn: Binding(
                                    get: { camera.isZebraEnabled },
                                    set: { camera.setZebraEnabled($0) }
                                ))
                            } footer: {
                                Text("Segna le zone bruciate. L'analisi dei fotogrammi è ancora lenta e le strisce seguono l'immagine con ritardo.")
                            }
                            Section {
                                Button("Misura le prestazioni") {
                                    dismiss()
                                    Task { await camera.runPerformanceMeasure() }
                                }
                                .disabled(camera.isRecordingVideo || camera.isMeasuring)
                                if let report = camera.performanceReport {
                                    Text(verbatim: report)
                                        .font(.caption.monospacedDigit())
                                        .textSelection(.enabled)
                                    ShareLink(item: report) { Label("Condividi la misura", systemImage: "square.and.arrow.up") }
                                }
                            } footer: {
                                Text("Dura circa un minuto: passa più volte tra Foto e Video e misura il carico. Non toccare il telefono.")
                            }
                            if camera.lastRecordingReport != nil || camera.audioRoute != nil {
                                Section {
                                    if let report = camera.lastRecordingReport {
                                        Text(verbatim: report)
                                            .font(.footnote.monospacedDigit())
                                            .textSelection(.enabled)
                                    }
                                    if let route = camera.audioRoute {
                                        Text("Ultimo ingresso audio: \(route)")
                                            .font(.footnote)
                                            .textSelection(.enabled)
                                    }
                                } header: {
                                    Text("Misure dell'ultima ripresa")
                                }
                            }
                        }
                        .navigationTitle("Sperimentale")
                    }
                }

                Section {
                    Link(destination: URL(string: "https://youtu.be/XcxfwRMCMzE")!) {
                        Label("Tutorial (video, in inglese)", systemImage: "play.circle")
                    }
                    NavigationLink("Informazioni") { AboutView() }
                }
            }
            .alert("Posizione non autorizzata", isPresented: $location.isDenied) {
                Button("Apri Impostazioni") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                Button("OK", role: .cancel) {}
            } message: {
                Text("Abilita la posizione per Bellowscope nelle Impostazioni di iOS.")
            }
            .navigationTitle("Impostazioni")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var audioSection: some View {
        Section {
            Toggle("Monitor audio", isOn: Binding(
                get: { camera.audioMonitor },
                set: { camera.setAudioMonitor($0) }
            ))
            Picker("Ingresso", selection: Binding(
                get: { camera.audioInputPreference },
                set: { camera.setAudioInputPreference($0) }
            )) {
                ForEach(AudioInputPreference.allCases, id: \.self) { preference in
                    Text(preference.label).tag(preference)
                }
            }
            Picker("Qualità audio", selection: $camera.audioQuality) {
                ForEach(AudioQuality.allCases, id: \.self) { quality in
                    Text(quality.label).tag(quality)
                }
            }
            if #available(iOS 18.0, *) {
                Picker("Microfono", selection: Binding(
                    get: { camera.audioStereo },
                    set: { camera.setAudioStereo($0) }
                )) {
                    Text("Mono").tag(false)
                    Text("Stereo").tag(true)
                }
                // iOS li applica solo ai microfoni del telefono.
                .disabled(camera.audioInputInfo?.isExternal == true)
                if camera.audioStereo, camera.audioInputInfo?.isExternal != true {
                    Toggle("Riduzione vento", isOn: Binding(
                        get: { camera.windReduction },
                        set: { camera.setWindReduction($0) }
                    ))
                }
            }
            if camera.audioChannelCount > 1 {
                ForEach(0..<camera.audioChannelCount, id: \.self) { channel in
                    Toggle("Canale \(channel + 1)", isOn: Binding(
                        get: { !camera.disabledAudioChannels.contains(channel) },
                        set: { isOn in
                            if isOn {
                                camera.disabledAudioChannels.remove(channel)
                            } else {
                                camera.disabledAudioChannels.insert(channel)
                            }
                        }
                    ))
                }
            }
        } header: {
            Text("Audio")
        } footer: {
            if camera.canPauseRecording {
                Text("Col monitor acceso la musica di altre app si ferma. I canali compaiono quando il microfono è collegato.")
            } else {
                Text("Disponibile in Video, non con ProRes o Apple Log.")
            }
        }
        .disabled(!camera.canPauseRecording || camera.isRecordingVideo)
    }

    private func label(for format: PhotoFormat) -> String {
        format == .raw && camera.isProRAWSupported ? String(localized: "RAW (Apple ProRAW)") : format.label
    }
}

/// Schermata radice della libreria LUT: separata dalle altre impostazioni perché con molte LUT
/// importate l'albero può essere lungo, e non deve spingere giù il resto del pannello.
struct LUTPickerScreen: View {
    @ObservedObject var camera: CameraController
    @State private var showLUTImporter = false

    var body: some View {
        Form {
            Section {
                Button("Importa LUT (.cube)…") { showLUTImporter = true }
            } footer: {
                Text("Formato .cube, lo stesso usato da DaVinci Resolve. Si vede in anteprima live e viene incorporata nelle foto salvate, non in formato RAW. Nei video solo se attivi LUT nel video.")
            }

            Section {
                LUTRow(title: String(localized: "Originale"), isSelected: camera.activeLUTURL == nil) {
                    camera.setActiveLUT(nil)
                }
                LUTFolderRows(camera: camera, node: LUTLibrary.buildTree())
            }
        }
        .navigationTitle("LUT")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showLUTImporter, allowedContentTypes: [UTType(filenameExtension: "cube") ?? .data]) { result in
            if case .success(let url) = result {
                camera.importLUT(from: url)
            }
        }
        .alert("LUT non valida", isPresented: Binding(
            get: { camera.lutError != nil },
            set: { if !$0 { camera.lutError = nil } }
        )) {
            Button("OK") { camera.lutError = nil }
        } message: {
            Text(camera.lutError ?? "")
        }
    }
}

/// Una sottocartella annidata qualunque: stesse righe della radice (sottocartelle + LUT),
/// cosi' la navigazione scende a qualunque profondità abbia davvero il filesystem.
private struct LUTFolderScreen: View {
    @ObservedObject var camera: CameraController
    let node: LUTFolderNode

    var body: some View {
        Form {
            Section {
                LUTFolderRows(camera: camera, node: node)
            }
        }
        .navigationTitle(node.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Le righe di un livello dell'albero: una NavigationLink per ogni sottocartella, una riga
/// selezionabile per ogni LUT di questo livello. Riutilizzata sia alla radice che annidata.
private struct LUTFolderRows: View {
    @ObservedObject var camera: CameraController
    let node: LUTFolderNode

    var body: some View {
        ForEach(node.subfolders) { sub in
            NavigationLink(sub.name) {
                LUTFolderScreen(camera: camera, node: sub)
            }
        }
        ForEach(node.luts, id: \.self) { url in
            LUTRow(title: LUTLibrary.title(for: url), isSelected: camera.activeLUTURL == url) {
                camera.setActiveLUT(url)
            }
        }
    }
}

private struct LUTRow: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark").foregroundStyle(.blue)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
