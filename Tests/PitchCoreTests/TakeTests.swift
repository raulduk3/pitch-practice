import Foundation
import Testing
import PitchCore

private func temporaryRoot() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("pitch-takes-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

private let notes = [
    Note(start: 1, end: 2, hz: 220, uncertain: false),
    Note(start: 2, end: 4, hz: 330, uncertain: false),
    Note(start: 4, end: 5, hz: 440, uncertain: true),
    Note(start: 5, end: 6, hz: 440, uncertain: false),
]

private func sample(_ time: Double, cents: Double, pass: Int? = nil) -> ComparisonSample {
    ComparisonSample(time: time, hz: 220 * pow(2, cents / 1200), referenceHz: 220, level: 0.1, confidence: 0.9, pass: pass)
}

/// A take that played the first two notes, with a mean absolute error of `error` cents in each of them.
private func take(id: String, at seconds: Double, error: Double, semitones: Int = 0, tempo: Int = 100) throws -> Take {
    let section = try SongSection(start: 1, end: 4)
    let pass = SectionPass(
        number: 1,
        section: section,
        isComplete: true,
        notes: [SectionNoteScore(index: 0, note: notes[0], score: NoteScore(medianSignedCents: error, meanAbsCents: error, percentInTolerance: 80))]
    )
    let result = PracticeResult(
        samples: stride(from: 1.0, to: 4.0, by: 0.25).map { sample($0, cents: error, pass: 1) },
        scores: [
            NoteScore(medianSignedCents: error, meanAbsCents: error, percentInTolerance: 80),
            NoteScore(medianSignedCents: -error, meanAbsCents: error, percentInTolerance: 50),
            nil,
            NoteScore(medianSignedCents: nil, meanAbsCents: nil, percentInTolerance: 0),
        ],
        toleranceCents: 30,
        settings: PracticeSettings(transposeSemitones: semitones, tempoPercent: tempo),
        passes: [pass]
    )
    return Take(
        id: id,
        date: Date(timeIntervalSince1970: seconds),
        result: result,
        notes: notes,
        delay: DeviceDelay(inputLatency: 0.01, outputLatency: 0.02, offset: 0.03),
        timeline: TakeTimeline(
            rate: Tempo.rate(percent: tempo),
            voiceStart: 0.004,
            unitLatency: 0.02,
            end: 3,
            runs: [TakeRun(stream: 0, songTime: 1, plays: true)]
        ),
        audio: TakeAudio(file: Library.voiceFile, sampleRate: 48_000, frameCount: 144_000)
    )
}

@Test func takeStaysAfterARestartWithItsCurveItsScoresAndItsSettings() throws {
    let root = try temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let saved = try take(id: "20261231T100000Z-aaaaaaaa", at: 1_800_000_000, error: 20, semitones: -3, tempo: 80)
    try Library(root: root).save(saved, of: "song")

    let library = Library(root: root)
    let loaded = try library.take(saved.id, of: "song")
    #expect(loaded == saved)
    #expect(loaded.samples.count == 12)
    #expect(loaded.samples.allSatisfy { $0.pass == 1 })
    #expect(loaded.scores.count == 4)
    #expect(loaded.passes.count == 1)
    #expect(loaded.info.settings == PracticeSettings(transposeSemitones: -3, tempoPercent: 80))
    #expect(loaded.info.toleranceCents == 30)
    #expect(loaded.info.section == (try SongSection(start: 1, end: 4)))
    #expect(loaded.info.passCount == 1)
    #expect(loaded.info.audio?.duration == 3)
    #expect(loaded.info.timeline.runs == [TakeRun(stream: 0, songTime: 1, plays: true)])

    #expect(library.takes(of: "song") == [saved.info])
    let file = library.folder(ofTake: saved.id, song: "song").appendingPathComponent("take.json")
    #expect(file.path.hasSuffix("Library/song/takes/20261231T100000Z-aaaaaaaa/take.json"))
    #expect(try String(contentsOf: file, encoding: .utf8).contains(#""date":"2027-01-15T08:00:00Z""#))
}

@Test func summaryOfATakeCountsThePlayedNotesByTheirDuration() throws {
    let take = try take(id: "a", at: 0, error: 20)
    let summary = try #require(take.info.summary)
    // The session played the notes 1 and 2. The note 4 has no sample in its time, so its 0 % does not count.
    #expect(summary.scoredNotes == 2)
    #expect(summary.meanAbsCents == 20)
    #expect(summary.percentInTolerance == 60)
    let signed = try #require(summary.meanSignedCents)
    #expect(abs(signed + 20.0 / 3) < 1e-9)
    #expect(take.hasScoredNote)

    var silent = take
    silent.scores = [NoteScore(medianSignedCents: nil, meanAbsCents: nil, percentInTolerance: 0), nil]
    #expect(!silent.hasScoredNote)
}

@Test func takesOfOneSongAreListedTheLatestFirstAndADeleteRemovesTheFolder() throws {
    let root = try temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let library = Library(root: root)
    let early = try take(id: "20261230T090000Z-aaaaaaaa", at: 1_000, error: 30)
    let late = try take(id: "20261231T090000Z-bbbbbbbb", at: 2_000, error: 10)
    try library.save(early, of: "song")
    try library.save(late, of: "song")
    try library.save(early, of: "other")

    let voice = try #require(library.voice(of: early.info, song: "song"))
    try Data("voice".utf8).write(to: voice)
    let unfinished = library.folder(ofTake: "20261231T100000Z-cccccccc", song: "song")
    try FileManager.default.createDirectory(at: unfinished, withIntermediateDirectories: true)
    try Data("voice".utf8).write(to: unfinished.appendingPathComponent(Library.voiceFile))

    #expect(library.takes(of: "song").map(\.id) == [late.id, early.id])
    #expect(library.takes(of: "none").isEmpty)

    library.removeIncompleteTakes(of: "song")
    #expect(!FileManager.default.fileExists(atPath: unfinished.path))
    #expect(library.takes(of: "song").count == 2)

    try library.deleteTake(early.id, of: "song")
    #expect(!FileManager.default.fileExists(atPath: library.folder(ofTake: early.id, song: "song").path))
    #expect(library.takes(of: "song").map(\.id) == [late.id])
    #expect(library.takes(of: "other").map(\.id) == [early.id])
    #expect(throws: (any Error).self) { try library.deleteTake("..", of: "song") }
    #expect(FileManager.default.fileExists(atPath: library.folder(of: "song").path))
}

@Test func twoTakesOfOneSongShowTogetherWithTheScoreOfEachNote() throws {
    let early = try take(id: "a", at: 1_000, error: 30)
    let late = try take(id: "b", at: 2_000, error: 10, semitones: -2)
    let comparison = TakeComparison(notes: notes, late, early)

    #expect(comparison.first == early.info)
    #expect(comparison.second == late.info)
    #expect(comparison.first.summary?.meanAbsCents == 30)
    #expect(comparison.second.summary?.meanAbsCents == 10)
    #expect(comparison.rows.map(\.index) == [0, 1, 3])
    #expect(comparison.rows[0].first?.meanAbsCents == 30)
    #expect(comparison.rows[0].second?.meanAbsCents == 10)
    #expect(comparison.rows[0].meanAbsChange == -20)
    #expect(comparison.rows[0].percentChange == 0)
    #expect(comparison.rows[1].first?.medianSignedCents == -30)
    #expect(comparison.rows[1].second?.medianSignedCents == -10)
    #expect(comparison.rows[2].meanAbsChange == nil)
    #expect(comparison.rows[2].percentChange == 0)
}

@Test func earlierTakeFileWithAbsentFieldsStillLoads() throws {
    let root = try temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let library = Library(root: root)
    let folder = library.folder(ofTake: "old", song: "song")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let json = #"{"date":"2026-12-01T10:00:00Z","scores":[{"medianSignedCents":4,"meanAbsCents":6,"percentInTolerance":90},null],"futureField":1}"#
    try Data(json.utf8).write(to: folder.appendingPathComponent(Library.takeFile))

    let take = try library.take("old", of: "song")
    #expect(take.id == "old")
    #expect(take.scores.count == 2)
    #expect(take.samples.isEmpty)
    #expect(take.passes.isEmpty)
    #expect(take.info.settings == PracticeSettings())
    #expect(take.info.toleranceCents == NoteScorer.defaultToleranceCents)
    #expect(take.info.delay == DeviceDelay())
    #expect(take.info.summary == nil)
    #expect(take.info.section == nil)
    #expect(take.info.audio == nil)
    #expect(take.info.timeline == TakeTimeline())
    #expect(library.voice(of: take.info, song: "song") == nil)
    #expect(library.takes(of: "song").map(\.id) == ["old"])

    let bare = library.folder(ofTake: "bare", song: "song")
    try FileManager.default.createDirectory(at: bare, withIntermediateDirectories: true)
    try Data(#"{"date":"2026-12-02T10:00:00Z"}"#.utf8).write(to: bare.appendingPathComponent(Library.takeFile))
    #expect(try library.take("bare", of: "song").scores.isEmpty)
    #expect(library.takes(of: "song").map(\.id) == ["bare", "old"])
}

@Test func voiceOfATakeLeadsTheSongByTheDeviceDelayWithoutTheLatencyOfTheUnit() {
    let timeline = TakeTimeline(rate: 0.6, voiceStart: 0.004, unitLatency: 0.02, end: 3, runs: [])
    let delay = DeviceDelay(inputLatency: 0.01, outputLatency: 0.05, offset: 0.03)
    #expect(abs(timeline.voiceLead(delay: delay) - 0.066) < 1e-12)
}

@Test func identifierOfATakeSortsByItsDate() {
    let early = TakeInfo.makeID(date: Date(timeIntervalSince1970: 1_800_000_000))
    let late = TakeInfo.makeID(date: Date(timeIntervalSince1970: 1_800_000_001))
    #expect(early.hasPrefix("20270115T080000Z-"))
    #expect(early < late)
    #expect(TakeInfo.makeID(date: Date(timeIntervalSince1970: 0)) != TakeInfo.makeID(date: Date(timeIntervalSince1970: 0)))
}
