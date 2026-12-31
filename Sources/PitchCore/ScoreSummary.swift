/// The scores of many notes as one line. Each note counts with its duration.
public struct ScoreSummary: Codable, Sendable, Equatable {
    /// The mean of the mean absolute error of each note that has a voice.
    public var meanAbsCents: Double?
    /// The mean of the median signed error of each note that has a voice. Positive means sharp.
    public var meanSignedCents: Double?
    /// The mean of the percentage in tolerance of each note that has a score. A note with no voice counts as 0.
    public var percentInTolerance: Double?
    /// The count of the notes that have a score.
    public var scoredNotes: Int

    public init(meanAbsCents: Double?, meanSignedCents: Double?, percentInTolerance: Double?, scoredNotes: Int) {
        self.meanAbsCents = meanAbsCents
        self.meanSignedCents = meanSignedCents
        self.percentInTolerance = percentInTolerance
        self.scoredNotes = scoredNotes
    }

    /// `scores` has one element for each note, in the same sequence.
    public init(notes: [Note], scores: [NoteScore?]) {
        var absolute = Mean()
        var signed = Mean()
        var within = Mean()
        var scored = 0
        for (note, score) in zip(notes, scores) {
            guard let score else { continue }
            scored += 1
            let seconds = max(note.end - note.start, 0)
            absolute.add(score.meanAbsCents, weight: seconds)
            signed.add(score.medianSignedCents, weight: seconds)
            within.add(score.percentInTolerance, weight: seconds)
        }
        self.init(meanAbsCents: absolute.value, meanSignedCents: signed.value, percentInTolerance: within.value, scoredNotes: scored)
    }

    private struct Mean {
        var sum = 0.0
        var weight = 0.0

        mutating func add(_ value: Double?, weight: Double) {
            guard let value else { return }
            sum += value * weight
            self.weight += weight
        }

        var value: Double? { weight > 0 ? sum / weight : nil }
    }
}
