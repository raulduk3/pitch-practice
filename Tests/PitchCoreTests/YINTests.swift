import Foundation
import Testing
import PitchCore

private let sampleRate = 44_100.0
private let harmonics = [1.0, 0.8, 0.9, 0.5, 0.35, 0.25, 0.15, 0.1]

private func tone(_ hz: Double, seconds: Double, amplitudes: [Double] = [1], sampleRate: Double = sampleRate) -> [Float] {
    (0..<Int(seconds * sampleRate)).map { index in
        let phase = 2 * Double.pi * hz * Double(index) / sampleRate
        let value = amplitudes.enumerated().reduce(0.0) { $0 + $1.element * sin(Double($1.offset + 1) * phase) }
        return Float(0.5 * value / amplitudes.reduce(0, +))
    }
}

private func glide(from start: Double, to end: Double, seconds: Double) -> (samples: [Float], truth: (Double) -> Double) {
    let truth = { (time: Double) in start * pow(end / start, time / seconds) }
    var phase = 0.0
    let samples = (0..<Int(seconds * sampleRate)).map { index -> Float in
        phase += 2 * Double.pi * truth(Double(index) / sampleRate) / sampleRate
        let value = harmonics.enumerated().reduce(0.0) { $0 + $1.element * sin(Double($1.offset + 1) * phase) }
        return Float(0.5 * value / harmonics.reduce(0, +))
    }
    return (samples, truth)
}

private func median(_ values: [Double]) -> Double {
    values.sorted()[values.count / 2]
}

@Test(arguments: [82.41, 110, 146.83, 220, 329.63, 440, 523.25, 659.25, 880, 1046.5])
func sineIsWithinOneCent(hz: Double) {
    let frames = YIN().frames(in: tone(hz, seconds: 0.3))
    #expect(frames.count == 26)
    #expect(frames.allSatisfy { abs(Cents.between($0.hz, and: hz)) < 1 })
    #expect(frames.allSatisfy { $0.isVoiced && $0.confidence > 0.98 })
}

@Test(arguments: [110, 220, 440, 880])
func voiceLikeToneIsWithinOneCent(hz: Double) {
    let frames = YIN().frames(in: tone(hz, seconds: 0.3, amplitudes: harmonics))
    #expect(frames.allSatisfy { abs(Cents.between($0.hz, and: hz)) < 1 && $0.isVoiced })
}

@Test func glideAgreesWithTheTruthAtTheTimeStampOfEachFrame() {
    let yin = YIN()
    let (samples, truth) = glide(from: 880, to: 110, seconds: 3)
    let frames = yin.frames(in: samples)
    let errors = frames.map { Cents.between($0.hz, and: truth($0.time)) }
    #expect(abs(median(errors)) < 1)
    #expect(errors.map(abs).max()! < 4)

    let atWindowCenter = frames.enumerated().map { index, frame in
        Cents.between(frame.hz, and: truth((Double(index * yin.hop) + Double(yin.window) / 2) / sampleRate))
    }
    #expect(median(atWindowCenter) > 5)
}

@Test func timeStampsStayInTheSlotOfTheirFrame() {
    let yin = YIN()
    #expect(yin.interval == 0.01)
    for hz in [70.0, 1000] {
        let frames = yin.frames(in: tone(hz, seconds: 0.2))
        let slots = frames.map { Int(($0.time / yin.interval).rounded()) }
        #expect(slots == Array(2..<(2 + frames.count)))
    }
}

@Test func startTimeMovesEachTimeStamp() {
    let samples = tone(220, seconds: 0.1)
    let frames = YIN().frames(in: samples)
    let later = YIN().frames(in: samples, startTime: 12)
    #expect(zip(frames, later).allSatisfy { abs($1.time - $0.time - 12) < 1e-9 })
}

@Test func silenceAndNoiseAreNotVoiced() {
    let silence = YIN().pitchSamples(in: [Float](repeating: 0, count: 8820))
    #expect(silence.count == 16)
    #expect(silence.allSatisfy { $0.hz == nil })

    var state: UInt64 = 42
    let noise = (0..<22_050).map { _ -> Float in
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Float(Double(state >> 11) / Double(1 << 53) - 0.5)
    }
    let frames = YIN().frames(in: noise)
    #expect(frames.allSatisfy { !$0.isVoiced && $0.confidence < 0.5 })
}

@Test func quietToneBelowTheGateIsNotVoiced() {
    let quiet = tone(440, seconds: 0.2).map { $0 * 0.004 }
    #expect(YIN().pitchSamples(in: quiet).allSatisfy { $0.hz == nil && $0.confidence > 0.9 })
}

@Test func microphoneRateOf48000HzKeepsTheIntervalOf10Milliseconds() {
    let yin = YIN(sampleRate: 48_000)
    #expect(yin.hop == 480)
    let frames = yin.frames(in: tone(440, seconds: 0.3, sampleRate: 48_000))
    #expect(frames.allSatisfy { abs(Cents.between($0.hz, and: 440)) < 1 })
}

@Test func liveCallerKeepsTheSamplesOfTheIncompleteWindow() {
    let yin = YIN()
    #expect(yin.consumed(sampleCount: 2047) == 0)
    #expect(yin.consumed(sampleCount: 2048) == 441)
    #expect(yin.consumed(sampleCount: 2048 + 441) == 882)

    let samples = tone(330, seconds: 0.5)
    var pending: [Float] = []
    var time = 0.0
    var live: [YINFrame] = []
    for chunk in stride(from: 0, to: samples.count, by: 1000) {
        pending += samples[chunk..<min(chunk + 1000, samples.count)]
        live += yin.frames(in: pending, startTime: time)
        let used = yin.consumed(sampleCount: pending.count)
        pending.removeFirst(used)
        time += Double(used) / sampleRate
    }
    let whole = yin.frames(in: samples)
    #expect(live.count == whole.count)
    #expect(zip(live, whole).allSatisfy { abs($0.time - $1.time) < 1e-9 && abs($0.hz - $1.hz) < 1e-6 })
}
