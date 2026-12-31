import Foundation
import Testing
import PitchCore

private let interval = 0.01

private enum Sound {
    case voiced(Double)
    case silence
    case noise
    case unclear(Double)
}

private func frames(_ sounds: [Sound]) -> [YINFrame] {
    sounds.enumerated().map { index, sound in
        let time = Double(index) * interval
        switch sound {
        case .voiced(let hz): return YINFrame(time: time, hz: hz, confidence: 0.98, rms: 0.1)
        case .silence: return YINFrame(time: time, hz: 100, confidence: 0.9, rms: 0)
        case .noise: return YINFrame(time: time, hz: 500, confidence: 0.1, rms: 0.1)
        case .unclear(let hz): return YINFrame(time: time, hz: hz, confidence: 0.6, rms: 0.1)
        }
    }
}

private func steady(_ hz: Double, _ count: Int) -> [Sound] {
    Array(repeating: .voiced(hz), count: count)
}

private func cut(_ sounds: [Sound]) -> Analysis {
    LeadNotes.analysis(frames: frames(sounds), interval: interval)
}

@Test func glideStaysOneNoteAndKeepsItsCurve() {
    let curve = (0..<100).map { 220 * pow(2, Double($0) / 99) }
    let analysis = cut(curve.map { .voiced($0) })
    #expect(analysis.notes.count == 1)
    #expect(analysis.notes[0].uncertain == false)
    #expect(analysis.notes[0].start == 0)
    #expect(abs(analysis.notes[0].end - 1) < 1e-9)
    #expect(analysis.samples.map(\.hz) == curve)
    #expect(analysis.interval == interval)
}

@Test func vibratoStaysOneNote() {
    let curve = (0..<100).map { 440 * pow(2, 0.5 / 12 * sin(2 * Double.pi * 5.5 * Double($0) * interval)) }
    let analysis = cut(curve.map { .voiced($0) })
    #expect(analysis.notes.count == 1)
    #expect(abs(Cents.between(analysis.notes[0].hz, and: 440)) < 10)
}

@Test func shortOctaveJumpIsRemoved() {
    let analysis = cut(steady(220, 50) + steady(440, 4) + steady(220, 50))
    #expect(analysis.notes == [Note(start: 0, end: 1.04, hz: 220, uncertain: false)])
    #expect(analysis.samples.allSatisfy { $0.hz == 220 })
}

@Test func shortOctaveJumpAtTheStartOfANoteIsRemoved() {
    let analysis = cut(steady(110, 3) + steady(220, 50))
    #expect(analysis.notes.count == 1)
    #expect(analysis.samples.allSatisfy { $0.hz == 220 })
}

@Test func repeatedOctaveJumpsAreUncertain() {
    let analysis = cut(steady(220, 40) + steady(440, 30) + steady(220, 40))
    #expect(analysis.notes.count == 3)
    #expect(analysis.notes.allSatisfy { $0.uncertain })
    #expect(analysis.samples[50].hz == 440)
}

@Test func oneOctaveLeapOfTheMelodyIsNotUncertain() {
    let analysis = cut(steady(220, 50) + steady(440, 50))
    #expect(analysis.notes.map(\.hz) == [220, 440])
    #expect(analysis.notes.allSatisfy { !$0.uncertain })
}

@Test func soundWithUnclearPitchIsAnUncertainNoteAndNotARest() {
    let analysis = cut(steady(220, 50) + Array(repeating: .unclear(300), count: 20) + steady(220, 50))
    #expect(analysis.notes.count == 3)
    #expect(analysis.notes.map(\.uncertain) == [false, true, false])
    #expect(abs(analysis.notes[1].start - 0.5) < 1e-9)
    #expect(abs(analysis.notes[1].end - 0.7) < 1e-9)
    #expect(analysis.samples[55].hz == nil)
    #expect(analysis.samples[55].confidence == 0.6)
}

