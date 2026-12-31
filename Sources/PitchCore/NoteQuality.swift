import Foundation

/// The voice at one time: what the measurement of a note reads.
public struct VoiceSample: Sendable, Equatable {
    public var time: Double
    /// Nil means no pitch.
    public var hz: Double?
    /// The RMS of the signal, where 1 is full scale.
    public var level: Double

    public init(time: Double, hz: Double?, level: Double) {
        self.time = time
        self.hz = hz
        self.level = level
    }
}

public struct Vibrato: Codable, Sendable, Equatable {
    /// The cycles of the pitch in one second.
    public var rateHz: Double
    /// The amplitude of the cycle in cents: half of the distance between its top and its bottom.
    public var extentCents: Double

    public init(rateHz: Double, extentCents: Double) {
        self.rateHz = rateHz
        self.extentCents = extentCents
    }
}

/// How the singer held one note: its length, its strength and its vibrato. It is information only and changes no score.
public struct NoteQuality: Codable, Sendable, Equatable {
    /// The time between two samples of the program.
    public static let interval = 0.01
    /// A run continues through this many absent samples. One more absent sample is a break.
    public static let bridgedSamples = 2
    /// The level of a sample is not lower than this in the mean, so that one silent sample does not move it without limit.
    public static let floorDBFS = -100.0

    /// The count of the samples with a pitch, as a time.
    public var voicedSeconds: Double
    /// From the first to the last sample of the longest run with no break.
    public var longestRunSeconds: Double
    /// The mean of the level in dBFS of each sample with a pitch. It is the mean of the dB values, not of the power.
    public var levelDBFS: Double
    /// The standard deviation of the level in dB through the samples with a pitch. 0 is a level with no change.
    public var steadinessDB: Double
    /// Nil when the longest run has no vibrato.
    public var vibrato: Vibrato?

    public init(voicedSeconds: Double, longestRunSeconds: Double, levelDBFS: Double, steadinessDB: Double, vibrato: Vibrato? = nil) {
        self.voicedSeconds = voicedSeconds
        self.longestRunSeconds = longestRunSeconds
        self.levelDBFS = levelDBFS
        self.steadinessDB = steadinessDB
        self.vibrato = vibrato
    }

    /// The quality of one note from its samples in the sequence of time. Nil when no sample has a pitch.
    /// The samples have the time of the song on the grid of `interval`. `rate` is the seconds of song in one second of clock.
    /// The two lengths and the rate of the vibrato are in real time: the time of the voice, not of the song.
    /// The cost rises with the count of the samples only, so a display can call it at each refresh for the note in progress.
    public static func measure(_ samples: [VoiceSample], interval: Double = NoteQuality.interval, rate: Double = 1) -> NoteQuality? {
        guard interval > 0, rate > 0 else { return nil }
        let voiced = samples.filter { sample in
            guard let hz = sample.hz else { return false }
            return hz > 0 && hz.isFinite && sample.time.isFinite
        }
        guard !voiced.isEmpty else { return nil }

        let levels = voiced.map { max(20 * log10(max($0.level, 1e-10)), floorDBFS) }
        let mean = levels.reduce(0, +) / Double(levels.count)
        let variance = levels.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(levels.count)

        let longest = longestRun(of: voiced, interval: interval)
        let first = voiced[longest.lowerBound]
        let last = voiced[longest.upperBound - 1]
        let realInterval = interval / rate
        return NoteQuality(
            voicedSeconds: Double(voiced.count) * realInterval,
            longestRunSeconds: (last.time - first.time) / rate + realInterval,
            levelDBFS: mean,
            steadinessDB: variance.squareRoot(),
            vibrato: VibratoDetector.vibrato(inCents: cents(of: voiced[longest], interval: interval), interval: realInterval)
        )
    }

    private static func longestRun(of voiced: [VoiceSample], interval: Double) -> Range<Int> {
        let limit = interval * (Double(bridgedSamples) + 1.5)
        var best = 0..<1
        var start = 0
        for index in 1..<max(voiced.count, 1) {
            let step = voiced[index].time - voiced[index - 1].time
            if step <= 0 || step > limit {
                start = index
            }
            if voiced[index].time - voiced[start].time > voiced[best.upperBound - 1].time - voiced[best.lowerBound].time {
                best = start..<index + 1
            }
        }
        return best
    }

