import AVFoundation
import CoreGraphics

/// Modo di messa a fuoco, come il selettore di una fotocamera.
enum FocusMode: String, CaseIterable {
    /// AF-C: fuoco continuo, il tocco sposta solo il punto.
    case continuous
    /// AF-S: mette a fuoco al tocco e poi resta bloccato.
    case single
    /// MF: comanda solo la ghiera.
    case manual

    var label: String {
        switch self {
        case .continuous: return "AF-C"
        case .single: return "AF-S"
        case .manual: return "MF"
        }
    }

    /// Cosa impostare sul device quando si toccano le impostazioni (non lo schermo); `nil` = niente.
    /// In AF-S un device ancora in continuo fa un'ultima messa a fuoco e si blocca; MF usa la
    /// posizione lente, non un modo.
    func deviceModeToApply(current: AVCaptureDevice.FocusMode) -> AVCaptureDevice.FocusMode? {
        switch self {
        case .continuous: return current == .continuousAutoFocus ? nil : .continuousAutoFocus
        case .single: return current == .continuousAutoFocus ? .autoFocus : nil
        case .manual: return nil
        }
    }

    /// Cosa fa un tocco sull'anteprima; `nil` = il fuoco non si muove.
    var deviceModeOnTap: AVCaptureDevice.FocusMode? {
        switch self {
        case .continuous: return .continuousAutoFocus
        case .single: return .autoFocus
        case .manual: return nil
        }
    }
}

/// Dove continuano a puntare fuoco ed esposizione tra un tocco e l'altro, come il selettore
/// dell'area AF di una fotocamera.
enum FocusAreaMode: String, CaseIterable {
    /// Il dispositivo sceglie su tutto il fotogramma; un tocco mette a fuoco lì una tantum.
    case wide
    /// Un riquadro persistente, spostabile a mano, resta il punto di fuoco/esposizione finché
    /// non lo si sposta di nuovo (anche dalla mezza pressione di un accessorio esterno).
    case zone

    var label: String {
        switch self {
        case .wide: return String(localized: "Ampia")
        case .zone: return String(localized: "Zona")
        }
    }
}

/// Preset di bilanciamento del bianco, come sulla ghiera WB di una fotocamera.
enum WhiteBalancePreset: String, CaseIterable {
    case auto, tungsten, fluorescent, daylight, cloudy, shade, kelvin

    /// Temperatura fissa del preset; `nil` per automatico.
    var temperature: Float? {
        switch self {
        case .auto: return nil
        case .tungsten: return 3200
        case .fluorescent: return 4000
        case .daylight: return 5500
        case .cloudy: return 6500
        case .shade: return 7500
        case .kelvin: return nil
        }
    }

    var label: String {
        switch self {
        case .auto: return String(localized: "Auto")
        case .tungsten: return String(localized: "Tungsteno")
        case .fluorescent: return String(localized: "Fluorescente")
        case .daylight: return String(localized: "Luce diurna")
        case .cloudy: return String(localized: "Nuvoloso")
        case .shade: return String(localized: "Ombra")
        case .kelvin: return String(localized: "Kelvin")
        }
    }

    var icon: String {
        switch self {
        case .auto: return "a.circle"
        case .tungsten: return "lightbulb"
        case .fluorescent: return "light.strip.2"
        case .daylight: return "sun.max"
        case .cloudy: return "cloud"
        case .shade: return "house"
        case .kelvin: return "thermometer.medium"
        }
    }
}

/// Spazio colore del file foto JPEG/HEIF. iOS acquisisce in Display P3: sRGB e Adobe RGB sono
/// conversioni fatte al salvataggio, con il relativo profilo ICC incorporato. Il RAW non è toccato.
enum PhotoColorSpace: String, CaseIterable {
    case displayP3, sRGB, adobeRGB

    var label: String {
        switch self {
        case .displayP3: return "Display P3"
        case .sRGB: return "sRGB"
        case .adobeRGB: return "Adobe RGB (1998)"
        }
    }

    /// `nil` = lasciare il file com'è uscito dalla fotocamera.
    var conversionTarget: CGColorSpace? {
        switch self {
        case .displayP3: return nil
        case .sRGB: return CGColorSpace(name: CGColorSpace.sRGB)
        case .adobeRGB: return CGColorSpace(name: CGColorSpace.adobeRGB1998)
        }
    }
}

/// Spazio colore di acquisizione video. Quali compaiono dipende dal sensore e dalla combinazione
/// risoluzione/fps (Apple Log, per esempio, c'è solo sui modelli Pro).
enum VideoColorSpace: String, CaseIterable {
    case auto, sRGB, displayP3, hlg, appleLog

    var label: String {
        switch self {
        case .auto: return String(localized: "Auto")
        case .sRGB: return "Rec.709 / sRGB"
        case .displayP3: return "Display P3"
        case .hlg: return "HDR (HLG BT.2020)"
        case .appleLog: return "Apple Log"
        }
    }

    var captureColorSpace: AVCaptureColorSpace? {
        switch self {
        case .auto: return nil
        case .sRGB: return .sRGB
        case .displayP3: return .P3_D65
        case .hlg: return .HLG_BT2020
        case .appleLog: return .appleLog
        }
    }

    var requires10Bit: Bool { self == .hlg || self == .appleLog }

    /// Spazio colore effettivo per un formato: la scelta dell'utente se supportata, altrimenti
    /// il default (HLG con HDR attivo, poi P3, poi sRGB).
    func resolved(supported: [AVCaptureColorSpace], hdrPreferred: Bool) -> AVCaptureColorSpace? {
        if let wanted = captureColorSpace, supported.contains(wanted) { return wanted }
        if hdrPreferred, supported.contains(.HLG_BT2020) { return .HLG_BT2020 }
        return [.P3_D65, .sRGB].first(where: supported.contains) ?? supported.first
    }
}

enum VideoCodec: String, CaseIterable {
    case auto, h264, hevc, proRes

    var label: String {
        switch self {
        case .auto: return String(localized: "Auto")
        case .h264: return "H.264"
        case .hevc: return "HEVC"
        case .proRes: return "Apple ProRes 422"
        }
    }

    var codecType: AVVideoCodecType? {
        switch self {
        case .auto: return nil
        case .h264: return .h264
        case .hevc: return .hevc
        case .proRes: return .proRes422
        }
    }

    /// H.264 qui è solo 8 bit: con HDR/HLG/Log si ripiega su HEVC.
    func resolved(available: [AVVideoCodecType], tenBit: Bool) -> AVVideoCodecType {
        if let wanted = codecType, available.contains(wanted), !(tenBit && wanted == .h264) { return wanted }
        return tenBit ? .hevc : .h264
    }
}

/// Stabilizzazione del video. Quali compaiono dipende dal formato scelto.
enum VideoStabilization: String, CaseIterable {
    case off, standard, cinematic

    var label: String {
        switch self {
        case .off: return String(localized: "Spenta")
        case .standard: return String(localized: "Standard")
        case .cinematic: return String(localized: "Cinematica")
        }
    }

    var captureMode: AVCaptureVideoStabilizationMode {
        switch self {
        case .off: return .off
        case .standard: return .standard
        case .cinematic: return .cinematic
        }
    }
}