@Test(arguments: [0, 1])
func restIsNoNote(kind: Int) {
    let rest: [Sound] = Array(repeating: kind == 0 ? .silence : .noise, count: 30)
    let analysis = cut(steady(220, 50) + rest + steady(247, 50))
    #expect(analysis.notes.count == 2)
    #expect(analysis.notes.allSatisfy { !$0.uncertain })
    #expect(abs(analysis.notes[0].end - 0.5) < 1e-9)
    #expect(abs(analysis.notes[1].start - 0.8) < 1e-9)
    #expect(analysis.samples[50..<80].allSatisfy { $0.hz == nil })
}

@Test func stepOfTwoSemitonesStartsANewNote() {
    let analysis = cut(steady(220, 50) + steady(247, 50))
    #expect(analysis.notes.map(\.hz) == [220, 247])
}

@Test func veryShortNoteIsUncertain() {
    let analysis = cut(steady(220, 3) + Array(repeating: .silence, count: 20) + steady(220, 50))
    #expect(analysis.notes.map(\.uncertain) == [true, false])
}

@Test func shortDropOfTheVoiceStaysInOneNote() {
    let analysis = cut(steady(220, 30) + Array(repeating: .noise, count: 3) + steady(220, 30))
    #expect(analysis.notes.count == 1)
    #expect(analysis.samples[31].hz == nil)
}

@Test func toneGivesOneNoteThatTheScorerAccepts() {
    let analysis = LeadNotes.analysis(
        of: (0..<44_100).map { Float(0.5 * sin(2 * Double.pi * 220 * Double($0) / 44_100)) },
        sampleRate: 44_100
    )
    #expect(analysis.notes.count == 1)
    let score = NoteScorer.score(reference: analysis, live: analysis.samples)
    #expect(score.first??.percentInTolerance == 100)
}

/// A voice-like tone of 8 harmonics. `level` gives the level at each time in seconds.
private func voice(_ hz: Double, seconds: Double, level: (Double) -> Double) -> [Double] {
    let harmonics = [1.0, 0.8, 0.9, 0.5, 0.35, 0.25, 0.15, 0.1]
    return (0..<Int(seconds * 44_100)).map { index in
        let phase = 2 * Double.pi * hz * Double(index) / 44_100
        let value = harmonics.enumerated().reduce(0.0) { $0 + $1.element * sin(Double($1.offset + 1) * phase) }
        return level(Double(index) / 44_100) * value / harmonics.reduce(0, +)
    }
}

@Test func duetGivesTheLeadNotesWhereOneVoiceIsClearAndUncertainMarksWhereTwoVoicesMix() {
    let lead = 220.0
    let second = 311.13
    // Lead alone, lead with a second voice 14 dB below it, both voices 3 dB apart, then the second voice alone.
    let first = voice(lead, seconds: 4) { $0 < 3 ? 0.5 : 0 }
    let other = voice(second, seconds: 4) { $0 < 1 ? 0 : $0 < 2 ? 0.1 : $0 < 3 ? 0.35 : 0.5 }
    let analysis = LeadNotes.analysis(of: zip(first, other).map { Float($0 + $1) }, sampleRate: 44_100)

    let clear = analysis.notes.filter { !$0.uncertain }
    #expect(clear.count == 2)
    if clear.count == 2 {
        #expect(abs(Cents.between(clear[0].hz, and: lead)) < 5)
        #expect(clear[0].start < 0.05)
        #expect(abs(clear[0].end - 2) < 0.05)
        #expect(abs(Cents.between(clear[1].hz, and: second)) < 5)
        #expect(abs(clear[1].start - 3) < 0.05)
        #expect(clear[1].end > 3.95)
    }

    let unclear = analysis.notes.filter(\.uncertain)
    #expect(!unclear.isEmpty)
    #expect(unclear.allSatisfy { $0.start > 1.95 && $0.end < 3.05 })
    #expect(unclear.reduce(0) { $0 + $1.end - $1.start } > 0.9)

    let mixed = analysis.samples.filter { $0.time > 2.05 && $0.time < 2.95 }
    #expect(mixed.count > 80)
    #expect(mixed.allSatisfy { $0.hz == nil && $0.confidence >= 0.5 })
}
