import Foundation
import Testing
import PitchCore

private let interval = 0.01

/// Three notes of 1 s each, from 1 s to 4 s of song time.
private let reference = Analysis(
    interval: interval,
    samples: (0..<500).map { PitchSample(time: Double($0) * interval, hz: (100..<400).contains($0) ? hz(at: $0) : nil, confidence: 1) },
    notes: [
        Note(start: 1, end: 2, hz: 220, uncertain: false),
        Note(start: 2, end: 3, hz: 330, uncertain: false),
        Note(start: 3, end: 4, hz: 440, uncertain: false),
    ]
)

private func hz(at slot: Int) -> Double {
    [220.0, 330.0, 440.0][slot / 100 - 1]
}

/// The pitch frames of a voice that sings the song from `start` to `end`, sharp by `cents`. `clock` is the time of the first frame.
private func voice(from start: Double, to end: Double, cents: Double, clock: Double) -> [YINFrame] {
    let first = Int((start / interval).rounded())
    let last = Int((end / interval).rounded())
    return (first..<last).map { slot in
        YINFrame(
            time: clock + Double(slot - first) * interval,
            hz: hz(at: slot) * pow(2, cents / 1200),
            confidence: 0.95,
            rms: 0.1
        )
    }
}

@Test func sectionBelowTheMinimumLengthIsRefused() throws {
    #expect(throws: SongSectionError.tooShort) { try SongSection(start: 2, end: 2.9) }
    #expect(throws: SongSectionError.tooShort) { try SongSection(start: 3, end: 2) }
    #expect(throws: SongSectionError.outsideSong) { try SongSection(start: -0.5, end: 2) }
    #expect(throws: SongSectionError.outsideSong) { try SongSection(start: 9.5, end: 10.5, songDuration: 10) }
    #expect(throws: SongSectionError.outsideSong) { try SongSection(start: .nan, end: 3) }

    let section = try SongSection(start: 1.3, end: 2.3, songDuration: 10)
    #expect(section.duration >= SongSection.minimumSeconds - 1e-9)
    #expect(SongSection.minimumSeconds == 1)

    let data = try JSONEncoder().encode(section)
    #expect(try JSONDecoder().decode(SongSection.self, from: data) == section)
    #expect(throws: SongSectionError.tooShort) {
        try JSONDecoder().decode(SongSection.self, from: Data(#"{"start":1,"end":1.2}"#.utf8))
    }
}

@Test func notesOfASectionAreCutToTheSection() throws {
    let (part, indices) = reference.cut(to: try SongSection(start: 1.5, end: 3))
    #expect(indices == [0, 1])
    #expect(part.notes == [
        Note(start: 1.5, end: 2, hz: 220, uncertain: false),
        Note(start: 2, end: 3, hz: 330, uncertain: false),
    ])
}

/// The clock continues through each wrap. The section from 1 s to 3 s starts at clock time 10 and repeats each 2 s.
private func loopPosition(_ section: SongSection) -> (Double) -> SongPosition? {
    { clock in
        guard clock >= 10 else { return nil }
        let lap = Int((clock - 10) / section.duration)
        return SongPosition(
            time: section.start + (clock - 10) - Double(lap) * section.duration,
            run: lap,
            pass: SongPass(id: 40 + lap, section: section)
        )
    }
}

@Test func eachPassOfASectionHasItsOwnScores() throws {
    let section = try SongSection(start: 1, end: 3)
    var session = PracticeSession(reference: reference)
    session.start()
    let frames = voice(from: 1, to: 3, cents: 0, clock: 10)
        + voice(from: 1, to: 3, cents: 60, clock: 12)
        + voice(from: 1, to: 2, cents: -40, clock: 14)
    session.add(frames, position: loopPosition(section))

    let result = session.result
    #expect(result.passes.map(\.number) == [1, 2, 3])
    #expect(result.passes.map(\.isComplete) == [true, true, false])
    #expect(result.passes.map(\.section) == [section, section, section])
    #expect(result.passes.map { $0.notes.map(\.index) } == [[0, 1], [0, 1], [0, 1]])

    for note in result.passes[0].notes {
        let score = try #require(note.score)
        let median = try #require(score.medianSignedCents)
        let within = try #require(score.percentInTolerance)
        #expect(abs(median) < 1e-6)
        #expect(within > 97)
    }
    for note in result.passes[1].notes {
        let score = try #require(note.score)
        let median = try #require(score.medianSignedCents)
        #expect(abs(median - 60) < 1e-6)
        #expect(score.percentInTolerance == 0)
    }
    let third = result.passes[2].notes.map(\.score)
    let flat = try #require(third[0]?.medianSignedCents)
    #expect(abs(flat + 40) < 1e-6)
    #expect(third[1] == nil)

    // One song time has one sample for each pass, and the number of the pass tells them apart.
    let atOneTime = result.samples.filter { abs($0.time - 1.5) < 1e-9 }
    #expect(atOneTime.map(\.pass) == [1, 2, 3])
    #expect(Set(result.samples.compactMap(\.pass)) == [1, 2, 3])
    #expect(session.passCount == 3)

    let decoded = try JSONDecoder().decode(PracticeResult.self, from: JSONEncoder().encode(result))
    #expect(decoded == result)
}

