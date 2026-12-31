import Foundation

public struct Analysis: Codable, Sendable, Equatable {
    public var interval: Double
    public var samples: [PitchSample]
    public var notes: [Note]

    public init(interval: Double, samples: [PitchSample], notes: [Note]) {
        self.interval = interval
        self.samples = samples
        self.notes = notes
    }
}

extension Analysis {
    /// The same curve and notes, moved by semitones. Times do not change.
    public func transposed(semitones: Double) -> Analysis {
        guard semitones != 0 else { return self }
        let factor = Transposition.ratio(semitones: semitones)
        var result = self
        for index in result.samples.indices {
            result.samples[index].hz = result.samples[index].hz.map { $0 * factor }
        }
        for index in result.notes.indices {
            result.notes[index].hz *= factor
        }
        return result
    }
}
