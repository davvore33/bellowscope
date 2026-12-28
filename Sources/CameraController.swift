import AVFoundation
import CoreImage
import ImageIO
import Photos
import UniformTypeIdentifiers

enum CaptureMode {
    case photo
    case video
}

enum PhotoFormat: String, CaseIterable {
    case auto, jpeg, heif, raw

    var label: String {
        switch self {
        case .auto: return String(localized: "Auto")
        case .jpeg: return String(localized: "JPEG")
        case .heif: return String(localized: "HEIF")
        case .raw: return String(localized: "RAW")
        }
    }
}

/// Risoluzioni video candidate: nella UI compaiono solo quelle che il sensore corrente supporta
/// davvero (vedi `computeAvailableResolutions`), per non offrire combinazioni finte.
enum VideoResolution: Int, CaseIterable, Comparable {
    case p720 = 720
    case p1080 = 1080
    case p1440 = 1440
    case p2160 = 2160

    var label: String {
        switch self {
        case .p720: return String(localized: "HD")
        case .p1080: return String(localized: "FHD")
        case .p1440: return String(localized: "2K")
        case .p2160: return String(localized: "4K")
        }
    }

    var dimensions: (width: Int32, height: Int32) {
        switch self {
        case .p720: return (1280, 720)
        case .p1080: return (1920, 1080)
        case .p1440: return (2560, 1440)
        case .p2160: return (3840, 2160)
        }
    }

    static func < (lhs: VideoResolution, rhs: VideoResolution) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Non @MainActor: la sessione AVFoundation vive sulla sua coda dedicata (`sessionQueue`),
/// come da pattern Apple; gli aggiornamenti verso la UI saltano sul MainActor caso per caso.
///
/// Usa il dispositivo virtuale multi-obiettivo più ricco disponibile (triplo > dual-wide > singolo),
/// per includere l'ultra-wide (0.5×) quando il sensore ce l'ha. Il passaggio tra obiettivi fisici ai
/// punti di switch-over è sfumato da iOS **solo** se il fattore di zoom viene cambiato con
/// `ramp(toVideoZoomFactor:)`: un'assegnazione diretta di `videoZoomFactor` lì produce un salto di
/// inquadratura visibile. Per questo `applyZoom` usa sempre `ramp`, mai l'assegnazione diretta.
/// Oltre il limite ottico disponibile lo zoom resta comunque digitale (crop + upscale nell'ISP).
final class CameraController: NSObject, ObservableObject {
    let session = AVCaptureSession()

    @Published var zoomFactor: CGFloat = 1.0
    @Published var zoomStops: [CGFloat] = [1.0]
    @Published var position: AVCaptureDevice.Position = .back
    @Published var errorMessage: String?
    /// true quando `errorMessage` riguarda un permesso negato (fotocamera/microfono/Rullino):
    /// la UI offre in quel caso anche un bottone "Apri Impostazioni".
    @Published var errorNeedsSettings = false
    @Published var isMicrophoneAuthorized = true

    @Published var mode: CaptureMode = .photo
    @Published var flashMode: AVCaptureDevice.FlashMode = .auto
    @Published var isLivePhotoEnabled = false
    @Published var isLivePhotoSupported = false
    @Published var isHDREnabled = true
    @Published var isHDRSupported = false
    @Published var timerSeconds = 0
    @Published var countdownRemaining: Int?
    @Published var isRecordingVideo = false
    @Published var recordingDuration: TimeInterval = 0
    @Published var focusPoint: CGPoint?
    /// Specchia `ProcessInfo.processInfo.thermalState`: in `.critical` interrompiamo da soli la
    /// registrazione (salvando quanto già girato) invece di rischiare che sia il sistema a farlo
    /// in modo brusco durante una ripresa 4K+LUT prolungata.
    @Published var thermalState: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState

    /// Persistito: resta la scelta dell'utente tra un lancio e l'altro.
    @Published var photoFormat: PhotoFormat = .auto {
        didSet { UserDefaults.standard.set(photoFormat.rawValue, forKey: DefaultsKey.photoFormat.rawValue) }
    }
    @Published var isRawSupported = false
    @Published var isProRAWSupported = false

    /// Persistiti: `configureSession`/`setVideoResolution` li trattano già come "preferenza
    /// dell'utente da onorare se il sensore corrente la supporta", esattamente il ruolo che
    /// serve per leggerli da `UserDefaults` prima che la sessione si configuri.
    @Published var videoResolution: VideoResolution = .p1080 {
        didSet { UserDefaults.standard.set(videoResolution.rawValue, forKey: DefaultsKey.videoResolution.rawValue) }
    }
    @Published var availableVideoResolutions: [VideoResolution] = [.p1080]
    @Published var videoFrameRate = 30 {
        didSet { UserDefaults.standard.set(videoFrameRate, forKey: DefaultsKey.videoFrameRate.rawValue) }
    }
    @Published var availableFrameRates: [Int] = [30]
    @Published var isVideo10BitActive = false

