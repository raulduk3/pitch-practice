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
