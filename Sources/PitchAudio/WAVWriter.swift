import AVFoundation

public enum WAVWriter {
    /// Writes 16 bit PCM. The file gets its name only when it is complete.
    public static func write(_ audio: StereoAudio, to url: URL) throws {
        let partial = url.deletingLastPathComponent().appendingPathComponent("partial-" + url.lastPathComponent)
        try? FileManager.default.removeItem(at: partial)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: StereoAudio.sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(forWriting: partial, settings: settings)
        guard
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(audio.frameCount)),
            let channels = buffer.floatChannelData
        else { throw CocoaError(.fileWriteUnknown) }
        buffer.frameLength = AVAudioFrameCount(audio.frameCount)
        for (channel, samples) in [audio.left, audio.right].enumerated() {
            samples.withUnsafeBufferPointer { source in
                channels[channel].update(from: source.baseAddress!, count: source.count)
            }
        }
        try file.write(from: buffer)
        file.close()
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: partial, to: url)
    }
}
