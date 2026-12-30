import AVFoundation
import CoreGraphics

/// Le impostazioni di scatto che l'app azzera a ogni avvio e che un profilo C1-C3 può salvare.
/// Foto e Video hanno ciascuno i propri C1-C3.
/// Formati, codec e spazi colore restano fuori: sono preferenze, sempre persistite.
struct CameraProfile: Codable, Equatable {
    var zoom: Double = 1
    var flash = AVCaptureDevice.FlashMode.auto.rawValue
    var livePhoto = false
    var hdr = true
    var timer = 0
    var focusMode = FocusMode.continuous.rawValue
    var lensPosition: Float?
    var focusArea = FocusAreaMode.wide.rawValue
    var zoneX: Double = 0.5
    var zoneY: Double = 0.5
    var metering = FocusAreaMode.wide.rawValue
    var exposureProgram = ExposureProgram.program.rawValue
    var exposureBias: Float = 0
    var shutter: Double = 1.0 / 125
    var iso: Float = 200
    var whiteBalance = WhiteBalancePreset.auto.rawValue
    var kelvin: Float = 5500
    var tint: Float = 0
    /// Relativo a `Documents/LUTs`: il percorso del contenitore dell'app può cambiare.
    var lut: String?
    var histogram = false
    var zebra = false
    var grid = false
    var level = false
    var zoomRing = false
    /// Opzionale: i profili salvati prima non ce l'hanno.
    var monitor: Bool?
    var spectrum: Bool?
    var guide: String?
    var torch: Bool?

    /// Lo stato di partenza a ogni avvio: tutto spento o automatico.
    static let base = CameraProfile()

    /// Se due stati sono lo stesso profilo per chi scatta. Zoom e posizione del riquadro cambiano
    /// di continuo, e i valori che il modo scelto non usa non contano.
    func matches(_ other: CameraProfile, in mode: CaptureMode) -> Bool { comparable(in: mode) == other.comparable(in: mode) }

    private func comparable(in mode: CaptureMode) -> CameraProfile {
        var result = self
        // Ciò che appartiene solo all'altro modo non si salva e non si ricarica: non conta.
        switch mode {
        case .photo:
            result.monitor = nil
            result.spectrum = nil
            result.guide = nil
            result.torch = nil
        case .video:
            result.flash = 0
            result.livePhoto = false
            result.timer = 0
        }
        result.zoom = 1
        result.zoneX = 0.5
        result.zoneY = 0.5
        if focusMode == FocusMode.manual.rawValue {
            result.lensPosition = lensPosition.map { ($0 * 100).rounded() / 100 }
        } else {
            result.lensPosition = nil
        }
        if whiteBalance != WhiteBalancePreset.kelvin.rawValue {
            result.kelvin = 0
            result.tint = 0
        }
        if exposureProgram != ExposureProgram.manual.rawValue {
            result.iso = 0
            if exposureProgram == ExposureProgram.program.rawValue { result.shutter = 0 }
        }
        return result
    }
}

/// Gli slot dei profili, come le posizioni C1-C3 di una ghiera modi ("P" è già Program).
enum ProfileSlot: String, CaseIterable {
    case c1, c2, c3

    var label: String { rawValue.uppercased() }
    /// La chiave Foto è quella di prima: i profili già salvati restano in Foto.
    private func key(_ mode: CaptureMode) -> String { mode == .photo ? "profile.\(rawValue)" : "profile.video.\(rawValue)" }

    func load(for mode: CaptureMode, from defaults: UserDefaults = .standard) -> CameraProfile? {
        defaults.data(forKey: key(mode)).flatMap { try? JSONDecoder().decode(CameraProfile.self, from: $0) }
    }

    func save(_ profile: CameraProfile, for mode: CaptureMode, to defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(profile), forKey: key(mode))
    }
}

/// Chiavi delle preferenze che vivono nelle viste (`@AppStorage`) ma fanno parte dei profili.
enum ViewSettings {
    static let grid = "showGrid"
    static let level = "showLevel"
    static let guide = "formatGuide"

    /// Da chiamare una volta all'avvio, prima che le viste leggano i valori.
    static func reset(_ defaults: UserDefaults = .standard) {
        for key in [grid, level, RingSettings.showZoom] {
            defaults.set(false, forKey: key)
        }
        defaults.removeObject(forKey: guide)
    }
}