    @Published var isHistogramEnabled = false
    @Published var histogram = ChannelHistogram(red: [], green: [], blue: [])
    @Published var isZebraEnabled = false
    @Published var zebraCells: [Bool] = []
    @Published var zebraCols = 0
    @Published var zebraRows = 0

    /// Incrementato ad ogni scatto reale (vedi `willCapturePhotoFor`): la UI vi si aggancia per
    /// il flash bianco e il feedback aptico, lo stesso momento in cui l'app Fotocamere di sistema
    /// fa scattare il proprio.
    @Published var captureFlashTick = 0

    /// Incrementato ad ogni cambiamento della libreria LUT su disco (import, pulizia): la UI
    /// ricostruisce l'albero delle cartelle da `LUTLibrary.buildTree()` quando cambia.
    @Published var lutLibraryVersion = 0
    /// Persistita come path assoluto: `Documents/` è stabile tra un lancio e l'altro sullo
    /// stesso dispositivo. Se il file non esiste più (LUT cancellata), `loadPersistedSettings`
    /// semplicemente non la riattiva, invece di puntare a un URL morto.
    @Published var activeLUTURL: URL? {
        didSet { UserDefaults.standard.set(activeLUTURL?.path, forKey: DefaultsKey.activeLUTPath.rawValue) }
    }
    @Published var lutError: String?

    private enum DefaultsKey: String {
        case photoFormat, videoResolution, videoFrameRate, activeLUTPath
    }

    private static let maxZoomByPosition: [AVCaptureDevice.Position: CGFloat] = [
        .back: 10.0,
        .front: 2.0,
    ]

    private let sessionQueue = DispatchQueue(label: "local.rangefinder.Rangefinder.session")
    private let photoOutput = AVCapturePhotoOutput()
    private let movieOutput = AVCaptureMovieFileOutput()
    private let frameAnalyzer = FrameAnalyzer()
    let lutRenderer = LUTPreviewRenderer()
    private let lutBakeContext = CIContext()
    /// Accesso solo da `sessionQueue`: la LUT applicata allo scatto, tenuta in parallelo a quella
    /// (uguale) già passata a `lutRenderer` per l'anteprima live.
    private var activeLUT: LUT3D?
    private var device: AVCaptureDevice?
    private var currentInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    /// Min/max in spazio "display" (quello che vede l'utente: .5-10× dietro, 1-2× davanti).
    /// Aggiornati in `configureSession`/`refreshZoomRange`.
    private var minZoom: CGFloat = 1.0
    private var maxZoom: CGFloat = 1.0
    /// Sui dispositivi virtuali multi-obiettivo (dual-wide/triple), `videoZoomFactor` del device
    /// NON usa 1.0 come riferimento per l'obiettivo "principale": usa 1.0 per l'obiettivo più
    /// grandangolare (l'ultra-wide, se presente), e passa a quello principale esattamente al primo
    /// valore di `virtualDeviceSwitchOverVideoZoomFactors` (osservato: 2.0 su iPhone 15 non-Pro).
    /// `zoomFactorBase` è quel valore: serve per convertire tra il fattore "display" (.5/1/2/5/10,
    /// quello mostrato in UI) e il `videoZoomFactor` reale da passare al device. Su un obiettivo
    /// singolo (front, o back senza ultra-wide) vale 1.0 e la conversione è un no-op.
    private var zoomFactorBase: CGFloat = 1.0
    private var recordingTimerTask: Task<Void, Never>?
    private var recordingStart: Date?

    /// Coordina la coppia foto+video di una Live Photo: i due delegate (`didFinishProcessingPhoto`
    /// e `didFinishProcessingLivePhotoMovie`) arrivano separatamente, e vanno salvati insieme in un
    /// solo PHAsset solo quando entrambi i pezzi attesi sono pronti. Accesso solo da `sessionQueue`.
    private struct PendingCapture {
        let expectsLivePhoto: Bool
        var photoData: Data?
        var livePhotoURL: URL?

        var isReady: Bool {
            photoData != nil && (!expectsLivePhoto || livePhotoURL != nil)
        }
    }
    private var pendingCapture: PendingCapture?
    private var thermalObserverToken: NSObjectProtocol?

