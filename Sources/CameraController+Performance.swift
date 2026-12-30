import AVFoundation
import Combine
import UIKit

/// Misura sul telefono, con la fotocamera vera: tempi del cambio Foto/Video e carico a riposo.
/// Si avvia da Impostazioni → Sperimentale e dura circa un minuto.
extension CameraController {
    private static let sample: TimeInterval = 8

    @MainActor
    func runPerformanceMeasure() async {
        guard !isMeasuring, !isRecordingVideo else { return }
        isMeasuring = true
        UIApplication.shared.isIdleTimerDisabled = true
        let startMode = mode
        defer {
            isMeasuring = false
            UIApplication.shared.isIdleTimerDisabled = false
        }

        var lines = ["\(UIDevice.current.model) iOS \(UIDevice.current.systemVersion) · \(videoResolution.label) \(videoFrameRate) fps · HDR \(isHDREnabled ? "on" : "off")",
                     "Istogramma \(isHistogramEnabled ? "on" : "off") · LUT \(activeLUTURL == nil ? "off" : "on") · monitor \(audioMonitor ? "on" : "off")",
                     "Temperatura all'inizio: \(ProcessInfo.processInfo.thermalState.label)", "", "CAMBIO MODO (3 giri)"]

        var results: [CaptureMode: [(config: Double, firstFrame: Double)]] = [:]
        var steps: [String: [Double]] = [:]
        setMode(.photo)
        await settle()
        for _ in 0..<3 {
            for target in [CaptureMode.video, .photo] {
                _ = PerfLog.shared.takeSteps()
                let start = PerfLog.now()
                setMode(target)
                await sessionQueueIdle()
                let config = (PerfLog.now() - start) * 1000
                // Il primo fotogramma dopo la riconfigurazione: da lì l'anteprima è di nuovo viva.
                let frames = PerfLog.shared.frameCount("analisi")
                while PerfLog.shared.frameCount("analisi") == frames, PerfLog.now() - start < 5 {
                    try? await Task.sleep(for: .milliseconds(5))
                }
                results[target, default: []].append((config, (PerfLog.now() - start) * 1000))
                for step in PerfLog.shared.takeSteps() {
                    steps["\(target == .video ? "video" : "foto") · \(step.name)", default: []].append(step.milliseconds)
                }
                await settle()
            }
        }
        for target in [CaptureMode.video, .photo] {
            let runs = results[target] ?? []
            lines.append(String(format: "→ %@: configurazione %.0f ms, primo fotogramma %.0f ms",
                                target == .video ? "Video" : "Foto",
                                PerfLog.median(runs.map(\.config)), PerfLog.median(runs.map(\.firstFrame))))
        }
        for key in steps.keys.sorted() {
            lines.append(String(format: "   %@: %.0f ms", key, PerfLog.median(steps[key] ?? [])))
        }

        lines += ["", "A RIPOSO (\(Int(Self.sample)) s per prova)"]
        setMode(.photo)
        await settle()
        lines.append(await loadLine("Foto"))
        setMode(.video)
        await settle()
        lines.append(await loadLine("Video"))
        // Prove: si stacca un'uscita alla volta per vedere quanto pesa da sola.
        for (name, outputs) in [("Video senza uscite di analisi", [frameAnalyzer.output, lutRenderer.output]),
                                ("Video senza uscita del registratore", [recorder.videoOutput])] {
            await setOutputs(outputs, enabled: false)
            await settle()
            lines.append(await loadLine(name))
            await setOutputs(outputs, enabled: true)
        }

        lines += ["", "Temperatura alla fine: \(ProcessInfo.processInfo.thermalState.label)"]
        setMode(startMode)
        performanceReport = lines.joined(separator: "\n")
    }

    private func settle() async {
        await sessionQueueIdle()
        try? await Task.sleep(for: .seconds(1.5))
    }

    private func sessionQueueIdle() async {
        await withCheckedContinuation { continuation in
            sessionQueue.async { continuation.resume() }
        }
    }

    private func setOutputs(_ outputs: [AVCaptureVideoDataOutput], enabled: Bool) async {
        await withCheckedContinuation { continuation in
            sessionQueue.async {
                for output in outputs {
                    output.connection(with: .video)?.isEnabled = enabled
                }
                continuation.resume()
            }
        }
    }

    /// CPU media, fotogrammi al secondo per uscita e ridisegni dell'interfaccia.
    @MainActor
    private func loadLine(_ name: String) async -> String {
        var updates = 0
        let observer = objectWillChange.sink { updates += 1 }
        defer { observer.cancel() }
        _ = PerfLog.shared.takeFrames()
        let start = PerfLog.now()
        var cpu: [Double] = []
        while PerfLog.now() - start < Self.sample {
            try? await Task.sleep(for: .milliseconds(500))
            cpu.append(PerfLog.cpuUsage())
        }
        let elapsed = PerfLog.now() - start
        let frames = PerfLog.shared.takeFrames().sorted { $0.key < $1.key }
            .map { String(format: "%@ %.0f/s", $0.key, Double($0.value) / elapsed) }
        return String(format: "%@: CPU %.0f%% · %@ · interfaccia %.0f/s", name, PerfLog.median(cpu),
                      frames.isEmpty ? "nessun fotogramma" : frames.joined(separator: ", "), Double(updates) / elapsed)
    }
}
