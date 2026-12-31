import Foundation
import Testing
import PitchCore

private let interval = 0.01

/// The cues of a voice through `seconds` of real time. `cents` gives the error at one real time, and nil is no comparison.
private struct Run {
    var changes: [(time: Double, cue: Cue?)] = []

    init(seconds: Double, rate: Double = 1, tolerance: Double = 25, target: (Double) -> Double = { _ in 440 }, cents: (Double) -> Double?) {
        var reader = CueReader(toleranceCents: tolerance, rate: rate)
        var last: Cue?
        for slot in 0..<Int((seconds * rate / interval).rounded()) {
            let song = Double(slot) * interval
            let real = song / rate
            let hz = cents(real).map { target(real) * pow(2, $0 / 1200) }
            reader.add(ComparisonSample(time: song, hz: hz, referenceHz: target(real), level: 0.1, confidence: 0.9))
            if reader.cue != last {
                last = reader.cue
                changes.append((real, last))
            }
        }
    }

    var cues: [Cue?] { changes.map(\.cue) }
    /// The shortest time from one cue to a different cue.
    var shortestHold: Double {
        zip(changes, changes.dropFirst()).filter { $0.cue != nil && $1.cue != nil }.map { $1.time - $0.time }.min() ?? .infinity
    }
}

private func vibrato(_ center: Double, extent: Double, hz: Double = 5.5) -> (Double) -> Double? {
    { center + extent * sin(2 * .pi * hz * $0) }
}

@Test(arguments: [0.5, 1.0])
func aSteadyVoiceGivesTheDirectionToTheTarget(rate: Double) {
    #expect(Run(seconds: 2, rate: rate) { _ in -40 }.cues == [.higher])
    #expect(Run(seconds: 2, rate: rate) { _ in 40 }.cues == [.lower])
    #expect(Run(seconds: 2, rate: rate) { _ in 0 }.cues == [.good])
    #expect(Run(seconds: 2, rate: rate) { _ in -24 }.cues == [.good])
    #expect(Run(seconds: 2, rate: rate) { _ in -26 }.cues == [.higher])
    #expect(Run(seconds: 2, rate: rate, tolerance: 50) { _ in 40 }.cues == [.good])
}

@Test func aVoiceAnOctaveOffGetsTheOctaveAndItsDirection() {
    #expect(Run(seconds: 2) { _ in -1200 }.cues == [.octaveHigher])
    #expect(Run(seconds: 2) { _ in 1180 }.cues == [.octaveLower])
    #expect(Run(seconds: 2) { _ in -700 }.cues == [.higher])
    #expect(Run(seconds: 2, cents: vibrato(-1200, extent: 100)).cues == [.octaveHigher])
}

@Test(arguments: [50.0, 75, 100])
func aVibratoGivesOneCueThatDoesNotChange(extent: Double) {
    for hz in [4.0, 5.5, 7, 8] {
        for rate in [0.5, 1.0] {
            #expect(Run(seconds: 6, rate: rate, cents: vibrato(0, extent: extent, hz: hz)).cues == [.good])
            #expect(Run(seconds: 6, rate: rate, cents: vibrato(-60, extent: extent, hz: hz)).cues == [.higher])
            #expect(Run(seconds: 6, rate: rate, cents: vibrato(60, extent: extent, hz: hz)).cues == [.lower])
            // The center is at the limit of the tolerance, so the cue has two possible values, but it keeps the first.
            #expect(Run(seconds: 6, rate: rate, cents: vibrato(-25, extent: extent, hz: hz)).cues.count == 1)
        }
    }
}

@Test(arguments: [0.5, 1.0])
func aCueStaysLongEnoughToReadAtEachTempo(rate: Double) {
    // The voice goes through the target each 0.4 s, which is faster than a singer can read.
    let run = Run(seconds: 8, rate: rate) { ($0 / 0.4).truncatingRemainder(dividingBy: 2) < 1 ? -80 : 80 }
    #expect(run.changes.count > 2)
    #expect(run.shortestHold >= CueReader.holdSeconds - 0.001)
    // A slow wobble of some cents at the limit of the tolerance is no change of the voice.
    #expect(Run(seconds: 8, rate: rate, cents: vibrato(-25, extent: 4, hz: 0.7)).cues.count == 1)
}

@Test(arguments: [0.5, 1.0])
func aCorrectionShowsWhileTheSingerHoldsTheNote(rate: Double) throws {
    let run = Run(seconds: 3, rate: rate) { $0 < 1.5 ? -60 : 0 }
    #expect(run.cues == [.higher, .good])
    #expect(try #require(run.changes.first).time <= 0.4)
    let delay = try #require(run.changes.last).time - 1.5
    #expect(delay > 0)
    #expect(delay <= 0.35)
}

