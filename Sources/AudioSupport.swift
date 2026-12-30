import AVFoundation
import SwiftUI

/// Qualità della traccia audio col nuovo registratore.
enum AudioQuality: String, CaseIterable {
    case standard, high, pcm

    var label: String {
        switch self {
        case .standard: return String(localized: "AAC standard")
        case .high: return String(localized: "AAC alta")
        case .pcm: return String(localized: "PCM non compresso")
        }
    }

    /// AAC porta al massimo due canali qui: con più canali si scrive sempre in PCM.
    func writerSettings(sampleRate: Double, channels: Int) -> [String: Any] {
        let isPCM = self == .pcm || channels > 2
        // AAC non va oltre 48 kHz: un'interfaccia a 96 kHz si ricampiona.
        let rate = isPCM ? sampleRate : min(sampleRate, 48000)
        var settings: [String: Any] = [AVSampleRateKey: rate, AVNumberOfChannelsKey: channels]
        if isPCM {
            settings[AVFormatIDKey] = kAudioFormatLinearPCM
            settings[AVLinearPCMBitDepthKey] = 16
            settings[AVLinearPCMIsFloatKey] = false
            settings[AVLinearPCMIsBigEndianKey] = false
            settings[AVLinearPCMIsNonInterleaved] = false
            if channels > 2, let layout = AudioSamples.discreteLayout(channels: channels) {
                settings[AVChannelLayoutKey] = Data(bytes: layout.layout, count: MemoryLayout<AudioChannelLayout>.size)
            }
        } else {
            settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
            // Sotto i 44,1 kHz il bitrate lo sceglie il codificatore: un valore troppo alto passa
            // i controlli e poi fa fallire la scrittura.
            if rate >= 44100 {
                settings[AVEncoderBitRateKey] = (self == .high ? 128_000 : 64_000) * channels
            }
        }
        return settings
    }
}

/// Livello di un canale in dBFS, tra `floor` e 0.
struct ChannelLevel: Equatable {
    static let floor: Float = -60
    var rms: Float
    var peak: Float

    /// Il peggiore dei due insiemi, per non perdere i picchi tra un aggiornamento e l'altro.
    static func loudest(_ a: [ChannelLevel], _ b: [ChannelLevel]) -> [ChannelLevel] {
        guard a.count == b.count else { return b }
        return zip(a, b).map { ChannelLevel(rms: max($0.rms, $1.rms), peak: max($0.peak, $1.peak)) }
    }
}

