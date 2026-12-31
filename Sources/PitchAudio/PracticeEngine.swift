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

/// The switch and the volume of a voice in the headphones.
public struct VoiceLevel: Sendable, Equatable {
    /// The levels at the start: the singer hears the own voice, and not the original voice.
    public static let originalVoice = VoiceLevel(isOn: false, level: 1)
    public static let microphone = VoiceLevel(isOn: true, level: 0.5)

    public var isOn: Bool
    /// From 0 to 1.
    public var level: Double

    public init(isOn: Bool, level: Double) {
        self.isOn = isOn
        self.level = level
    }

    var gain: Float { isOn ? Self.gain(level) : 0 }

    static func gain(_ level: Double) -> Float { Float(min(max(level, 0), 1)) }
}

public struct PracticeSnapshot: Sendable, Equatable {
    public var state: PracticeState
    /// The song time of the playback clock in seconds.
    public var songTime: Double
    public var sampleCount: Int
    public var latest: ComparisonSample?
}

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
    private let clock = OutputClock()
    /// The microphone thread reads the rate, and it holds the lock of `shared` then.
    private let rate = Atomic<UInt64>(1.0.bitPattern)
    /// The one point that carries the song signal only. The time-pitch unit goes between this mixer
    /// and the main mixer, so the microphone route does not pass it.
    private let songMixer = AVAudioMixerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private let format: AVAudioFormat
    private let analysis: Analysis
    private let monitorMixer = AVAudioMixerNode()
    private let microphone: any MicrophoneSource
    private let output: Output
    /// Gets each piece of the microphone signal on the microphone thread, for a recording. Set it before `start`.
    public var microphoneTap: (@Sendable (MicrophoneBuffer) -> Void)?
    private let shared: Mutex<Shared>
    private var monitoringValue = VoiceLevel.microphone
    private var isWired = false
    private var isOpen = false
    private var deviceChange: DeviceChange?

    private struct Shared: Sendable {
        var session: PracticeSession
        var tracker: LivePitchTracker?
        /// The section of each value that `SongRenderer.setLoop` gave.
        var sections: [Int: SongSection] = [:]
        var timeline = TakeTimeline()
        /// The count of the runs of the renderer that the timeline got.
        var notedRuns = 0
        /// The seconds of microphone signal that the tap got before the clock had its first cycle.
        var tappedSeconds = 0.0
        var hasVoiceStart = false
        var isEnded = false
        var endedByDeviceChange = false
    }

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
        self.analysis = analysis
        duration = song.duration
        self.microphone = microphone
        self.output = output
        self.microphoneTap = microphoneTap
        shared = Mutex(Shared(session: PracticeSession(reference: analysis, toleranceCents: toleranceCents)))

        guard let format = AVAudioFormat(standardFormatWithSampleRate: StereoAudio.sampleRate, channels: 2) else {
            throw PracticeEngineError.renderFailed
        }
        self.format = format
        if output == .offline {
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        }
        let songNode = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard buffers.count == 2, let left = buffers[0].mData, let right = buffers[1].mData else {
                return kAudioUnitErr_FormatNotSupported
            }
            renderer.render(
                frameCount: Int(frameCount),
                left: left.assumingMemoryBound(to: Float.self),
                right: right.assumingMemoryBound(to: Float.self)
            )
            return noErr
        }
        let clock = clock
        let clockNode = AVAudioSourceNode(format: format) { isSilence, timestamp, frameCount, audioBufferList in
            for buffer in UnsafeMutableAudioBufferListPointer(audioBufferList) {
                if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
            }
            isSilence.pointee = true
            let stamp = timestamp.pointee
            // Offline rendering has no host time. Its clock is the count of rendered frames.
            clock.tick(
                clock: stamp.mFlags.contains(.hostTimeValid)
                    ? AVAudioTime.seconds(forHostTime: stamp.mHostTime)
                    : stamp.mSampleTime / StereoAudio.sampleRate,
                frameCount: Int(frameCount)
            )
            return noErr
        }
        engine.attach(songNode)
        engine.attach(songMixer)
        engine.attach(clockNode)
        engine.connect(songNode, to: songMixer, format: format)
        engine.connect(clockNode, to: engine.mainMixerNode, format: format)
        deviceChange = DeviceChange(of: engine) { [weak self] in self?.endForDeviceChange() }
    }

    /// The sender of `AVAudioEngineConfigurationChange` for this engine.
    public var deviceChangeSender: AnyObject { engine }

    /// True when a change of the audio devices ended the session. The engine is stopped then, and `stop` closes the microphone.
    public var endedByDeviceChange: Bool {
        shared.withLock { $0.endedByDeviceChange }
    }

    private func endForDeviceChange() {
        let ended = shared.withLock { shared in
            guard shared.session.finish() else { return false }
            shared.endedByDeviceChange = true
            return true
        }
        if ended { renderer.isPlaying = false }
    }

    /// The transposition and the tempo of the session. Set them before `start`: one session has one value of each, so a later value has no effect.
    public var settings: PracticeSettings {
        get { shared.withLock { $0.session.settings } }
        set {
            shared.withLock { shared in
                guard shared.session.state == .idle, newValue != shared.session.settings else { return }
                shared.session = PracticeSession(
                    reference: analysis,
                    delay: shared.session.delay,
                    toleranceCents: shared.session.toleranceCents,
                    settings: newValue
                )
                rate.store(Tempo.unitRate(newValue.rate).bitPattern, ordering: .sequentiallyConsistent)
            }
        }
    }

    /// The analysis of the song at the transposition of the session. The comparison and the scores use it.
    public var reference: Analysis {
        shared.withLock { $0.session.reference }
    }

    /// The vocal track of the song.
    public var originalVoice = VoiceLevel.originalVoice {
        didSet { setSongGains() }
    }

    /// The volume of the accompaniment, from 0 to 1.
    public var musicLevel = 1.0 {
        didSet { setSongGains() }
    }

    private func setSongGains() {
        renderer.setGains(vocals: originalVoice.gain, accompaniment: VoiceLevel.gain(musicLevel))
    }

    /// The uncorrected microphone in the headphones.
    public var monitoring: VoiceLevel {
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

    /// The seconds of song in one second of clock. The unit has rate steps of 1/512, so this is the step nearest to the tempo of the settings.
    public var playbackRate: Double {
        Double(bitPattern: rate.load(ordering: .sequentiallyConsistent))
    }

    /// The song time that the output sounds.
    public var songTime: Double {
        renderer.shownFrame(atStream: Double(clock.frames) * playbackRate) / StereoAudio.sampleRate
    }

    /// The song time that the singer hears: the output latency is subtracted before the look in the song stream.
    /// After a move, it is the new place until the singer hears that place.
    public var heardTime: Double {
        let stream = delay.heardSongTime(at: Double(clock.frames) / StereoAudio.sampleRate * playbackRate, rate: playbackRate)
        return renderer.shownFrame(atStream: stream * StereoAudio.sampleRate) / StereoAudio.sampleRate
    }

    public var state: PracticeState { snapshot.state }

    public var snapshot: PracticeSnapshot {
        shared.withLock { shared in
            noteRuns(&shared)
            finishAtTheEnd(&shared)
            return PracticeSnapshot(
                state: shared.session.state,
                songTime: songTime,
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

    /// How the song played against the clock in this session, for the playback of a take.
    public var timeline: TakeTimeline {
        shared.withLock { shared in
            noteRuns(&shared)
            return shared.timeline
        }
    }

    /// The song goes to the start of the section. A later `seek` to a place in the section keeps the repeat and the pass.
    public func repeatSection(_ section: SongSection) {
        shared.withLock { shared in
            let id = renderer.setLoop(
                start: Int((section.start * StereoAudio.sampleRate).rounded()),
                end: Int((section.end * StereoAudio.sampleRate).rounded())
            )
            shared.sections[id] = section
            // After the loop, so that the renderer has the section when it takes the place.
            renderer.frame = Int((section.start * StereoAudio.sampleRate).rounded())
        }
    }

    public func stopRepeat() {
        shared.withLock { _ in renderer.clearLoop() }
    }

    /// The count of the passes that have a comparison sample. The last of them can be in progress.
    public var passCount: Int {
        shared.withLock { $0.session.passCount }
    }

    public var passes: [SectionPass] {
        shared.withLock { $0.session.sectionPasses() }
    }

    /// Opens the microphone and starts the song at the current song time.
    public func start() throws {
        guard shared.withLock({ $0.session.state == .idle }) else { return }
        let settings = settings
        if !isWired {
            let node = microphone.attach(to: engine)
            let microphoneFormat = node.outputFormat(forBus: 0)
            guard microphoneFormat.sampleRate > 0, microphoneFormat.channelCount > 0 else {
                throw PracticeEngineError.noMicrophone
            }
            engine.attach(monitorMixer)
            engine.connect(node, to: monitorMixer, format: microphoneFormat)
            engine.connect(monitorMixer, to: engine.mainMixerNode, format: nil)
            monitorMixer.outputVolume = monitoringValue.gain
            if settings == PracticeSettings() {
                // The song in its original key and tempo does not pass the unit, so its samples do not change.
                engine.connect(songMixer, to: engine.mainMixerNode, format: format)
            } else {
                timePitch.pitch = Float(Transposition.cents(semitones: settings.transposeSemitones))
                timePitch.rate = Float(playbackRate)
                engine.attach(timePitch)
                engine.connect(songMixer, to: timePitch, format: format)
                engine.connect(timePitch, to: engine.mainMixerNode, format: format)
            }
            isWired = true
        }
        engine.prepare()
        try engine.start()
        microphone.startCapture { [weak self] in self?.capture($0) }
        isOpen = true

        let inputLatency = microphone.latency
        let unitLatency = settings == PracticeSettings() ? 0 : timePitch.latency
        let outputLatency = (output == .device ? engine.outputNode.presentationLatency : 0) + unitLatency
        shared.withLock { shared in
            shared.session.delay.inputLatency = inputLatency
            shared.session.delay.outputLatency = outputLatency
            shared.session.start()
            shared.timeline.rate = playbackRate
            shared.timeline.unitLatency = unitLatency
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
        shared.withLock { shared in
            _ = shared.session.finish()
            noteRuns(&shared)
            shared.isEnded = true
        }
        // A change of the devices stops the engine, and the tap of the microphone stays. So the engine state does not decide.
        guard isOpen else { return }
        isOpen = false
        microphone.stopCapture()
        engine.stop()
    }

    /// Moves in the song, also while it plays and in a pause.
    /// The microphone still gives the voice of the time before the move. The runs of the song stream give that voice its song time.
    public func seek(to songTime: Double) {
        renderer.frame = Int((songTime * StereoAudio.sampleRate).rounded())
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
            let rate = playbackRate
            if !shared.hasVoiceStart {
                if let output = clock.frames(atClock: buffer.time) {
                    shared.timeline.voiceStart = output / StereoAudio.sampleRate - shared.tappedSeconds
                    shared.hasVoiceStart = true
                } else {
                    shared.tappedSeconds += Double(buffer.samples.count) / buffer.sampleRate
                }
            }
            noteRuns(&shared)
            guard shared.session.state == .playing || shared.session.state == .paused,
                  let output = clock.frames(atClock: buffer.time),
                  holdsVoice(buffer, output: output, delay: shared.session.delay.total)
            else {
                shared.tracker?.reset()
                return
            }
            if shared.tracker?.yin.sampleRate != buffer.sampleRate {
                shared.tracker = LivePitchTracker(sampleRate: buffer.sampleRate, timeScale: rate)
            }
            // The stream of the song has no jump at a wrap of a section, so the voice stays one signal there.
            if let frames = shared.tracker?.add(buffer.samples, time: output * rate / StereoAudio.sampleRate) {
                let sections = shared.sections
                shared.session.add(frames) { streamTime in
                    guard let place = renderer.place(atStream: streamTime * StereoAudio.sampleRate) else { return nil }
                    return SongPosition(
                        time: place.frame / StereoAudio.sampleRate,
                        run: place.run.stream,
                        pass: sections[place.run.loop].map { SongPass(id: place.run.pass, section: $0) }
                    )
                }
            }
            guard shared.session.state == .playing, let songFrame = renderer.lastSongFrame(atStream: output * rate) else { return }
            let songTime = songFrame / StereoAudio.sampleRate
            let heardUntil = songTime + (Double(buffer.samples.count) / buffer.sampleRate - shared.session.delay.total) * rate
            if heardUntil >= duration {
                shared.session.finish()
            }
        }
    }

    /// False when the song did not play at the time of the piece or at the time that its voice belongs to, which is earlier by the delay.
    /// So the voice before a pause counts when it arrives in the pause, and a long pause needs no pitch detection.
    private func holdsVoice(_ buffer: MicrophoneBuffer, output: Double, delay: Double) -> Bool {
        let start = output - delay * StereoAudio.sampleRate
        let end = start + Double(buffer.samples.count) / buffer.sampleRate * StereoAudio.sampleRate
        return [output, start, end].contains { renderer.songFrame(atStream: $0 * playbackRate) != nil }
    }

    /// Adds the runs of the song stream that are new. The renderer keeps the last ones only, so each piece of the microphone signal calls this.
    private func noteRuns(_ shared: inout Shared) {
        guard !shared.isEnded, renderer.runCount > 0 else { return }
        while shared.notedRuns < renderer.runCount {
            defer { shared.notedRuns += 1 }
            guard let run = renderer.run(shared.notedRuns) else { continue }
            let start = Double(run.stream) / StereoAudio.sampleRate
            // A run that ends where it starts has no length.
            if shared.timeline.runs.last?.stream == start { shared.timeline.runs.removeLast() }
            shared.timeline.runs.append(TakeRun(
                stream: start,
                songTime: Double(run.frame) / StereoAudio.sampleRate,
                plays: run.plays
            ))
        }
        shared.timeline.end = Double(clock.frames) * playbackRate / StereoAudio.sampleRate
    }

    /// The voice of the last note arrives after the last frame of the song, later by the device delay.
    /// The microphone ends the session when it gave that voice. This limit ends it when the microphone gives nothing.
    private func finishAtTheEnd(_ shared: inout Shared) {
        let rate = playbackRate
        guard shared.session.state == .playing, let frame = renderer.lastSongFrame(atStream: Double(clock.frames) * rate) else { return }
        if (frame / StereoAudio.sampleRate - duration) / rate > shared.session.delay.total + Self.endGrace {
            shared.session.finish()
        }
    }

    private static let endGrace = 0.5
}
