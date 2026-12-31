import AVFoundation
import CoreImage
import ImageIO
import Photos
import UIKit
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
    /// La torcia in Video: accesa o spenta, senza automatico, e distinta dal flash delle foto.
    @Published var isTorchOn = false
    @Published var isLivePhotoEnabled = false {
        didSet {
            let enabled = isLivePhotoEnabled
            sessionQueue.async {
                self.wantsLivePhotoAudio = enabled
                if enabled { self.resumeAudio() }
                self.updateAudioInput()
            }
        }
    }
    /// Sessione ferma per una chiamata o un'altra app che usa la fotocamera.
    @Published var isSessionInterrupted = false
    @Published var isLivePhotoSupported = false
    @Published var isHDREnabled = true
    @Published var isHDRSupported = false
    @Published var timerSeconds = 0
    @Published var countdownRemaining: Int?
    @Published var isRecordingVideo = false
    /// Le misure dell'ultima ripresa, mostrate in Sperimentale.
    @Published var lastRecordingReport: String?
    /// L'ultima misura delle prestazioni, da Sperimentale.
    @Published var performanceReport: String?
    @Published var isMeasuring = false
    /// Vero quando in sessione c'è il nuovo registratore, l'unico che sa mettere in pausa.
    @Published var canPauseRecording = false
    @Published var isRecordingPaused = false
    /// Minuti di video che ci stanno ancora, stimati; `nil` in Foto.
    @Published var remainingMinutes: Int?
    @Published var videoStabilization: VideoStabilization = .off {
        didSet { UserDefaults.standard.set(videoStabilization.rawValue, forKey: DefaultsKey.videoStabilization.rawValue) }
    }
    @Published var availableStabilizations: [VideoStabilization] = [.off]
    /// Microfono collegato anche in anteprima, per vedere i livelli. Spento a ogni avvio.
    @Published var audioMonitor = false
    /// Sorgente, figura e orientamento dell'ultimo ingresso audio usato; si legge in Sperimentale.
    @Published var audioRoute: String?
    /// Da quale microfono registrare in Video; si cambia con `setAudioInputPreference`.
    @Published var audioInputPreference = AudioInputPreference.automatic {
        didSet { UserDefaults.standard.set(audioInputPreference.rawValue, forKey: DefaultsKey.audioInput.rawValue) }
    }
    /// Il microfono in uso, `nil` se non è collegato.
    @Published var audioInputInfo: AudioInputInfo?
    /// Solo `sessionQueue`.
    var sessionAudioInputPreference = AudioInputPreference.automatic
    /// Solo `sessionQueue`: la sessione audio è configurata dall'app e non dalla fotocamera.
    var isAudioSessionManual = false
    /// Qualità, stereo, vento e canali restano salvati, come i formati.
    @Published var audioQuality: AudioQuality = .standard {
        didSet { UserDefaults.standard.set(audioQuality.rawValue, forKey: DefaultsKey.audioQuality.rawValue) }
    }
    @Published var audioStereo = false {
        didSet { UserDefaults.standard.set(audioStereo, forKey: DefaultsKey.audioStereo.rawValue) }
    }
    @Published var windReduction = false {
        didSet { UserDefaults.standard.set(windReduction, forKey: DefaultsKey.windReduction.rawValue) }
    }
    @Published var disabledAudioChannels: Set<Int> = [] {
        didSet { UserDefaults.standard.set(disabledAudioChannels.sorted(), forKey: DefaultsKey.disabledAudioChannels.rawValue) }
    }
    /// Imprime la LUT nel video (solo nuovo registratore, in SDR). Salvato come i formati.
    @Published var burnLUTInVideo = false {
        didSet { UserDefaults.standard.set(burnLUTInVideo, forKey: DefaultsKey.burnLUT.rawValue) }
    }
    /// Vero quando il prossimo video avrà la LUT dentro.
    @Published var isBurningLUT = false
    @Published var isSpectrumEnabled = false
    @Published var isCaptureRotated = false
    /// Solo main thread: i livelli arrivati dopo aver staccato il microfono si ignorano.
    var isMicrophoneAttached = false
    /// In ripresa l'obiettivo non cambia da solo. Salvato come i formati.
    @Published var lockLensWhileRecording = false {
        didSet { UserDefaults.standard.set(lockLensWhileRecording, forKey: DefaultsKey.lockLens.rawValue) }
    }
    /// Quanti canali porta il microfono collegato; 0 finché non è arrivato audio.
    @Published var audioChannelCount = 0
    let audioMeter = AudioMeter()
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

    @Published var isManualFocusSupported = false
    @Published var focusMode: FocusMode = .continuous
    @Published var isAutoFocusSupported = false
    var isManualFocus: Bool { focusMode == .manual }
    /// Dove tap, mezza pressione e il refresh dopo un cambio lente puntano il fuoco.
    @Published var focusAreaMode: FocusAreaMode = .wide
    /// Punto normalizzato (0...1) del riquadro "Zona".
    @Published var focusZonePoint = CGPoint(x: 0.5, y: 0.5) {
        didSet {
            if meteringMode == .zone { applyExposure() }
        }
    }
    /// Misurazione dell'esposizione; in Zona usa il riquadro di `focusZonePoint`.
    @Published var meteringMode: FocusAreaMode = .wide {
        didSet {
            applyExposure()
        }
    }
    /// Il riquadro persistente serve se almeno uno tra fuoco ed esposizione è in Zona.
    var showsZoneBox: Bool { focusAreaMode == .zone || meteringMode == .zone }
    /// Compensazione EV in stop.
    @Published var exposureBias: Float = 0 {
        didSet {
            applyExposure()
        }
    }
    /// Ghiera PSM.
    @Published var exposureProgram: ExposureProgram = .program {
        didSet {
            applyExposure()
        }
    }
    @Published var shutterSeconds: Double = 1.0 / 125 {
        didSet {
            if exposureProgram != .program { applyExposure() }
        }
    }
    @Published var manualISO: Float = 200 {
        didSet {
            if exposureProgram == .manual { applyExposure() }
        }
    }
    /// Scatto con tempo lungo in corso: il telefono va tenuto fermo.
    @Published var isExposing = false
    /// ISO dello scatto in S e M.
    @Published var liveISO: Float = 200
    /// Scarto dell'esposimetro in EV, in S e M.
    @Published var meterOffset: Float = 0
    @Published var availableShutterStops = ExposureMath.shutterStops
    @Published var availableISOStops = ExposureMath.isoStops
    @Published var isManualExposureSupported = false
    @Published var exposureNeedsLensSwap = false
    var isExposureProgramLocked: Bool { isRecordingVideo && exposureNeedsLensSwap }
    /// Blocco AE: si rilascia quando cambia il device.
    @Published var isExposureLocked = false {
        didSet { applyExposure() }
    }
    /// Il punto da passare a `focus(at:)` per un refresh non originato da un tocco esplicito
    /// (mezza pressione dell'accessorio, cambio lente): al centro in Ampia, sulla Zona altrimenti.
    var defaultFocusPoint: CGPoint { focusAreaMode == .zone ? focusZonePoint : CGPoint(x: 0.5, y: 0.5) }
    @Published var lensPosition: Float = 1
    @Published var focusNeedsLensSwap = false
    @Published var isManualWhiteBalanceSupported = false
    @Published var whiteBalancePreset: WhiteBalancePreset = .auto
    @Published var whiteBalanceKelvin: Float = 5500
    @Published var whiteBalanceTint: Float = 0
    @Published var whiteBalanceNeedsLensSwap = false
    var isManualFocusLocked: Bool { isRecordingVideo && focusNeedsLensSwap }
    var isWhiteBalanceLocked: Bool { isRecordingVideo && whiteBalanceNeedsLensSwap }

    @Published var photoColorSpace: PhotoColorSpace = .displayP3 {
        didSet { UserDefaults.standard.set(photoColorSpace.rawValue, forKey: DefaultsKey.photoColorSpace.rawValue) }
    }
    @Published var videoColorSpace: VideoColorSpace = .auto {
        didSet { UserDefaults.standard.set(videoColorSpace.rawValue, forKey: DefaultsKey.videoColorSpace.rawValue) }
    }
    @Published var videoCodec: VideoCodec = .auto {
        didSet { UserDefaults.standard.set(videoCodec.rawValue, forKey: DefaultsKey.videoCodec.rawValue) }
    }
    @Published var availableVideoColorSpaces: [VideoColorSpace] = [.auto]
    @Published var availableVideoCodecs: [VideoCodec] = [.auto]
    @Published var unavailableVideoColorSpaces: [VideoColorSpace] = []
    @Published var unavailableVideoCodecs: [VideoCodec] = []

    @Published var interfaceRotation: Double = 0
    /// Solo main thread.
    weak var previewLayer: AVCaptureVideoPreviewLayer?
    var rotationDevice: AVCaptureDevice?
    var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    var rotationObservations: [NSKeyValueObservation] = []
    /// Solo `sessionQueue`.
    var previewAngle: CGFloat = 90
    var captureAngle: CGFloat = 90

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
    @Published var activeLUTURL: URL?
    @Published var lutError: String?

    /// L'ultimo profilo caricato o salvato; `nil` = Base.
    @Published var activeProfiles: [CaptureMode: ProfileSlot] = [:]
    /// Il profilo attivo nel modo corrente; `nil` = Base.
    var activeProfile: ProfileSlot? {
        get { activeProfiles[mode] }
        set { activeProfiles[mode] = newValue }
    }

    private enum DefaultsKey: String {
        case photoFormat, videoResolution, videoFrameRate
        case photoColorSpace, videoColorSpace, videoCodec, videoStabilization
        case audioQuality, audioStereo, windReduction, disabledAudioChannels, burnLUT, lockLens, audioInput
    }

    private static let maxZoomByPosition: [AVCaptureDevice.Position: CGFloat] = [
        .back: 10.0,
        .front: 2.0,
    ]

    let sessionQueue = DispatchQueue(label: "local.rangefinder.Rangefinder.session")
    let photoOutput = AVCapturePhotoOutput()
    let location = LocationTagger()
    /// Posizione dello scatto e del filmato in corso, per la libreria foto. Solo `sessionQueue`.
    private var photoLocation: CLLocation?
    var movieLocation: CLLocation?
    /// Solo `sessionQueue`: bitrate stimato del video con le impostazioni attuali.
    var videoBitsPerSecond: Double = 0
    /// Solo main thread.
    private var pauseStart: Date?
    /// Solo `sessionQueue`: i codec del registratore di sistema, visti l'ultima volta che era in sessione.
    var systemMovieCodecs: [AVVideoCodecType] = []
    /// Solo main thread.
    var recordingBackgroundTasks: [URL: UIBackgroundTaskIdentifier] = [:]
    let movieOutput = AVCaptureMovieFileOutput()
    let recorder = RecordingPipeline()
    let frameAnalyzer = FrameAnalyzer()
    let lutRenderer = LUTPreviewRenderer()
    private let lutBakeContext = CIContext()
    /// Accesso solo da `sessionQueue`: la LUT applicata allo scatto, tenuta in parallelo a quella
    /// (uguale) già passata a `lutRenderer` per l'anteprima live.
    var activeLUT: LUT3D?
    /// Solo `sessionQueue`: il formato attuale è stato scelto per imprimere la LUT.
    var formatIsForBurning = false
    var device: AVCaptureDevice?
    /// La fotocamera "di casa" per la posizione corrente (virtuale multi-obiettivo se esiste);
    /// `device` è l'obiettivo effettivamente in sessione, che in manuale può essere quello fisico.
    var virtualDevice: AVCaptureDevice?
    var virtualZoomBase: CGFloat = 1.0
    /// Stato letto/scritto solo su `sessionQueue`.
    var requestedZoom: CGFloat = 1.0
    var manualLensPosition: Float?
    /// Diagnostica temporanea (vedi `lensObservation`): evita di loggare ogni singolo tick della
    /// lente durante una scansione, solo gli spostamenti abbastanza grandi da essere un refocus.
    var lastLoggedLensPosition: Float = -1
    /// AF-C o AF-S: resta valido anche in MF, per sapere dove tornare. Solo su `sessionQueue`.
    var autoFocusMode: FocusMode = .continuous
    private var lensObservation: NSKeyValueObservation?
    /// Solo su `sessionQueue`: RAW offerto all'utente per la fotocamera corrente.
    private var isRawOffered = false
    /// Il formato davvero usato: un RAW salvato non vale dove il RAW non è offerto.
    private var activePhotoFormat: PhotoFormat { photoFormat == .raw && !isRawOffered ? .auto : photoFormat }
    var wbPreset: WhiteBalancePreset = .auto
    var wbKelvin: Float = 5500
    var wbTint: Float = 0
    var sessionExposureProgram: ExposureProgram = .program
    var publishedMeterOffset: Float = 0
    var isAdjustingISO = false
    var sessionExposureSettings: ExposureSettings?
    var isExposingLong = false
    private var meterObservation: NSKeyValueObservation?
    var sessionMode: CaptureMode = .photo
    /// Solo `sessionQueue`: copia di `isLivePhotoEnabled`, e microfono ceduto a un'altra app.
    var wantsLivePhotoAudio = false
    var isAudioSuspended = false
    /// Solo `sessionQueue`: in Video il microfono resta collegato finché si registra.
    var isRecordingRequested = false
    /// Solo `sessionQueue`: copie delle scelte audio.
    var wantsAudioMonitor = false
    var sessionAudioStereo = false
    var sessionWindReduction = false
    var sessionObserverTokens: [NSObjectProtocol] = []
    private var currentInput: AVCaptureDeviceInput?
    var audioInput: AVCaptureDeviceInput?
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
        ViewSettings.reset()
        observeSessionInterruptions()
        observeRecorder()
        observeAudioLevels()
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
        sessionObserverTokens.forEach(NotificationCenter.default.removeObserver)
        if let thermalObserverToken {
            NotificationCenter.default.removeObserver(thermalObserverToken)
        }
    }

    /// Chiamata una sola volta, prima che la sessione si configuri: i valori letti qui diventano
    /// la "preferenza dell'utente da onorare se il sensore la supporta", lo stesso ruolo che
    /// `configureSession` già dà ai valori di default `= .p1080` ecc. qui sopra.
    private func loadPersistedSettings() {
        let d = UserDefaults.standard
        burnLUTInVideo = d.bool(forKey: DefaultsKey.burnLUT.rawValue)
        lockLensWhileRecording = d.bool(forKey: DefaultsKey.lockLens.rawValue)
        if let raw = d.string(forKey: DefaultsKey.audioInput.rawValue), let value = AudioInputPreference(rawValue: raw) {
            audioInputPreference = value
            sessionQueue.async { self.sessionAudioInputPreference = value }
        }
        audioQuality = d.string(forKey: DefaultsKey.audioQuality.rawValue).flatMap(AudioQuality.init(rawValue:)) ?? .standard
        audioStereo = d.bool(forKey: DefaultsKey.audioStereo.rawValue)
        windReduction = d.bool(forKey: DefaultsKey.windReduction.rawValue)
        sessionAudioStereo = audioStereo
        sessionWindReduction = windReduction
        disabledAudioChannels = Set(d.array(forKey: DefaultsKey.disabledAudioChannels.rawValue) as? [Int] ?? [])
        if let raw = d.string(forKey: DefaultsKey.videoStabilization.rawValue), let value = VideoStabilization(rawValue: raw) {
            videoStabilization = value
        }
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
        if let raw = d.string(forKey: DefaultsKey.photoColorSpace.rawValue), let value = PhotoColorSpace(rawValue: raw) {
            photoColorSpace = value
        }
        if let raw = d.string(forKey: DefaultsKey.videoColorSpace.rawValue), let value = VideoColorSpace(rawValue: raw) {
            videoColorSpace = value
        }
        if let raw = d.string(forKey: DefaultsKey.videoCodec.rawValue), let value = VideoCodec(rawValue: raw) {
            videoCodec = value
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
                self.reapplyForLUT()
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
                self.reapplyForLUT()
            } catch {
                Task { @MainActor in self.lutError = error.localizedDescription }
            }
        }
    }

    /// LUT attiva e spazio colore scelto, applicati al file salvato. Il RAW resta volutamente
    /// intatto, è pensato per la color grading in post.
    private func processPhoto(_ data: Data) -> Data {
        guard activePhotoFormat != .raw else { return data }
        return PhotoProcessor.process(data, lut: activeLUT, target: photoColorSpace.conversionTarget, context: lutBakeContext)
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
                guard !granted else {
                    self?.sessionQueue.async { self?.updateAudioInput() }
                    return
                }
                Task { @MainActor in self?.isMicrophoneAuthorized = false }
            }
        default:
            Task { @MainActor in self.isMicrophoneAuthorized = false }
        }

        PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] status in
            guard status != .authorized, status != .limited else {
                self?.saveUnsavedRecordings()
                return
            }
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
        sessionQueue.async {
            self.sessionMode = newMode
            // Cambiando modo si riprova: il microfono ceduto torna disponibile.
            self.isAudioSuspended = false
            // Il microfono lo aggiorna `reapplyVideoFormat`, a formato e uscite già sistemati.
            PerfLog.shared.measure("formato e uscite") { self.reapplyVideoFormat() }
        }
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
        if mode == .video {
            Task { @MainActor in self.isTorchOn.toggle() }
            return
        }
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
            guard let preferred = Self.preferredDevice(for: position) else {
                self.reportMissingCamera(position)
                return
            }
            self.virtualDevice = preferred
            self.virtualZoomBase = preferred.virtualDeviceSwitchOverVideoZoomFactors.first.map { CGFloat($0.doubleValue) } ?? 1.0
            self.manualLensPosition = nil
            // Inquadratura iniziale sempre a 1×, anche quando l'ultra-wide (0.5×) è disponibile:
            // è il comportamento standard di Fotocamere, non il minimo tecnico del device.
            self.requestedZoom = 1.0
            guard let target = self.deviceForZoom(1.0) else { return }
            self.install(target, position: position, zoom: 1.0)
        }
    }

    private func reportMissingCamera(_ position: AVCaptureDevice.Position) {
        Task { @MainActor in
            self.errorMessage = position == .back
                ? String(localized: "Nessuna fotocamera posteriore disponibile.")
                : String(localized: "Nessuna fotocamera anteriore disponibile.")
        }
    }

    /// Chiamata su `sessionQueue`: mette `device` in sessione (avvio, cambio fotocamera, passaggio
    /// tra device virtuale e obiettivo fisico) e riapplica formato, zoom, fuoco e WB.
    func install(_ device: AVCaptureDevice, position: AVCaptureDevice.Position, zoom: CGFloat) {
        guard let input = try? AVCaptureDeviceInput(device: device) else {
            reportMissingCamera(position)
            return
        }

        session.beginConfiguration()
        // .inputPriority invece di un preset fisso: lasciamo che sia `activeFormat`
        // (scelto da `applyVideoFormat`) a determinare risoluzione/fps, non il preset.
        session.sessionPreset = .inputPriority
        // Lo spazio colore lo scegliamo noi in `applyVideoFormat`.
        session.automaticallyConfiguresCaptureDeviceForWideColor = false
        let oldInput = currentInput
        if let oldInput {
            session.removeInput(oldInput)
        }
        guard session.canAddInput(input) else {
            // Il nuovo input non è utilizzabile: ripristina quello vecchio invece di lasciare
            // la sessione senza alcun input video (altrimenti l'anteprima resta bloccata/nera
            // finché l'app non viene riavviata).
            if let oldInput, session.canAddInput(oldInput) {
                session.addInput(oldInput)
            }
            session.commitConfiguration()
            Task { @MainActor in self.errorMessage = String(localized: "Impossibile usare questa fotocamera.") }
            return
        }
        session.addInput(input)
        currentInput = input

        // L'ordine conta: se il device avesse un limite di uscite, restano fuori le ultime.
        addOutput(photoOutput)
        updateRecordingOutputs()
        addOutput(frameAnalyzer.output)
        addOutput(lutRenderer.output)
        applyDataOutputRotation()
        lutRenderer.setMirrored(position == .front)

        // Lo zoom va impostato prima del commit: il device nuovo parte da `videoZoomFactor` 1,
        // che su quello virtuale è lo 0.5× e si vedrebbe per un istante.
        // Sul device virtuale la base è quella del primo switch-over; su un obiettivo fisico
        // dipende da dove cade il suo campo pieno sulla scala "display".
        if device == virtualDevice {
            zoomFactorBase = virtualZoomBase
        } else if let lens = physicalLens(forZoom: zoom) {
            zoomFactorBase = lens.base
        }
        requestedZoom = zoom
        if (try? device.lockForConfiguration()) != nil {
            restoreZoom(on: device)
            device.unlockForConfiguration()
        }
        session.commitConfiguration()

        self.device = device
        DispatchQueue.main.async { self.trackRotation(of: device) }
        lensObservation = device.observe(\.lensPosition, options: [.new]) { [weak self] observedDevice, change in
            guard let self, let value = change.newValue else { return }
            self.sessionQueue.async {
                // In manuale comanda la ghiera: la lente che la insegue la farebbe tremolare.
                guard self.manualLensPosition == nil else { return }
                // Diagnostica temporanea per la deriva del fuoco in AF-C: un refocus vero sposta
                // la lente di più di un singolo tick di rumore.
                if abs(value - self.lastLoggedLensPosition) > 0.02 {
                    self.lastLoggedLensPosition = value
                    let poi = observedDevice.focusPointOfInterest
                    let mode = observedDevice.focusMode.rawValue
                    Task { @MainActor in
                        EventLog.shared.add("Focus", "lensPosition=\(value) focusPOI=\(poi) focusMode=\(mode)")
                    }
                }
                Task { @MainActor in self.lensPosition = value }
            }
        }

        isAdjustingISO = false
        isExposingLong = false
        Task { @MainActor in self.isExposing = false }
        meterObservation = device.observe(\.exposureTargetOffset, options: [.new]) { [weak self] observedDevice, change in
            guard let self, let value = change.newValue else { return }
            self.sessionQueue.async { self.meterChanged(value, on: observedDevice) }
        }

        // isAppleProRAWEnabled va impostata prima di startRunning (richiede una riconfigurazione
        // lunga della pipeline): solo dopo compargono i formati ProRAW in availableRawPhotoPixelFormatTypes.
        configureLivePhoto()
        updateAudioInput()
        let proRawSupported = photoOutput.isAppleProRAWSupported
        if proRawSupported {
            photoOutput.isAppleProRAWEnabled = true
        }

        // Letto PRIMA di `applyVideoFormat`: min/maxAvailableVideoZoomFactor possono dipendere
        // dall'`activeFormat` attivo in quel momento, e il formato di default del device è quello
        // con il range più ampio. I limiti mostrati in UI sono sempre quelli del device virtuale:
        // in manuale, uscire dal campo di un obiettivo fa passare al successivo.
        if let reference = virtualDevice {
            let desiredMax = Self.maxZoomByPosition[position] ?? 2.0
            maxZoom = min(desiredMax, ZoomMath.displayZoom(fromDevice: reference.maxAvailableVideoZoomFactor, base: virtualZoomBase))
            minZoom = ZoomMath.displayZoom(fromDevice: reference.minAvailableVideoZoomFactor, base: virtualZoomBase)
        }
        Task { @MainActor in
            EventLog.shared.add("Camera", "device=\(device.deviceType.rawValue) base=\(self.zoomFactorBase) displayMin/Max=\(self.minZoom)/\(self.maxZoom)")
        }

        let resolutions = computeAvailableResolutions(for: device)
        let resolution = resolutions.contains(videoResolution) ? videoResolution : (resolutions.first(where: { $0 == .p1080 }) ?? resolutions.first ?? .p1080)
        let frameRates = computeAvailableFrameRates(for: device, resolution: resolution)
        let frameRate = frameRates.contains(videoFrameRate) ? videoFrameRate : (frameRates.first ?? 30)
        applyVideoFormat(resolution: resolution, frameRate: frameRate, hdrPreferred: isHDREnabled)

        applyZoom(zoom, on: device, rate: 64)
        applyHDRPreference(on: device, enabled: isHDREnabled)
        configureFocusAndWhiteBalance(on: device)
        // In Zona il punto persiste anche attraverso un cambio di obiettivo/fotocamera, invece
        // di perdersi nel reset al centro che `configureFocusAndWhiteBalance` applica sopra.
        if focusAreaMode == .zone {
            focus(at: focusZonePoint)
        }
        if !session.isRunning {
            session.startRunning()
        }
        // Dopo l'avvio: prima l'anteprima non sa convertire il riquadro in coordinate device.
        Task { @MainActor in
            if self.isExposureLocked { self.isExposureLocked = false } else { self.applyExposure() }
        }
        publishManualState(for: device)

        let stops = ZoomMath.zoomStops(minZoom: minZoom, maxZoom: maxZoom)
        let hdrSupported = device.activeFormat.isVideoHDRSupported
        // La fotocamera virtuale può non offrire RAW mentre il singolo obiettivo usato in manuale
        // sì: conta quella virtuale (o ProRAW), per non far comparire e sparire l'opzione.
        let rawOffered = proRawSupported || (device == virtualDevice && !photoOutput.availableRawPhotoPixelFormatTypes.isEmpty)
        isRawOffered = rawOffered
        Task { @MainActor in
            self.position = position
            self.zoomStops = stops
            self.isHDRSupported = hdrSupported
            self.isRawSupported = rawOffered
            self.isProRAWSupported = proRawSupported
            self.availableVideoResolutions = resolutions
            self.videoResolution = resolution
            self.availableFrameRates = frameRates
            self.videoFrameRate = frameRate
        }
    }

    private func addOutput(_ output: AVCaptureOutput) {
        if session.canAddOutput(output), !session.outputs.contains(output) {
            session.addOutput(output)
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
    /// (preferendo uno che supporti lo spazio colore scelto e, se attivo, l'HDR), imposta lo spazio
    /// colore e il codec del file video. In modalità Foto si acquisisce sempre in P3 (vedi
    /// `PhotoColorSpace`), la scelta video non si applica.
    private func applyVideoFormat(resolution: VideoResolution, frameRate: Int, hdrPreferred: Bool) {
        // Cambiare `activeFormat` riporta l'esposizione ai default.
        defer { applyExposure() }
        guard let device = device else { return }
        // Uscite e formato entrano in un commit solo: ogni commit ferma e riavvia la fotocamera.
        session.beginConfiguration()
        var isConfiguring = true
        func commit() {
            guard isConfiguring else { return }
            isConfiguring = false
            PerfLog.shared.measure("commit") { session.commitConfiguration() }
            // Dopo il commit: prima il supporto alle Live Photo può essere quello vecchio.
            configureLivePhoto()
            let canPause = session.outputs.contains(recorder.videoOutput)
            Task { @MainActor in self.canPauseRecording = canPause }
        }
        defer { commit() }
        PerfLog.shared.measure("uscite di registrazione") { updateRecordingOutputs() }
        // La LUT si imprime solo in SDR a 8 bit: si sceglie un formato adatto.
        let burning = burnsLUT
        let hdrPreferred = hdrPreferred && !burning
        let dims = resolution.dimensions
        let candidates = device.formats.filter { format in
            let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard d.width == dims.width, d.height == dims.height else { return false }
            if burning, !VideoBurner.canBurn(formatSubtype: CMFormatDescriptionGetMediaSubType(format.formatDescription)) {
                return false
            }
            return format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= Double(frameRate) && Double(frameRate) <= $0.maxFrameRate }
        }
        let isVideo = sessionMode == .video
        let choice: VideoColorSpace = burning ? .sRGB : isVideo ? videoColorSpace : .displayP3
        let withColor = choice.captureColorSpace.map { wanted in candidates.filter { $0.supportedColorSpaces.contains(wanted) } } ?? []
        let pool = withColor.isEmpty ? candidates : withColor
        guard let chosen = (hdrPreferred ? pool.first(where: { $0.isVideoHDRSupported }) : nil) ?? pool.first else { return }
        let colorSpace = choice.resolved(supported: chosen.supportedColorSpaces, hdrPreferred: hdrPreferred && isVideo)

        do {
            try device.lockForConfiguration()
            device.activeFormat = chosen
            // Anche cambiare formato riporta lo zoom a 1.
            restoreZoom(on: device)
            if let colorSpace {
                device.activeColorSpace = colorSpace
            }
            let duration = CMTime(value: 1, timescale: CMTimeScale(frameRate))
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
            device.unlockForConfiguration()
        } catch {
            return
        }
        // Codec, HDR e stabilizzazione si leggono sulla configurazione applicata.
        commit()

        let usesHDR = hdrPreferred && chosen.isVideoHDRSupported
        let tenBit = usesHDR || colorSpace == .HLG_BT2020 || colorSpace == .appleLog
        let availableCodecs = availableMovieCodecs
        let codec = videoCodec.resolved(available: availableCodecs, tenBit: tenBit)
        if let connection = movieOutput.connection(with: .video), availableCodecs.contains(codec) {
            movieOutput.setOutputSettings([AVVideoCodecKey: codec], for: connection)
        }

        // `formatIsForBurning`: uscendo si ripristina l'HDR scelto.
        if burning || formatIsForBurning {
            formatIsForBurning = burning
            applyHDRPreference(on: device, enabled: isHDREnabled)
        }
        Task { @MainActor in self.isBurningLUT = burning }
        applyStabilization(on: chosen)
        videoBitsPerSecond = RecordingSpace.estimatedBitsPerSecond(
            width: Int(dims.width), height: Int(dims.height), fps: frameRate, codec: codec, tenBit: tenBit
        )
        updateRemainingMinutes()

        // La scelta salvata resta in elenco anche quando non è disponibile (la UI la marca),
        // altrimenti il picker resterebbe senza selezione.
        let colorSpaces = VideoColorSpace.allCases.filter { option in
            if option == videoColorSpace { return true }
            guard let wanted = option.captureColorSpace else { return true }
            return candidates.contains { $0.supportedColorSpaces.contains(wanted) }
        }
        let codecs = VideoCodec.allCases.filter { $0 == videoCodec || ($0.codecType.map(availableCodecs.contains) ?? true) }
        let unavailableColorSpaces = colorSpaces.filter { option in
            option.captureColorSpace.map { wanted in !candidates.contains { $0.supportedColorSpaces.contains(wanted) } } ?? false
        }
        let unavailableCodecs = codecs.filter { !($0.codecType.map(availableCodecs.contains) ?? true) }
        Task { @MainActor in
            self.isVideo10BitActive = usesHDR
            // In modalità Foto il formato è in P3 e non dice nulla su cosa offre il video.
            self.availableVideoColorSpaces = colorSpaces
            self.availableVideoCodecs = codecs
            self.unavailableVideoColorSpaces = unavailableColorSpaces
            self.unavailableVideoCodecs = unavailableCodecs
        }
    }

    /// Chiamata su `sessionQueue`. Cambiare formato interromperebbe una registrazione in corso.
    func reapplyVideoFormat() {
        guard let device, !isCapturingMovie else { return }
        applyVideoFormat(resolution: videoResolution, frameRate: videoFrameRate, hdrPreferred: isHDREnabled)
        refreshZoomRange(for: device, position: device.position)
        configureFocusAndWhiteBalance(on: device)
        // Cambiando registratore cambia anche chi ha diritto al microfono (monitor, Live Photo).
        PerfLog.shared.measure("microfono") { self.updateAudioInput() }
    }

    func setFocusMode(_ mode: FocusMode) {
        sessionQueue.async {
            if mode == .manual {
                // Si parte da dove è la lente adesso, senza salti.
                self.manualLensPosition = self.manualLensPosition ?? self.device?.lensPosition
            } else {
                self.autoFocusMode = mode
                self.manualLensPosition = nil
            }
            self.applyManualSettings()
        }
    }

    func setPhotoColorSpace(_ value: PhotoColorSpace) {
        Task { @MainActor in self.photoColorSpace = value }
    }

    func setVideoColorSpace(_ value: VideoColorSpace) {
        Task { @MainActor in
            self.videoColorSpace = value
            self.sessionQueue.async { self.reapplyVideoFormat() }
        }
    }

    func setVideoCodec(_ value: VideoCodec) {
        Task { @MainActor in
            self.videoCodec = value
            self.sessionQueue.async { self.reapplyVideoFormat() }
        }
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
        // Imprimendo la LUT si registra in SDR, qualunque sia la preferenza.
        let enabled = enabled && !formatIsForBurning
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
    /// nuovo formato può avere un range di zoom diverso, quindi lo zoom richiesto va riapplicato
    /// (con clamp) e le tacche ricalcolate.
    private func refreshZoomRange(for device: AVCaptureDevice, position: AVCaptureDevice.Position) {
        if device == virtualDevice {
            let desiredMax = Self.maxZoomByPosition[position] ?? 2.0
            maxZoom = min(desiredMax, ZoomMath.displayZoom(fromDevice: device.maxAvailableVideoZoomFactor, base: zoomFactorBase))
            minZoom = ZoomMath.displayZoom(fromDevice: device.minAvailableVideoZoomFactor, base: zoomFactorBase)
        }
        applyZoom(min(max(requestedZoom, minZoom), maxZoom), on: device)
        let stops = ZoomMath.zoomStops(minZoom: minZoom, maxZoom: maxZoom)
        Task { @MainActor in self.zoomStops = stops }
    }

    /// Solo `sessionQueue`: rimette in pari il device dopo il caricamento di un profilo, cambiando
    /// obiettivo se le impostazioni lo richiedono.
    func reapplySession(zoom: CGFloat) {
        guard let current = device else { return }
        requestedZoom = min(max(zoom, minZoom), maxZoom)
        guard let target = deviceForZoom(requestedZoom) else { return }
        if target != current, !isCapturingMovie {
            install(target, position: current.position, zoom: requestedZoom)
        } else {
            reapplyVideoFormat()
            applyHDRPreference(on: current, enabled: isHDREnabled)
            publishManualState(for: current)
            if focusAreaMode == .zone { focus(at: focusZonePoint) }
            applyExposure()
        }
    }

    /// Delta di zoom relativo (in spazio "display"), pensato per essere chiamato ad ogni evento di
    /// movimento dell'accessorio esterno.
    func adjustZoom(by delta: CGFloat) {
        sessionQueue.async {
            self.changeZoom(to: self.requestedZoom + delta)
        }
    }

    /// Fattore assoluto, per il pinch-to-zoom e per i pulsanti delle tacche.
    func setZoom(to factor: CGFloat) {
        sessionQueue.async { self.changeZoom(to: factor) }
    }

    /// Come `setZoom`, ma con una rampa più lenta e deliberata (per il tocco su una tacca,
    /// inclusa quella 0.5×), invece della rincorsa quasi istantanea degli eventi continui
    /// (accessorio esterno/pinch).
    func animateZoom(to factor: CGFloat) {
        sessionQueue.async { self.changeZoom(to: factor, rate: 8) }
    }

    /// Chiamata su `sessionQueue`: in manuale, passare un confine tra obiettivi cambia input.
    private func changeZoom(to factor: CGFloat, rate: Float = 64) {
        guard let device else { return }
        let zoom = min(max(factor, minZoom), maxZoom)
        if let target = deviceForZoom(zoom), target != device, !isCapturingMovie {
            requestedZoom = zoom
            install(target, position: device.position, zoom: zoom)
        } else {
            let lensBefore = physicalLens(forZoom: requestedZoom)?.device
            applyZoom(zoom, on: device, rate: rate)
            // MF/WB disponibili dipendono dall'obiettivo coperto dallo zoom.
            if physicalLens(forZoom: requestedZoom)?.device != lensBefore {
                publishManualState(for: device)
            }
        }
    }

    /// Riporta subito, senza animazione, lo zoom richiesto. Con il device già bloccato.
    private func restoreZoom(on device: AVCaptureDevice) {
        let wanted = ZoomMath.deviceZoom(fromDisplay: requestedZoom, base: zoomFactorBase)
        device.videoZoomFactor = min(max(wanted, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
    }

    /// Chiamata su `sessionQueue`. `factor` è in spazio "display" (.5/1/2/5/10, quello mostrato in
    /// UI): va convertito nel `videoZoomFactor` reale del device moltiplicando per `zoomFactorBase`
    /// (vedi il commento sulla proprietà). Usa sempre `ramp`, mai l'assegnazione diretta di
    /// `videoZoomFactor`: è l'unico modo per cui iOS sfuma il cambio di obiettivo fisico quando lo
    /// zoom attraversa un punto di switch-over invece di tagliare di netto. Il rate alto di default
    /// rende la rincorsa comunque percepita come istantanea per i piccoli delta dell'accessorio esterno/pinch.
    private func applyZoom(_ factor: CGFloat, on device: AVCaptureDevice, rate: Float = 64) {
        // Su un obiettivo fisico (manuale in registrazione) lo zoom può uscire dal suo campo.
        let wanted = ZoomMath.deviceZoom(fromDisplay: factor, base: zoomFactorBase)
        let deviceFactor = min(max(wanted, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
        let applied = ZoomMath.displayZoom(fromDevice: deviceFactor, base: zoomFactorBase)
        requestedZoom = applied
        do {
            try device.lockForConfiguration()
            device.ramp(toVideoZoomFactor: deviceFactor, withRate: rate)
            device.unlockForConfiguration()
        } catch {
            return
        }
        Task { @MainActor in self.zoomFactor = applied }
    }

    /// Punto normalizzato (0...1, origine in alto a sx) rispetto all'anteprima. L'esposizione
    /// non passa di qui: segue la misurazione scelta, vedi `applyExposure`.
    func focus(at devicePoint: CGPoint) {
        sessionQueue.async {
            guard let device = self.device else { return }
            do {
                try device.lockForConfiguration()
                let mode = self.manualLensPosition == nil ? self.autoFocusMode : .manual
                if let onTap = mode.deviceModeOnTap, device.isFocusPointOfInterestSupported, device.isFocusModeSupported(onTap) {
                    device.focusPointOfInterest = devicePoint
                    device.focusMode = onTap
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
        switch activePhotoFormat {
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
            if self.sessionExposureProgram != .program {
                // Senza questo iOS può fondere più scatti e ignorare tempo e ISO scelti.
                if !AVCapturePhotoOutput.isAppleProRAWPixelFormat(settings.rawPhotoPixelFormatType) {
                    settings.photoQualityPrioritization = .speed
                }
                if settings.flashMode == .auto { settings.flashMode = .off }
            }
            // Live Photo non è compatibile con lo scatto RAW.
            // Né con un tempo lungo, che il suo filmato non può seguire.
            let wantsLivePhoto = !self.needsLongExposureCapture && self.activePhotoFormat != .raw && self.photoOutput.isLivePhotoCaptureEnabled && self.isLivePhotoEnabled
            if wantsLivePhoto {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
                settings.livePhotoMovieFileURL = url
            }
            self.photoLocation = self.location.current
            if let place = self.photoLocation {
                settings.metadata[kCGImagePropertyGPSDictionary as String] = Geotag.exif(for: place)
            }
            self.pendingCapture = PendingCapture(expectsLivePhoto: wantsLivePhoto)
            self.rotate(self.photoOutput, to: self.captureAngle)
            if self.needsLongExposureCapture {
                self.applyCaptureExposure { self.photoOutput.capturePhoto(with: settings, delegate: self) }
            } else {
                self.photoOutput.capturePhoto(with: settings, delegate: self)
            }
        }
    }

    func startVideoRecording() {
        sessionQueue.async {
            guard !self.isCapturingMovie else { return }
            self.isRecordingRequested = true
            self.isAudioSuspended = false
            // Prima di `startRecording`: a registrazione avviata la sessione non si tocca.
            self.updateAudioInput()
            // Il QuickTake da Foto segue il flash delle foto, non la torcia del Video.
            let wantsTorch = self.sessionMode == .video ? self.isTorchOn : self.flashMode == .on
            if let device = self.device, device.hasTorch, wantsTorch {
                try? device.lockForConfiguration()
                device.torchMode = .on
                device.unlockForConfiguration()
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
            self.movieLocation = self.location.current
            if self.lockLensWhileRecording { self.setLensLocked(true) }
            if self.session.outputs.contains(self.recorder.videoOutput) {
                self.startNewRecorder(url: url)
            } else {
                self.rotate(self.movieOutput, to: self.captureAngle)
                self.movieOutput.metadata = self.movieLocation.map { [Geotag.movieMetadata(for: $0)] }
                self.movieOutput.startRecording(to: url, recordingDelegate: self)
            }
            self.recordingStart = Date()
            Task { @MainActor in
                self.isRecordingVideo = true
                self.startRecordingTimer()
            }
        }
    }

    func stopVideoRecording() {
        sessionQueue.async {
            guard self.isCapturingMovie else { return }
            if self.recorder.isActive {
                self.recorder.stop()
            } else {
                self.movieOutput.stopRecording()
            }
            self.turnTorchOff()
        }
    }

    /// Un `Task` invece di `Timer.scheduledTimer`: la chiusura di quest'ultimo è tipizzata
    /// `@Sendable`, e catturare `self` (anche solo `weak`) dentro vi genera un warning del
    /// compilatore nonostante l'aggiornamento della UI sia già instradato sul MainActor.
    @MainActor
    private func startRecordingTimer() {
        recordingDuration = 0
        recordingTimerTask?.cancel()
        pauseStart = nil
        recordingTimerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, let self else { return }
                if let start = self.recordingStart, !self.isRecordingPaused {
                    self.recordingDuration = Date().timeIntervalSince(start)
                }
                self.sessionQueue.async { self.checkRemainingSpace() }
            }
        }
    }

    /// Il tempo mostrato non conta le pause.
    @MainActor
    func setRecordingPaused(_ paused: Bool) {
        guard isRecordingVideo, paused != isRecordingPaused else { return }
        isRecordingPaused = paused
        if paused {
            pauseStart = Date()
        } else if let pauseStart, let start = recordingStart {
            recordingStart = start.addingTimeInterval(Date().timeIntervalSince(pauseStart))
        }
    }

    @MainActor
    func stopRecordingTimer() {
        recordingTimerTask?.cancel()
        recordingTimerTask = nil
        recordingDuration = 0
        isRecordingVideo = false
        isRecordingPaused = false
        pauseStart = nil
    }
}

extension CameraController: AVCapturePhotoCaptureDelegate {
    /// Chiamata nel momento esatto dello scatto fisico, prima che l'elaborazione dell'immagine
    /// finisca: è il punto giusto (lo stesso usato dall'app Fotocamere) per far scattare il
    /// feedback visivo/aptico a schermo, invece di aspettare che la foto sia pronta.
    func photoOutput(_ output: AVCapturePhotoOutput, willCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings) {
        Task { @MainActor in self.captureFlashTick += 1 }
    }

    /// Il sensore ha finito: l'anteprima può tornare veloce anche se la foto è ancora in elaborazione.
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        sessionQueue.async { self.endLongExposure() }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        sessionQueue.async {
            guard error == nil, let rawData = photo.fileDataRepresentation() else {
                let message = error?.localizedDescription ?? "dati foto mancanti"
                Task { @MainActor in EventLog.shared.add("Camera", "errore cattura: \(message)") }
                self.pendingCapture = nil
                return
            }
            self.pendingCapture?.photoData = self.processPhoto(rawData)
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
        let place = photoLocation
        PHPhotoLibrary.shared().performChanges({
            let request = PHAssetCreationRequest.forAsset()
            request.location = place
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
        movieDidFinish(at: outputFileURL, error: error)
    }
}