/// Lettura, scelta dei canali e creazione di blocchi audio PCM. Vale per N canali: un'interfaccia
/// USB ne porta più di due.
enum AudioSamples {
    static func discreteLayout(channels: Int) -> AVAudioChannelLayout? {
        AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | AudioChannelLayoutTag(channels))
    }

    static func format(of sample: CMSampleBuffer) -> AVAudioFormat? {
        guard let description = CMSampleBufferGetFormatDescription(sample),
              let stream = CMAudioFormatDescriptionGetStreamBasicDescription(description) else { return nil }
        let channels = Int(stream.pointee.mChannelsPerFrame)
        // Oltre due canali `AVAudioFormat` vuole la disposizione.
        return AVAudioFormat(streamDescription: stream, channelLayout: channels > 2 ? discreteLayout(channels: channels) : nil)
    }

    /// Lo stesso blocco in Float32 o Int16, gli unici formati che il resto sa leggere: un'interfaccia
    /// può consegnare 24 o 32 bit interi, o big endian.
    static func normalized(_ sample: CMSampleBuffer) -> CMSampleBuffer {
        guard let source = pcm(sample) else { return sample }
        let format = source.format
        let isBigEndian = format.streamDescription.pointee.mFormatFlags & kAudioFormatFlagIsBigEndian != 0
        guard isBigEndian || (format.commonFormat != .pcmFormatFloat32 && format.commonFormat != .pcmFormatInt16) else { return sample }
        let channels = Int(format.channelCount)
        guard let target = interleavedFormat(.pcmFormatFloat32, sampleRate: format.sampleRate, channels: channels),
              let converter = AVAudioConverter(from: format, to: target),
              let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: source.frameLength) else { return sample }
        do {
            try converter.convert(to: output, from: source)
        } catch {
            return sample
        }
        return self.sample(from: output, at: CMSampleBufferGetPresentationTimeStamp(sample)) ?? sample
    }

    /// I campioni da `offset` in poi, copiati in un buffer.
    static func pcm(_ sample: CMSampleBuffer, from offset: Int = 0) -> AVAudioPCMBuffer? {
        let frames = CMSampleBufferGetNumSamples(sample) - offset
        guard frames > 0, let format = format(of: sample),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: Int32(offset), frameCount: Int32(frames),
                                                                  into: buffer.mutableAudioBufferList)
        return status == noErr ? buffer : nil
    }

    static func sample(from buffer: AVAudioPCMBuffer, at time: CMTime) -> CMSampleBuffer? {
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(buffer.format.sampleRate)),
                                        presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
                             formatDescription: buffer.format.formatDescription, sampleCount: CMItemCount(buffer.frameLength),
                             sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0,
                             sampleSizeArray: nil, sampleBufferOut: &sample)
        guard let sample, CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
                                                                         flags: 0, bufferList: buffer.audioBufferList) == noErr else { return nil }
        return sample
    }

    /// I canali da registrare: quelli non esclusi, o tutti se non ne resterebbe nessuno.
    static func selected(count: Int, disabled: Set<Int>) -> [Int] {
        let kept = (0..<count).filter { !disabled.contains($0) }
        return kept.isEmpty ? Array(0..<count) : kept
    }

    /// Il blocco con i soli canali scelti; quello di partenza se non c'è nulla da togliere.
    static func keeping(_ disabled: Set<Int>, of sample: CMSampleBuffer) -> CMSampleBuffer {
        guard !disabled.isEmpty, let source = pcm(sample) else { return sample }
        let count = Int(source.format.channelCount)
        let channels = selected(count: count, disabled: disabled)
        // Per gli altri formati `AVAudioFormat` solleva un'eccezione: vedi `normalized`.
        guard channels.count < count, source.format.commonFormat != .otherFormat,
              let format = interleavedFormat(source.format.commonFormat, sampleRate: source.format.sampleRate, channels: channels.count),
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: source.frameLength) else { return sample }
        output.frameLength = source.frameLength
        let frames = Int(source.frameLength)
        if let from = source.int16ChannelData, let to = output.int16ChannelData {
            for (target, channel) in channels.enumerated() {
                for frame in 0..<frames { to[target][frame * output.stride] = from[channel][frame * source.stride] }
            }
        } else if let from = source.floatChannelData, let to = output.floatChannelData {
            for (target, channel) in channels.enumerated() {
                for frame in 0..<frames { to[target][frame * output.stride] = from[channel][frame * source.stride] }
            }
        } else {
            return sample
        }
        return self.sample(from: output, at: CMSampleBufferGetPresentationTimeStamp(sample)) ?? sample
    }

    private static func interleavedFormat(_ common: AVAudioCommonFormat, sampleRate: Double, channels: Int) -> AVAudioFormat? {
        if channels <= 2 {
            return AVAudioFormat(commonFormat: common, sampleRate: sampleRate, channels: AVAudioChannelCount(channels), interleaved: true)
        }
        return discreteLayout(channels: channels).map {
            AVAudioFormat(commonFormat: common, sampleRate: sampleRate, interleaved: true, channelLayout: $0)
        }
    }

    static func levels(of sample: CMSampleBuffer) -> [ChannelLevel] {
        guard let buffer = pcm(sample), buffer.frameLength > 0 else { return [] }
        let frames = Int(buffer.frameLength)
        return (0..<Int(buffer.format.channelCount)).map { channel in
            var sum: Float = 0
            var peak: Float = 0
            for frame in 0..<frames {
                let value: Float
                if let data = buffer.int16ChannelData {
                    value = Float(data[channel][frame * buffer.stride]) / 32768
                } else if let data = buffer.floatChannelData {
                    value = data[channel][frame * buffer.stride]
                } else {
                    value = 0
                }
                sum += value * value
                peak = max(peak, abs(value))
            }
            return ChannelLevel(rms: decibels((sum / Float(frames)).squareRoot()), peak: decibels(peak))
        }
    }

    static func decibels(_ amplitude: Float) -> Float {
        amplitude > 0 ? min(max(20 * log10(amplitude), ChannelLevel.floor), 0) : ChannelLevel.floor
    }
}

/// Porta i blocchi audio al formato con cui è partita la ripresa: se l'ingresso cambia (cuffie
/// staccate) il file non può cambiare frequenza o canali. Il convertitore resta lo stesso tra un
/// blocco e l'altro, altrimenti il ricampionamento farebbe un click a ogni blocco.
final class AudioConformer {
    let target: AVAudioFormat
    private var converter: AVAudioConverter?
    /// Dove finisce l'ultimo blocco convertito.
    private var end: CMTime?

