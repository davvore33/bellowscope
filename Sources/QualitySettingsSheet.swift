import SwiftUI
import UniformTypeIdentifiers

/// Foglio impostazioni qualità: formato foto (JPEG/HEIF/RAW) in modalità Foto,
/// risoluzione/fps video in modalità Video, LUT.
struct QualitySettingsSheet: View {
    @ObservedObject var camera: CameraController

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
                }
                if camera.mode == .photo {
                    Section("Formato foto") {
                        Picker("Formato", selection: Binding(
                            get: { camera.photoFormat },
                            set: { camera.setPhotoFormat($0) }
                        )) {
                            ForEach(PhotoFormat.allCases, id: \.self) { format in
                                Text(label(for: format))
                                    .tag(format)
                                    .disabled(format == .raw && !camera.isRawSupported)
                            }
                        }
                        .pickerStyle(.inline)
                    }

                    Section {
                        Picker("Spazio colore", selection: Binding(
                            get: { camera.photoColorSpace },
                            set: { camera.setPhotoColorSpace($0) }
                        )) {
                            ForEach(PhotoColorSpace.allCases, id: \.self) { space in
                                Text(verbatim: space.label).tag(space)
                            }
                        }
                        .disabled(camera.photoFormat == .raw)
                    } footer: {
                        Text("Vale per JPEG e HEIF. La fotocamera acquisisce in Display P3; sRGB e Adobe RGB sono convertiti al salvataggio. Il RAW non ha uno spazio colore fisso.")
                    }
                } else {
                    Section {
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
                    } footer: {
                        Text("Compaiono solo le opzioni che questo iPhone supporta con la risoluzione e gli fps scelti. ProRes e Apple Log richiedono un modello Pro.")
                    }

                    Section("Risoluzione video") {
                        Picker("Risoluzione", selection: Binding(
                            get: { camera.videoResolution },
                            set: { camera.setVideoResolution($0) }
                        )) {
                            ForEach(camera.availableVideoResolutions, id: \.self) { res in
                                Text("\(res.label) (\(res.dimensions.height)p)").tag(res)
                            }
                        }
                        .pickerStyle(.inline)
                    }

                    Section("Fotogrammi al secondo") {
                        Picker("fps", selection: Binding(
                            get: { camera.videoFrameRate },
                            set: { camera.setVideoFrameRate($0) }
                        )) {
                            ForEach(camera.availableFrameRates, id: \.self) { fps in
                                Text("\(fps) fps").tag(fps)
                            }
                        }
                        .pickerStyle(.inline)
                    }

                    Section {
                        HStack {
                            Text("HDR 10-bit")
                            Spacer()
                            Text(camera.isVideo10BitActive ? "Attivo" : "Non attivo")
                                .foregroundStyle(.secondary)
                        }
                    } footer: {
                        Text("Dipende dal toggle HDR in alto e dal supporto della combinazione risoluzione/fps scelta.")
                    }
                }
            }
            .navigationTitle("Qualità")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func label(for format: PhotoFormat) -> String {
        switch format {
        case .raw:
            if camera.isProRAWSupported { return String(localized: "RAW (Apple ProRAW)") }
            if camera.isRawSupported { return String(localized: "RAW") }
            return String(localized: "RAW (non disponibile)")
        default:
            return format.label
        }
    }
}

/// Schermata radice della libreria LUT: separata dalle altre impostazioni perché con molte LUT
/// importate l'albero può essere lungo, e non deve spingere giù il resto del pannello.
private struct LUTPickerScreen: View {
    @ObservedObject var camera: CameraController
    @State private var showLUTImporter = false

    var body: some View {
        Form {
            Section {
                Button("Importa LUT (.cube)…") { showLUTImporter = true }
            } footer: {
                Text("Formato .cube, lo stesso usato da DaVinci Resolve. Si vede in anteprima live e viene incorporata nelle foto salvate; non nei video, non in formato RAW.")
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
