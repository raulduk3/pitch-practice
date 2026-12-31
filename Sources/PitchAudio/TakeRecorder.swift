import AVFoundation
import PitchCore

/// Writes the microphone signal of one session to the voice file of a take: mono, 16 bit, at the rate of the device.
/// `append` gives each piece to a queue and returns, so the microphone thread does not wait for the disk.
public final class TakeRecorder: @unchecked Sendable {
    public let url: URL
    private let queue = DispatchQueue(label: "pitch-practice.take-recorder", qos: .utility)
    /// Only the queue uses these.
    private var file: AVAudioFile?
    private var sampleRate = 0.0
    private var frameCount = 0
    private var failure: (any Error)?
    private var isFinished = false

    public init(url: URL) {
        self.url = url
    }

    /// The first piece sets the rate of the file. A piece with a different rate is not written.
    /// The microphone can give a piece after `finish`. Such a piece is not written, so the complete file stays.
    public func append(_ buffer: MicrophoneBuffer) {
        queue.async { [self] in
            guard !isFinished, failure == nil, !buffer.samples.isEmpty else { return }
            do {
                try write(buffer)
            } catch {
                failure = error
            }
        }
    }

    /// Waits for the pieces that are not written, and closes the file. Nil when the microphone gave no signal.
    public func finish() throws -> TakeAudio? {
        try queue.sync {
            isFinished = true
            file?.close()
            file = nil
            if let failure { throw failure }
            guard frameCount > 0 else { return nil }
            return TakeAudio(file: url.lastPathComponent, sampleRate: sampleRate, frameCount: frameCount)
        }
    }

    private func write(_ buffer: MicrophoneBuffer) throws {
        if file == nil {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: buffer.sampleRate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
            ])
            sampleRate = buffer.sampleRate
        }
        guard let file, buffer.sampleRate == sampleRate,
              let piece = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(buffer.samples.count)),
              let channel = piece.floatChannelData
        else { return }
        piece.frameLength = AVAudioFrameCount(buffer.samples.count)
        buffer.samples.withUnsafeBufferPointer { channel[0].update(from: $0.baseAddress!, count: $0.count) }
        try file.write(from: piece)
        frameCount += buffer.samples.count
    }
}
