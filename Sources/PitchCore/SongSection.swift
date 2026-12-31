import Foundation

public enum SongSectionError: Error, Equatable, Sendable {
    case tooShort
    case outsideSong
}

/// A part of a song between two song times, which the singer repeats.
public struct SongSection: Codable, Sendable, Equatable {
    /// The playback keeps the last two runs of the song stream to find the song time of a late voice.
    /// A section must be longer than the largest device delay, so that the voice of one pass arrives before the pass after it ends.
    public static let minimumSeconds = 1.0

    public let start: Double
    public let end: Double

    public init(start: Double, end: Double, songDuration: Double = .infinity) throws(SongSectionError) {
        guard start.isFinite, end.isFinite, start >= 0, end <= songDuration else { throw .outsideSong }
        // 2.3 - 1.3 is below 1 in binary floating point.
        guard end - start >= Self.minimumSeconds - 1e-9 else { throw .tooShort }
        self.start = start
        self.end = end
    }

    private enum CodingKeys: String, CodingKey {
        case start
        case end
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(start: try values.decode(Double.self, forKey: .start), end: try values.decode(Double.self, forKey: .end))
    }

    public var duration: Double { end - start }
}

/// One play of a section from its start. `id` is the same for each place in one pass and differs between passes.
public struct SongPass: Sendable, Equatable {
    public var id: Int
    public var section: SongSection

    public init(id: Int, section: SongSection) {
        self.id = id
        self.section = section
    }
}

/// The place in the song that the output sounded at one time of the playback clock.
public struct SongPosition: Sendable, Equatable {
    /// Song time in seconds.
    public var time: Double
    /// The song time is continuous between two places with the same value.
    public var run: Int
    /// Nil outside a repeated section.
    public var pass: SongPass?

    public init(time: Double, run: Int = 0, pass: SongPass? = nil) {
        self.time = time
        self.run = run
        self.pass = pass
    }
}

/// The score of the part of one note that is inside a section, in one pass.
public struct SectionNoteScore: Codable, Sendable, Equatable {
    /// The position of the note in the notes of the reference, from 0.
    public var index: Int
    /// The note with its start and its end inside the section.
    public var note: Note
    public var score: NoteScore?

    public init(index: Int, note: Note, score: NoteScore?) {
        self.index = index
        self.note = note
        self.score = score
    }
}

/// What one pass of a section leaves.
public struct SectionPass: Codable, Sendable, Equatable {
    /// From 1, in the sequence of the session. Each comparison sample of the pass holds this number.
    public var number: Int
    public var section: SongSection
    /// False when the playback left the pass before the end of the section.
    public var isComplete: Bool
    public var notes: [SectionNoteScore]

    public init(number: Int, section: SongSection, isComplete: Bool, notes: [SectionNoteScore]) {
        self.number = number
        self.section = section
        self.isComplete = isComplete
        self.notes = notes
    }

    public var summary: ScoreSummary {
        ScoreSummary(notes: notes.map(\.note), scores: notes.map(\.score))
    }
}

extension Analysis {
    /// The notes that are in a section, each cut to the section, with the samples of the section.
    /// `indices` holds the position of each note in the notes of this analysis.
    public func cut(to section: SongSection) -> (analysis: Analysis, indices: [Int]) {
        var notes: [Note] = []
        var indices: [Int] = []
        for (index, note) in self.notes.enumerated() where note.start < section.end && note.end > section.start {
            var part = note
            part.start = max(note.start, section.start)
            part.end = min(note.end, section.end)
            notes.append(part)
            indices.append(index)
        }
        let inside = samples.filter { $0.time >= section.start - interval && $0.time <= section.end + interval }
        return (Analysis(interval: interval, samples: inside, notes: notes), indices)
    }
}

extension Array where Element == ComparisonSample {
    /// The samples at the end that are in the same pass as the last sample.
    /// Their times rise, which the samples of two passes together do not.
    public var lastPass: ArraySlice<ComparisonSample> {
        guard let pass = last?.pass, let other = lastIndex(where: { $0.pass != pass }) else { return self[...] }
        return self[(other + 1)...]
    }
}