    /// The pitch of one run in cents, one value for each interval. An absent sample gets the value on the line between its neighbors.
    private static func cents(of run: ArraySlice<VoiceSample>, interval: Double) -> [Double] {
        guard let first = run.first else { return [] }
        var result: [Double] = []
        var previous = 0.0
        for sample in run {
            let value = 1200 * log2((sample.hz ?? 1) / (first.hz ?? 1))
            let slot = Int(((sample.time - first.time) / interval).rounded())
            let missing = slot - result.count
            if missing > 0 {
                for step in 1...missing {
                    result.append(previous + (value - previous) * Double(step) / Double(missing + 1))
                }
            }
            result.append(value)
            previous = value
        }
        return result
    }
}

/// Finds a regular cycle in a pitch curve.
public enum VibratoDetector {
    /// A vibrato has a rate in this range.
    public static let rates = 4.0...8.0
    /// A found rate this far outside the range is still a vibrato, because the rate of a short run is not exact.
    public static let rateTolerance = 0.25
    /// A shorter run has no vibrato. The run less its two ends holds three cycles of the lowest rate.
    public static let minimumRunSeconds = 1.0
    /// The detector does not read this time at each end of the run. The start and the release of a note are not steady.
    public static let endSeconds = 0.12
    /// A cycle with a smaller extent is not a vibrato.
    public static let minimumExtentCents = 10.0
    /// A cycle with a larger extent is not a vibrato. A wide vibrato of a trained voice has about 150 cents.
    public static let maximumExtentCents = 200.0
    /// A larger step between two samples is an error of the pitch detector, for example an octave. A vibrato of the largest extent and rate moves less than 200 cents in 20 ms.
    public static let maximumStepCents = 300.0
    /// The correlation of the pitch with itself one cycle later and two cycles later. Below this, the cycle is not regular.
    public static let minimumRegularity = 0.5

    /// `cents` holds one pitch value for each interval, with no break.
    public static func vibrato(inCents cents: [Double], interval: Double = NoteQuality.interval) -> Vibrato? {
        guard interval > 0, Double(cents.count) * interval >= minimumRunSeconds - 1e-9 else { return nil }
        guard zip(cents, cents.dropFirst()).allSatisfy({ abs($1 - $0) <= maximumStepCents }) else { return nil }
        let half = max(Int((endSeconds / interval).rounded()), 1)
        let residual = withoutTrend(cents, half: half)
        let count = residual.count
        let longestLag = Int((1 / ((rates.lowerBound - rateTolerance) * interval)).rounded(.up))
        guard count > 2 * longestLag else { return nil }

        let power = residual.reduce(0) { $0 + $1 * $1 } / Double(count)
        // A sine of the minimum extent has four times this power, so the margin holds for a cycle with noise.
        guard power >= minimumExtentCents * minimumExtentCents / 8 else { return nil }

        let likeness = (0...longestLag + 1).map { correlation(of: residual, lag: $0, power: power) }
        guard let firstNegative = likeness.firstIndex(where: { $0 < 0 }), firstNegative < longestLag else { return nil }
        let top = likeness[firstNegative...longestLag].max() ?? 0
        guard top >= minimumRegularity else { return nil }
        // The first peak is one cycle. A later peak of the same height is two cycles or more.
        guard let lag = (firstNegative + 1...longestLag).first(where: {
            likeness[$0] >= 0.9 * top && likeness[$0] >= likeness[$0 - 1] && likeness[$0] > likeness[$0 + 1]
        }) else { return nil }
        // A cycle that continues is also like itself two cycles later. A wobble with a rate that changes is not.
        let twoCycles = (2 * lag - 1...2 * lag + 1).map { correlation(of: residual, lag: $0, power: power) }.max() ?? 0
        guard twoCycles >= minimumRegularity else { return nil }

        let (before, at, after) = (likeness[lag - 1], likeness[lag], likeness[lag + 1])
        let bend = before - 2 * at + after
        let period = (Double(lag) + (bend < 0 ? 0.5 * (before - after) / bend : 0)) * interval
        let rate = 1 / period
        guard rate >= rates.lowerBound - rateTolerance, rate <= rates.upperBound + rateTolerance else { return nil }

        let extent = amplitude(of: residual, rate: rate, interval: interval) / trendGain(rate: rate, half: half, interval: interval)
        guard extent >= minimumExtentCents, extent <= maximumExtentCents else { return nil }
        return Vibrato(rateHz: rate, extentCents: extent)
    }

