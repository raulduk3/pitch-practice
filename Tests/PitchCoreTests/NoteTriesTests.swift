import Foundation
import Testing
import PitchCore

private let interval = 0.01
private let targetHz = 220.0

/// Two notes of 1 s, with a rest between them.
private let notes = [
    Note(start: 1, end: 2, hz: targetHz, uncertain: false),
    Note(start: 2.5, end: 3.5, hz: targetHz, uncertain: false),
]

private let reference = Analysis(
    interval: interval,
    samples: (0..<400).map { slot in
        let time = Double(slot) * interval
        return PitchSample(time: time, hz: notes.contains { $0.start <= time && time < $0.end } ? targetHz : nil, confidence: 1)
    },
    notes: notes
)

/// One play of the song with no move. The voice is off by `cents`, or it is silent.
private func play(from start: Double, to end: Double, cents: Double?, level: Double = 0.1) -> [ComparisonSample] {
    (Int((start / interval).rounded())..<Int((end / interval).rounded())).map { slot in
        ComparisonSample(
            time: Double(slot) * interval,
            hz: cents.map { targetHz * pow(2, $0 / 1200) },
            referenceHz: targetHz,
            level: level,
            confidence: 0.9
        )
    }
}

private func scores(_ samples: [ComparisonSample]) -> [NoteScore?] {
    NoteScorer.score(reference: reference, live: samples.map(\.pitchSample))
}

private func quality(_ samples: [ComparisonSample]) -> [NoteQuality?] {
    NoteQuality.ofNotes(notes, samples: samples)
}

@Test func noteThatIsSungTwoTimesHasTheScoreAndTheQualityOfTheLastTry() throws {
    // The second try has a voice in its first half only. The good second half of the first try does not fill it.
    let samples = play(from: 0.5, to: 3.6, cents: 0)
        + play(from: 0.9, to: 1.5, cents: 40, level: 0.2)
        + play(from: 1.5, to: 2.2, cents: nil, level: 0.001)
    let first = try #require(scores(samples)[0])
    #expect(abs(try #require(first.medianSignedCents) - 40) < 1e-6)
    #expect(first.percentInTolerance == 0)
    #expect(scores(samples)[1]?.percentInTolerance == 100)

    let values = quality(samples)
    #expect(abs(try #require(values[0]).voicedSeconds - 0.5) < 1e-9)
    #expect(abs(try #require(values[0]).levelDBFS + 13.98) < 0.01)
    #expect(abs(try #require(values[1]).voicedSeconds - 1) < 1e-9)
}

@Test func moveBackWithNoVoiceKeepsTheScoreOfTheTryBefore() throws {
    let sung = play(from: 0.5, to: 3.6, cents: 10)
    var listened = play(from: 0.5, to: 3.6, cents: nil, level: 0.001)
    #expect(scores(sung + listened) == scores(sung))
    #expect(quality(sung + listened) == quality(sung))

    // A sound of 50 ms is not a voice in a note of 1 s.
    for index in 80..<85 { listened[index] = play(from: listened[index].time, to: listened[index].time + interval, cents: 300)[0] }
    #expect(scores(sung + listened) == scores(sung))
    #expect(quality(sung + listened) == quality(sung))
}

@Test func tryOfAPartOfANoteCountsOnlyWhenTheNoteHasNoFullTry() throws {
    let full = play(from: 0.5, to: 2.2, cents: 0)
    let entered = play(from: 1.5, to: 2.2, cents: 60)
    let left = play(from: 0.9, to: 1.4, cents: 60)
    #expect(scores(full + entered) == scores(full))
    #expect(scores(full + left) == scores(full))
    #expect(quality(full + left) == quality(full))

    // With no full try, the last part with a voice counts. The time that it does not hold is missed.
    let parts = try #require(scores(play(from: 0.9, to: 1.3, cents: 60) + play(from: 1.5, to: 2.2, cents: 0))[0])
    #expect(parts.percentInTolerance == 50)
    #expect(parts.medianSignedCents == 0)
}

@Test func pauseInANoteStartsNoNewTry() throws {
    let samples = play(from: 0.5, to: 1.4, cents: 0) + play(from: 1.45, to: 2.2, cents: 0)
    #expect(try #require(scores(samples)[0]).percentInTolerance == 95)
}

@Test func voiceCurveHasTheLastTryOfEachNoteInTheSequenceOfTime() throws {
    let samples = play(from: 0.5, to: 3.6, cents: 10)
        + play(from: 0.9, to: 2.3, cents: 40)
        + play(from: 2.4, to: 3.0, cents: 70)
    let curve = samples.lastTries(of: notes, interval: interval)
    let times = curve.map(\.time)
    #expect(times == times.sorted())
    #expect(Set(times).count == times.count)
    #expect(curve.filter { $0.time > 0.995 && $0.time < 1.995 }.allSatisfy { abs(($0.cents ?? 0) - 40) < 1e-6 })
    // The last play left the second note in its middle, so the first try of it stays.
    #expect(curve.filter { $0.time > 2.495 && $0.time < 3.495 }.allSatisfy { abs(($0.cents ?? 0) - 10) < 1e-6 })
    #expect(curve.count == 310)
}

@Test func lastPlayStartsAtTheLastMoveBack() {
    let before = play(from: 0.5, to: 2, cents: 0)
    let after = play(from: 1.2, to: 1.6, cents: 0) + play(from: 2.4, to: 2.6, cents: 0)
    #expect(Array((before + after).lastPlay) == after)
    #expect(Array(before.lastPlay) == before)
    #expect([ComparisonSample]().lastPlay.isEmpty)

    var pass = play(from: 2.6, to: 3, cents: 0)
    for index in pass.indices { pass[index].pass = 1 }
    #expect(Array((after + pass).lastPlay) == pass)
}
