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
        for block in 0..<10 {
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
