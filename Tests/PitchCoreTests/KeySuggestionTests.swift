import Foundation
import Testing
import PitchCore

/// Notes in sequence with no rest. Each entry is a semitone number and a duration in seconds.
private func song(_ notes: [(semitone: Int, seconds: Double)], uncertain: [Int] = []) -> Analysis {
    var time = 0.0
    let notes = notes.map { entry in
        defer { time += entry.seconds }
        return Note(
            start: time,
            end: time + entry.seconds,
            hz: Semitone.hz(Double(entry.semitone) + 0.2),
            uncertain: uncertain.contains(entry.semitone)
        )
    }
    return Analysis(interval: 0.01, samples: [], notes: notes)
}

private func singer(_ lowest: Int, _ highest: Int) throws -> VocalRange {
    try #require(VocalRange(lowHz: Semitone.hz(Double(lowest)), highHz: Semitone.hz(Double(highest)), date: Date(timeIntervalSince1970: 0)))
}

private let scale = [60, 62, 64, 65, 67].map { (semitone: $0, seconds: 4.0) }

@Test func songRangeIsTheRangeOfTheNotesWithAClearPitch() throws {
    let range = try #require(SongRange(analysis: song(scale + [(semitone: 76, seconds: 4)], uncertain: [76])))
    #expect(range.lowest == 60)
    #expect(range.highest == 67)
    #expect(range.seconds == [4, 0, 4, 0, 4, 4, 0, 4])
    #expect(range.noteTime == 20)
    #expect(SongRange(analysis: song([(semitone: 76, seconds: 4)], uncertain: [76])) == nil)
    #expect(SongRange(analysis: song([])) == nil)
}

@Test func fewShortOutlierNotesDoNotCountForTheSongRange() throws {
    let outliers = [(semitone: 79, seconds: 0.1), (semitone: 81, seconds: 0.1), (semitone: 40, seconds: 0.15)]
    let range = try #require(SongRange(analysis: song(scale + outliers)))
    #expect(range.lowest == 60)
    #expect(range.highest == 67)
    #expect(range.noteTime == 20)

    let withALongHighNote = try #require(SongRange(analysis: song(scale + [(semitone: 72, seconds: 0.5)])))
    #expect(withALongHighNote.highest == 72)

    let suggestion = KeySuggestion(song: range, singer: try singer(45, 67))
    #expect(suggestion == .fits)
}

@Test func songAboveTheRangeGetsTheSmallestTranspositionThatPutsEachNoteInTheRange() throws {
    let range = try #require(SongRange(analysis: song(scale)))
    let voice = try singer(45, 64)
    let suggestion = KeySuggestion(song: range, singer: voice)
    #expect(suggestion == .transpose(semitones: -3))

    func fits(_ semitones: Int) -> Bool {
        scale.allSatisfy { (voice.lowest...voice.highest).contains($0.semitone + semitones) }
    }
    #expect(fits(suggestion.semitones))
    #expect(Transposition.range.filter(fits).map(abs).min() == 3)
    #expect(Transposition.range.contains(suggestion.semitones))

    #expect(KeySuggestion(song: range, singer: try singer(69, 88)) == .transpose(semitones: 9))
}

@Test func songThatFitsGetsZero() throws {
    let range = try #require(SongRange(analysis: song(scale)))
    let suggestion = KeySuggestion(song: range, singer: try singer(60, 67))
    #expect(suggestion == .fits)
    #expect(suggestion.semitones == 0)
}

@Test func songWiderThanTheRangeGetsTheTranspositionWithTheLeastNoteTimeOutside() throws {
    let wide = [(semitone: 48, seconds: 10.0), (semitone: 60, seconds: 10.0), (semitone: 66, seconds: 3.0), (semitone: 72, seconds: 1.0)]
    let range = try #require(SongRange(analysis: song(wide)))
    let voice = try singer(45, 64)

    func outside(_ semitones: Int) -> Double {
        wide.filter { !(voice.lowest...voice.highest).contains($0.semitone + semitones) }.map(\.seconds).reduce(0, +)
    }
    #expect(Transposition.range.map(outside).min() == 1)
    #expect(Transposition.range.filter { outside($0) == 1 } == [-3, -2])

    let suggestion = KeySuggestion(song: range, singer: voice)
    #expect(suggestion == .partial(semitones: -3, outside: OutsideTime(below: 0, above: 1, noteTime: 24)))

    let low = [(semitone: 40, seconds: 1.0), (semitone: 50, seconds: 10.0), (semitone: 64, seconds: 10.0)]
    let lowRange = try #require(SongRange(analysis: song(low)))
    #expect(KeySuggestion(song: lowRange, singer: voice) == .partial(semitones: 0, outside: OutsideTime(below: 1, above: 0, noteTime: 21)))
}

@Test func songFarFromTheRangeGetsTheLimitOfTheTranspositionOnItsSide() throws {
    let range = try #require(SongRange(analysis: song([(semitone: 84, seconds: 5), (semitone: 90, seconds: 5)])))
    let suggestion = KeySuggestion(song: range, singer: try singer(45, 64))
    #expect(suggestion == .partial(semitones: -12, outside: OutsideTime(below: 0, above: 10, noteTime: 10)))
}
