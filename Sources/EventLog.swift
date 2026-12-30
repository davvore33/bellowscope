import Foundation
import QuartzCore

struct LogEntry: Identifiable {
    let id = UUID()
    let wall: Date
    let mono: Double
    let source: String
    let text: String
}

/// Registro eventi: schermo (ultimi 300) + file JSONL in Documents (tutto).
@MainActor
final class EventLog: ObservableObject {
    static let shared = EventLog()

    @Published var entries: [LogEntry] = []

    private var handle: FileHandle?
    private let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = docs.appendingPathComponent("rangefinder-log.jsonl")
        Self.discardIfTooLarge(url)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        handle = try? FileHandle(forWritingTo: url)
        _ = try? handle?.seekToEnd()
        add("session", "start")
    }

    /// All'avvio: oltre il limite si ricomincia da un file vuoto.
    nonisolated static func discardIfTooLarge(_ url: URL, limit: Int = 5 * 1024 * 1024) {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        if bytes > limit { try? FileManager.default.removeItem(at: url) }
    }

    func add(_ source: String, _ text: String) {
        let e = LogEntry(wall: Date(), mono: CACurrentMediaTime(), source: source, text: text)
        entries.append(e)
        if entries.count > 300 { entries.removeFirst(entries.count - 300) }
        let obj: [String: Any] = ["t": iso.string(from: e.wall), "mono": e.mono, "src": source, "msg": text]
        if let d = try? JSONSerialization.data(withJSONObject: obj) {
            handle?.write(d)
            handle?.write(Data("\n".utf8))
        }
    }
}