    override init() {
        super.init()
        loadPersistedSettings()
        frameAnalyzer.onHistogram = { [weak self] histogram in
            Task { @MainActor in self?.histogram = histogram }
        }
        frameAnalyzer.onZebraCells = { [weak self] cells, cols, rows in
            Task { @MainActor in
                self?.zebraCells = cells
                self?.zebraCols = cols
                self?.zebraRows = rows
            }
        }
        thermalObserverToken = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let state = ProcessInfo.processInfo.thermalState
                self.thermalState = state
                EventLog.shared.add("Termico", "Stato termico: \(state.label)")
                if state == .critical, self.isRecordingVideo {
                    EventLog.shared.add("Termico", "Registrazione interrotta per stato termico critico")
                    self.stopVideoRecording()
                }
            }
        }
    }

    deinit {
        if let thermalObserverToken {
            NotificationCenter.default.removeObserver(thermalObserverToken)
        }
    }

    /// Chiamata una sola volta, prima che la sessione si configuri: i valori letti qui diventano
    /// la "preferenza dell'utente da onorare se il sensore la supporta", lo stesso ruolo che
    /// `configureSession` già dà ai valori di default `= .p1080` ecc. qui sopra.
    private func loadPersistedSettings() {
        let d = UserDefaults.standard
        if let raw = d.string(forKey: DefaultsKey.photoFormat.rawValue), let format = PhotoFormat(rawValue: raw) {
            photoFormat = format
        }
        if d.object(forKey: DefaultsKey.videoResolution.rawValue) != nil,
           let resolution = VideoResolution(rawValue: d.integer(forKey: DefaultsKey.videoResolution.rawValue)) {
            videoResolution = resolution
        }
        if d.object(forKey: DefaultsKey.videoFrameRate.rawValue) != nil {
            videoFrameRate = d.integer(forKey: DefaultsKey.videoFrameRate.rawValue)
        }
        if let path = d.string(forKey: DefaultsKey.activeLUTPath.rawValue) {
            let url = URL(fileURLWithPath: path)
            if FileManager.default.fileExists(atPath: url.path) {
                setActiveLUT(url)
            }
        }
    }

    func refreshAvailableLUTs() {
        Task { @MainActor in self.lutLibraryVersion += 1 }
    }

    /// `pickedURL` viene dal document picker (file ".cube", lo stesso formato usato anche da
    /// DaVinci Resolve): lo valida, lo copia nella libreria locale e lo attiva subito.
    func importLUT(from pickedURL: URL) {
        sessionQueue.async {
            do {
                let stored = try LUTLibrary.importLUT(from: pickedURL)
                self.refreshAvailableLUTs()
                self.setActiveLUT(stored)
            } catch {
                Task { @MainActor in self.lutError = error.localizedDescription }
            }
        }
    }

    /// `nil` per tornare all'immagine originale (nessuna LUT).
    func setActiveLUT(_ url: URL?) {
        sessionQueue.async {
            guard let url else {
                self.activeLUT = nil
                self.lutRenderer.setLUT(nil)
                self.lutRenderer.isActive = false
                Task { @MainActor in
                    self.activeLUTURL = nil
                    self.lutError = nil
                }
                return
            }
            do {
                let lut = try LUTParser.parse(contentsOf: url, title: LUTLibrary.title(for: url))
                self.activeLUT = lut
                self.lutRenderer.setLUT(lut)
                self.lutRenderer.isActive = true
                Task { @MainActor in
                    self.activeLUTURL = url
                    self.lutError = nil
                }
            } catch {
                Task { @MainActor in self.lutError = error.localizedDescription }
            }
        }
    }

    /// Applica la LUT attiva (se c'è una, e lo scatto non è RAW: il RAW resta volutamente
    /// intatto, è pensato per la color grading in post) ricodificando nello stesso contenitore
    /// (HEIC/JPEG) dei dati originali.
    private func applyLUTIfNeeded(to data: Data) -> Data {
        guard let activeLUT, photoFormat != .raw,
              let filter = CIFilter(name: "CIColorCube") else { return data }
        let cubeData = activeLUT.rgbaData.withUnsafeBufferPointer { Data(buffer: $0) }
        filter.setValue(activeLUT.size, forKey: "inputCubeDimension")
        filter.setValue(cubeData, forKey: "inputCubeData")

        guard let ciImage = CIImage(data: data) else { return data }
        filter.setValue(ciImage, forKey: kCIInputImageKey)
        guard let output = filter.outputImage?.cropped(to: ciImage.extent) else { return data }

        let colorSpace = ciImage.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let sourceType = CGImageSourceCreateWithData(data as CFData, nil).flatMap(CGImageSourceGetType) as String?
        let wantsHEIF = sourceType == UTType.heic.identifier

        if wantsHEIF, let heif = lutBakeContext.heifRepresentation(of: output, format: .RGBA8, colorSpace: colorSpace) {
            return heif
        }
        return lutBakeContext.jpegRepresentation(of: output, colorSpace: colorSpace) ?? data
    }

    func setHistogramEnabled(_ enabled: Bool) {
        frameAnalyzer.isHistogramEnabled = enabled
        Task { @MainActor in
            self.isHistogramEnabled = enabled
            if !enabled { self.histogram = ChannelHistogram(red: [], green: [], blue: []) }
        }
    }

    func setZebraEnabled(_ enabled: Bool) {
        frameAnalyzer.isZebraEnabled = enabled
        Task { @MainActor in
            self.isZebraEnabled = enabled
            if !enabled { self.zebraCells = [] }
        }
    }

    func requestAccessAndConfigure() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureSession(position: .back)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor in
                    guard let self else { return }
                    if granted {
                        self.configureSession(position: .back)
                    } else {
                        self.reportPermissionDenied(String(localized: "Accesso alla fotocamera negato."))
                    }
                }
            }
        default:
            reportPermissionDenied(String(localized: "Accesso alla fotocamera negato."))
        }

        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            break
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                guard !granted else { return }
                Task { @MainActor in self?.isMicrophoneAuthorized = false }
            }
        default:
            Task { @MainActor in self.isMicrophoneAuthorized = false }
        }

        PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] status in
            guard status != .authorized, status != .limited else { return }
            Task { @MainActor in
                self?.reportPermissionDenied(String(localized: "Accesso al Rullino negato: le foto e i video scattati non potranno essere salvati."))
            }
        }
    }

    /// Hop esplicito sul MainActor per i due `@Published` coinvolti: `CameraController` non è
    /// `@MainActor` (vedi il commento sulla classe), quindi ogni scrittura verso la UI passa da
    /// qui come il resto del file, anche quando la chiamata arriva già dal MainActor. `message`
    /// arriva già localizzato dal chiamante: qui si aggiunge solo il suffisso condiviso.
    private func reportPermissionDenied(_ message: String) {
        Task { @MainActor in
            self.errorMessage = String(localized: "\(message) Abilitalo in Impostazioni.")
            self.errorNeedsSettings = true
        }
    }

    /// Passa da posteriore ad anteriore e viceversa, ricreando solo l'input (la sessione resta attiva).
    func toggleCameraPosition() {
        configureSession(position: position == .back ? .front : .back)
    }

    func setMode(_ newMode: CaptureMode) {
        Task { @MainActor in self.mode = newMode }
    }

    /// Azione unica dello scatto, usata dal bottone a schermo, dal tasto volume fisico e dai
    /// pulsanti GCMouse: scatta una foto in modalità Foto, avvia/ferma la registrazione in Video.
    func triggerShutter() {
        switch mode {
        case .photo:
            capturePhoto()
        case .video:
            if isRecordingVideo {
                stopVideoRecording()
            } else {
                startVideoRecording()
            }
        }
    }

    func cycleFlashMode() {
        let order: [AVCaptureDevice.FlashMode] = [.auto, .on, .off]
        let next = order[(order.firstIndex(of: flashMode).map { $0 + 1 } ?? 0) % order.count]
        Task { @MainActor in self.flashMode = next }
    }

    /// Priorità esplicita per tipo (non l'ordine di `DiscoverySession`, non garantito): triplo e
    /// dual-wide includono l'ultra-wide (0.5×) quando il sensore ce l'ha, altrimenti si ripiega
    /// sull'obiettivo singolo.
    private static func preferredDevice(for position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        if position == .back {
            return AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        }
        return AVCaptureDevice.default(.builtInTrueDepthCamera, for: .video, position: .front)
            ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
    }

    private func configureSession(position: AVCaptureDevice.Position) {
        sessionQueue.async {
            guard let device = Self.preferredDevice(for: position),
                  let input = try? AVCaptureDeviceInput(device: device) else {
                Task { @MainActor in
                    self.errorMessage = position == .back
                        ? String(localized: "Nessuna fotocamera posteriore disponibile.")
                        : String(localized: "Nessuna fotocamera anteriore disponibile.")
                }
                return
            }

            self.session.beginConfiguration()
            // .inputPriority invece di un preset fisso: lasciamo che sia `activeFormat`
            // (scelto da `applyVideoFormat`) a determinare risoluzione/fps, non il preset.
            self.session.sessionPreset = .inputPriority
            let oldInput = self.currentInput
            if let oldInput {
                self.session.removeInput(oldInput)
            }
            guard self.session.canAddInput(input) else {
                // Il nuovo input non è utilizzabile: ripristina quello vecchio invece di lasciare
                // la sessione senza alcun input video (altrimenti l'anteprima resta bloccata/nera
                // finché l'app non viene riavviata).
                if let oldInput, self.session.canAddInput(oldInput) {
                    self.session.addInput(oldInput)
                }
                self.session.commitConfiguration()
                Task { @MainActor in self.errorMessage = String(localized: "Impossibile usare questa fotocamera.") }
                return
            }
            self.session.addInput(input)
            self.currentInput = input

            if self.audioInput == nil, let mic = AVCaptureDevice.default(for: .audio), let micInput = try? AVCaptureDeviceInput(device: mic), self.session.canAddInput(micInput) {
                self.session.addInput(micInput)
                self.audioInput = micInput
            }
            if self.session.canAddOutput(self.photoOutput), !self.session.outputs.contains(self.photoOutput) {
                self.session.addOutput(self.photoOutput)
            }
            if self.session.canAddOutput(self.movieOutput), !self.session.outputs.contains(self.movieOutput) {
                self.session.addOutput(self.movieOutput)
            }
            if self.session.canAddOutput(self.frameAnalyzer.output), !self.session.outputs.contains(self.frameAnalyzer.output) {
                self.session.addOutput(self.frameAnalyzer.output)
            }
            if let connection = self.frameAnalyzer.output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
            if self.session.canAddOutput(self.lutRenderer.output), !self.session.outputs.contains(self.lutRenderer.output) {
                self.session.addOutput(self.lutRenderer.output)
            }
            if let connection = self.lutRenderer.output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
            self.lutRenderer.setMirrored(position == .front)
            self.session.commitConfiguration()

            self.device = device

            // isAppleProRAWEnabled va impostata prima di startRunning (richiede una riconfigurazione
            // lunga della pipeline): solo dopo compargono i formati ProRAW in availableRawPhotoPixelFormatTypes.
            let livePhotoSupported = self.photoOutput.isLivePhotoCaptureSupported
            self.photoOutput.isLivePhotoCaptureEnabled = livePhotoSupported
            let proRawSupported = self.photoOutput.isAppleProRAWSupported
            if proRawSupported {
                self.photoOutput.isAppleProRAWEnabled = true
            }

            // Letto PRIMA di `applyVideoFormat`: min/maxAvailableVideoZoomFactor possono dipendere
            // dall'`activeFormat` attivo in quel momento, e il formato di default del device (quello
            // scelto da iOS all'apertura, prima che lo rimpiazziamo con uno dei nostri candidati
            // video) è quello con il range più ampio.
            self.zoomFactorBase = device.virtualDeviceSwitchOverVideoZoomFactors.first.map { CGFloat($0.doubleValue) } ?? 1.0
            let desiredMax = Self.maxZoomByPosition[position] ?? 2.0
            self.maxZoom = min(desiredMax, ZoomMath.displayZoom(fromDevice: device.maxAvailableVideoZoomFactor, base: self.zoomFactorBase))
            self.minZoom = ZoomMath.displayZoom(fromDevice: device.minAvailableVideoZoomFactor, base: self.zoomFactorBase)
            Task { @MainActor in
                EventLog.shared.add("Camera", "device=\(device.deviceType.rawValue) switchOver=\(device.virtualDeviceSwitchOverVideoZoomFactors) deviceMin/Max=\(device.minAvailableVideoZoomFactor)/\(device.maxAvailableVideoZoomFactor) displayMin/Max=\(self.minZoom)/\(self.maxZoom)")
            }

            let resolutions = self.computeAvailableResolutions(for: device)
            let resolution = resolutions.contains(self.videoResolution) ? self.videoResolution : (resolutions.first(where: { $0 == .p1080 }) ?? resolutions.first ?? .p1080)
            let frameRates = self.computeAvailableFrameRates(for: device, resolution: resolution)
            let frameRate = frameRates.contains(self.videoFrameRate) ? self.videoFrameRate : (frameRates.first ?? 30)
            self.applyVideoFormat(resolution: resolution, frameRate: frameRate, hdrPreferred: self.isHDREnabled)

            // Inquadratura iniziale sempre a 1×, anche quando l'ultra-wide (0.5×) è disponibile:
            // è il comportamento standard di Fotocamere, non il minimo tecnico del device.
            self.applyZoom(1.0, on: device, rate: 64)
            self.applyHDRPreference(on: device, enabled: self.isHDREnabled)
            if !self.session.isRunning {
                self.session.startRunning()
            }

            let stops = ZoomMath.zoomStops(minZoom: self.minZoom, maxZoom: self.maxZoom)
            let hdrSupported = device.activeFormat.isVideoHDRSupported
            let rawTypes = self.photoOutput.availableRawPhotoPixelFormatTypes
            Task { @MainActor in
                self.position = position
                self.zoomStops = stops
                self.isLivePhotoSupported = livePhotoSupported
                self.isHDRSupported = hdrSupported
                self.isRawSupported = !rawTypes.isEmpty
                self.isProRAWSupported = proRawSupported
                self.availableVideoResolutions = resolutions
                self.videoResolution = resolution
                self.availableFrameRates = frameRates
                self.videoFrameRate = frameRate
                self.isVideo10BitActive = self.isHDREnabled && hdrSupported
            }
        }
    }

    /// Chiamata su `sessionQueue`: risoluzioni (tra quelle candidate) effettivamente supportate
    /// dal sensore attuale, scansionando `device.formats` invece di darle per scontate.
    private func computeAvailableResolutions(for device: AVCaptureDevice) -> [VideoResolution] {
        VideoResolution.allCases.filter { resolution in
            device.formats.contains { format in
                let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                return d.width == resolution.dimensions.width && d.height == resolution.dimensions.height
            }
        }
    }

    /// Chiamata su `sessionQueue`: fps candidati (24/25/30/60) realmente coperti da almeno un
    /// formato con le dimensioni richieste.
    private func computeAvailableFrameRates(for device: AVCaptureDevice, resolution: VideoResolution) -> [Int] {
        let dims = resolution.dimensions
        let formats = device.formats.filter { format in
            let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return d.width == dims.width && d.height == dims.height
        }
        return [24, 25, 30, 60].filter { fps in
            formats.contains { format in
                format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= Double(fps) && Double(fps) <= $0.maxFrameRate }
            }
        }
    }

    /// Chiamata su `sessionQueue`: sceglie l'`activeFormat` con le dimensioni/fps richiesti
    /// (preferendo uno HDR-capable se l'HDR è attivo), e aggiorna il codec del file video di
    /// conseguenza (HEVC 10-bit quando l'HDR è effettivamente applicabile, altrimenti H.264).
    private func applyVideoFormat(resolution: VideoResolution, frameRate: Int, hdrPreferred: Bool) {
        guard let device = device else { return }
        let dims = resolution.dimensions
        let candidates = device.formats.filter { format in
            let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard d.width == dims.width, d.height == dims.height else { return false }
            return format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= Double(frameRate) && Double(frameRate) <= $0.maxFrameRate }
        }
        guard let chosen = (hdrPreferred ? candidates.first(where: { $0.isVideoHDRSupported }) : nil) ?? candidates.first else { return }

        do {
            try device.lockForConfiguration()
            device.activeFormat = chosen
            let duration = CMTime(value: 1, timescale: CMTimeScale(frameRate))
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
            device.unlockForConfiguration()
        } catch {
            return
        }

        let usesHDR = hdrPreferred && chosen.isVideoHDRSupported
        let codec: AVVideoCodecType = usesHDR ? .hevc : .h264
        if let connection = movieOutput.connection(with: .video), movieOutput.availableVideoCodecTypes.contains(codec) {
            movieOutput.setOutputSettings([AVVideoCodecKey: codec], for: connection)
        }
        Task { @MainActor in self.isVideo10BitActive = usesHDR }
    }

    func setVideoResolution(_ resolution: VideoResolution) {
        sessionQueue.async {
            guard let device = self.device else { return }
            let frameRates = self.computeAvailableFrameRates(for: device, resolution: resolution)
            let frameRate = frameRates.contains(self.videoFrameRate) ? self.videoFrameRate : (frameRates.first ?? 30)
            self.applyVideoFormat(resolution: resolution, frameRate: frameRate, hdrPreferred: self.isHDREnabled)
            self.refreshZoomRange(for: device, position: self.position)
            Task { @MainActor in
                self.videoResolution = resolution
                self.availableFrameRates = frameRates
                self.videoFrameRate = frameRate
            }
        }
    }

    func setVideoFrameRate(_ frameRate: Int) {
        sessionQueue.async {
            guard let device = self.device else { return }
            self.applyVideoFormat(resolution: self.videoResolution, frameRate: frameRate, hdrPreferred: self.isHDREnabled)
            self.refreshZoomRange(for: device, position: self.position)
            Task { @MainActor in self.videoFrameRate = frameRate }
        }
    }

    func setPhotoFormat(_ format: PhotoFormat) {
        Task { @MainActor in self.photoFormat = format }
    }

    private func applyHDRPreference(on device: AVCaptureDevice, enabled: Bool) {
        guard device.activeFormat.isVideoHDRSupported else { return }
        do {
            try device.lockForConfiguration()
            device.automaticallyAdjustsVideoHDREnabled = false
            device.isVideoHDREnabled = enabled
            device.unlockForConfiguration()
        } catch {
            return
        }
    }

    /// Cambiare l'HDR può richiedere di ripescare un `activeFormat` diverso (uno HDR-capable se
    /// si accende, non necessariamente se si spegne): per questo si passa `enabled` esplicitamente
    /// invece di rileggere `self.isHDREnabled`, che potrebbe non essere ancora aggiornato.
    func setHDREnabled(_ enabled: Bool) {
        sessionQueue.async {
            guard let device = self.device else { return }
            self.applyVideoFormat(resolution: self.videoResolution, frameRate: self.videoFrameRate, hdrPreferred: enabled)
            self.applyHDRPreference(on: device, enabled: enabled)
            self.refreshZoomRange(for: device, position: self.position)
            Task { @MainActor in self.isHDREnabled = enabled }
        }
    }

    /// Chiamata su `sessionQueue` dopo ogni cambio di `activeFormat` (risoluzione, HDR, fps): il
    /// nuovo formato può avere un `maxAvailableVideoZoomFactor` diverso da quello precedente, quindi
    /// vanno ricalcolate le tacche mostrate in UI e, se lo zoom attuale ora eccede il nuovo massimo,
    /// va riapplicato il clamp al device stesso.
    private func refreshZoomRange(for device: AVCaptureDevice, position: AVCaptureDevice.Position) {
        // zoomFactorBase non cambia qui (stesso device, cambia solo l'activeFormat), ma min/max
        // del device possono dipendere dal formato: vanno riconvertiti in spazio "display".
        let desiredMax = Self.maxZoomByPosition[position] ?? 2.0
        let newMax = min(desiredMax, ZoomMath.displayZoom(fromDevice: device.maxAvailableVideoZoomFactor, base: self.zoomFactorBase))
        let newMin = ZoomMath.displayZoom(fromDevice: device.minAvailableVideoZoomFactor, base: self.zoomFactorBase)
        self.maxZoom = newMax
        self.minZoom = newMin
        let currentDisplay = ZoomMath.displayZoom(fromDevice: device.videoZoomFactor, base: self.zoomFactorBase)
        if currentDisplay > newMax {
            self.applyZoom(newMax, on: device)
        } else if currentDisplay < newMin {
            self.applyZoom(newMin, on: device)
        }
        let stops = ZoomMath.zoomStops(minZoom: newMin, maxZoom: newMax)
        Task { @MainActor in self.zoomStops = stops }
    }

    /// Delta di zoom relativo (in spazio "display"), pensato per essere chiamato ad ogni evento di
    /// movimento dell'accessorio esterno.
    func adjustZoom(by delta: CGFloat) {
        sessionQueue.async {
            guard let device = self.device else { return }
            let currentDisplay = ZoomMath.displayZoom(fromDevice: device.videoZoomFactor, base: self.zoomFactorBase)
            self.applyZoom(min(max(currentDisplay + delta, self.minZoom), self.maxZoom), on: device)
        }
    }

    /// Fattore assoluto, per il pinch-to-zoom e per i pulsanti delle tacche.
    func setZoom(to factor: CGFloat) {
        sessionQueue.async {
            guard let device = self.device else { return }
            self.applyZoom(min(max(factor, self.minZoom), self.maxZoom), on: device)
        }
    }

    /// Come `setZoom`, ma con una rampa più lenta e deliberata (per il tocco su una tacca,
    /// inclusa quella 0.5×), invece della rincorsa quasi istantanea degli eventi continui
    /// (accessorio esterno/pinch).
    func animateZoom(to factor: CGFloat) {
        sessionQueue.async {
            guard let device = self.device else { return }
            self.applyZoom(min(max(factor, self.minZoom), self.maxZoom), on: device, rate: 8)
        }
    }

    /// Chiamata su `sessionQueue`. `factor` è in spazio "display" (.5/1/2/5/10, quello mostrato in
    /// UI): va convertito nel `videoZoomFactor` reale del device moltiplicando per `zoomFactorBase`
    /// (vedi il commento sulla proprietà). Usa sempre `ramp`, mai l'assegnazione diretta di
    /// `videoZoomFactor`: è l'unico modo per cui iOS sfuma il cambio di obiettivo fisico quando lo
    /// zoom attraversa un punto di switch-over invece di tagliare di netto. Il rate alto di default
    /// rende la rincorsa comunque percepita come istantanea per i piccoli delta dell'accessorio esterno/pinch.
    private func applyZoom(_ factor: CGFloat, on device: AVCaptureDevice, rate: Float = 64) {
        do {
            try device.lockForConfiguration()
            device.ramp(toVideoZoomFactor: ZoomMath.deviceZoom(fromDisplay: factor, base: zoomFactorBase), withRate: rate)
            device.unlockForConfiguration()
        } catch {
            return
        }
        Task { @MainActor in self.zoomFactor = factor }
    }

    /// Punto normalizzato (0...1, origine in alto a sx) rispetto all'anteprima: imposta sia il
    /// fuoco che l'esposizione, come il tocco sul mirino nell'app Fotocamere di sistema.
    func focusAndExpose(at devicePoint: CGPoint) {
        sessionQueue.async {
            guard let device = self.device else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported {
                    device.focusPointOfInterest = devicePoint
                    device.focusMode = .autoFocus
                }
                if device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = devicePoint
                    device.exposureMode = .autoExpose
                }
                device.unlockForConfiguration()
            } catch {
                return
            }
        }
    }

    /// Impedisce di accumulare più count-down sovrapposti (es. tasto volume premuto due volte
    /// durante l'attesa), che altrimenti farebbero scattare due foto e sfarfallare il numero a schermo.
    private var isCountingDown = false

    /// Avvia il count-down se impostato, poi scatta. Chiamata dal bottone di scatto in modalità Foto.
    func capturePhoto() {
        guard timerSeconds > 0 else {
            performCapture()
            return
        }
        guard !isCountingDown else { return }
        isCountingDown = true
        Task { @MainActor in
            for remaining in stride(from: self.timerSeconds, through: 1, by: -1) {
                self.countdownRemaining = remaining
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            self.countdownRemaining = nil
            self.isCountingDown = false
            self.performCapture()
        }
    }

    private func makePhotoSettings() -> AVCapturePhotoSettings {
        switch photoFormat {
        case .raw:
            if let rawType = photoOutput.availableRawPhotoPixelFormatTypes.first(where: { isProRAWSupported && AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) })
                ?? photoOutput.availableRawPhotoPixelFormatTypes.first {
                return AVCapturePhotoSettings(rawPixelFormatType: rawType)
            }
            return AVCapturePhotoSettings()
        case .heif:
            guard photoOutput.availablePhotoCodecTypes.contains(.hevc) else { return AVCapturePhotoSettings() }
            return AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
        case .jpeg:
            return AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
        case .auto:
            return AVCapturePhotoSettings()
        }
    }

    private func performCapture() {
        sessionQueue.async {
            // Una cattura è già in corso: ignora il nuovo trigger invece di sovrascrivere
            // `pendingCapture`, che mescolerebbe i dati (foto/Live Photo) delle due catture.
            guard self.pendingCapture == nil else { return }
            let settings = self.makePhotoSettings()
            if let device = self.device, device.isFlashAvailable {
                settings.flashMode = self.flashMode
            }
            // Live Photo non è compatibile con lo scatto RAW.
            let wantsLivePhoto = self.photoFormat != .raw && self.photoOutput.isLivePhotoCaptureEnabled && self.isLivePhotoEnabled
            if wantsLivePhoto {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
                settings.livePhotoMovieFileURL = url
            }
            self.pendingCapture = PendingCapture(expectsLivePhoto: wantsLivePhoto)
            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    func startVideoRecording() {
        sessionQueue.async {
            guard !self.movieOutput.isRecording else { return }
            if let device = self.device, device.hasTorch, self.flashMode != .off {
                try? device.lockForConfiguration()
                device.torchMode = .on
                device.unlockForConfiguration()
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
            self.movieOutput.startRecording(to: url, recordingDelegate: self)
            self.recordingStart = Date()
            Task { @MainActor in
                self.isRecordingVideo = true
                self.startRecordingTimer()
            }
        }
    }

    func stopVideoRecording() {
        sessionQueue.async {
            guard self.movieOutput.isRecording else { return }
            self.movieOutput.stopRecording()
            if let device = self.device, device.hasTorch, device.torchMode == .on {
                try? device.lockForConfiguration()
                device.torchMode = .off
                device.unlockForConfiguration()
            }
        }
    }

    /// Un `Task` invece di `Timer.scheduledTimer`: la chiusura di quest'ultimo è tipizzata
    /// `@Sendable`, e catturare `self` (anche solo `weak`) dentro vi genera un warning del
    /// compilatore nonostante l'aggiornamento della UI sia già instradato sul MainActor.
    @MainActor
    private func startRecordingTimer() {
        recordingDuration = 0
        recordingTimerTask?.cancel()
        guard let start = recordingStart else { return }
        recordingTimerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, let self else { return }
                self.recordingDuration = Date().timeIntervalSince(start)
            }
        }
    }

    @MainActor
    private func stopRecordingTimer() {
        recordingTimerTask?.cancel()
        recordingTimerTask = nil
        recordingDuration = 0
        isRecordingVideo = false
    }
}