@Test func voiceThatArrivesAfterTheWrapBelongsToThePassBeforeTheWrap() throws {
    let section = try SongSection(start: 1, end: 3)
    var session = PracticeSession(reference: reference, delay: DeviceDelay(inputLatency: 0.1, outputLatency: 0.2))
    session.start()
    // The microphone gives each voice 0.3 s after the output sounded its song time.
    let frames = voice(from: 1, to: 3, cents: 0, clock: 10.3) + voice(from: 1, to: 3, cents: 60, clock: 12.3)
    session.add(frames, position: loopPosition(section))

    let passes = session.sectionPasses()
    #expect(passes.count == 2)
    for (pass, cents) in zip(passes, [0.0, 60.0]) {
        #expect(pass.isComplete)
        for note in pass.notes {
            let score = try #require(note.score)
            let median = try #require(score.medianSignedCents)
            let mean = try #require(score.meanAbsCents)
            #expect(abs(median - cents) < 1e-6)
            #expect(abs(mean - cents) < 1e-6)
        }
    }
    let within = try #require(passes[0].notes[1].score?.percentInTolerance)
    #expect(within > 97)
}

@Test func placeWhereTheSongDidNotPlayGivesNoSample() throws {
    var session = PracticeSession(reference: reference)
    session.start()
    session.add(voice(from: 1, to: 2, cents: 0, clock: 5), position: loopPosition(try SongSection(start: 1, end: 3)))
    #expect(session.samples.isEmpty)
    #expect(session.sectionPasses().isEmpty)
}

@Test func sessionWithNoSectionHasNoPassAndAnOldResultStillDecodes() throws {
    var session = PracticeSession(reference: reference)
    session.start()
    session.add(voice(from: 1, to: 4, cents: 10, clock: 1))
    #expect(session.result.passes.isEmpty)
    #expect(session.samples.allSatisfy { $0.pass == nil })
    #expect(session.samples.count > 290)

    let old = #"{"samples":[{"time":1,"hz":220,"referenceHz":220,"cents":0,"level":0.1,"confidence":0.9}],"scores":[null],"toleranceCents":25}"#
    let result = try JSONDecoder().decode(PracticeResult.self, from: Data(old.utf8))
    #expect(result.passes.isEmpty)
    #expect(result.settings == PracticeSettings())
    #expect(result.samples[0].pass == nil)
}

@Test func summaryWeighsEachNoteByItsDuration() throws {
    let notes = [
        Note(start: 0, end: 3, hz: 220, uncertain: false),
        Note(start: 3, end: 4, hz: 330, uncertain: false),
        Note(start: 4, end: 6, hz: 440, uncertain: false),
        Note(start: 6, end: 9, hz: 440, uncertain: true),
    ]
    let scores: [NoteScore?] = [
        NoteScore(medianSignedCents: 10, meanAbsCents: 12, percentInTolerance: 100),
        NoteScore(medianSignedCents: -30, meanAbsCents: 40, percentInTolerance: 20),
        NoteScore(medianSignedCents: nil, meanAbsCents: nil, percentInTolerance: 0),
        nil,
    ]
    let summary = ScoreSummary(notes: notes, scores: scores)
    #expect(summary.scoredNotes == 3)
    #expect(summary.meanAbsCents == 19)
    #expect(summary.meanSignedCents == 0)
    let within = try #require(summary.percentInTolerance)
    #expect(abs(within - 320.0 / 6) < 1e-9)

    let empty = ScoreSummary(notes: notes, scores: [nil, nil, nil, nil])
    #expect(empty == ScoreSummary(meanAbsCents: nil, meanSignedCents: nil, percentInTolerance: nil, scoredNotes: 0))
}

@Test func aNoteThatDidNotPlayInAPassHasNoScoreAndThePassIsNotComplete() throws {
    let section = try SongSection(start: 1, end: 4)
    var session = PracticeSession(reference: reference)
    session.start()
    let silence = voice(from: 2, to: 3, cents: 0, clock: 17).map { YINFrame(time: $0.time, hz: 0, confidence: 0, rms: 0) }
    // Pass 1 starts at the third note. Pass 2 goes forward from the first note to the third one. Pass 3 plays each note.
    session.add(
        voice(from: 3, to: 4, cents: 0, clock: 12)
            + voice(from: 1, to: 2, cents: 0, clock: 13) + voice(from: 3, to: 4, cents: 0, clock: 15)
            + voice(from: 1, to: 2, cents: 0, clock: 16) + silence + voice(from: 3, to: 4, cents: 0, clock: 18),
        position: loopPosition(section)
    )

    let passes = session.result.passes
    #expect(passes.map(\.isComplete) == [false, false, true])
    let played = passes.map { $0.notes.map { $0.score != nil } }
    #expect(played == [[false, false, true], [true, false, true], [true, true, true]])
    #expect(passes.map(\.summary.scoredNotes) == [1, 2, 3])
    let within = try passes.map { try #require($0.summary.percentInTolerance) }
    #expect(within[0] > 95)
    #expect(within[1] > 95)
    // The second note played with no voice, so it counts.
    #expect(passes[2].notes[1].score?.percentInTolerance == 0)
    #expect(abs(within[2] - 66) < 2)
}