    init(target: AVAudioFormat) {
        self.target = target
    }

    /// `nil` se non si riesce a convertire, o se il convertitore non ha ancora nulla da dare.
    func conform(_ sample: CMSampleBuffer) -> CMSampleBuffer? {
        guard let source = AudioSamples.pcm(sample) else { return nil }
        let format = source.format
        if format.sampleRate == target.sampleRate, format.channelCount == target.channelCount,
           format.commonFormat == target.commonFormat, format.isInterleaved == target.isInterleaved {
            converter = nil
            end = nil
            return sample
        }
        if converter?.inputFormat != format {
            converter = AVAudioConverter(from: format, to: target)
            // Con più canali in uscita che in ingresso si ripete l'ultimo, non si lascia muto il resto.
            converter?.channelMap = (0..<Int(target.channelCount)).map { NSNumber(value: min($0, Int(format.channelCount) - 1)) }
            converter?.primeMethod = .none
            end = nil
        }
        let ratio = target.sampleRate / format.sampleRate
        let capacity = AVAudioFrameCount((Double(source.frameLength) * ratio).rounded(.up)) + 64
        guard let converter, let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        var delivered = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            guard !delivered else {
                status.pointee = .noDataNow
                return nil
            }
            delivered = true
            status.pointee = .haveData
            return source
        }
        guard error == nil, output.frameLength > 0 else { return nil }
        // Il filtro trattiene qualche campione: l'orario segue l'uscita, non il blocco d'ingresso.
        var time = CMSampleBufferGetPresentationTimeStamp(sample)
        if let end, abs((time - end).seconds) < 0.05 { time = end }
        end = time + CMTime(value: CMTimeValue(output.frameLength), timescale: CMTimeScale(target.sampleRate))
        return AudioSamples.sample(from: output, at: time)
    }
}

/// I livelli mostrati a schermo. Separato dal controller: cambia molte volte al secondo.
final class AudioMeter: ObservableObject {
    static let holdTime: TimeInterval = 1.5

    @Published private(set) var levels: [ChannelLevel] = []
    /// Il picco più alto degli ultimi istanti, per canale.
    @Published private(set) var held: [Float] = []
    private var heldSince: [TimeInterval] = []
    /// La traccia dello spettro (punti 0...1); vuota se spento.
    @Published private(set) var spectrum = SpectrumTrace()

    /// Solo main thread. Un elenco vuoto cancella la traccia.
    func updateSpectrum(_ bands: [Float]) {
        spectrum.update(bands)
    }

    /// Solo main thread.
    func update(_ new: [ChannelLevel], now: TimeInterval) {
        if new.count != held.count {
            held = new.map(\.peak)
            heldSince = new.map { _ in now }
        } else {
            for index in new.indices where new[index].peak >= held[index] || now - heldSince[index] > Self.holdTime {
                held[index] = new[index].peak
                heldSince[index] = now
            }
        }
        levels = new
    }
}

struct AudioMeterView: View {
    @ObservedObject var meter: AudioMeter
    let disabled: Set<Int>
    let isMonitoring: Bool
    /// Il nome dell'ingresso, quando va detto (microfono esterno, o richiesto e assente).
    var inputNote: String?

    private let width: CGFloat = 104

    var body: some View {
        if !meter.levels.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if isMonitoring {
                        Text(verbatim: "MON").font(.caption2.weight(.bold)).foregroundStyle(.yellow)
                    }
                    VStack(spacing: 3) {
                        ForEach(meter.levels.indices, id: \.self) { index in
                            bar(meter.levels[index], held: index < meter.held.count ? meter.held[index] : ChannelLevel.floor)
                                .opacity(disabled.contains(index) ? 0.3 : 1)
                        }
                    }
                }
                if let inputNote {
                    Text(verbatim: inputNote).font(.caption2).foregroundStyle(.yellow).lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Livello audio")
            .accessibilityValue("\(Int(meter.levels.map(\.peak).max() ?? ChannelLevel.floor)) dB \(inputNote ?? "")")
        }
    }

    private func bar(_ level: ChannelLevel, held: Float) -> some View {
        let position = { (value: Float) in width * CGFloat(1 - value / ChannelLevel.floor) }
        return ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.2))
            Capsule().fill(level.peak > -3 ? .red : level.peak > -12 ? .yellow : .green)
                .frame(width: position(level.rms))
            Rectangle().fill(.white).frame(width: 2).offset(x: max(position(held) - 2, 0))
        }
        .frame(width: width, height: 4)
    }
}
