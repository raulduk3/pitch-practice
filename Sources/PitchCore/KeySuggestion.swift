import Foundation

/// The range of the lead notes of a song that count for the key.
public struct SongRange: Sendable, Equatable {
    /// The share of the note time that does not count at each end of the range.
    public static let outlierShare = 0.01

    /// Semitone numbers. 69 is A4.
    public let lowest: Int
    public let highest: Int
    /// The seconds of the notes that count at each semitone, from `lowest` to `highest`.
    public let seconds: [Double]

    public var noteTime: Double { seconds.reduce(0, +) }

    /// Nil when the analysis has no note with a clear pitch.
    public init?(analysis: Analysis) {
        var time: [Int: Double] = [:]
        for note in analysis.notes where !note.uncertain && note.hz > 0 && note.hz.isFinite && note.end > note.start {
            time[Semitone.nearest(hz: note.hz), default: 0] += note.end - note.start
        }
        var semitones = time.keys.sorted()
        let limit = time.values.reduce(0, +) * Self.outlierShare
        var removed = 0.0
        while semitones.count > 1, let low = semitones.first, removed + time[low, default: 0] <= limit {
            removed += time[low, default: 0]
            semitones.removeFirst()
        }
        removed = 0
        while semitones.count > 1, let high = semitones.last, removed + time[high, default: 0] <= limit {
            removed += time[high, default: 0]
            semitones.removeLast()
        }
        guard let lowest = semitones.first, let highest = semitones.last else { return nil }
        self.lowest = lowest
        self.highest = highest
        seconds = (lowest...highest).map { time[$0, default: 0] }
    }
}

/// The note time of a song that a transposition leaves outside the range of the singer, in seconds.
public struct OutsideTime: Sendable, Equatable {
    public var below: Double
    public var above: Double
    /// The time of all the notes that count.
    public var noteTime: Double

    public init(below: Double, above: Double, noteTime: Double) {
        self.below = below
        self.above = above
        self.noteTime = noteTime
    }
}

/// The transposition that puts a song into the range of a singer.
public enum KeySuggestion: Sendable, Equatable {
    /// Each note that counts is in the range in the original key.
    case fits
    /// Each note that counts is in the range at this transposition, and no smaller transposition does that.
    case transpose(semitones: Int)
    /// No transposition puts each note in the range. This one leaves the least note time outside.
    case partial(semitones: Int, outside: OutsideTime)

    public var semitones: Int {
        switch self {
        case .fits: 0
        case .transpose(let semitones), .partial(let semitones, _): semitones
        }
    }

    public init(song: SongRange, singer: VocalRange) {
        let total = song.noteTime
        var best: (semitones: Int, outside: OutsideTime, distance: Double)?
        let candidates = Transposition.range.sorted { (abs($0), $0) < (abs($1), $1) }
        for semitones in candidates {
            var outside = OutsideTime(below: 0, above: 0, noteTime: total)
            var distance = 0.0
            for (index, seconds) in song.seconds.enumerated() where seconds > 0 {
                let semitone = song.lowest + index + semitones
                if semitone < singer.lowest {
                    outside.below += seconds
                    distance += seconds * Double(singer.lowest - semitone)
                } else if semitone > singer.highest {
                    outside.above += seconds
                    distance += seconds * Double(semitone - singer.highest)
                }
            }
            let time = outside.below + outside.above
            if time == 0 {
                self = semitones == 0 ? .fits : .transpose(semitones: semitones)
                return
            }
            if let current = best {
                let currentTime = current.outside.below + current.outside.above
                let tolerance = 1e-9 * max(total, 1)
                let isLess = time < currentTime - tolerance
                    || (abs(time - currentTime) <= tolerance && distance < current.distance - tolerance)
                guard isLess else { continue }
            }
            best = (semitones, outside, distance)
        }
        self = .partial(semitones: best?.semitones ?? 0, outside: best?.outside ?? OutsideTime(below: 0, above: 0, noteTime: total))
    }
}
