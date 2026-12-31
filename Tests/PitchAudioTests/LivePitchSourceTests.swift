import Foundation
import Synchronization
import Testing
import PitchAudio
import PitchCore

private final class SharedCheck: Sendable {
    let value = Mutex(RangeCheck())
}

@Test func livePitchSourceGivesThePitchOfTheMicrophoneWithNoSong() throws {
    let rate = 48_000.0
    let microphone = SynthesizedMicrophone(sampleRate: rate)
    let source = LivePitchSource(microphone: microphone, output: .offline)
    let check = SharedCheck()
    #expect(microphone.attachCount == 0)

    try source.start { frames in
        check.value.withLock { check in
            for frame in frames { check.add(frame) }
        }
    }
    #expect(microphone.attachCount == 1)
    #expect(microphone.isCapturing)

    func sing(_ hz: Double, from start: Double) {
        for block in 0..<7 {
            let samples = (0..<4800).map { Float(0.3 * sin(2 * Double.pi * hz * Double(block * 4800 + $0) / rate)) }
            microphone.send(MicrophoneBuffer(samples: samples, sampleRate: rate, time: start + Double(block) / 10))
        }
    }

    sing(110, from: 5)
    check.value.withLock { $0.advance() }
    sing(329.63, from: 8)
    check.value.withLock { $0.advance() }
    let range = try #require(check.value.withLock { $0.result(date: Date(timeIntervalSince1970: 0)) })
    #expect(range.lowLabel?.text == "A2")
    #expect(range.highLabel?.text == "E4")

    source.stop()
    #expect(!microphone.isCapturing)
}

@Test func heldToneWithVibratoInTheRangeCheckGivesItsQualityAndTheCorrectLowestNote() throws {
    let rate = 48_000.0
    let microphone = SynthesizedMicrophone(sampleRate: rate)
    let source = LivePitchSource(microphone: microphone, output: .offline)
    let check = SharedCheck()
    try source.start { frames in
        check.value.withLock { check in
            for frame in frames { check.add(frame) }
        }
    }
    defer { source.stop() }

    /// A tone of amplitude 0.3 in pieces of 0.1 s. `extent` is its vibrato of 5.5 Hz in cents.
    func sing(_ hz: Double, extent: Double, seconds: Double, from start: Double) {
        var phase = 0.0
        let signal = (0..<Int(seconds * rate)).map { index -> Float in
            phase += 2 * Double.pi * hz * pow(2, extent * sin(2 * .pi * 5.5 * Double(index) / rate) / 1200) / rate
            return Float(0.3 * sin(phase))
        }
        for block in 0..<signal.count / 4800 {
            microphone.send(MicrophoneBuffer(samples: Array(signal[block * 4800..<(block + 1) * 4800]), sampleRate: rate, time: start + Double(block) / 10))
        }
    }
    let level = 20 * log10(0.3 / 2.0.squareRoot())

    sing(110, extent: 40, seconds: 2, from: 5)
    let (step, low) = check.value.withLock { ($0.step, $0.heldQuality) }
    guard case .lowest(let lowest?) = step else {
        Issue.record("no lowest note: \(step)")
        return
    }
    #expect(NoteLabel(hz: lowest)?.text == "A2")
    let lowQuality = try #require(low)
    #expect(lowQuality.longestRunSeconds > 1.7)
    #expect(lowQuality.longestRunSeconds < 2.05)
    #expect(abs(lowQuality.levelDBFS - level) < 0.5)
    #expect(lowQuality.steadinessDB < 1)
    let vibrato = try #require(lowQuality.vibrato)
    #expect(abs(vibrato.rateHz - 5.5) < 0.25)
    #expect(abs(vibrato.extentCents - 40) < 8)

    check.value.withLock { $0.advance() }
    sing(329.63, extent: 0, seconds: 0.8, from: 9)
    check.value.withLock { $0.advance() }
    let range = try #require(check.value.withLock { $0.result(date: Date(timeIntervalSince1970: 0)) })
    #expect(range.lowLabel?.text == "A2")
    #expect(range.highLabel?.text == "E4")
    #expect(range.lowQuality == lowQuality)
    let highQuality = try #require(range.highQuality)
    #expect(highQuality.longestRunSeconds > 0.6)
    #expect(highQuality.longestRunSeconds < 0.85)
    #expect(abs(highQuality.levelDBFS - level) < 0.5)
    #expect(highQuality.vibrato == nil)
}
