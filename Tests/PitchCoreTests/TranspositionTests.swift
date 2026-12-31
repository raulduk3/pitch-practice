import Foundation
import Testing
import PitchCore

private func temporaryRoot() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("pitch-core-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

/// A melody of four notes of 0.5 s on the time grid of the analysis, with a glide in each note.
private func melodyHz(at time: Double) -> Double {
    [220.0, 261.63, 329.63, 293.66][min(Int(time / 0.5), 3)] * pow(2, 0.1 * time)
}

private let melody: Analysis = {
    let samples = (0..<200).map { PitchSample(time: Double($0) * 0.01, hz: melodyHz(at: Double($0) * 0.01), confidence: 1) }
    let notes = (0..<4).map { Note(start: Double($0) * 0.5, end: Double($0) * 0.5 + 0.49, hz: melodyHz(at: Double($0) * 0.5 + 0.25), uncertain: false) }
    return Analysis(interval: 0.01, samples: samples, notes: notes)
}()

private func sung(semitones: Double, cents: Double) -> [YINFrame] {
    (0..<400).map {
        let time = Double($0) * 0.005
        let hz = melodyHz(at: time) * Transposition.ratio(semitones: semitones) * pow(2, cents / 1200)
        return YINFrame(time: time, hz: hz, confidence: 1, rms: 0.3)
    }
}

@Test func semitonesGiveTheRatioAndTheCentsOfEqualTemperament() {
    #expect(Transposition.ratio(semitones: 12) == 2)
    #expect(Transposition.ratio(semitones: -12) == 0.5)
    #expect(Transposition.ratio(semitones: 0) == 1)
    #expect(abs(Transposition.ratio(semitones: 7) - 1.498307) < 1e-6)
    #expect(abs(Transposition.ratio(semitones: -1) - 0.943874) < 1e-6)
    #expect(Transposition.cents(semitones: -3) == -300)
    for semitones in Transposition.range {
        let ratio = Transposition.ratio(semitones: Double(semitones))
        #expect(abs(Cents.between(440 * ratio, and: 440) - Transposition.cents(semitones: semitones)) < 1e-9)
    }
}

@Test func transpositionOutsideTheRangeBecomesTheNearestLimit() throws {
    #expect(Transposition.range == -12...12)
    #expect(Transposition.clamped(-13) == -12)
    #expect(Transposition.clamped(40) == 12)
    #expect(Transposition.clamped(-4) == -4)
    #expect(PracticeSettings(transposeSemitones: 13).transposeSemitones == 12)
    #expect(PracticeSettings().transposeSemitones == 0)

    let decoder = JSONDecoder()
    #expect(try decoder.decode(PracticeSettings.self, from: Data(#"{"transposeSemitones":-30}"#.utf8)).transposeSemitones == -12)
    #expect(try decoder.decode(PracticeSettings.self, from: Data("{}".utf8)) == PracticeSettings())
    let settings = PracticeSettings(transposeSemitones: -5)
    #expect(try decoder.decode(PracticeSettings.self, from: JSONEncoder().encode(settings)) == settings)
}

@Test func sessionMovesTheTargetsByTheTranspositionAndKeepsTheirTimes() {
    for semitones in [-12, -5, 3, 12] {
        let session = PracticeSession(reference: melody, settings: PracticeSettings(transposeSemitones: semitones))
        #expect(session.reference.samples.map(\.time) == melody.samples.map(\.time))
        #expect(session.reference.notes.map(\.start) == melody.notes.map(\.start))
        #expect(session.reference.notes.map(\.end) == melody.notes.map(\.end))
        for (moved, original) in zip(session.reference.notes, melody.notes) {
            #expect(abs(Cents.between(moved.hz, and: original.hz) - Double(semitones) * 100) < 1e-9)
        }
        for (moved, original) in zip(session.reference.samples, melody.samples) {
            #expect(abs(Cents.between(moved.hz!, and: original.hz!) - Double(semitones) * 100) < 1e-9)
        }
    }
}

@Test func transposedMelodyGetsTheScoresOfTheMelodyInTheOriginalKey() throws {
    func result(semitones: Int, sungAt: Double) -> PracticeResult {
        var session = PracticeSession(reference: melody, settings: PracticeSettings(transposeSemitones: semitones))
        session.start()
        session.add(sung(semitones: sungAt, cents: 18))
        return session.result
    }

    let original = result(semitones: 0, sungAt: 0)
    #expect(original.settings == PracticeSettings())
    #expect(original.scores.count == 4)
    #expect(abs(try #require(original.scores[0]?.medianSignedCents) - 18) < 1e-6)

    for semitones in [-12, -7, -1, 4, 12] {
        let moved = result(semitones: semitones, sungAt: Double(semitones))
        #expect(moved.settings.transposeSemitones == semitones)
        #expect(moved.samples.count == original.samples.count)
        for (a, b) in zip(moved.scores, original.scores) {
            let a = try #require(a)
            let b = try #require(b)
            #expect(abs(try #require(a.medianSignedCents) - (try #require(b.medianSignedCents))) < 1e-6)
            #expect(abs(try #require(a.meanAbsCents) - (try #require(b.meanAbsCents))) < 1e-6)
            #expect(a.percentInTolerance == b.percentInTolerance)
        }
    }

    let wrongKey = result(semitones: -3, sungAt: 0)
    #expect(abs(try #require(wrongKey.scores[0]?.medianSignedCents) - 318) < 1e-6)
    #expect(wrongKey.scores[0]?.percentInTolerance == 0)
}

@Test func libraryKeepsTheTranspositionOfASong() throws {
    let library = Library(root: try temporaryRoot())
    defer { try? FileManager.default.removeItem(at: library.root) }
    try library.save(Song(id: "a1", title: "Clip", duration: 2, state: .ready, originalFile: "original.wav"))
    #expect(library.song(id: "a1")?.transposeSemitones == 0)

    try library.setTransposition(-4, of: "a1")
    let saved = try #require(library.song(id: "a1"))
    #expect(saved.transposeSemitones == -4)
    #expect(saved.title == "Clip")
    #expect(saved.state == .ready)

    try library.setTransposition(99, of: "a1")
    #expect(library.song(id: "a1")?.transposeSemitones == 12)
    #expect(throws: (any Error).self) { try library.setTransposition(1, of: "absent") }
}
