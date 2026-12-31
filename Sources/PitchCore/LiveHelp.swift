import Foundation

/// What the singer must do now to reach the pitch of the original voice.
public enum Cue: Sendable, Equatable {
    case higher
    case lower
    case good
    /// The voice is about one octave or more below the original.
    case octaveHigher
    case octaveLower
}

/// Decides the live cue from the comparison samples in the sequence of their emission.
/// The song goes slower than the clock at a lower tempo, so each time limit is in real time.
public struct CueReader: Sendable, Equatable {
    /// About one cycle of a vibrato, which has 4 to 8 cycles in one second. The mean of one full cycle is its center.
    public static let smoothingSeconds = 0.2
    /// The cue changes only when the mean asks for a different one through this time. It is longer than half a cycle of a slow vibrato.
    public static let confirmSeconds = 0.15
    /// The shortest time from one cue to a different one, so that the singer can read each.
    public static let holdSeconds = 0.6
    /// With no comparison for this time, the cue goes away. A consonant is shorter.
    public static let silenceSeconds = 0.3
    /// "Good" stays until the mean is this far outside the tolerance. A singer hardly hears this difference.
    public static let marginCents = 5.0
    /// One error counts with the tolerance plus this value at most, so an octave error of the pitch detector moves the mean little.
    /// It is the extent of a wide vibrato, which must count in full.
    public static let clampCents = 100.0
    /// From this error, a move of one octave brings the voice near the target.
    public static let octaveCents = 1000.0

    public private(set) var cue: Cue?
    /// The mean pitch of the voice through the smoothing time. The cue is drawn at this height, so it does not follow a vibrato.
    public private(set) var semitone: Double?
    /// The count of the samples that the reader got.
    public private(set) var sampleCount = 0

    private struct Point: Equatable {
        var time: Double
        var cents: Double
        var semitone: Double
    }

    private let tolerance: Double
    private let rate: Double
    private var points: [Point] = []
    private var lastTime: Double?
    private var voiceStart = 0.0
    private var shownAt = 0.0
    /// The start of the time in which the mean asks for a different cue without a break.
    private var differsSince: Double?

    /// `rate` is the seconds of song in one second of clock.
    public init(toleranceCents: Double = NoteScorer.defaultToleranceCents, rate: Double = 1) {
        tolerance = toleranceCents
        self.rate = rate
    }

    public mutating func add(_ sample: ComparisonSample) {
        sampleCount += 1
        let time = sample.time / rate
        // A move in the song breaks the sequence of time.
        if let lastTime, time < lastTime || time - lastTime > Self.silenceSeconds { clear() }
        lastTime = time
        guard let cents = sample.cents, let hz = sample.hz else {
            if let last = points.last, time - last.time >= Self.silenceSeconds { clear() }
            return
        }

        if points.isEmpty { voiceStart = time }
        points.append(Point(time: time, cents: cents, semitone: Semitone.of(hz: hz)))
        points.removeAll { $0.time <= time - Self.smoothingSeconds }
        semitone = points.reduce(0) { $0 + $1.semitone } / Double(points.count)

        guard time - voiceStart >= Self.smoothingSeconds else { return }
        let next = decision()
        guard next != cue else {
            differsSince = nil
            return
        }
        let start = differsSince ?? time
        differsSince = start
        guard time - start >= Self.confirmSeconds, cue == nil || time - shownAt >= Self.holdSeconds else { return }
        cue = next
        shownAt = time
        differsSince = nil
    }

    /// Call at a move in the song and in a pause, so that the old cue goes away before the next sample comes.
    public mutating func reset() {
        clear()
        lastTime = nil
    }

    private func decision() -> Cue {
        let limit = tolerance + Self.clampCents
        let mean = points.reduce(0) { $0 + min(max($1.cents, -limit), limit) } / Double(points.count)
        guard abs(mean) > tolerance + (cue == .good ? Self.marginCents : 0) else { return .good }
        let median = points.map(\.cents).sorted()[points.count / 2]
        if mean < 0 { return median <= -Self.octaveCents ? .octaveHigher : .higher }
        return median >= Self.octaveCents ? .octaveLower : .lower
    }

    private mutating func clear() {
        cue = nil
        semitone = nil
        points = []
        differsSince = nil
    }
}

/// The step to the next target note, which the display shows before the note comes.
public struct NextNote: Sendable, Equatable {
    /// The real time before the note at which its step shows.
    public static let leadSeconds = 1.0
    /// A step that would show for a shorter real time does not show, so that a run of short notes gives no fast change of numbers.
    public static let readSeconds = 0.5

    /// A positive value is up. 0 is the same semitone.
    public var semitones: Int

    public init(semitones: Int) {
        self.semitones = semitones
    }

    /// The step from the certain note at `now`, or from the last one before it. Nil when no step shows at this song time.
    /// `rate` is the seconds of song in one second of clock. A note at `end` or later does not come.
    public static func at(_ now: Double, in phrases: [Phrase], rate: Double = 1, end: Double = .infinity) -> NextNote? {
        var current: JoinedNote?
        for phrase in phrases {
            for note in phrase.notes where !note.uncertain {
                guard note.start > now else {
                    current = note
                    continue
                }
                guard let current, note.start < end else { return nil }
                let shownFrom = max(note.start - leadSeconds * rate, current.start)
                guard now >= shownFrom, note.start - shownFrom >= readSeconds * rate else { return nil }
                return NextNote(semitones: Int((note.semitone - current.semitone).rounded()))
            }
        }
        return nil
    }
}

extension JoinedNote {
    /// The certain note at `time`, or the first one after it. The singer hears it as a tone.
    public static func target(at time: Double, in phrases: [Phrase]) -> JoinedNote? {
        phrases.lazy.flatMap(\.notes).first { !$0.uncertain && $0.end > time }
    }
}
