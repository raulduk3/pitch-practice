import AVFoundation
import PitchCore
import Synchronization

/// The accompaniment follows the timeline of the take, so each pause and each repeat of the session comes again.
/// The voice starts earlier by the device delay of the take, so the singer hears it against the song as it was sung.
public final class TakePlayer: @unchecked Sendable {
    /// The length of the playback in seconds of clock.
    public let duration: Double

    private let engine = AVAudioEngine()
    private let timePitch = AVAudioUnitTimePitch()
    private let state = State()
    private var deviceChange: DeviceChange?

    private final class State: Sendable {
        /// The count of the output frames that the playback gave.
        let frames = Atomic<Int>(0)
        let playing = Atomic<Bool>(false)
        let endedByDeviceChange = Atomic<Bool>(false)
    }

    /// `voice` is the voice file at 44100 Hz. A take with no timeline plays the song from its start.
    public init(
        accompaniment: StereoAudio,
        voice: StereoAudio,
        take: TakeInfo,
        output: PracticeEngine.Output = .device
    ) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: StereoAudio.sampleRate, channels: 2) else {
            throw PracticeEngineError.renderFailed
        }
        let sampleRate = StereoAudio.sampleRate
        let rate = take.playbackRate
        let voiceLead = Int((take.timeline.voiceLead(delay: take.delay) * sampleRate).rounded())
        let voiceSeconds = Double(voice.frameCount - voiceLead) / sampleRate
        let songSeconds = (take.timeline.runs.isEmpty ? accompaniment.duration : take.timeline.end) / rate
        duration = max(voiceSeconds, songSeconds, 0)
        let totalFrames = Int((duration * sampleRate).rounded())

        if output == .offline {
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        }

        let song = TakeSong(accompaniment: accompaniment, timeline: take.timeline, section: take.section)
        let state = state
        let songNode = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard buffers.count == 2, let left = buffers[0].mData, let right = buffers[1].mData else {
                return kAudioUnitErr_FormatNotSupported
            }
            song.render(
                frameCount: Int(frameCount),
                isPlaying: state.playing.load(ordering: .sequentiallyConsistent),
                left: left.assumingMemoryBound(to: Float.self),
                right: right.assumingMemoryBound(to: Float.self)
            )
            return noErr
        }

        // This node is not behind the time-pitch unit, so its frames are the frames of the output.
        let voiceNode = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard buffers.count == 2, let left = buffers[0].mData, let right = buffers[1].mData else {
                return kAudioUnitErr_FormatNotSupported
            }
            let leftSamples = left.assumingMemoryBound(to: Float.self)
            let rightSamples = right.assumingMemoryBound(to: Float.self)
            let isPlaying = state.playing.load(ordering: .sequentiallyConsistent)
            let start = state.frames.load(ordering: .sequentiallyConsistent)
            voice.left.withUnsafeBufferPointer { voiceLeft in
            voice.right.withUnsafeBufferPointer { voiceRight in
                for index in 0..<Int(frameCount) {
                    let source = start + index + voiceLead
                    let isInside = isPlaying && source >= 0 && source < voiceLeft.count
                    leftSamples[index] = isInside ? voiceLeft[source] : 0
                    rightSamples[index] = isInside ? voiceRight[source] : 0
                }
            }}
            if isPlaying {
                let end = state.frames.add(Int(frameCount), ordering: .sequentiallyConsistent).newValue
                if end >= totalFrames { state.playing.store(false, ordering: .sequentiallyConsistent) }
            }
            return noErr
        }

        engine.attach(songNode)
        engine.attach(voiceNode)
        engine.connect(voiceNode, to: engine.mainMixerNode, format: format)
        if take.settings == PracticeSettings() {
            engine.connect(songNode, to: engine.mainMixerNode, format: format)
        } else {
            timePitch.pitch = Float(Transposition.cents(semitones: take.settings.transposeSemitones))
            timePitch.rate = Float(rate)
            engine.attach(timePitch)
            engine.connect(songNode, to: timePitch, format: format)
            engine.connect(timePitch, to: engine.mainMixerNode, format: format)
        }
        deviceChange = DeviceChange(of: engine) {
            if state.playing.exchange(false, ordering: .sequentiallyConsistent) {
                state.endedByDeviceChange.store(true, ordering: .sequentiallyConsistent)
            }
        }
    }

    /// The sender of `AVAudioEngineConfigurationChange` for this player.
    public var deviceChangeSender: AnyObject { engine }

    /// True when a change of the audio devices ended the playback.
    public var endedByDeviceChange: Bool { state.endedByDeviceChange.load(ordering: .sequentiallyConsistent) }

    /// False before `start`, after `stop` and after the end of the take.
    public var isPlaying: Bool { state.playing.load(ordering: .sequentiallyConsistent) }

    /// It opens the output only.
    public func start() throws {
        guard !engine.isRunning else { return }
        engine.prepare()
        try engine.start()
        state.playing.store(true, ordering: .sequentiallyConsistent)
    }

    public func stop() {
        state.playing.store(false, ordering: .sequentiallyConsistent)
        guard engine.isRunning else { return }
        engine.stop()
    }

    /// Renders the output, for the output `offline`.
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
}

