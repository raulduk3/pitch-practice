import Foundation

/// The cut of a pitch curve into notes.
public enum LeadNotes {
    public struct Rules: Sendable {
        /// A larger change between two adjacent frames starts a new note. A glide and a vibrato stay below it.
        public var stepCents = 60.0
        public var octaveToleranceCents = 60.0
        /// Unvoiced frames that one note can contain.
        public var bridgeFrames = 3
        /// A shorter run at an octave from its longer neighbors is a detector error, and it moves to their octave.
        public var blipSeconds = 0.08
        public var shortNoteSeconds = 0.05
        /// Sound with a confidence from this value to the voiced limit has a pitch that the detector cannot name.
        public var ambiguousConfidence = 0.5
        public var ambiguousSeconds = 0.08
        /// Two octave jumps in this time make the notes between them uncertain.
        public var repeatSeconds = 1.0

        public init() {}
    }

    public static func analysis(of samples: [Float], sampleRate: Double, rules: Rules = Rules()) -> Analysis {
        let yin = YIN(sampleRate: sampleRate)
        return analysis(frames: yin.frames(in: samples), interval: yin.interval, rules: rules)
    }

    public static func analysis(frames: [YINFrame], interval: Double, rules: Rules = Rules()) -> Analysis {
        var hz: [Double?] = frames.map { $0.isVoiced ? $0.hz : nil }
        foldOctaveBlips(&hz, interval: interval, rules: rules)
        let runs = voicedRuns(hz, rules: rules)

        var uncertain = runs.map { Double($0.last - $0.first + 1) * interval < rules.shortNoteSeconds }
        let jumps = runs.indices.dropLast().filter { index in
            adjacent(runs[index], runs[index + 1], rules: rules)
                && octaves(from: runs[index].median, to: runs[index + 1].median, rules: rules) != nil
        }
        for (first, second) in zip(jumps, jumps.dropFirst()) {
            let elapsed = frames[runs[second + 1].first].time - frames[runs[first + 1].first].time
            if elapsed <= rules.repeatSeconds {
                for index in first...(second + 1) { uncertain[index] = true }
            }
        }

        var notes = zip(runs, uncertain).map { run, uncertain in
            Note(
                start: frames[run.first].time,
                end: frames[run.last].time + interval,
                hz: run.median,
                uncertain: uncertain
            )
        }
        notes += ambiguousNotes(frames, hz: hz, interval: interval, rules: rules)
        notes.sort { $0.start < $1.start }

        let samples = zip(frames, hz).map { frame, hz in
            PitchSample(time: frame.time, hz: hz, confidence: frame.confidence)
        }
        return Analysis(interval: interval, samples: samples, notes: notes)
    }

    private struct Run {
        var first: Int
        var last: Int
        var values: [Double]

        var median: Double {
            let sorted = values.sorted()
            return sorted[sorted.count / 2]
        }
    }

    private static func voicedRuns(_ hz: [Double?], rules: Rules) -> [Run] {
        var runs: [Run] = []
        for (index, value) in hz.enumerated() {
            guard let value else { continue }
            if let current = runs.last,
               index - current.last <= rules.bridgeFrames + 1,
               abs(Cents.between(value, and: current.values[current.values.count - 1])) <= rules.stepCents {
                runs[runs.count - 1].last = index
                runs[runs.count - 1].values.append(value)
            } else {
                runs.append(Run(first: index, last: index, values: [value]))
            }
        }
        return runs
    }

    private static func adjacent(_ earlier: Run, _ later: Run, rules: Rules) -> Bool {
        later.first - earlier.last <= rules.bridgeFrames + 1
    }

    private static func octaves(from reference: Double, to hz: Double, rules: Rules) -> Int? {
        let cents = Cents.between(hz, and: reference)
        let octaves = (cents / 1200).rounded()
        guard octaves != 0, abs(cents - 1200 * octaves) <= rules.octaveToleranceCents else { return nil }
        return Int(octaves)
    }

    private static func foldOctaveBlips(_ hz: inout [Double?], interval: Double, rules: Rules) {
        let runs = voicedRuns(hz, rules: rules)
        for (index, run) in runs.enumerated() {
            guard Double(run.last - run.first + 1) * interval <= rules.blipSeconds else { continue }
            var neighbors: [Run] = []
            if index > 0, adjacent(runs[index - 1], run, rules: rules) { neighbors.append(runs[index - 1]) }
            if index + 1 < runs.count, adjacent(run, runs[index + 1], rules: rules) { neighbors.append(runs[index + 1]) }
            guard !neighbors.isEmpty, neighbors.allSatisfy({ $0.values.count > run.values.count }) else { continue }
            let shifts = neighbors.map { octaves(from: $0.median, to: run.median, rules: rules) }
            guard let shift = shifts[0], shifts.allSatisfy({ $0 == shift }) else { continue }
            let factor = pow(2, Double(-shift))
            for frame in run.first...run.last {
                hz[frame] = hz[frame].map { $0 * factor }
            }
        }
    }

    private static func ambiguousNotes(_ frames: [YINFrame], hz: [Double?], interval: Double, rules: Rules) -> [Note] {
        var notes: [Note] = []
        var run: [Int] = []
        func close() {
            if let first = run.first, let last = run.last,
               Double(run.count) * interval >= rules.ambiguousSeconds {
                let sorted = run.map { frames[$0].hz }.sorted()
                notes.append(Note(
                    start: frames[first].time,
                    end: frames[last].time + interval,
                    hz: sorted[sorted.count / 2],
                    uncertain: true
                ))
            }
            run = []
        }
        for (index, frame) in frames.enumerated() {
            if hz[index] == nil, !frame.isSilent, frame.confidence >= rules.ambiguousConfidence {
                run.append(index)
            } else {
                close()
            }
        }
        close()
        return notes
    }
}