/// The voice goes from flat to the upper limit of the tolerance, where the vibrato is sometimes in the tolerance and sometimes sharp.
@Test func anOldCueDoesNotStayWhenTheVoiceIsAtTheOtherLimit() {
    let sharp = vibrato(25, extent: 100)
    let run = Run(seconds: 5) { $0 < 1 ? -60 : sharp($0) }
    #expect(run.cues.count == 2)
    #expect(run.cues.first == .higher)
}

@Test(arguments: [0.5, 1.0])
func theCueGoesAwayInARestAndStaysThroughAConsonant(rate: Double) throws {
    let rest = Run(seconds: 3, rate: rate) { $0 < 1 || $0 >= 2 ? 40 : nil }
    #expect(rest.cues == [.lower, nil, .lower])
    #expect(rest.changes[1].time - 1 <= 0.31)
    #expect(rest.changes[2].time >= 2.2)
    #expect(Run(seconds: 3, rate: rate) { $0 < 1 || $0 >= 1.2 ? 40 : nil }.cues == [.lower])
    #expect(Run(seconds: 1) { _ in nil }.cues.isEmpty)
}

@Test func aVoiceWithNoReferenceHasNoCue() {
    var reader = CueReader()
    for slot in 0..<200 {
        reader.add(ComparisonSample(time: Double(slot) * interval, hz: 440, referenceHz: nil, level: 0.1, confidence: 0.9))
    }
    #expect(reader.cue == nil)
}

@Test func aNewNoteGetsItsOwnCue() throws {
    // The target goes up three semitones at 1 s, and the voice stays, so a good voice becomes flat.
    let run = Run(seconds: 2, target: { $0 < 1 ? 440 : 440 * pow(2, 3.0 / 12) }) { $0 < 1 ? 0 : -300 }
    #expect(run.cues == [.good, .higher])
    #expect(try #require(run.changes.last).time - 1 <= 0.3)
}

@Test func aMoveInTheSongStartsAgainWithNoCue() {
    func sample(_ slot: Int) -> ComparisonSample {
        ComparisonSample(time: Double(slot) * interval, hz: 430, referenceHz: 440, level: 0.1, confidence: 0.9)
    }
    for next in [20, 900] {
        var reader = CueReader()
        for slot in 100..<200 { reader.add(sample(slot)) }
        #expect(reader.cue == .higher)
        reader.add(sample(next))
        #expect(reader.cue == nil)
        #expect(reader.sampleCount == 101)
    }
}