/// Gives the accompaniment along the runs of a take. `render` runs on the audio thread: it takes no lock and makes no allocation.
private final class TakeSong: @unchecked Sendable {
    private struct Part {
        var stream: Int
        var frame: Int
        var plays: Bool
        /// True where the session cut the song: at a move and at a pause. The repeat of a section is exact and has no fade.
        var isCut = false
    }

    private let accompaniment: StereoAudio
    private let parts: [Part]
    private let end: Int
    /// Only `render` uses these three.
    private var stream = 0
    private var part = 0
    private let fade = CutFade()

    init(accompaniment: StereoAudio, timeline: TakeTimeline, section: SongSection?) {
        self.accompaniment = accompaniment
        let sampleRate = StereoAudio.sampleRate
        if timeline.runs.isEmpty {
            parts = [Part(stream: 0, frame: 0, plays: true)]
            end = accompaniment.frameCount
        } else {
            var parts: [Part] = []
            for run in timeline.runs {
                var part = Part(
                    stream: Int((run.stream * sampleRate).rounded()),
                    frame: Int((run.songTime * sampleRate).rounded()),
                    plays: run.plays
                )
                if let last = parts.last, last.plays {
                    let isRepeat = section.map {
                        part.plays
                            && part.frame == Int(($0.start * sampleRate).rounded())
                            && last.frame + part.stream - last.stream == Int(($0.end * sampleRate).rounded())
                    }
                    part.isCut = isRepeat != true
                }
                parts.append(part)
            }
            self.parts = parts
            end = Int((timeline.end * sampleRate).rounded())
        }
        if parts[0].plays, parts[0].frame > 0 { fade.start() }
    }

    func render(frameCount count: Int, isPlaying: Bool, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        accompaniment.left.withUnsafeBufferPointer { songLeft in
        accompaniment.right.withUnsafeBufferPointer { songRight in
            for index in 0..<count {
                var value: (left: Float, right: Float) = (0, 0)
                if isPlaying, stream < end {
                    while part + 1 < parts.count, parts[part + 1].stream <= stream {
                        let old = parts[part]
                        part += 1
                        if !old.plays, parts[part].plays, parts[part].frame > 0 { fade.start() }
                        guard parts[part].isCut else { continue }
                        fade.cut { index in
                            let frame = old.frame + stream - old.stream + index
                            return frame >= 0 && frame < songLeft.count ? (songLeft[frame], songRight[frame]) : (0, 0)
                        }
                    }
                    let current = parts[part]
                    let frame = current.frame + stream - current.stream
                    if current.plays, stream >= current.stream, frame >= 0, frame < songLeft.count {
                        value = (songLeft[frame], songRight[frame])
                    }
                    if fade.isActive { value = fade.next(value, plays: current.plays) }
                    stream += 1
                }
                left[index] = value.left
                right[index] = value.right
            }
        }}
    }
}
