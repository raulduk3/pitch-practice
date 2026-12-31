import AVFoundation

public enum AudioFileError: LocalizedError, Equatable {
    case unreadable
    case empty
    case conversionFailed

    public var errorDescription: String? {
        switch self {
        case .unreadable: "The file is not an audio file that this Mac can read."
        case .empty: "The file has no audio."
        case .conversionFailed: "The audio of the file could not be converted to 44100 Hz."
        }
    }
}

public enum AudioDecoder {
    public static func duration(of url: URL) throws -> Double {
        let file = try open(url)
        return Double(file.length) / file.processingFormat.sampleRate
    }

    /// Mono goes to both channels. Of more than two channels, the first two are used.
    public static func decode(_ url: URL) throws -> StereoAudio {
        let file = try open(url)
        let format = file.processingFormat
        guard let chunk = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1 << 16) else {
            throw AudioFileError.unreadable
        }
        var channels = [[Float]](repeating: [], count: Int(format.channelCount))
        // One read can give fewer frames than the file has.
        while file.framePosition < file.length {
            do { try file.read(into: chunk) } catch { throw AudioFileError.unreadable }
            guard chunk.frameLength > 0, let samples = chunk.floatChannelData else { break }
            for index in channels.indices {
                channels[index] += UnsafeBufferPointer(start: samples[index], count: Int(chunk.frameLength))
            }
        }
        if format.sampleRate != StereoAudio.sampleRate {
            channels = try resample(channels, format: format)
        }
        guard let left = channels.first, !left.isEmpty else { throw AudioFileError.empty }
        return StereoAudio(left: left, right: channels.count > 1 ? channels[1] : left)
    }

    private static func open(_ url: URL) throws -> AVAudioFile {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch { throw AudioFileError.unreadable }
        guard file.length > 0 else { throw AudioFileError.empty }
        return file
    }

    private static func resample(_ channels: [[Float]], format: AVAudioFormat) throws -> [[Float]] {
        let frames = channels[0].count
        let expected = Double(frames) * StereoAudio.sampleRate / format.sampleRate
        guard
            let target = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: StereoAudio.sampleRate,
                channels: format.channelCount,
                interleaved: false
            ),
            let converter = AVAudioConverter(from: format, to: target),
            let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
            let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(expected) + 4096),
            let samples = input.floatChannelData
        else { throw AudioFileError.conversionFailed }

        input.frameLength = input.frameCapacity
        for (index, channel) in channels.enumerated() {
            channel.withUnsafeBufferPointer { samples[index].update(from: $0.baseAddress!, count: frames) }
        }

        let source = OneBuffer(input)
        var failure: NSError?
        let status = converter.convert(to: output, error: &failure) { _, inputStatus in
            let buffer = source.take()
            inputStatus.pointee = buffer == nil ? .endOfStream : .haveData
            return buffer
        }
        guard failure == nil, status != .error, let converted = output.floatChannelData else {
            throw AudioFileError.conversionFailed
        }
        return channels.indices.map { Array(UnsafeBufferPointer(start: converted[$0], count: Int(output.frameLength))) }
    }
}

/// The converter calls its input block only during `convert`, on the thread of the caller.
private final class OneBuffer: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?

    init(_ buffer: AVAudioPCMBuffer) {
        self.buffer = buffer
    }

    func take() -> AVAudioPCMBuffer? {
        defer { buffer = nil }
        return buffer
    }
}
