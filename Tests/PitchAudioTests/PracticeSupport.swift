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

/// A melody of steps, each with a small glide inside, so that a time shift changes the pitch at each time.
func melody(seconds: Double, sampleRate: Double, cents: Double = 0, amplitude: Double = 0.5) -> [Float] {
    let steps = [220.0, 261.63, 329.63, 293.66, 392.0, 349.23]
    let detune = pow(2, cents / 1200)
    var phase = 0.0
    return (0..<Int((seconds * sampleRate).rounded())).map { index in
        let time = Double(index) / sampleRate
        let inStep = time.truncatingRemainder(dividingBy: 1)
        let hz = steps[Int(time) % steps.count] * pow(2, 0.25 * inStep) * detune
        phase += 2 * Double.pi * hz / sampleRate
        return inStep < 0.9 ? Float(amplitude * sin(phase)) : 0
    }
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
