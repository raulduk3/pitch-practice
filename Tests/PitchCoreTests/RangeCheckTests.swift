import Foundation
import Testing
import PitchCore

private let a2 = 110.0
private let e4 = 329.63

/// Frames at an interval of 10 ms. `clock` moves to the end of the frames.
private func frames(_ hz: Double, seconds: Double, clock: inout Double, confidence: Double = 0.95, rms: Double = 0.1) -> [YINFrame] {
    (0..<Int((seconds * 100).rounded())).map { _ in
        defer { clock += 0.01 }
        return YINFrame(time: clock, hz: hz, confidence: confidence, rms: rms)
    }
}

private func add(_ frames: [YINFrame], to check: inout RangeCheck) {
    for frame in frames { check.add(frame) }
}

@Test func noteIsHeldAfterHalfASecondInOneSemitone() {
    var clock = 0.0
    var check = RangeCheck()
    add(frames(a2, seconds: 0.4, clock: &clock), to: &check)
    #expect(check.step == .lowest(held: nil))
    #expect(!check.canAdvance)

    add(frames(a2, seconds: 0.2, clock: &clock), to: &check)
    #expect(check.step == .lowest(held: a2))
    #expect(check.canAdvance)

    var glide = RangeCheck()
    clock = 0
    for step in 0..<100 {
        glide.add(YINFrame(time: clock, hz: a2 * pow(2, Double(step) * 0.05 / 12), confidence: 0.95, rms: 0.1))
        clock += 0.01
    }
    #expect(glide.step == .lowest(held: nil))
}

@Test func shortOrWeakSoundDoesNotSetTheRange() throws {
    var clock = 0.0
    var check = RangeCheck()
    add(frames(a2, seconds: 1, clock: &clock), to: &check)
    add(frames(73.42, seconds: 0.3, clock: &clock), to: &check)
    add(frames(a2, seconds: 0.3, clock: &clock), to: &check)
    add(frames(70, seconds: 1, clock: &clock, confidence: 0.8), to: &check)
    add(frames(75, seconds: 1, clock: &clock, rms: 0.005), to: &check)
    clock += 1
    add(frames(80, seconds: 0.3, clock: &clock), to: &check)
    clock += 0.2
    add(frames(80, seconds: 0.3, clock: &clock), to: &check)
    #expect(check.step == .lowest(held: a2))

    check.advance()
    #expect(check.step == .highest(low: a2, held: nil))
    #expect(check.latest == nil)
    add(frames(98, seconds: 1, clock: &clock), to: &check)
    add(frames(a2 * 1.02, seconds: 1, clock: &clock), to: &check)
    #expect(!check.canAdvance)
    check.advance()
    #expect(check.step == .highest(low: a2, held: nil))

    add(frames(e4, seconds: 1, clock: &clock), to: &check)
    add(frames(2 * e4, seconds: 0.3, clock: &clock), to: &check)
    add(frames(e4, seconds: 0.2, clock: &clock), to: &check)
    add(frames(900, seconds: 1, clock: &clock, confidence: 0.6), to: &check)
    #expect(check.step == .highest(low: a2, held: e4))
    #expect(check.result(date: Date(timeIntervalSince1970: 0)) == nil)

    check.advance()
    #expect(check.step == .finished(low: a2, high: e4))
    add(frames(1000, seconds: 1, clock: &clock), to: &check)
    let range = try #require(check.result(date: Date(timeIntervalSince1970: 60)))
    #expect(range.lowLabel?.text == "A2")
    #expect(range.highLabel?.text == "E4")
    #expect(range.lowest == 45)
    #expect(range.highest == 64)
    #expect(range.date == Date(timeIntervalSince1970: 60))
}

private let sampleRate = 48_000.0

private func tone(_ hz: Double, seconds: Double, amplitude: Double = 0.3) -> [Float] {
    (0..<Int(seconds * sampleRate)).map { Float(amplitude * sin(2 * Double.pi * hz * Double($0) / sampleRate)) }
}

private func noise(seconds: Double, amplitude: Double = 0.3) -> [Float] {
    var state: UInt64 = 0x2545_F491_4F6C_DD1D
    return (0..<Int(seconds * sampleRate)).map { _ in
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Float(amplitude * (Double(state >> 11) / Double(1 << 53) * 2 - 1))
    }
}

private func silence(seconds: Double) -> [Float] {
    [Float](repeating: 0, count: Int(seconds * sampleRate))
}

/// Gives a signal to the check through the live tracker in pieces of 0.1 s, as a microphone does.
private func sing(_ samples: [Float], to check: inout RangeCheck, tracker: inout LivePitchTracker, clock: inout Double) {
    let piece = Int(sampleRate / 10)
    for start in stride(from: 0, to: samples.count, by: piece) {
        let part = Array(samples[start..<min(start + piece, samples.count)])
        for frame in tracker.add(part, time: clock) { check.add(frame) }
        clock += Double(part.count) / sampleRate
    }
}

@Test func checkReportsTheRangeOfSynthesizedTonesWithACrackANoiseAndAnOctaveError() throws {
    var tracker = LivePitchTracker(sampleRate: sampleRate)
    var check = RangeCheck()
    var clock = 10.0

    let low = silence(seconds: 0.2) + tone(a2, seconds: 1) + tone(73.42, seconds: 0.2) + tone(a2, seconds: 0.4)
        + noise(seconds: 0.4) + silence(seconds: 0.2) + tone(82.41, seconds: 0.6, amplitude: 0.008)
    sing(low, to: &check, tracker: &tracker, clock: &clock)
    guard case .lowest(let lowHeld?) = check.step else {
        Issue.record("no lowest note: \(check.step)")
        return
    }
    #expect(abs(Cents.between(lowHeld, and: a2)) < 10)

    check.advance()
    let high = silence(seconds: 0.2) + tone(e4, seconds: 1) + tone(2 * e4, seconds: 0.3) + tone(e4, seconds: 0.3)
        + tone(e4 * 1.5, seconds: 0.15) + noise(seconds: 0.4) + silence(seconds: 0.2)
    sing(high, to: &check, tracker: &tracker, clock: &clock)
    guard case .highest(_, let highHeld?) = check.step else {
        Issue.record("no highest note: \(check.step)")
        return
    }
    #expect(abs(Cents.between(highHeld, and: e4)) < 10)

    check.advance()
    let range = try #require(check.result(date: Date(timeIntervalSince1970: 0)))
    #expect(range.lowLabel?.text == "A2")
    #expect(range.highLabel?.text == "E4")
}

@Test func storedRangeSurvivesANewLibraryValue() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("pitch-range-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    #expect(Library(root: root).vocalRange() == nil)

    let range = try #require(VocalRange(lowHz: a2, highHz: e4, date: Date(timeIntervalSince1970: 1_800_000_000)))
    try Library(root: root).save(range)

    #expect(Library(root: root).vocalRange() == range)
    let text = try String(contentsOf: root.appendingPathComponent("range.json"), encoding: .utf8)
    #expect(text.contains("\"date\":\"2027-01-15T08:00:00Z\""))

    try Data("{\"lowHz\":330,\"highHz\":110,\"date\":\"2027-01-15T08:00:00Z\"}".utf8)
        .write(to: root.appendingPathComponent("range.json"))
    #expect(Library(root: root).vocalRange() == nil)
    #expect(VocalRange(lowHz: a2, highHz: a2 * 1.02, date: Date()) == nil)
}
