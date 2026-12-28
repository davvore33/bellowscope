import Foundation
import MetricKit

/// Diagnostica crash/hang minimale, interamente locale: MetricKit non la trasmette mai da solo, e
/// l'app non la carica altrove — coerente con la privacy policy ("nessun dato lascia il
/// dispositivo"). Le metriche aggregate (batteria/CPU medi) non ci interessano e non vengono
/// salvate: solo le diagnostiche puntuali (crash, hang, eccezioni) finiscono su disco, in locale,
/// esportabili a mano dal pannello di log nascosto.
final class DiagnosticsReporter: NSObject, MXMetricManagerSubscriber {
    static let shared = DiagnosticsReporter()

    private let directory: URL = {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Diagnostics", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    func start() {
        MXMetricManager.shared.add(self)
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        let formatter = ISO8601DateFormatter()
        for payload in payloads {
            let name = "diagnostic-\(formatter.string(from: payload.timeStampEnd)).json"
            let url = directory.appendingPathComponent(name)
            try? payload.jsonRepresentation().write(to: url)
            Task { @MainActor in EventLog.shared.add("Diagnostica", "Salvato \(name)") }
        }
    }

    /// Elenco dei file diagnostici salvati finora, più recenti prima: usato dal pannello di log
    /// nascosto per offrirne la condivisione manuale.
    var savedFiles: [URL] {
        let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        )
        return (files ?? []).sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
}