    /// Each value less the mean of the values near it, which removes the center of the note, a glide and a slow drift.
    /// The result has no value for the `half` samples at each end.
    private static func withoutTrend(_ values: [Double], half: Int) -> [Double] {
        guard values.count > 2 * half else { return [] }
        var sums = [0.0]
        sums.reserveCapacity(values.count + 1)
        for value in values {
            sums.append(sums[sums.count - 1] + value)
        }
        let width = Double(2 * half + 1)
        return (half..<values.count - half).map { index in
            values[index] - (sums[index + half + 1] - sums[index - half]) / width
        }
    }

    /// How much of a cycle of `rate` stays after `withoutTrend`.
    private static func trendGain(rate: Double, half: Int, interval: Double) -> Double {
        let width = Double(2 * half + 1)
        let angle = Double.pi * rate * interval
        return 1 - sin(width * angle) / (width * sin(angle))
    }

    /// The mean product of the values with the values `lag` later, as a part of `power`, the mean square of all values.
    /// The scale is the power of the full run, so a cycle that is in one part of the run only, or that decays, gets a low value.
    private static func correlation(of values: [Double], lag: Int, power: Double) -> Double {
        guard power > 0, lag < values.count else { return 0 }
        var product = 0.0
        for index in 0..<values.count - lag {
            product += values[index] * values[index + lag]
        }
        return product / (power * Double(values.count - lag))
    }

    /// The amplitude of the part of the values that moves at `rate`, with a Hann window.
    private static func amplitude(of values: [Double], rate: Double, interval: Double) -> Double {
        var re = 0.0
        var im = 0.0
        var weights = 0.0
        for (index, value) in values.enumerated() {
            let weight = 0.5 - 0.5 * cos(2 * Double.pi * (Double(index) + 0.5) / Double(values.count))
            let angle = 2 * Double.pi * rate * Double(index) * interval
            re += weight * value * cos(angle)
            im += weight * value * sin(angle)
            weights += weight
        }
        return 2 * (re * re + im * im).squareRoot() / weights
    }
}

extension ComparisonSample {
    public var voiceSample: VoiceSample { VoiceSample(time: time, hz: hz, level: level) }
}

extension NoteQuality {
    /// The quality of each note from the samples of a session or of a take, in the sequence of `notes`.
    /// Where one song time has more than one sample, the last sample counts, as in the scores.
    /// An element is nil when the voice has no pitch in the note.
    /// `rate` is the rate that the song played at, so that the values are in real time.
    public static func ofNotes(
        _ notes: [Note],
        samples: some Sequence<ComparisonSample>,
        interval: Double = NoteQuality.interval,
        rate: Double = 1
    ) -> [NoteQuality?] {
        guard interval > 0 else { return notes.map { _ in nil } }
        let slot = { (time: Double) in Int((time / interval).rounded()) }
        var bySlot: [Int: VoiceSample] = [:]
        for sample in samples where sample.time.isFinite {
            bySlot[slot(sample.time)] = sample.voiceSample
        }
        return notes.map { note in
            guard note.start.isFinite, note.end.isFinite else { return nil }
            let slots = slot(note.start)..<max(slot(note.start), slot(note.end))
            return measure(slots.compactMap { bySlot[$0] }, interval: interval, rate: rate)
        }
    }

    /// The quality of each note of each pass, from the samples of that pass. The sequence is that of `passes` and of the notes of each pass.
    public static func ofPasses(
        _ passes: [SectionPass],
        samples: [ComparisonSample],
        interval: Double = NoteQuality.interval,
        rate: Double = 1
    ) -> [[NoteQuality?]] {
        passes.map { pass in
            ofNotes(pass.notes.map(\.note), samples: samples.lazy.filter { $0.pass == pass.number }, interval: interval, rate: rate)
        }
    }

    /// The quality of the note in progress: the last note with a clear pitch that starts at or before the last sample.
    /// The values of a note stay after its end until the next such note starts.
    /// `samples` are the last samples of the session in the sequence of time; they must reach back to the start of the note.
    public static func inProgress(
        notes: [Note],
        samples: some BidirectionalCollection<ComparisonSample>,
        interval: Double = NoteQuality.interval,
        rate: Double = 1
    ) -> NoteQuality? {
        guard let now = samples.last?.time, let note = notes.last(where: { !$0.uncertain && $0.start <= now }) else { return nil }
        return ofNotes([note], samples: samples.lazy.filter { $0.time >= note.start - interval }, interval: interval, rate: rate)[0]
    }
}
