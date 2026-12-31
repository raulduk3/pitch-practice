import Foundation

/// A pitch as a count of semitones in twelve-tone equal temperament, where 69 is A4 at 440 Hz.
public enum Semitone {
    public static func of(hz: Double) -> Double {
        69 + 12 * log2(hz / 440)
    }

    public static func hz(_ semitone: Double) -> Double {
        440 * pow(2, (semitone - 69) / 12)
    }
}

/// The visible pitches of the note display, in semitones.
public struct PitchRange: Sendable, Equatable {
    public var low: Double
    public var high: Double

    public init(low: Double, high: Double) {
        self.low = low
        self.high = high
    }

    public var span: Double { high - low }
}

public enum Deviation: Sendable, Equatable {
    case inTolerance
    case sharp
    case flat
    /// The original has no pitch at this time.
    case noReference

    public init(cents: Double?, toleranceCents: Double) {
        guard let cents else {
            self = .noReference
            return
        }
        self = abs(cents) <= toleranceCents ? .inTolerance : cents > 0 ? .sharp : .flat
    }
}

public struct NoteDisplayRules: Sendable, Equatable {
    /// The part of the width from the left side to the time marker.
    public var markerFraction = 0.3
    /// The song time that the full width shows.
    public var secondsVisible = 8.0
    /// The free pitch above the highest note and below the lowest note.
    public var marginSemitones = 2.0
    public var minimumSpanSemitones = 12.0
    /// The pitch range is fixed at each multiple of this time and moves between two of them.
    public var rangeStepSeconds = 2.0
    /// The range with no note in the song.
    public var emptyRange = PitchRange(low: 55, high: 67)
    /// An uncertain note that is shorter is not shown.
    public var minimumUncertainSeconds = 0.25
    /// A stop of the original voice of this time or more ends a phrase.
    public var phraseGapSeconds = 0.3
    /// Two adjacent pieces with this pitch difference or less are one bar.
    public var joinCents = 60.0
    /// A step between two adjacent samples that is larger breaks the curve. A voice does not move this fast in 10 ms.
    public var maximumCurveStepSemitones = 3.0

    public init() {}

    public var secondsBeforeMarker: Double { secondsVisible * markerFraction }
    public var secondsAfterMarker: Double { secondsVisible - secondsBeforeMarker }
}

/// The straight line from one note to the next note of its phrase. It is not a measured pitch.
public struct NoteConnection: Sendable, Equatable {
    public var start: CurvePoint
    public var end: CurvePoint
    /// One of the two notes is uncertain.
    public var isQuiet: Bool

    public init(start: CurvePoint, end: CurvePoint, isQuiet: Bool) {
        self.start = start
        self.end = end
        self.isQuiet = isQuiet
    }
}

public struct CurvePoint: Sendable, Equatable {
    public var time: Double
    public var semitone: Double

    public init(time: Double, semitone: Double) {
        self.time = time
        self.semitone = semitone
    }
}

/// One unbroken part of the original pitch curve.
public struct CurvePart: Sendable, Equatable {
    /// The part is in an uncertain note.
    public var isQuiet: Bool
    public var points: [CurvePoint]
}

/// One unbroken part of the live voice with one deviation.
public struct LiveSegment: Sendable, Equatable {
    public var deviation: Deviation
    public var points: [CurvePoint]
}

/// The map from song time and pitch to a point of the display. The x axis is time and the y axis is pitch.
/// The song time "now" is always at `markerX`. A later time is to the right, and a higher pitch has a smaller y.
public struct NoteDisplayGeometry: Sendable, Equatable {
    public var width: Double
    public var height: Double
    public var range: PitchRange
    public var rules: NoteDisplayRules

    public init(width: Double, height: Double, range: PitchRange, rules: NoteDisplayRules = NoteDisplayRules()) {
        self.width = width
        self.height = height
        self.range = range
        self.rules = rules
    }

    public var markerX: Double { width * rules.markerFraction }
    public var pointsPerSecond: Double { width / rules.secondsVisible }
    public var semitoneHeight: Double { height / range.span }

    public func x(time: Double, now: Double) -> Double {
        markerX + (time - now) * pointsPerSecond
    }

    public func y(semitone: Double) -> Double {
        (range.high - semitone) * semitoneHeight
    }

    public func y(hz: Double) -> Double {
        y(semitone: Semitone.of(hz: hz))
    }

