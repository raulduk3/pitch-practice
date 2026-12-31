import Foundation

public enum NoteScorer {
    public static let defaultToleranceCents = 25.0

    /// Returns one element for each note of the reference, in the same sequence.
    /// An element is nil when the note has no reliable target time.
    /// `live` is in the sequence of the session. A note that has more than one try gets the score of its last try.
    public static func score(
        reference: Analysis,
        live: [PitchSample],
        toleranceCents: Double = defaultToleranceCents
    ) -> [NoteScore?] {
        let interval = reference.interval
        guard interval > 0 else { return reference.notes.map { _ in nil } }

        let slot = { (time: Double) in Int((time / interval).rounded()) }
        let targetHz = pitchBySlot(reference.samples, slot: slot)
        let tries = NoteTries(live, interval: interval, time: \.time) { pitch($0) != nil }

        return reference.notes.map { note in
            guard !note.uncertain else { return nil }
            let slots = slot(note.start)..<max(slot(note.start), slot(note.end))
            let targets = slots.compactMap { index in targetHz[index].map { (index, $0) } }
            guard !targets.isEmpty else { return nil }

            let lastTry = tries.last(in: slots)
            let errors = targets.compactMap { index, target in
                lastTry[index].flatMap(pitch).map { Cents.between($0, and: target) }
            }
            let within = errors.filter { abs($0) <= toleranceCents }.count
            return NoteScore(
                medianSignedCents: median(errors),
                meanAbsCents: errors.isEmpty ? nil : errors.reduce(0) { $0 + abs($1) } / Double(errors.count),
                percentInTolerance: 100 * Double(within) / Double(targets.count)
            )
        }
    }

    private static func pitchBySlot(_ samples: [PitchSample], slot: (Double) -> Int) -> [Int: Double] {
        var result: [Int: Double] = [:]
        for sample in samples {
            if let hz = pitch(sample), sample.time.isFinite {
                result[slot(sample.time)] = hz
            }
        }
        return result
    }

    private static func pitch(_ sample: PitchSample) -> Double? {
        sample.hz.flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }
}
