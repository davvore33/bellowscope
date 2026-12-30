import AVFoundation
import CoreVideo

/// Analizza una griglia sparsa di pixel per istogramma e zebratura, invece di ogni pixel: a piena
/// risoluzione sarebbe troppo costoso per un'analisi che gira in continuo accanto alla preview.
/// Attivo solo quando istogramma o zebratura sono accesi (`isHistogramEnabled`/`isZebraEnabled`),
/// e comunque analizza 1 frame ogni `frameSkip + 1` per restare leggero.
struct ChannelHistogram {
    var red: [CGFloat]
    var green: [CGFloat]
    var blue: [CGFloat]
}

final class FrameAnalyzer: NSObject {
    let output = AVCaptureVideoDataOutput()

    var isHistogramEnabled = false
    var isZebraEnabled = false
    var onHistogram: ((ChannelHistogram) -> Void)?
    var onZebraCells: (([Bool], Int, Int) -> Void)?

    private let queue = DispatchQueue(label: "local.rangefinder.Rangefinder.frameAnalyzer")
    private var frameCounter = 0
    private let frameSkip = 4
    private let gridCols = 36
    private let gridRows = 48
    /// Soglia di luminanza (0...255) oltre la quale un blocco è considerato "bruciato".
    private let zebraThreshold: CGFloat = 235

    override init() {
        super.init()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
    }
}

extension FrameAnalyzer: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        PerfLog.shared.tick("analisi")
        guard isHistogramEnabled || isZebraEnabled else { return }
        frameCounter += 1
        guard frameCounter % (frameSkip + 1) == 0 else { return }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        analyze(pixelBuffer)
    }

    /// Non `private` per i test di prestazioni.
    func analyze(_ pixelBuffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let buffer = base.assumingMemoryBound(to: UInt8.self)

        let wantsHistogram = isHistogramEnabled
        let wantsZebra = isZebraEnabled
        var rBins = wantsHistogram ? [CGFloat](repeating: 0, count: 32) : []
        var gBins = wantsHistogram ? [CGFloat](repeating: 0, count: 32) : []
        var bBins = wantsHistogram ? [CGFloat](repeating: 0, count: 32) : []
        // In landscape il fotogramma è più largo che alto: la griglia si gira con lui.
        let isWide = width > height
        let cols = isWide ? gridRows : gridCols
        let rows = isWide ? gridCols : gridRows
        var cells = wantsZebra ? [Bool](repeating: false, count: cols * rows) : []

        let cellWidth = max(1, width / cols)
        let cellHeight = max(1, height / rows)

        for row in 0..<rows {
            for col in 0..<cols {
                let x = min(width - 1, col * cellWidth + cellWidth / 2)
                let y = min(height - 1, row * cellHeight + cellHeight / 2)
                let offset = y * bytesPerRow + x * 4
                let b = CGFloat(buffer[offset])
                let g = CGFloat(buffer[offset + 1])
                let r = CGFloat(buffer[offset + 2])
                if wantsHistogram {
                    rBins[min(31, Int(r / 256 * 32))] += 1
                    gBins[min(31, Int(g / 256 * 32))] += 1
                    bBins[min(31, Int(b / 256 * 32))] += 1
                }
                if wantsZebra {
                    let luma = 0.299 * r + 0.587 * g + 0.114 * b
                    cells[row * cols + col] = luma >= zebraThreshold
                }
            }
        }

        let histogram: ChannelHistogram
        if wantsHistogram {
            // Scala condivisa tra i tre canali: preserva lo sbilanciamento relativo di colore,
            // come nell'istogramma dell'app Foto, invece di normalizzare ciascun canale a sé.
            let maxAll = max(rBins.max() ?? 1, gBins.max() ?? 1, bBins.max() ?? 1, 1)
            histogram = ChannelHistogram(
                red: rBins.map { $0 / maxAll },
                green: gBins.map { $0 / maxAll },
                blue: bBins.map { $0 / maxAll }
            )
        } else {
            histogram = ChannelHistogram(red: [], green: [], blue: [])
        }

        DispatchQueue.main.async { [weak self] in
            if wantsHistogram { self?.onHistogram?(histogram) }
            if wantsZebra { self?.onZebraCells?(cells, cols, rows) }
        }
    }
}
