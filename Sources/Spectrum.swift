import Accelerate
import AVFoundation

/// Spettro del primo canale registrato: finestre di 2048 campioni, punti a passo logaritmico.
/// Usato solo dalla coda del registratore.
final class SpectrumAnalyzer {
    static let size = 2048
    static let bandCount = 96
    /// Fondo scala in basso, in dBFS.
    static let floor: Float = -80
    static let lowest = 30.0
    static let highest = 20_000.0

    /// Dove cade una frequenza sull'asse logaritmico, da 0 a 1.
    static func position(of frequency: Double) -> Double {
        log(frequency / lowest) / log(highest / lowest)
    }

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
        // Corretto per la media della finestra: una sinusoide a fondo scala segna 0 dBFS.
        var mean: Float = 0
        vDSP_meanv(window, 1, &mean, vDSP_Length(Self.size))
        let decibels = power.map { value -> Float in
            let amplitude = value.squareRoot() / (Float(Self.size) * mean)
            return amplitude > 0 ? 20 * log10(amplitude) : Self.floor
        }
        let binWidth = sampleRate / Double(Self.size)
        let ratio = Self.highest / Self.lowest
        return (0..<Self.bandCount).map { band in
            let from = Self.lowest * pow(ratio, Double(band) / Double(Self.bandCount)) / binWidth
            let to = Self.lowest * pow(ratio, Double(band + 1) / Double(Self.bandCount)) / binWidth
            guard from < Double(half - 1) else { return 0 }
            let first = Int(from.rounded(.up))
            let last = min(Int(to), half - 1)
            let level: Float
            if first <= last, first >= 1 {
                level = decibels[first...last].max() ?? Self.floor
            } else {
                // In basso un punto è più stretto di un bin: si interpola, per non fare gradini.
                let center = min(max((from + to) / 2, 1), Double(half - 2))
                let index = Int(center)
                level = decibels[index] + (decibels[index + 1] - decibels[index]) * Float(center - Double(index))
            }
            return min(max(1 - level / Self.floor, 0), 1)
        }
    }
}

/// La traccia mostrata: sale subito e scende piano.
struct SpectrumTrace: Equatable {
    static let release: Float = 0.02

    private(set) var values: [Float] = []

    mutating func update(_ new: [Float]) {
        guard new.count == values.count else {
            values = new
            return
        }
        for index in new.indices {
            values[index] = max(new[index], values[index] - Self.release)
        }
    }
}
