import AVFoundation
import PitchCore
import Synchronization

public enum PracticeEngineError: LocalizedError, Equatable {
    case noMicrophone
    case renderFailed

    public var errorDescription: String? {
        switch self {
        case .noMicrophone: "No microphone is available."
        case .renderFailed: "The audio engine did not render."
        }
    }
}

/// Monitoring is the uncorrected microphone in the headphones.
public struct Monitoring: Sendable, Equatable {
    public var isOn: Bool
    /// From 0 to 1.
    public var level: Double

    public init(isOn: Bool = true, level: Double = 0.5) {
        self.isOn = isOn
        self.level = level
    }

    var gain: Float { isOn ? Float(min(max(level, 0), 1)) : 0 }
}

public struct PracticeSnapshot: Sendable, Equatable {
    public var state: PracticeState
    /// The song time of the playback clock in seconds.
    public var songTime: Double
    public var sampleCount: Int
    public var latest: ComparisonSample?
}

/// Plays one song for practice and compares the microphone with the original voice.
/// Each time value is a song time in seconds. One engine serves one practice session.
/// Call the methods from one thread. The values that the microphone thread shares are behind a lock.
public final class PracticeEngine: @unchecked Sendable {
    public enum Output: Sendable {
        case device
        /// Manual rendering with `render(frameCount:)`. It opens no device.
        case offline
    }

    public let duration: Double

    private let engine = AVAudioEngine()
    private let renderer: SongRenderer
    /// The one point that carries the song signal only. A time-pitch unit for transposition and tempo
    /// goes between this mixer and the main mixer, so the microphone route does not pass it.
    private let songMixer = AVAudioMixerNode()
    private let monitorMixer = AVAudioMixerNode()
    private let microphone: any MicrophoneSource
    private let output: Output
    private let microphoneTap: (@Sendable (MicrophoneBuffer) -> Void)?
    private let shared: Mutex<Shared>
    private var monitoringValue = Monitoring()
    private var isWired = false

    private struct Shared: Sendable {
        var session: PracticeSession
        var tracker: LivePitchTracker?
    }

    /// `microphoneTap` gets each piece of the microphone signal on the microphone thread, for a recording.
    public init(
        song: SongAudio,
        analysis: Analysis,
        microphone: any MicrophoneSource,
        output: Output = .device,
        toleranceCents: Double = NoteScorer.defaultToleranceCents,
        microphoneTap: (@Sendable (MicrophoneBuffer) -> Void)? = nil
    ) throws {
        let renderer = SongRenderer(song)
        self.renderer = renderer
        duration = song.duration
        self.microphone = microphone
        self.output = output
        self.microphoneTap = microphoneTap
        shared = Mutex(Shared(session: PracticeSession(reference: analysis, toleranceCents: toleranceCents)))

        guard let format = AVAudioFormat(standardFormatWithSampleRate: StereoAudio.sampleRate, channels: 2) else {
            throw PracticeEngineError.renderFailed
        }
        if output == .offline {
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        }
        let songNode = AVAudioSourceNode(format: format) { _, timestamp, frameCount, audioBufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard buffers.count == 2, let left = buffers[0].mData, let right = buffers[1].mData else {
                return kAudioUnitErr_FormatNotSupported
            }
            let stamp = timestamp.pointee
            // Offline rendering has no host time. Its clock is the count of rendered frames.
            let clock = stamp.mFlags.contains(.hostTimeValid)
                ? AVAudioTime.seconds(forHostTime: stamp.mHostTime)
                : stamp.mSampleTime / StereoAudio.sampleRate
            renderer.render(
                frameCount: Int(frameCount),
                left: left.assumingMemoryBound(to: Float.self),
                right: right.assumingMemoryBound(to: Float.self),
                clock: clock
            )
            return noErr
        }
        engine.attach(songNode)
        engine.attach(songMixer)
        engine.connect(songNode, to: songMixer, format: format)
        engine.connect(songMixer, to: engine.mainMixerNode, format: format)
    }

    public var songSignal: SongSignal {
        get { renderer.signal }
        set { renderer.signal = newValue }
    }

    public var monitoring: Monitoring {
        get { monitoringValue }
        set {
            monitoringValue = newValue
            monitorMixer.outputVolume = newValue.gain
        }
    }

    /// The input latency and the output latency come from the system at `start`.
    public var delay: DeviceDelay {
        shared.withLock { $0.session.delay }
    }

    /// The correction of the singer in seconds.
    public var delayOffset: Double {
        get { delay.offset }
        set { shared.withLock { $0.session.delay.offset = newValue } }
    }

