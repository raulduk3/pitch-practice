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

    let low = silence(seconds: 0.1) + tone(a2, seconds: 0.7) + tone(73.42, seconds: 0.2) + tone(a2, seconds: 0.3)
        + noise(seconds: 0.3) + silence(seconds: 0.1) + tone(82.41, seconds: 0.6, amplitude: 0.008)
    sing(low, to: &check, tracker: &tracker, clock: &clock)
    guard case .lowest(let lowHeld?) = check.step else {
        Issue.record("no lowest note: \(check.step)")
        return
    }
    #expect(abs(Cents.between(lowHeld, and: a2)) < 10)

    check.advance()
    let high = silence(seconds: 0.1) + tone(e4, seconds: 0.7) + tone(2 * e4, seconds: 0.3) + tone(e4, seconds: 0.3)
        + tone(e4 * 1.5, seconds: 0.15) + noise(seconds: 0.3)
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

/// Frames at an interval of 10 ms with a vibrato around `hz`.
private func vibratoFrames(_ hz: Double, rate: Double, extent: Double, seconds: Double, clock: inout Double, rms: Double) -> [YINFrame] {
    (0..<Int((seconds * 100).rounded())).map { index in
        defer { clock += 0.01 }
        let cents = extent * sin(2 * .pi * rate * Double(index) * 0.01)
        return YINFrame(time: clock, hz: hz * pow(2, cents / 1200), confidence: 0.95, rms: rms)
    }
}

@Test func heldNoteInTheCheckGivesItsLengthStrengthAndVibrato() throws {
    var clock = 0.0
    var check = RangeCheck()
    #expect(check.heldQuality == nil)
    add(frames(a2, seconds: 0.4, clock: &clock), to: &check)
    #expect(check.heldQuality == nil)

    clock = 1
    add(vibratoFrames(a2, rate: 5.5, extent: 30, seconds: 2, clock: &clock, rms: 0.1), to: &check)
    guard case .lowest(let lowest?) = check.step else {
        Issue.record("no lowest note: \(check.step)")
        return
    }
    #expect(Semitone.nearest(hz: lowest) == 45)
    let low = try #require(check.heldQuality)
    #expect(abs(low.longestRunSeconds - 2) < 1e-6)
    #expect(abs(low.voicedSeconds - 2) < 1e-6)
    #expect(abs(low.levelDBFS + 20) < 1e-6)
    #expect(low.steadinessDB < 1e-6)
    let vibrato = try #require(low.vibrato)
    #expect(abs(vibrato.rateHz - 5.5) < 0.25)
    #expect(abs(vibrato.extentCents - 30) < 5)
    #expect(check.lowQuality == low)

    // The values stay after the end of the note, and a sound that is not a held note does not change them.
    add(frames(a2, seconds: 0.5, clock: &clock, rms: 0.001), to: &check)
    add(frames(123.47, seconds: 0.3, clock: &clock), to: &check)
    #expect(check.heldQuality == low)

    // A later held note that is not lower shows its own values. The lowest note keeps the values of its note.
    clock += 1
    add(frames(130.81, seconds: 0.6, clock: &clock, rms: 0.05), to: &check)
    let later = try #require(check.heldQuality)
    #expect(abs(later.longestRunSeconds - 0.6) < 1e-6)
    #expect(abs(later.levelDBFS - 20 * log10(0.05)) < 1e-6)
    #expect(later.vibrato == nil)
    #expect(check.lowQuality == low)
    #expect(Semitone.nearest(hz: lowest) == 45)

    check.advance()
    #expect(check.heldQuality == nil)
    clock += 1
    add(frames(e4, seconds: 1, clock: &clock, rms: 0.05), to: &check)
    check.advance()

    let range = try #require(check.result(date: Date(timeIntervalSince1970: 60)))
    #expect(range.lowLabel?.text == "A2")
    #expect(range.highLabel?.text == "E4")
    #expect(range.lowQuality == low)
    let high = try #require(range.highQuality)
    #expect(abs(high.longestRunSeconds - 1) < 1e-6)
    #expect(abs(high.levelDBFS - 20 * log10(0.05)) < 1e-6)
    #expect(high.vibrato == nil)
}

@Test func qualityOfAHeldNoteDoesNotChangeWhichNoteCounts() {
    func steps(rms: Double, vibrato: Double) -> [RangeCheck.Step] {
        var clock = 0.0
        var check = RangeCheck()
        var steps: [RangeCheck.Step] = []
        for (hz, seconds) in [(a2, 1.5), (98.0, 0.3), (103.83, 0.8)] {
            add(vibratoFrames(hz, rate: 6, extent: vibrato, seconds: seconds, clock: &clock, rms: rms), to: &check)
            steps.append(check.step)
            clock += 0.2
        }
        return steps
    }
    #expect(steps(rms: 0.02, vibrato: 0) == steps(rms: 0.5, vibrato: 0))
    #expect(steps(rms: 0.02, vibrato: 0).last == .lowest(held: 103.83))
    guard case .lowest(let held?) = steps(rms: 0.1, vibrato: 40)[2] else {
        Issue.record("no lowest note")
        return
    }
    #expect(Semitone.nearest(hz: held) == 44)
}