extension CameraController {
    /// Solo main thread.
    func currentProfile() -> CameraProfile {
        let defaults = UserDefaults.standard
        return CameraProfile(
            zoom: Double(zoomFactor), flash: flashMode.rawValue, livePhoto: isLivePhotoEnabled, hdr: isHDREnabled,
            timer: timerSeconds, focusMode: focusMode.rawValue,
            lensPosition: focusMode == .manual ? lensPosition : nil,
            focusArea: focusAreaMode.rawValue, zoneX: Double(focusZonePoint.x), zoneY: Double(focusZonePoint.y),
            metering: meteringMode.rawValue, exposureProgram: exposureProgram.rawValue, exposureBias: exposureBias,
            shutter: shutterSeconds, iso: manualISO,
            whiteBalance: whiteBalancePreset.rawValue, kelvin: whiteBalanceKelvin, tint: whiteBalanceTint,
            lut: activeLUTURL.flatMap(LUTLibrary.relativePath(of:)),
            histogram: isHistogramEnabled, zebra: isZebraEnabled,
            grid: defaults.bool(forKey: ViewSettings.grid), level: defaults.bool(forKey: ViewSettings.level),
            zoomRing: defaults.bool(forKey: RingSettings.showZoom),
            monitor: audioMonitor ? true : nil,
            spectrum: isSpectrumEnabled ? true : nil,
            guide: defaults.string(forKey: ViewSettings.guide).flatMap { $0.isEmpty ? nil : $0 },
            torch: isTorchOn ? true : nil
        )
    }

    /// Solo main thread. `true` se le impostazioni non sono più quelle del profilo attivo.
    var isProfileModified: Bool {
        !currentProfile().matches(activeProfile.flatMap { $0.load(for: mode) } ?? .base, in: mode)
    }

    /// Solo main thread. `nil` = Base. In registrazione non si fa nulla: cambiare obiettivo o
    /// formato la interromperebbe.
    /// Restituisce il nome della LUT salvata nel profilo se il file non c'è più: il resto del
    /// profilo si carica comunque, senza LUT.
    @discardableResult
    func applyProfile(_ slot: ProfileSlot?) -> String? {
        guard !isRecordingVideo, let profile = slot.map({ $0.load(for: mode) }) ?? .base else { return nil }
        activeProfile = slot

        let defaults = UserDefaults.standard
        defaults.set(profile.grid, forKey: ViewSettings.grid)
        defaults.set(profile.level, forKey: ViewSettings.level)
        defaults.set(profile.zoomRing, forKey: RingSettings.showZoom)

        if mode == .photo {
            flashMode = AVCaptureDevice.FlashMode(rawValue: profile.flash) ?? .auto
            isLivePhotoEnabled = profile.livePhoto
            timerSeconds = profile.timer
        }
        isHDREnabled = profile.hdr
        focusAreaMode = FocusAreaMode(rawValue: profile.focusArea) ?? .wide
        focusZonePoint = CGPoint(x: profile.zoneX, y: profile.zoneY)
        meteringMode = FocusAreaMode(rawValue: profile.metering) ?? .wide
        isExposureLocked = false
        exposureBias = profile.exposureBias
        shutterSeconds = profile.shutter
        manualISO = profile.iso
        let program = ExposureProgram(rawValue: profile.exposureProgram) ?? .program
        exposureProgram = program
        setHistogramEnabled(profile.histogram)
        setZebraEnabled(profile.zebra)
        if mode == .video {
            isTorchOn = profile.torch ?? false
            setAudioMonitor(profile.monitor ?? false)
            setSpectrumEnabled(profile.spectrum ?? false)
            defaults.set(profile.guide ?? "", forKey: ViewSettings.guide)
        }
        let lutURL = profile.lut.flatMap(LUTLibrary.url(forRelativePath:))
        setActiveLUT(lutURL)

        let focus = FocusMode(rawValue: profile.focusMode) ?? .continuous
        let preset = WhiteBalancePreset(rawValue: profile.whiteBalance) ?? .auto
        sessionQueue.async {
            if focus == .manual {
                self.manualLensPosition = profile.lensPosition
            } else {
                self.autoFocusMode = focus
                self.manualLensPosition = nil
            }
            self.wbPreset = preset
            self.wbKelvin = profile.kelvin
            self.wbTint = profile.tint
            self.sessionExposureProgram = program
            self.reapplySession(zoom: CGFloat(profile.zoom))
        }
        guard lutURL == nil, let missing = profile.lut else { return nil }
        return LUTLibrary.title(for: URL(fileURLWithPath: missing))
    }

    /// Solo main thread. Sovrascrive lo slot con lo stato attuale.
    func saveProfile(_ slot: ProfileSlot) {
        slot.save(currentProfile(), for: mode)
        activeProfile = slot
    }
}