extension CameraController: AVCapturePhotoCaptureDelegate {
    /// Chiamata nel momento esatto dello scatto fisico, prima che l'elaborazione dell'immagine
    /// finisca: è il punto giusto (lo stesso usato dall'app Fotocamere) per far scattare il
    /// feedback visivo/aptico a schermo, invece di aspettare che la foto sia pronta.
    func photoOutput(_ output: AVCapturePhotoOutput, willCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings) {
        Task { @MainActor in self.captureFlashTick += 1 }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        sessionQueue.async {
            guard error == nil, let rawData = photo.fileDataRepresentation() else {
                let message = error?.localizedDescription ?? "dati foto mancanti"
                Task { @MainActor in EventLog.shared.add("Camera", "errore cattura: \(message)") }
                self.pendingCapture = nil
                return
            }
            self.pendingCapture?.photoData = self.applyLUTIfNeeded(to: rawData)
            self.finalizeCaptureIfReady()
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingLivePhotoMovie outputFileURL: URL, duration: CMTime, photoDisplay displayedPhotoDimensions: CMVideoDimensions, error: Error?) {
        sessionQueue.async {
            guard error == nil else {
                Task { @MainActor in EventLog.shared.add("Camera", "errore Live Photo: \(error!.localizedDescription)") }
                try? FileManager.default.removeItem(at: outputFileURL)
                return
            }
            self.pendingCapture?.livePhotoURL = outputFileURL
            self.finalizeCaptureIfReady()
        }
    }

    /// Chiamata su `sessionQueue`: salva la foto (con eventuale video abbinato per la Live Photo)
    /// in un solo PHAsset, solo quando tutti i pezzi attesi per questo scatto sono arrivati.
    private func finalizeCaptureIfReady() {
        guard let pending = pendingCapture, pending.isReady, let photoData = pending.photoData else { return }
        pendingCapture = nil
        let livePhotoURL = pending.livePhotoURL
        PHPhotoLibrary.shared().performChanges({
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, data: photoData, options: nil)
            if let livePhotoURL {
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = true
                request.addResource(with: .pairedVideo, fileURL: livePhotoURL, options: options)
            }
        }, completionHandler: { success, error in
            let message = success ? "foto salvata" : "errore salvataggio: \(error?.localizedDescription ?? "?")"
            Task { @MainActor in EventLog.shared.add("Camera", message) }
            if !success, let livePhotoURL { try? FileManager.default.removeItem(at: livePhotoURL) }
        })
    }
}

extension ProcessInfo.ThermalState {
    var label: String {
        switch self {
        case .nominal: return "nominale"
        case .fair: return "normale"
        case .serious: return "elevato"
        case .critical: return "critico"
        @unknown default: return "sconosciuto"
        }
    }
}

extension CameraController: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        Task { @MainActor in self.stopRecordingTimer() }
        guard error == nil else {
            Task { @MainActor in EventLog.shared.add("Camera", "errore video: \(error!.localizedDescription)") }
            try? FileManager.default.removeItem(at: outputFileURL)
            return
        }
        PHPhotoLibrary.shared().performChanges({
            PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: outputFileURL, options: nil)
        }, completionHandler: { success, error in
            let message = success ? "video salvato" : "errore salvataggio video: \(error?.localizedDescription ?? "?")"
            Task { @MainActor in EventLog.shared.add("Camera", message) }
            try? FileManager.default.removeItem(at: outputFileURL)
        })
    }
}
