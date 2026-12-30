import AVFoundation

/// Codificando in AAC, `AVAssetWriter` accoda i campioni PCM uno dietro l'altro e ignora i buchi
/// negli orari: ogni pausa o blocco perso anticiperebbe l'audio. I buchi si riempiono di silenzio
/// e le sovrapposizioni si tagliano.
enum AudioContinuity {
    /// Sotto questa differenza è tremolio degli orari.
    static let tolerance = 0.005
    private static let maxSilence = 10.0

    /// I blocchi da scrivere perché `sample` continui da `end`.
    static func pieces(for sample: CMSampleBuffer, after end: CMTime) -> [CMSampleBuffer] {
        guard let format = CMSampleBufferGetFormatDescription(sample),
              let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              description.mSampleRate > 0 else { return [sample] }
        let gap = (CMSampleBufferGetPresentationTimeStamp(sample) - end).seconds
        if gap > tolerance {
            let frames = Int((min(gap, maxSilence) * description.mSampleRate).rounded())
            return [block(frames: frames, at: end, format: format), sample].compactMap { $0 }
        }
        if gap < -tolerance {
            let skip = Int((-gap * description.mSampleRate).rounded())
            let total = CMSampleBufferGetNumSamples(sample)
            guard skip < total else { return [] }
            return [block(frames: total - skip, at: end, format: format, copying: sample, from: skip)].compactMap { $0 }
        }
        return [sample]
    }

    /// Dove finisce un blocco, contando i campioni.
    static func end(of sample: CMSampleBuffer) -> CMTime {
        let start = CMSampleBufferGetPresentationTimeStamp(sample)
        guard let format = CMSampleBufferGetFormatDescription(sample),
              let rate = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee.mSampleRate, rate > 0 else { return start }
        return start + CMTime(value: CMTimeValue(CMSampleBufferGetNumSamples(sample)), timescale: CMTimeScale(rate))
    }

    /// Un blocco PCM di `frames` campioni: silenzio, oppure quelli di `source` da `offset` in poi.
    private static func block(frames: Int, at time: CMTime, format: CMFormatDescription,
                              copying source: CMSampleBuffer? = nil, from offset: Int = 0) -> CMSampleBuffer? {
        if let source {
            return AudioSamples.pcm(source, from: offset).flatMap { AudioSamples.sample(from: $0, at: time) }
        }
        guard frames > 0, let stream = CMAudioFormatDescriptionGetStreamBasicDescription(format) else { return nil }
        let channels = Int(stream.pointee.mChannelsPerFrame)
        guard let audioFormat = AVAudioFormat(streamDescription: stream, channelLayout: channels > 2 ? AudioSamples.discreteLayout(channels: channels) : nil),
              let buffer = AVAudioPCMBuffer(pcmFormat: audioFormat, frameCapacity: AVAudioFrameCount(frames)) else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        for plane in UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList) {
            if let data = plane.mData { memset(data, 0, Int(plane.mDataByteSize)) }
        }
        return AudioSamples.sample(from: buffer, at: time)
    }
}