    /// The song time from the left side to the right side.
    public func window(now: Double) -> ClosedRange<Double> {
        NoteDisplay.window(now: now, rules: rules)
    }

    /// Each semitone that has a grid line.
    public var gridSemitones: [Int] {
        let first = Int(range.low.rounded(.up))
        let last = Int(range.high.rounded(.down))
        return first <= last ? Array(first...last) : []
    }
}

public enum NoteDisplay {
    public static func window(now: Double, rules: NoteDisplayRules = NoteDisplayRules()) -> ClosedRange<Double> {
        (now - rules.secondsBeforeMarker)...(now + rules.secondsAfterMarker)
    }

    /// The notes of the phrases with a part in the window.
    public static func bars(of phrases: [Phrase], in window: ClosedRange<Double>) -> [JoinedNote] {
        phrases.filter { $0.end > window.lowerBound && $0.start < window.upperBound }
            .flatMap(\.notes)
            .filter { $0.end > window.lowerBound && $0.start < window.upperBound }
    }

    /// The connecting lines with a part in the window.
    public static func connections(of phrases: [Phrase], in window: ClosedRange<Double>) -> [NoteConnection] {
        phrases.filter { $0.end > window.lowerBound && $0.start < window.upperBound }.flatMap { phrase in
            zip(phrase.notes, phrase.notes.dropFirst()).compactMap { earlier, later in
                guard later.start > window.lowerBound, earlier.end < window.upperBound else { return nil }
                return NoteConnection(
                    start: CurvePoint(time: earlier.end, semitone: earlier.semitone),
                    end: CurvePoint(time: later.start, semitone: later.semitone),
                    isQuiet: earlier.uncertain || later.uncertain
                )
            }
        }
    }

    /// The original pitch curve in the window. A rest, an absent sample or a large step starts a new part.
    /// The curve has no part in an uncertain note that is not shown, and a quiet part in each other uncertain note.
    public static func curve(
        of analysis: Analysis,
        in window: ClosedRange<Double>,
        rules: NoteDisplayRules = NoteDisplayRules()
    ) -> [CurvePart] {
        let interval = analysis.interval
        let uncertain = analysis.notes.filter { $0.uncertain && $0.end > window.lowerBound - interval && $0.start < window.upperBound + interval }
        var note = 0
        var parts: [CurvePart] = []
        var part: CurvePart?
        for sample in analysis.samples[indices(of: analysis.samples, time: \.time, interval: interval, in: window)] {
            while note < uncertain.count, uncertain[note].end <= sample.time { note += 1 }
            let inside = note < uncertain.count && uncertain[note].start <= sample.time ? uncertain[note] : nil
            let isHidden = inside.map { !isShown($0, rules: rules) } ?? false
            let point = isHidden ? nil : sample.hz.map { CurvePoint(time: sample.time, semitone: Semitone.of(hz: $0)) }
            if let open = part, let last = open.points.last,
               open.isQuiet != (inside != nil) || !continues(from: last, to: point, interval: interval, rules: rules) {
                parts.append(open)
                part = nil
            }
            guard let point else { continue }
            if part == nil {
                part = CurvePart(isQuiet: inside != nil, points: [point])
            } else {
                part?.points.append(point)
            }
        }
        if let part { parts.append(part) }
        return parts
    }

    /// The live voice in the window. A change of the deviation starts a new part at the same point, so the line has no hole.
    public static func liveTrace(
        of samples: [ComparisonSample],
        interval: Double,
        toleranceCents: Double,
        in window: ClosedRange<Double>,
        rules: NoteDisplayRules = NoteDisplayRules()
    ) -> [LiveSegment] {
        let range = indices(of: samples, time: \.time, interval: interval, in: window)
        var segments: [LiveSegment] = []
        var segment: LiveSegment?
        for sample in samples[range] {
            let point = sample.hz.map { CurvePoint(time: sample.time, semitone: Semitone.of(hz: $0)) }
            let deviation = Deviation(cents: sample.cents, toleranceCents: toleranceCents)
            guard let open = segment, let last = open.points.last else {
                segment = point.map { LiveSegment(deviation: deviation, points: [$0]) }
                continue
            }
            guard let point, continues(from: last, to: point, interval: interval, rules: rules) else {
                segments.append(open)
                segment = point.map { LiveSegment(deviation: deviation, points: [$0]) }
                continue
            }
            var joined = open
            joined.points.append(point)
            if deviation == open.deviation {
                segment = joined
            } else {
                segments.append(joined)
                segment = LiveSegment(deviation: deviation, points: [point])
            }
        }
        if let segment { segments.append(segment) }
        return segments
    }

