import AVFoundation

/// Da quale microfono registrare in Video. In `automatic` decide iOS e la sessione audio resta
/// configurata dalla fotocamera; negli altri due casi la configura l'app.
enum AudioInputPreference: String, CaseIterable {
    case automatic, phone, external

    var label: String {
        switch self {
        case .automatic: return String(localized: "Automatico")
        case .phone: return "iPhone"
        case .external: return String(localized: "Esterno (cuffie, Bluetooth, USB)")
        }
    }

    /// L'ingresso da chiedere tra quelli disponibili; `nil` = lascia scegliere iOS.
    func choose<Port>(from ports: [Port], isBuiltIn: (Port) -> Bool) -> Port? {
        switch self {
        case .automatic: return nil
        case .phone: return ports.first(where: isBuiltIn)
        case .external: return ports.first { !isBuiltIn($0) }
        }
    }
}

/// L'ingresso audio in uso, mostrato accanto ai livelli.
struct AudioInputInfo: Equatable {
    var name: String
    var isExternal: Bool

    static var current: AudioInputInfo? {
        AVAudioSession.sharedInstance().currentRoute.inputs.first.map {
            AudioInputInfo(name: $0.portName, isExternal: $0.portType != .builtInMic)
        }
    }
}
