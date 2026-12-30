import Accelerate
import AVFoundation
import SwiftUI

/// Spettro del primo canale registrato: finestre di 2048 campioni, bande a passo logaritmico.
/// Usato solo dalla coda del registratore.
final class SpectrumAnalyzer {
    static let size = 2048
    static let bandCount = 32
    private static let floor: Float = -80

    private let log2Size = vDSP_Length(11)
    private let setup = vDSP_create_fftsetup(11, FFTRadix(kFFTRadix2))
    private var window = [Float](repeating: 0, count: SpectrumAnalyzer.size)
    private var samples: [Float] = []

    init() {
        vDSP_hann_window(&window, vDSP_Length(Self.size), Int32(vDSP_HANN_NORM))
    }

    deinit {
        if let setup { vDSP_destroy_fftsetup(setup) }
    }

    /// Le bande (0...1) quando c'è una finestra intera, altrimenti `nil`.
    func add(_ sample: CMSampleBuffer) -> [Float]? {
        guard let buffer = AudioSamples.pcm(sample) else { return nil }
        let frames = Int(buffer.frameLength)
        if let data = buffer.floatChannelData {
            samples += (0..<frames).map { data[0][$0 * buffer.stride] }
        } else if let data = buffer.int16ChannelData {
            samples += (0..<frames).map { Float(data[0][$0 * buffer.stride]) / 32768 }
        }
        guard samples.count >= Self.size else { return nil }
        let block = Array(samples.suffix(Self.size))
        samples.removeAll(keepingCapacity: true)
        return bands(of: block, sampleRate: buffer.format.sampleRate)
    }

    func bands(of block: [Float], sampleRate: Double) -> [Float] {
        guard block.count == Self.size, let setup else { return [] }
        let half = Self.size / 2
        var windowed = [Float](repeating: 0, count: Self.size)
        vDSP_vmul(block, 1, window, 1, &windowed, 1, vDSP_Length(Self.size))
        var real = [Float](repeating: 0, count: half)
        var imaginary = [Float](repeating: 0, count: half)
        var power = [Float](repeating: 0, count: half)
        real.withUnsafeMutableBufferPointer { r in
            imaginary.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                windowed.withUnsafeBytes { raw in
                    vDSP_ctoz(raw.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                }
                vDSP_fft_zrip(setup, &split, 1, log2Size, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(half))
            }
        }
        // Da 40 Hz a Nyquist.
        let low = 40.0
        let high = max(sampleRate / 2, low * 2)
        let binWidth = sampleRate / Double(Self.size)
        return (0..<Self.bandCount).map { band in
            let from = low * pow(high / low, Double(band) / Double(Self.bandCount))
            let to = low * pow(high / low, Double(band + 1) / Double(Self.bandCount))
            let first = min(max(Int(from / binWidth), 1), half - 1)
            let last = min(max(Int(to / binWidth), first), half - 1)
            let peak = power[first...last].max() ?? 0
            let amplitude = peak.squareRoot() / Float(Self.size)
            let decibels = amplitude > 0 ? 20 * log10(amplitude) : Self.floor
            return min(max(1 - decibels / Self.floor, 0), 1)
        }
    }
}

struct SpectrumView: View {
    @ObservedObject var meter: AudioMeter

    var body: some View {
        if !meter.spectrum.isEmpty {
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(meter.spectrum.indices, id: \.self) { band in
                    Capsule().fill(.green).frame(width: 4, height: 2 + 40 * CGFloat(meter.spectrum[band]))
                }
            }
            .frame(height: 44, alignment: .bottom)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)
        }
    }
}
