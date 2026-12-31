import AVFoundation
import Foundation
import PitchAudio
import PitchCore

/// A microphone with a synthesized signal. The node gives the signal to the graph, and `send` gives pieces to the capture.
final class SynthesizedMicrophone: MicrophoneSource, @unchecked Sendable {
    let samples: [Float]
    let sampleRate: Double
    var latency: Double
    private(set) var attachCount = 0
    private(set) var isCapturing = false
    private var handler: (@Sendable (MicrophoneBuffer) -> Void)?
    private var position = 0

    init(samples: [Float] = [], sampleRate: Double = 48_000, latency: Double = 0) {
        self.samples = samples
        self.sampleRate = sampleRate
        self.latency = latency
    }

    func attach(to engine: AVAudioEngine) -> AVAudioNode {
        attachCount += 1
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let node = AVAudioSourceNode(format: format) { [self] _, _, frameCount, audioBufferList in
            let target = UnsafeMutableAudioBufferListPointer(audioBufferList)[0].mData!.assumingMemoryBound(to: Float.self)
            for index in 0..<Int(frameCount) {
                target[index] = position + index < samples.count ? samples[position + index] : 0
            }
            position += Int(frameCount)
            return noErr
        }
        engine.attach(node)
        return node
    }

    func startCapture(_ handler: @escaping @Sendable (MicrophoneBuffer) -> Void) {
        self.handler = handler
        isCapturing = true
    }

    func stopCapture() {
        handler = nil
        isCapturing = false
    }

    func send(_ buffer: MicrophoneBuffer) {
        handler?(buffer)
    }
}

private let melodySteps = [220.0, 261.63, 329.63, 293.66, 392.0, 349.23]

/// The pitch of `melody` at a time of the melody. Nil in the rest at the end of each step.
func melodyHz(at time: Double) -> Double? {
    let inStep = time.truncatingRemainder(dividingBy: 1)
    return inStep < 0.9 ? melodySteps[Int(time) % melodySteps.count] * pow(2, 0.25 * inStep) : nil
}

/// A melody of steps, each with a small glide inside, so that a time shift changes the pitch at each time.
/// `seconds` is the length of the melody at its own tempo. At a lower `tempo` the signal is longer and has the same pitch.
func melody(seconds: Double, sampleRate: Double, cents: Double = 0, amplitude: Double = 0.5, tempo: Double = 1) -> [Float] {
    let steps = melodySteps
    let detune = pow(2, cents / 1200)
    var phase = 0.0
    return (0..<Int((seconds / tempo * sampleRate).rounded())).map { index in
        let time = Double(index) / sampleRate * tempo
        let inStep = time.truncatingRemainder(dividingBy: 1)
        let hz = steps[Int(time) % steps.count] * pow(2, 0.25 * inStep) * detune
        phase += 2 * Double.pi * hz / sampleRate
        return inStep < 0.9 ? Float(amplitude * sin(phase)) : 0
    }
}

/// Plays one track of the song at full volume and the other one not at all.
func playOnly(_ track: String, in engine: PracticeEngine) {
    engine.originalVoice = VoiceLevel(isOn: track == "vocals", level: 1)
    engine.musicLevel = track == "accompaniment" ? 1 : 0
}

func stereo(_ samples: [Float]) -> StereoAudio {
    StereoAudio(left: samples, right: samples)
}

/// Renders the song in blocks of 0.1 s and gives the microphone signal of each block to the capture, as a device does.
/// `voice` starts at clock time 0. `before` runs before the block with the given number.
@discardableResult
func practice(
    _ engine: PracticeEngine,
    microphone: SynthesizedMicrophone,
    voice: [Float],
    blocks: Int,
    before: (Int) -> Void = { _ in }
) throws -> StereoAudio {
    let songFrames = Int(StereoAudio.sampleRate / 10)
    let voiceFrames = Int(microphone.sampleRate / 10)
    var left: [Float] = []
    var right: [Float] = []
    for block in 0..<blocks {
        before(block)
        let rendered = try engine.render(frameCount: songFrames)
        left += rendered.left
        right += rendered.right
        let start = block * voiceFrames
        let piece = (start..<(start + voiceFrames)).map { $0 < voice.count ? voice[$0] : 0 }
        microphone.send(MicrophoneBuffer(samples: piece, sampleRate: microphone.sampleRate, time: Double(block) / 10))
    }
    return StereoAudio(left: left, right: right)
}

/// The largest change from one sample to the next one. A click is a larger step than each step of the signal.
func largestStep(_ samples: some Collection<Float>) -> Float {
    zip(samples.dropFirst(), samples).map { abs($0 - $1) }.max() ?? 0
}

/// A signal with the fade of 10 ms that it has after a pause.
func fadedIn(_ samples: some Collection<Float>) -> [Float] {
    zip(samples, 1...).map { $0 * min(Float($1) / 441, 1) }
}

func rms(_ samples: ArraySlice<Float>) -> Double {
    sqrt(samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(samples.count, 1)))
}

/// The voiced pitch values of YIN in a part of a signal, as cents from `expected`.
func centsFrom(_ expected: Double, in samples: ArraySlice<Float>) -> [Double] {
    YIN(sampleRate: StereoAudio.sampleRate).frames(in: Array(samples)).filter(\.isVoiced).map {
        Cents.between($0.hz, and: expected)
    }
}

/// The first frame from `start` at which the level of a window of 256 frames goes above, or below, half of `amplitude` as RMS.
func levelCrossing(in samples: [Float], from start: Int = 0, rising: Bool, amplitude: Double = 0.5) -> Int? {
    let window = 256
    let limit = amplitude / 2 / 2.0.squareRoot()
    for position in stride(from: start, to: samples.count - window, by: 8) {
        let level = rms(samples[position..<(position + window)])
        if rising ? level > limit : level < limit { return position + window / 2 }
    }
    return nil
}

/// The level in dB, from the level of the signal, of what stays when the best sine near `hz` is taken away.
/// A pure tone gives a large negative value.
func residualDB(of samples: ArraySlice<Float>, near hz: Double) -> Double {
    let signal = samples.map(Double.init)
    let power = signal.reduce(0) { $0 + $1 * $1 }
    var best = Double.infinity
    for step in -20...20 {
        let omega = 2 * Double.pi * hz * pow(2, Double(step) / 12_000) / StereoAudio.sampleRate
        var sine = 0.0, cosine = 0.0
        for (index, value) in signal.enumerated() {
            sine += value * sin(omega * Double(index))
            cosine += value * cos(omega * Double(index))
        }
        let fitted = 2 * (sine * sine + cosine * cosine) / Double(signal.count)
        best = min(best, max(power - fitted, 1e-12))
    }
    return 10 * log10(best / power)
}
