import Foundation

/// One bar of the note display: one note of the analysis, or more pieces of one pitch.
public struct JoinedNote: Sendable, Equatable {
    public var start: Double
    public var end: Double
    public var hz: Double
    /// The original pitch is not clear. The note has no score.
    public var uncertain: Bool
    /// The positions of the pieces in the notes of the analysis, from 0.
    public var sources: [Int]

    public var semitone: Double { Semitone.of(hz: hz) }
}

/// The notes that the original singer sings with no stop.
public struct Phrase: Sendable, Equatable {
    /// One note or more, in the sequence of time.
    public var notes: [JoinedNote]

    public var start: Double { notes[0].start }
    public var end: Double { notes[notes.count - 1].end }
}

extension Phrase {
    /// The error of a sum of times or pitches is smaller than this value, so a gap at the limit is a stop.
    private static let precision = 1e-6

    /// The phrases of a song, in the sequence of time.
    /// A short uncertain note is in no phrase, but it is sound, so it does not make a stop.
    public static func phrases(of notes: [Note], rules: NoteDisplayRules = NoteDisplayRules()) -> [Phrase] {
        var phrases: [Phrase] = []
        var soundEnd = -Double.infinity
        for (index, note) in notes.enumerated() {
            let isStop = !isShort(from: soundEnd, to: note.start, rules: rules)
            soundEnd = max(soundEnd, note.end)
            if isStop { phrases.append(Phrase(notes: [])) }
            guard NoteDisplay.isShown(note, rules: rules) else { continue }
            phrases[phrases.count - 1].add(note, at: index, of: notes, rules: rules)
        }
        return phrases.filter { !$0.notes.isEmpty }
    }

    private static func isShort(from end: Double, to start: Double, rules: NoteDisplayRules) -> Bool {
        start - end < rules.phraseGapSeconds - precision
    }

    private mutating func add(_ note: Note, at index: Int, of all: [Note], rules: NoteDisplayRules) {
        guard var bar = notes.last,
              bar.uncertain == note.uncertain,
              Self.isShort(from: bar.end, to: note.start, rules: rules),
              abs(Cents.between(note.hz, and: bar.hz)) <= rules.joinCents + Self.precision
        else {
            notes.append(JoinedNote(start: note.start, end: note.end, hz: note.hz, uncertain: note.uncertain, sources: [index]))
            return
        }
        bar.end = max(bar.end, note.end)
        bar.sources.append(index)
        bar.hz = Self.meanPitch(of: bar.sources.map { all[$0] })
        notes[notes.count - 1] = bar
    }

    /// The mean on the semitone scale. A longer piece has more weight, so a short piece at a consonant moves it little.
    private static func meanPitch(of pieces: [Note]) -> Double {
        let time = pieces.reduce(0) { $0 + $1.end - $1.start }
        guard time > 0 else { return pieces[0].hz }
        return Semitone.hz(pieces.reduce(0) { $0 + Semitone.of(hz: $1.hz) * ($1.end - $1.start) } / time)
    }
}
