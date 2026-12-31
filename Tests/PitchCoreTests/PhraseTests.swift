import Foundation
import Testing
import PitchCore

private let rules = NoteDisplayRules()

private func note(_ start: Double, _ end: Double, cents: Double = 0, uncertain: Bool = false) -> Note {
    Note(start: start, end: end, hz: 440 * pow(2, cents / 1200), uncertain: uncertain)
}

private func sources(_ notes: [Note]) -> [[[Int]]] {
    Phrase.phrases(of: notes).map { $0.notes.map(\.sources) }
}

@Test func twoPiecesOfOnePitchWithAShortGapGiveOneBar() throws {
    let phrases = Phrase.phrases(of: [note(1, 1.5), note(1.6, 2, cents: 60)])

    #expect(phrases.map { $0.notes.map(\.sources) } == [[[0, 1]]])
    let bar = try #require(phrases.first?.notes.first)
    #expect(bar.start == 1)
    #expect(bar.end == 2)
    #expect(!bar.uncertain)
}

@Test func aStopAtTheLimitStartsANewPhrase() {
    let limit = rules.phraseGapSeconds
    for start in [0.0, 1.0, 7.3, 61.7, 183.1] {
        let end = start + 0.5
        #expect(sources([note(start, end), note(end + limit - 0.01, end + 2)]) == [[[0, 1]]])
        #expect(sources([note(start, end), note(end + limit, end + 2)]) == [[[0]], [[1]]])
        #expect(sources([note(start, end), note(end + limit + 0.01, end + 2)]) == [[[0]], [[1]]])
    }
    let phrases = Phrase.phrases(of: [note(1, 1.5), note(1.5, 2, cents: 200), note(3, 4)])
    #expect(phrases.map(\.start) == [1, 3])
    #expect(phrases.map(\.end) == [2, 4])
}

@Test func twoPitchesWithAShortGapAreTwoNotesOfOnePhrase() {
    #expect(sources([note(1, 1.5), note(1.6, 2, cents: 61)]) == [[[0], [1]]])
    #expect(sources([note(1, 1.5), note(1.5, 2, cents: -100)]) == [[[0], [1]]])
}

@Test func theBarHasThePitchOfItsPiecesByTheirLength() throws {
    let bar = try #require(Phrase.phrases(of: [note(1, 1.3), note(1.4, 1.5, cents: 40)]).first?.notes.first)
    #expect(abs(Cents.between(bar.hz, and: 440) - 10) < 1e-6)
}

@Test func aSlowDriftThroughSmallPiecesIsNotOneBar() {
    let drift = (0..<5).map { note(Double($0) * 0.2, Double($0) * 0.2 + 0.15, cents: Double($0) * 50) }
    #expect(sources(drift) == [[[0, 1], [2, 3], [4]]])
}

@Test func anUncertainNoteDoesNotMergeIntoACertainNote() {
    let phrases = Phrase.phrases(of: [note(1, 1.5), note(1.5, 2, uncertain: true), note(2.1, 3)])

    #expect(phrases.map { $0.notes.map(\.sources) } == [[[0], [1], [2]]])
    #expect(phrases[0].notes.map(\.uncertain) == [false, true, false])
}

@Test func aShortUncertainNoteIsNotShownAndIsNoStop() {
    let hidden = note(1.6, 1.75, cents: 700, uncertain: true)
    #expect(sources([note(1, 1.5), hidden, note(1.79, 3)]) == [[[0, 2]]])
    // The sound continues, but 0.45 s with no clear pitch is too long for one bar.
    #expect(sources([note(1, 1.5), hidden, note(1.95, 3)]) == [[[0], [2]]])
    #expect(sources([note(1, 1.5), hidden, note(2.1, 3)]) == [[[0]], [[2]]])
    #expect(sources([hidden]).isEmpty)
    #expect(sources([]).isEmpty)
}

@Test func aTranspositionKeepsThePhrases() {
    let notes = [note(1, 1.5), note(1.6, 2, cents: 60), note(2.1, 2.5, cents: 200), note(3, 4)]
    let expected = sources(notes)
    for semitones in Transposition.range {
        let moved = Analysis(interval: 0.01, samples: [], notes: notes).transposed(semitones: Double(semitones))
        #expect(sources(moved.notes) == expected)
    }
}

@Test func theScoresUseTheNotesOfTheAnalysisAndNotTheBars() {
    let notes = [note(0, 0.5), note(0.6, 1)]
    let reference = (0..<100).map { index in
        PitchSample(time: Double(index) * 0.01, hz: (50..<60).contains(index) ? nil : 440, confidence: 1)
    }
    let live = (0..<100).map { index in
        PitchSample(time: Double(index) * 0.01, hz: index < 60 ? 440 : 880, confidence: 1)
    }
    let scores = NoteScorer.score(reference: Analysis(interval: 0.01, samples: reference, notes: notes), live: live)

    #expect(sources(notes) == [[[0, 1]]])
    #expect(scores.map { $0?.percentInTolerance } == [100, 0])
}

@Test func aStepBackGoesToTheStartOfThePhraseAndThenToThePhraseBefore() {
    let phrases = Phrase.phrases(of: [note(2, 5), note(6, 9), note(9.5, 9.9), note(10.3, 10.6)])
    #expect(phrases.count == 4)
    #expect(Phrase.stepBack(from: 8, in: phrases) == 6)
    #expect(Phrase.stepBack(from: 6.9, in: phrases) == 2)
    #expect(Phrase.stepBack(from: 6, in: phrases) == 2)
    // The place can be some samples before the start that it was set to.
    #expect(Phrase.stepBack(from: 5.99999, in: phrases) == 2)
    #expect(Phrase.stepBack(from: 10.3, in: phrases) == 9.5)
    #expect(Phrase.stepBack(from: 5.6, in: phrases) == 2)
    #expect(Phrase.stepBack(from: 2.5, in: phrases) == 0)
    #expect(Phrase.stepBack(from: 1, in: phrases) == 0)
    #expect(Phrase.stepBack(from: 3, in: []) == 0)
}

@Test func aStepForwardGoesToTheStartOfTheNextPhrase() {
    let phrases = Phrase.phrases(of: [note(2, 5), note(6, 9)])
    #expect(Phrase.stepForward(from: 0, in: phrases) == 2)
    #expect(Phrase.stepForward(from: 1.99999, in: phrases) == 6)
    #expect(Phrase.stepForward(from: 4, in: phrases) == 6)
    #expect(Phrase.stepForward(from: 6, in: phrases) == nil)
    #expect(Phrase.stepForward(from: 0, in: []) == nil)
}