    public var songTime: Double { renderer.songTime }

    public var state: PracticeState { snapshot.state }

    public var snapshot: PracticeSnapshot {
        shared.withLock { shared in
            finishAtTheEnd(&shared)
            return PracticeSnapshot(
                state: shared.session.state,
                songTime: renderer.songTime,
                sampleCount: shared.session.samples.count,
                latest: shared.session.samples.last
            )
        }
    }

    /// The comparison samples from `index` in the sequence of their emission. A display reads the new ones with its last count.
    public func samples(from index: Int = 0) -> [ComparisonSample] {
        shared.withLock { Array($0.session.samples.dropFirst(index)) }
    }

    public var result: PracticeResult {
        shared.withLock { $0.session.result }
    }

    /// Opens the microphone and starts the song at the current song time.
    public func start() throws {
        guard shared.withLock({ $0.session.state == .idle }) else { return }
        if !isWired {
            let node = microphone.attach(to: engine)
            let format = node.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw PracticeEngineError.noMicrophone }
            engine.attach(monitorMixer)
            engine.connect(node, to: monitorMixer, format: format)
            engine.connect(monitorMixer, to: engine.mainMixerNode, format: nil)
            monitorMixer.outputVolume = monitoringValue.gain
            isWired = true
        }
        engine.prepare()
        try engine.start()
        microphone.startCapture { [weak self] in self?.capture($0) }

        let inputLatency = microphone.latency
        let outputLatency = output == .device ? engine.outputNode.presentationLatency : 0
        shared.withLock { shared in
            shared.session.delay.inputLatency = inputLatency
            shared.session.delay.outputLatency = outputLatency
            shared.session.start()
        }
        renderer.isPlaying = true
    }

    public func pause() {
        guard shared.withLock({ $0.session.pause() }) else { return }
        renderer.isPlaying = false
    }

    public func resume() {
        guard shared.withLock({ $0.session.resume() }) else { return }
        renderer.isPlaying = true
    }

    /// Ends the session and closes the microphone. The result stays.
    public func stop() {
        renderer.isPlaying = false
        shared.withLock { _ = $0.session.finish() }
        guard engine.isRunning else { return }
        microphone.stopCapture()
        engine.stop()
    }

    public func seek(to songTime: Double) {
        shared.withLock { shared in
            renderer.frame = Int((songTime * StereoAudio.sampleRate).rounded())
            shared.session.discontinuity()
            shared.tracker?.reset()
        }
    }

    /// Renders the output of the engine, for the output `offline`.
    public func render(frameCount: Int) throws -> StereoAudio {
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: engine.manualRenderingFormat,
            frameCapacity: engine.manualRenderingMaximumFrameCount
        ) else { throw PracticeEngineError.renderFailed }
        var left: [Float] = []
        var right: [Float] = []
        while left.count < frameCount {
            let count = min(frameCount - left.count, Int(buffer.frameCapacity))
            let status = try engine.renderOffline(AVAudioFrameCount(count), to: buffer)
            guard status == .success, let data = buffer.floatChannelData, buffer.frameLength > 0 else {
                throw PracticeEngineError.renderFailed
            }
            left += UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength))
            right += UnsafeBufferPointer(start: data[1], count: Int(buffer.frameLength))
        }
        return StereoAudio(left: left, right: right)
    }

    private func capture(_ buffer: MicrophoneBuffer) {
        microphoneTap?(buffer)
        shared.withLock { shared in
            guard shared.session.state == .playing, let songTime = renderer.songTime(atClock: buffer.time) else {
                shared.tracker?.reset()
                return
            }
            if shared.tracker?.yin.sampleRate != buffer.sampleRate {
                shared.tracker = LivePitchTracker(sampleRate: buffer.sampleRate)
            }
            if let frames = shared.tracker?.add(buffer.samples, time: songTime) {
                shared.session.add(frames)
            }
            let heardUntil = songTime + Double(buffer.samples.count) / buffer.sampleRate - shared.session.delay.total
            if renderer.isAtEnd, heardUntil >= duration {
                shared.session.finish()
            }
        }
    }

    /// The voice of the last note arrives after the last frame of the song, later by the device delay.
    /// The microphone ends the session when it gave that voice. This limit ends it when the microphone gives nothing.
    private func finishAtTheEnd(_ shared: inout Shared) {
        if shared.session.state == .playing, renderer.isAtEnd,
           renderer.secondsPastEnd > shared.session.delay.total + Self.endGrace {
            shared.session.finish()
        }
    }

    private static let endGrace = 0.5
}
