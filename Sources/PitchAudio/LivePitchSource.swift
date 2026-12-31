import AVFoundation
import PitchCore
import Synchronization

/// The live pitch of the microphone with no song. One source serves one start.
/// Call the methods from one thread. The tracker that the microphone thread uses is behind a lock.
public final class LivePitchSource: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let microphone: any MicrophoneSource
    private let output: PracticeEngine.Output
    private let tracker = Mutex<LivePitchTracker?>(nil)
    private var deviceChange: DeviceChange?

    /// The output `offline` starts no device. The capture of the microphone source gives the signal then.
    public init(microphone: any MicrophoneSource, output: PracticeEngine.Output = .device) {
        self.microphone = microphone
        self.output = output
    }

    /// The sender of `AVAudioEngineConfigurationChange` for this source.
    public var deviceChangeSender: AnyObject { engine }

    /// Opens the microphone. `handler` gets the pitch frames of each piece of the signal on the microphone thread.
    /// `deviceChanged` runs on a thread of the system when a change of the audio devices stopped the engine. Call `stop` then.
    public func start(
        _ handler: @escaping @Sendable ([YINFrame]) -> Void,
        deviceChanged: @escaping @Sendable () -> Void = {}
    ) throws {
        let format = microphone.attach(to: engine).outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw PracticeEngineError.noMicrophone }
        microphone.startCapture { [weak self] buffer in
            guard let self else { return }
            let frames = tracker.withLock { tracker in
                if tracker?.yin.sampleRate != buffer.sampleRate {
                    tracker = LivePitchTracker(sampleRate: buffer.sampleRate)
                }
                return tracker?.add(buffer.samples, time: buffer.time) ?? []
            }
            if !frames.isEmpty { handler(frames) }
        }
        if output == .device {
            do {
                engine.prepare()
                try engine.start()
            } catch {
                microphone.stopCapture()
                throw error
            }
        }
        deviceChange = DeviceChange(of: engine, handler: deviceChanged)
    }

    public func stop() {
        deviceChange = nil
        microphone.stopCapture()
        engine.stop()
    }
}
