import CoreMedia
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