    /// The visible pitch range at one song time. It holds each note that the window shows, with a margin.
    /// It is fixed at each multiple of `rangeStepSeconds` and moves between two of them, so it has no jump.
    public static func range(
        of notes: [Note],
        at now: Double,
        rules: NoteDisplayRules = NoteDisplayRules()
    ) -> PitchRange {
        let step = rules.rangeStepSeconds
        let before = (now / step).rounded(.down) * step
        let fraction = (now - before) / step
        let ease = fraction * fraction * (3 - 2 * fraction)
        let first = fixedRange(of: notes, at: before, rules: rules)
        let second = fixedRange(of: notes, at: before + step, rules: rules)
        return PitchRange(
            low: first.low + (second.low - first.low) * ease,
            high: first.high + (second.high - first.high) * ease
        )
    }

    static func isShown(_ note: Note, rules: NoteDisplayRules) -> Bool {
        !note.uncertain || note.end - note.start >= rules.minimumUncertainSeconds
    }

    /// The range of the notes that the window shows at a time from one step before `time` to one step after it.
    /// Thus two adjacent fixed ranges both hold each note that is visible between them.
    private static func fixedRange(of notes: [Note], at time: Double, rules: NoteDisplayRules) -> PitchRange {
        let shown = notes.filter { isShown($0, rules: rules) }
        let start = time - rules.rangeStepSeconds - rules.secondsBeforeMarker
        let end = time + rules.rangeStepSeconds + rules.secondsAfterMarker
        var near = shown.filter { $0.end > start && $0.start < end }
        if near.isEmpty {
            let nearest = shown.min { gap(from: $0, to: time) < gap(from: $1, to: time) }
            near = nearest.map { [$0] } ?? []
        }
        let semitones = near.map { Semitone.of(hz: $0.hz) }
        guard let lowest = semitones.min(), let highest = semitones.max() else { return rules.emptyRange }
        let low = lowest - rules.marginSemitones
        let high = highest + rules.marginSemitones
        let missing = max(rules.minimumSpanSemitones - (high - low), 0)
        return PitchRange(low: low - missing / 2, high: high + missing / 2)
    }

    private static func gap(from note: Note, to time: Double) -> Double {
        max(note.start - time, time - note.end, 0)
    }

    private static func continues(from last: CurvePoint, to point: CurvePoint?, interval: Double, rules: NoteDisplayRules) -> Bool {
        guard let point else { return false }
        return point.time - last.time <= interval * 1.5
            && abs(point.semitone - last.semitone) <= rules.maximumCurveStepSemitones
    }

    /// The samples of the window and one interval on each side, found with a binary search. The samples are in the sequence of time.
    private static func indices<Sample>(
        of samples: [Sample],
        time: KeyPath<Sample, Double>,
        interval: Double,
        in window: ClosedRange<Double>
    ) -> Range<Int> {
        func firstIndex(notBefore limit: Double) -> Int {
            var low = 0
            var high = samples.count
            while low < high {
                let middle = (low + high) / 2
                if samples[middle][keyPath: time] < limit {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            return low
        }
        let first = firstIndex(notBefore: window.lowerBound - interval)
        let end = firstIndex(notBefore: window.upperBound + interval)
        return first..<max(first, end)
    }
}

/// A song clock for a display. The audio clock moves in steps of one audio buffer, and this clock moves at each frame.
/// It follows the reported song time and its rate, and it goes to the reported time when that time jumps.
public struct DisplayClock: Sendable, Equatable {
    public static let jumpSeconds = 0.2

    private var estimate: Double?
    private var rate = 1.0
    private var lastWall = 0.0

    public init() {}

    /// The song time for the frame at `wall`, which is a time in seconds from any fixed origin.
    public mutating func time(reported: Double, wall: Double) -> Double {
        let elapsed = wall - lastWall
        lastWall = wall
        guard let last = estimate, elapsed > 0, elapsed < Self.jumpSeconds else {
            estimate = reported
            return reported
        }
        let predicted = last + rate * elapsed
        let error = reported - predicted
        guard abs(error) < Self.jumpSeconds else {
            estimate = reported
            return reported
        }
        rate = min(max(rate + 0.005 * error / elapsed, 0), 4)
        let next = max(predicted + 0.1 * error, last)
        estimate = next
        return next
    }
}