private func rangeRoot() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("pitch-range-\(UUID().uuidString)")
}

@Test func eachSavedCheckIsOneEntryOfTheHistoryAndTheLatestIsTheRange() throws {
    let root = rangeRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    #expect(Library(root: root).rangeHistory().isEmpty)

    let quality = NoteQuality(voicedSeconds: 1.8, longestRunSeconds: 1.8, levelDBFS: -18.25, steadinessDB: 1.5, vibrato: Vibrato(rateHz: 5.5, extentCents: 30))
    let plain = NoteQuality(voicedSeconds: 0.7, longestRunSeconds: 0.7, levelDBFS: -30, steadinessDB: 0.5)
    let first = try #require(VocalRange(lowHz: a2, highHz: e4, date: Date(timeIntervalSince1970: 1_800_000_000), lowQuality: quality, highQuality: plain))
    let second = try #require(VocalRange(lowHz: 98, highHz: 392, date: Date(timeIntervalSince1970: 1_800_086_400)))
    try Library(root: root).save(first)
    try Library(root: root).save(second)

    #expect(Library(root: root).rangeHistory() == [first, second])
    #expect(Library(root: root).vocalRange() == second)
    #expect(Library(root: root).rangeHistory()[0].lowQuality?.vibrato == Vibrato(rateHz: 5.5, extentCents: 30))
    #expect(Library(root: root).rangeHistory()[1].lowQuality == nil)
}

@Test func rangeFileFromBeforeTheHistoryIsReadAndBecomesTheFirstEntry() throws {
    let root = rangeRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("range.json")
    try Data("{\"date\":\"2027-01-15T08:00:00Z\",\"highHz\":329.63,\"lowHz\":110}".utf8).write(to: file)

    let old = try #require(Library(root: root).vocalRange())
    #expect(old == VocalRange(lowHz: a2, highHz: e4, date: Date(timeIntervalSince1970: 1_800_000_000)))
    #expect(Library(root: root).rangeHistory() == [old])

    let next = try #require(VocalRange(lowHz: 98, highHz: 392, date: Date(timeIntervalSince1970: 1_800_086_400)))
    try Library(root: root).save(next)
    #expect(Library(root: root).rangeHistory() == [old, next])
    #expect(Library(root: root).vocalRange() == next)

    // An entry with a field of a later version, and with a quality that this version does not read, keeps its range.
    try Data("{\"checks\":[{\"date\":\"2027-01-15T08:00:00Z\",\"highHz\":329.63,\"lowHz\":110,\"lowQuality\":{\"seconds\":2},\"place\":\"home\"}],\"version\":3}".utf8).write(to: file)
    #expect(Library(root: root).rangeHistory() == [old])
}

@Test func saveKeepsEachEntryOfTheFileAndRefusesAFileThatIsNotARangeFile() throws {
    let root = rangeRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("range.json")
    let next = try #require(VocalRange(lowHz: 98, highHz: 392, date: Date(timeIntervalSince1970: 1_800_086_400)))

    // The second entry has no span, so this version does not read it. The other entries are the history.
    let invalid = "{\"date\":\"2027-01-12T08:00:00Z\",\"highHz\":110,\"lowHz\":330,\"place\":\"home\"}"
    try Data("{\"checks\":[{\"date\":\"2027-01-15T08:00:00Z\",\"highHz\":329.63,\"lowHz\":110},\(invalid),{\"date\":\"2027-01-15T08:00:00Z\",\"highHz\":261.63,\"lowHz\":130.81}],\"version\":3}".utf8).write(to: file)
    let old = Library(root: root).rangeHistory()
    #expect(old.map(\.lowHz) == [110, 130.81])

    try Library(root: root).save(next)
    #expect(Library(root: root).rangeHistory() == old + [next])
    let saved = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? NSDictionary)
    let checks = try #require(saved["checks"] as? [NSDictionary])
    try #require(checks.count == 4)
    #expect(checks[1] == (try JSONSerialization.jsonObject(with: Data(invalid.utf8)) as? NSDictionary))
    #expect(saved["version"] as? Int == 3)

    for content in ["{\"checks\":[{\"date\":\"2027-01-15T08:00", "[1,2]", "{\"checks\":7}", ""] {
        let bytes = Data(content.utf8)
        try bytes.write(to: file)
        #expect(Library(root: root).rangeHistory().isEmpty)
        #expect(throws: (any Error).self) { try Library(root: root).save(next) }
        #expect(try Data(contentsOf: file) == bytes)
    }
}
