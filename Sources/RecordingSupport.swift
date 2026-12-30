import AVFoundation
import Foundation

/// Quando far partire la scrittura: al primo fotogramma, ma dopo l'audio se è atteso, così il
/// filmato non inizia muto. Scaduto il tempo si parte comunque.
struct WriterStartGate {
    let expectsAudio: Bool
    var timeout: Double = 1.0
    private(set) var hasAudio = false
    private var firstVideoTime: Double?

    init(expectsAudio: Bool) {
        self.expectsAudio = expectsAudio
    }

    mutating func audioArrived() {
        hasAudio = true
    }

    /// `true` se la scrittura può cominciare da questo fotogramma.
    mutating func videoArrived(at time: Double) -> Bool {
        let first = firstVideoTime ?? time
        firstVideoTime = first
        return !expectsAudio || hasAudio || time - first >= timeout
    }
}

/// Le misure di una ripresa col nuovo registratore.
struct RecordingReport {
    var width = 0
    var height = 0
    var fps = 0
    var framesWritten = 0
    var framesDropped = 0
    /// Secondi dall'inizio della scrittura alla fine dell'ultimo campione.
    var videoDuration: Double = 0
    var audioDuration: Double?
    var thermalStart = ""
    var thermalEnd = ""

    /// Quanto finisce dopo (o prima) l'audio rispetto al video, in millisecondi. È la coda delle
    /// due tracce, non la sincronia: quella si controlla sul file, con un battito di mani.
    var tailDifferenceMilliseconds: Int? {
        audioDuration.map { Int((($0 - videoDuration) * 1000).rounded()) }
    }

    var summary: String {
        let seconds = Int(videoDuration.rounded())
        var parts = [
            "\(width)×\(height) \(fps) fps",
            String(format: "%02d:%02d", seconds / 60, seconds % 60),
            String(localized: "\(framesWritten) fotogrammi, \(framesDropped) persi"),
        ]
        if let offset = tailDifferenceMilliseconds {
            parts.append(String(localized: "coda audio \(offset) ms"))
        } else {
            parts.append(String(localized: "senza audio"))
        }
        parts.append("\(thermalStart) → \(thermalEnd)")
        return parts.joined(separator: " · ")
    }
}

/// Le pause di una ripresa. I campioni catturati durante una pausa si scartano, quelli dopo si
/// spostano indietro della sua durata. Si ragiona sull'orario di cattura, non su quello di
/// consegna: con la stabilizzazione il video arriva anche un secondo dopo l'audio.
struct PauseTimeline {
    private var closed: [(start: CMTime, end: CMTime)] = []
    private var pausedSince: CMTime?

    var isPaused: Bool { pausedSince != nil }

    mutating func pause(at time: CMTime) {
        if pausedSince == nil { pausedSince = time }
    }

    mutating func resume(at time: CMTime) {
        guard let start = pausedSince else { return }
        closed.append((start, time))
        pausedSince = nil
    }

    /// Orario nel filmato di un campione catturato in `time`; `nil` se cade in una pausa.
    func adjusted(_ time: CMTime) -> CMTime? {
        if let pausedSince, time >= pausedSince { return nil }
        var offset = CMTime.zero
        for pause in closed {
            if time < pause.start { break }
            if time < pause.end { return nil }
            offset = offset + (pause.end - pause.start)
        }
        return time - offset
    }
}

/// Quanti minuti di video ci stanno ancora.
enum RecordingSpace {
    /// Margine lasciato al sistema.
    static let reserve: Int64 = 500_000_000

    /// Stima dai bit per pixel: il bitrate vero dipende dalla scena.
    static func estimatedBitsPerSecond(width: Int, height: Int, fps: Int, codec: AVVideoCodecType, tenBit: Bool) -> Double {
        let bitsPerPixel: Double
        switch codec {
        case .proRes422: bitsPerPixel = 2.4
        case .h264: bitsPerPixel = 0.2
        default: bitsPerPixel = tenBit ? 0.15 : 0.12
        }
        return Double(width * height * fps) * bitsPerPixel
    }

    static func minutes(freeBytes: Int64, bitsPerSecond: Double) -> Int {
        guard bitsPerSecond > 0 else { return 0 }
        return Int(Double(max(freeBytes - reserve, 0)) * 8 / bitsPerSecond / 60)
    }
}
