import AVFoundation

/// One piece of the uncorrected microphone signal, as mono samples.
public struct MicrophoneBuffer: Sendable, Equatable {
    public var samples: [Float]
    public var sampleRate: Double
    /// The time of `samples[0]` in seconds on the clock of the engine: the host time for a device, the rendered time offline.
    public var time: Double

    public init(samples: [Float], sampleRate: Double, time: Double) {
        self.samples = samples
        self.sampleRate = sampleRate
        self.time = time
    }

    /// The mean of all channels.
    public init?(_ buffer: AVAudioPCMBuffer, time: Double) {
        let channels = Int(buffer.format.channelCount)
        let frames = Int(buffer.frameLength)
        guard channels > 0, frames > 0, let data = buffer.floatChannelData else { return nil }
        var samples = [Float](repeating: 0, count: frames)
        for channel in 0..<channels {
            let source = UnsafeBufferPointer(start: data[channel], count: frames)
            for frame in 0..<frames {
                samples[frame] += source[frame] / Float(channels)
            }
        }
        self.init(samples: samples, sampleRate: buffer.format.sampleRate, time: time)
    }
}

/// The microphone of a practice engine. Tests give a source of synthesized signals.
public protocol MicrophoneSource: AnyObject {
    /// Returns the node of `engine` that carries the uncorrected microphone signal.
    func attach(to engine: AVAudioEngine) -> AVAudioNode
    /// The latency of the input in seconds. Valid after `attach`.
    var latency: Double { get }
    func startCapture(_ handler: @escaping @Sendable (MicrophoneBuffer) -> Void)
    func stopCapture()
}

/// The input device of the system. `attach` opens the device, and the system then asks for the permission if it has no answer.
public final class SystemMicrophone: MicrophoneSource {
    private var node: AVAudioInputNode?

    public init() {}

    public func attach(to engine: AVAudioEngine) -> AVAudioNode {
        let node = engine.inputNode
        self.node = node
        return node
    }

    public var latency: Double { node?.presentationLatency ?? 0 }

    public func startCapture(_ handler: @escaping @Sendable (MicrophoneBuffer) -> Void) {
        node?.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, when in
            guard when.isHostTimeValid,
                  let piece = MicrophoneBuffer(buffer, time: AVAudioTime.seconds(forHostTime: when.hostTime))
            else { return }
            handler(piece)
        }
    }

    public func stopCapture() {
        node?.removeTap(onBus: 0)
    }
}

public enum MicrophonePermission {
    /// Shows the dialog of the system when the singer gave no answer before.
    public static func request() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }
}
