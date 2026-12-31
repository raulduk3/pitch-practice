import AVFoundation
import Foundation
import PitchCore
import Synchronization

/// Plays one target note as a tone. It has its own engine with an output only, so the tone is in no session and in no take.
public final class TonePlayer: @unchecked Sendable {
    public static let seconds = 1.5
    /// The output stays open for this time after the tone, because wireless headphones play the sound later.
    public static let tailSeconds = 0.3

    private let engine = AVAudioEngine()
    private let state = State()
    private var deviceChange: DeviceChange?

    /// A request has a number from 1. The tone sounds, or its tail runs, while the last request is not the last ended one.
    private final class State: Sendable {
        let requested = Atomic<Int>(0)
        let ended = Atomic<Int>(0)
        /// The pitch of the last request in Hz. 0 is silence.
        let hz = Atomic<UInt64>(0)

        func request(hz value: Double) {
            hz.store(value.bitPattern, ordering: .sequentiallyConsistent)
            requested.add(1, ordering: .sequentiallyConsistent)
        }

        func end() {
            ended.store(requested.load(ordering: .sequentiallyConsistent), ordering: .sequentiallyConsistent)
        }

        var isPlaying: Bool {
            requested.load(ordering: .sequentiallyConsistent) != ended.load(ordering: .sequentiallyConsistent)
        }
    }

    public init(output: PracticeEngine.Output = .device) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: StereoAudio.sampleRate, channels: 2) else {
            throw PracticeEngineError.renderFailed
        }
        if output == .offline {
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        }
        let state = state
        let tone = Tone()
        let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard buffers.count == 2, let left = buffers[0].mData, let right = buffers[1].mData else {
                return kAudioUnitErr_FormatNotSupported
            }
            let samples = left.assumingMemoryBound(to: Float.self)
            let request = state.requested.load(ordering: .sequentiallyConsistent)
            let hz = Double(bitPattern: state.hz.load(ordering: .sequentiallyConsistent))
            let isPlaying = request != state.ended.load(ordering: .sequentiallyConsistent)
            if tone.render(frameCount: Int(frameCount), request: request, hz: hz, isPlaying: isPlaying, into: samples) {
                state.ended.store(request, ordering: .sequentiallyConsistent)
            }
            right.copyMemory(from: left, byteCount: Int(frameCount) * MemoryLayout<Float>.size)
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        deviceChange = DeviceChange(of: engine) { state.end() }
    }

    /// The sender of `AVAudioEngineConfigurationChange` for this player.
    public var deviceChangeSender: AnyObject { engine }

    /// True from `play` to the end of the tail. A change of the audio devices also ends it.
    public var isPlaying: Bool { state.isPlaying }

    /// True while the player holds the audio output.
    public var isOpen: Bool { engine.isRunning }

    /// It opens the output only. A tone that sounds goes away first, with a short fade.
    public func play(hz: Double) throws {
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
        state.request(hz: hz)
    }

    /// Ends the tone with a short fade. The output stays open until `close`.
    public func stop() {
        if state.isPlaying { state.request(hz: 0) }
    }

    /// Releases the audio output.
    public func close() {
        state.end()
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

/// The samples of the tone. `render` runs on the audio thread: it takes no lock and makes no allocation.
private final class Tone: @unchecked Sendable {
    /// A voice also has harmonics. They make a low note easy to hear, also in small headphones.
    private static let harmonics = 6
    /// The level of the steady tone, -20 dBFS. The music of a song is usually louder.
    private static let rms = 0.1

    private let attack = Tone.frames(0.03)
    private let release = Tone.frames(0.2)
    private let fade = Tone.frames(0.02)
    private let length = Tone.frames(TonePlayer.seconds)
    private let tail = Tone.frames(TonePlayer.tailSeconds)
    /// The amplitude of the first harmonic. The harmonic n has 1/n of it.
    private let amplitude: Double

    private var request = 0
    private var hz = 0.0
    private var frame: Int
    private var fadeLeft: Int

    init() {
        let power = (1...Self.harmonics).reduce(0.0) { sum, harmonic in sum + 0.5 / Double(harmonic * harmonic) }
        amplitude = Self.rms / sqrt(power)
        frame = length
        fadeLeft = fade
    }

    private static func frames(_ seconds: Double) -> Int { Int(seconds * StereoAudio.sampleRate) }

    /// Returns true when the request and its tail are at the end.
    func render(frameCount: Int, request next: Int, hz nextHz: Double, isPlaying: Bool, into samples: UnsafeMutablePointer<Float>) -> Bool {
        guard isPlaying else {
            request = next
            frame = length
            samples.update(repeating: 0, count: frameCount)
            return false
        }
        for index in 0..<frameCount {
            if request != next {
                if frame < length, fadeLeft > 0 {
                    fadeLeft -= 1
                } else {
                    request = next
                    hz = nextHz
                    frame = nextHz > 0 ? 0 : length
                    fadeLeft = fade
                }
            }
            samples[index] = frame < length ? Float(sample * Self.ramp(fadeLeft, of: fade)) : 0
            frame += 1
        }
        return request == next && frame >= length + tail
    }

    private var sample: Double {
        let phase = 2 * Double.pi * (hz * Double(frame) / StereoAudio.sampleRate).truncatingRemainder(dividingBy: 1)
        var sum = 0.0
        for harmonic in 1...Self.harmonics { sum += sin(phase * Double(harmonic)) / Double(harmonic) }
        return amplitude * sum * Self.ramp(frame, of: attack) * Self.ramp(length - 1 - frame, of: release)
    }

    /// From 0 to 1 with no corner at the two ends.
    private static func ramp(_ position: Int, of length: Int) -> Double {
        position >= length ? 1 : (1 - cos(Double.pi * Double(position) / Double(length))) / 2
    }
}
