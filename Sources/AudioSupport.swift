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
        var settings: [String: Any] = [AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels]
        if self == .pcm || channels > 2 {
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
            // Ai campionamenti bassi (auricolari Bluetooth) il bitrate lo sceglie il codificatore.
            if sampleRate >= 32000 {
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
        guard channels.count < count, let format = interleaved(like: source.format, channels: channels.count),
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

    private static func interleaved(like format: AVAudioFormat, channels: Int) -> AVAudioFormat? {
        if channels <= 2 {
            return AVAudioFormat(commonFormat: format.commonFormat, sampleRate: format.sampleRate,
                                 channels: AVAudioChannelCount(channels), interleaved: true)
        }
        return discreteLayout(channels: channels).map {
            AVAudioFormat(commonFormat: format.commonFormat, sampleRate: format.sampleRate, interleaved: true, channelLayout: $0)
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

/// I livelli mostrati a schermo. Separato dal controller: cambia molte volte al secondo.
final class AudioMeter: ObservableObject {
    static let holdTime: TimeInterval = 1.5

    @Published private(set) var levels: [ChannelLevel] = []
    /// Il picco più alto degli ultimi istanti, per canale.
    @Published private(set) var held: [Float] = []
    private var heldSince: [TimeInterval] = []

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

    private let width: CGFloat = 140

    var body: some View {
        if !meter.levels.isEmpty {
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
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.black.opacity(0.4), in: Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Livello audio")
            .accessibilityValue("\(Int(meter.levels.map(\.peak).max() ?? ChannelLevel.floor)) dB")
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
        .frame(width: width, height: 5)
    }
}