@Test func theHeightOfTheCueDoesNotFollowAVibrato() throws {
    var reader = CueReader()
    var heights: [Double] = []
    for slot in 0..<300 {
        let time = Double(slot) * interval
        reader.add(ComparisonSample(time: time, hz: 440 * pow(2, sin(2 * .pi * 5.5 * time) / 12), referenceHz: 440, level: 0.1, confidence: 0.9))
        if reader.cue != nil { heights.append(try #require(reader.semitone)) }
    }
    #expect(!heights.isEmpty)
    #expect(heights.allSatisfy { abs($0 - 69) < 0.15 })
}

/// The pitch detector reads a few samples one octave off. The voice does not change.
@Test func anErrorOfThePitchDetectorDoesNotChangeTheCue() {
    let run = Run(seconds: 5) { ($0 * 100).rounded().truncatingRemainder(dividingBy: 50) < 2 ? 1200 : 0 }
    #expect(run.cues == [.good])
}

private func phrases(_ notes: [(start: Double, end: Double, semitone: Double)], uncertain: Set<Int> = []) -> [Phrase] {
    Phrase.phrases(of: notes.enumerated().map { Note(start: $1.start, end: $1.end, hz: Semitone.hz($1.semitone), uncertain: uncertain.contains($0)) })
}

@Test func theNextNoteShowsItsStepBeforeItComes() {
    let up = phrases([(1, 3, 60), (3.1, 4, 63)])
    #expect(NextNote.at(2, in: up) == nil)
    #expect(NextNote.at(2.2, in: up) == NextNote(semitones: 3))
    #expect(NextNote.at(3.05, in: up) == NextNote(semitones: 3))
    #expect(NextNote.at(3.2, in: up) == nil)
    #expect(NextNote.at(2.5, in: phrases([(1, 3, 60), (3, 4, 55)])) == NextNote(semitones: -5))
    // The step is a real distance: 1.6 semitones is 2, and 0.4 is the same semitone.
    #expect(NextNote.at(2.5, in: phrases([(1, 3, 60), (3, 4, 61.6)])) == NextNote(semitones: 2))
    #expect(NextNote.at(3.5, in: phrases([(1, 3, 60), (4, 5, 60.4)])) == NextNote(semitones: 0))
}

@Test func inAStopTheStepIsFromTheLastNote() {
    let song = phrases([(1, 2, 60), (8, 9, 67)])
    #expect(NextNote.at(5, in: song) == nil)
    #expect(NextNote.at(7.5, in: song) == NextNote(semitones: 7))
    // Before the first note there is no note to start from, and after the last note no note comes.
    #expect(NextNote.at(0.5, in: song) == nil)
    #expect(NextNote.at(8.5, in: song) == nil)
}

@Test func anUncertainNoteGivesNoStep() {
    let song = phrases([(1, 2, 60), (2.1, 3, 72), (3.1, 4, 62)], uncertain: [1])
    #expect(NextNote.at(1.8, in: song) == nil)
    #expect(NextNote.at(2.8, in: song) == NextNote(semitones: 2))
}

@Test(arguments: [0.5, 1.0])
func eachStepShowsLongEnoughToRead(rate: Double) throws {
    // Notes of 0.2 s of real time, then notes of 0.7 s.
    var notes: [(start: Double, end: Double, semitone: Double)] = []
    var time = 0.0
    for index in 0..<20 {
        let length = index < 10 ? 0.2 : 0.7
        notes.append((time * rate, (time + length) * rate, 60 + [0, 2, 7, 1][index % 4]))
        time += length
    }
    let song = phrases(notes)
    var shown: [(value: NextNote?, start: Double)] = []
    for slot in 0..<Int(time * 100) {
        let next = NextNote.at(Double(slot) / 100 * rate, in: song, rate: rate)
        if shown.last?.value != next { shown.append((next, Double(slot) / 100)) }
    }
    // The ten short notes give no step, and each long note but the last gives one.
    #expect(try #require(shown.first).start >= 2)
    #expect(shown.compactMap(\.value).count == 9)
    for (first, second) in zip(shown, shown.dropFirst()) where first.value != nil {
        #expect(second.start - first.start >= NextNote.readSeconds - 0.011)
    }
}

@Test func theLeadIsInRealTime() {
    let song = phrases([(1, 3, 60), (3, 4, 63)])
    #expect(NextNote.at(2.4, in: song, rate: 0.5) == nil)
    #expect(NextNote.at(2.6, in: song, rate: 0.5) == NextNote(semitones: 3))
}

@Test func aNoteAfterTheEndOfARepeatedSectionIsNotNext() {
    let song = phrases([(1, 3, 60), (3, 4, 63)])
    #expect(NextNote.at(2.5, in: song, end: 3) == nil)
    #expect(NextNote.at(2.5, in: song, end: 3.5) == NextNote(semitones: 3))
}

@Test func aTranspositionKeepsTheStep() {
    let analysis = Analysis(interval: interval, samples: [], notes: [
        Note(start: 1, end: 3, hz: Semitone.hz(60), uncertain: false), Note(start: 3, end: 4, hz: Semitone.hz(64), uncertain: false),
    ])
    for semitones in [-5.0, 0, 7] {
        #expect(NextNote.at(2.5, in: Phrase.phrases(of: analysis.transposed(semitones: semitones).notes)) == NextNote(semitones: 4))
    }
}

@Test func theTargetIsTheNoteAtTheTimeOrTheNextOne() throws {
    let song = phrases([(1, 2, 60), (2, 3, 63.4), (8, 9, 67)])
    func start(_ time: Double) -> Double? { JoinedNote.target(at: time, in: song)?.start }
    #expect(start(0) == 1)
    #expect(start(1) == 1)
    #expect(start(1.99) == 1)
    #expect(start(2) == 2)
    #expect(start(5) == 8)
    #expect(start(8.9) == 8)
    #expect(start(9) == nil)
    // The pitch is the pitch of the original voice, not the nearest semitone.
    #expect(abs(try #require(JoinedNote.target(at: 2, in: song)).semitone - 63.4) < 1e-9)
    #expect(JoinedNote.target(at: 0, in: []) == nil)
}

@Test func anUncertainNoteIsNotATarget() {
    let song = phrases([(1, 2, 60), (2.1, 3, 72), (3.1, 4, 62), (4.1, 5, 70)], uncertain: [1, 3])
    #expect(JoinedNote.target(at: 2.5, in: song)?.start == 3.1)
    #expect(JoinedNote.target(at: 4.5, in: song) == nil)
}
