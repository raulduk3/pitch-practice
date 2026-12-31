import Foundation
import Testing
@testable import PitchCore

private let interval = 0.01

private func samples(_ hz: [Double?]) -> [PitchSample] {
    hz.enumerated().map { index, value in
        PitchSample(time: Double(index) * interval, hz: value, confidence: value == nil ? 0 : 1)
    }
}

private func steady(_ hz: Double?, count: Int = 100) -> [PitchSample] {
    samples(Array(repeating: hz, count: count))
}

private func oneNote(
    target: [PitchSample] = steady(440),
    end: Double = 1,
    uncertain: Bool = false
) -> Analysis {
    Analysis(
        interval: interval,
        samples: target,
        notes: [Note(start: 0, end: end, hz: 440, uncertain: uncertain)]
    )
}

private func sharp(_ cents: Double, from hz: Double = 440) -> Double {
    hz * pow(2, cents / 1200)
}

@Test func sameFrequencyScores100Percent() throws {
    let score = try #require(NoteScorer.score(reference: oneNote(), live: steady(440))[0])
    #expect(score.percentInTolerance == 100)
    #expect(score.medianSignedCents == 0)
    #expect(score.meanAbsCents == 0)
}

@Test func octaveAboveReportsPlus1200CentsAndScores0Percent() throws {
    let score = try #require(NoteScorer.score(reference: oneNote(), live: steady(880))[0])
    #expect(abs(try #require(score.medianSignedCents) - 1200) < 1e-9)
    #expect(abs(try #require(score.meanAbsCents) - 1200) < 1e-9)
    #expect(score.percentInTolerance == 0)
}

@Test func correctHalfFollowedBySilenceScores50Percent() throws {
    let live = samples(Array(repeating: 440, count: 50) + Array(repeating: nil, count: 50))
    let score = try #require(NoteScorer.score(reference: oneNote(), live: live)[0])
    #expect(score.percentInTolerance == 50)
    #expect(score.medianSignedCents == 0)
}

@Test func zeroTargetDurationReturnsNoScore() {
    #expect(NoteScorer.score(reference: oneNote(end: 0), live: steady(440)) == [nil])
}

@Test func flatInputGivesNegativeMedian() throws {
    let score = try #require(NoteScorer.score(reference: oneNote(), live: steady(sharp(-40)))[0])
    #expect(abs(try #require(score.medianSignedCents) + 40) < 1e-9)
    #expect(abs(try #require(score.meanAbsCents) - 40) < 1e-9)
}

@Test func medianIsSignedAndMeanIsAbsolute() throws {
    let live = samples([sharp(-10), sharp(-10), sharp(40)])
    let reference = oneNote(target: steady(440, count: 3), end: 0.03)
    let score = try #require(NoteScorer.score(reference: reference, live: live)[0])
    #expect(abs(try #require(score.medianSignedCents) + 10) < 1e-9)
    #expect(abs(try #require(score.meanAbsCents) - 20) < 1e-9)
}

@Test func uncertainNoteHasNoScore() {
    #expect(NoteScorer.score(reference: oneNote(uncertain: true), live: steady(440)) == [nil])
}

@Test func missedTimeLowersThePercentage() throws {
    let live = samples(Array(repeating: 440, count: 75) + Array(repeating: nil, count: 25))
    let score = try #require(NoteScorer.score(reference: oneNote(), live: live)[0])
    #expect(score.percentInTolerance == 75)
}

@Test func changedToleranceChangesThePercentage() throws {
    let live = steady(sharp(30))
    let narrow = try #require(NoteScorer.score(reference: oneNote(), live: live)[0])
    let wide = try #require(NoteScorer.score(reference: oneNote(), live: live, toleranceCents: 50)[0])
    #expect(narrow.percentInTolerance == 0)
    #expect(wide.percentInTolerance == 100)
}

@Test func restInTheTargetIsNotInTheDenominator() throws {
    let target = samples(Array(repeating: 440, count: 50) + Array(repeating: nil, count: 50))
    let score = try #require(NoteScorer.score(reference: oneNote(target: target), live: steady(440))[0])
    #expect(score.percentInTolerance == 100)
}

@Test func targetWithOnlyRestsReturnsNoScore() {
    #expect(NoteScorer.score(reference: oneNote(target: steady(nil)), live: steady(440)) == [nil])
}

@Test func noValidPairsGivesNoErrorStatistics() throws {
    let score = try #require(NoteScorer.score(reference: oneNote(), live: steady(nil))[0])
    #expect(score == NoteScore(medianSignedCents: nil, meanAbsCents: nil, percentInTolerance: 0))
}

@Test func eachNoteGetsItsOwnScore() {
    let reference = Analysis(
        interval: interval,
        samples: steady(440),
        notes: [
            Note(start: 0, end: 0.5, hz: 440, uncertain: false),
            Note(start: 0.5, end: 1, hz: 440, uncertain: false),
        ]
    )
    let live = samples(Array(repeating: 440, count: 50) + Array(repeating: 880, count: 50))
    let scores = NoteScorer.score(reference: reference, live: live)
    #expect(scores.map { $0?.percentInTolerance } == [100, 0])
}
