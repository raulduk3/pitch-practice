import Foundation

/// Finds a note that a singer holds in a stream of live pitch frames.
/// A short crack, a noise or an octave error of the detector does not last long enough to be a held note.
public struct HeldPitch: Sendable {
    public static let minimumSeconds = 0.5
    /// The span from the lowest to the highest frame of one held note.
    public static let spanSemitones = 1.0
    public static let minimumConfidence = 0.85
    /// -40 dBFS.
    public static let minimumRMS = 0.01
    /// Two frames further apart than this are not neighbors: the stream stopped between them.
    static let maxGap = 0.05

    private struct Point: Sendable {
        var time: Double
        var hz: Double
        var semitone: Double
    }

    private var run: [Point] = []

    public init() {}

    public static func isReliable(_ frame: YINFrame) -> Bool {
        frame.hz > 0 && frame.hz.isFinite && frame.confidence >= minimumConfidence && frame.rms >= minimumRMS
    }

    public mutating func reset() {
        run.removeAll(keepingCapacity: true)
    }

    /// Returns the median pitch of the held note in Hz when the stream holds one note at this frame.
    public mutating func add(_ frame: YINFrame) -> Double? {
        guard Self.isReliable(frame) else {
            reset()
            return nil
        }
        if let last = run.last, !(frame.time > last.time && frame.time - last.time <= Self.maxGap) {
            reset()
        }
        run.append(Point(time: frame.time, hz: frame.hz, semitone: Semitone.of(hz: frame.hz)))
        while let low = run.map(\.semitone).min(), let high = run.map(\.semitone).max(),
              high - low > Self.spanSemitones {
            run.removeFirst()
        }
        guard let first = run.first, frame.time - first.time >= Self.minimumSeconds - 1e-9 else { return nil }
        return run.sorted { $0.hz < $1.hz }[run.count / 2].hz
    }
}

/// The range check of a singer: first the lowest held note, then the highest held note.
public struct RangeCheck: Sendable {
    public enum Step: Sendable, Equatable {
        /// The singer sings the lowest comfortable note. `held` is the lowest held note until now, in Hz.
        case lowest(held: Double?)
        /// The singer sings the highest comfortable note. `held` is the highest held note above `low` until now.
        case highest(low: Double, held: Double?)
        case finished(low: Double, high: Double)
    }

    public private(set) var step = Step.lowest(held: nil)
    /// The last frame, for the live note of a display.
    public private(set) var latest: YINFrame?
    private var detector = HeldPitch()

    public init() {}

    public mutating func add(_ frame: YINFrame) {
        if case .finished = step { return }
        latest = frame
        guard let hz = detector.add(frame) else { return }
        switch step {
        case .lowest(let held):
            step = .lowest(held: min(hz, held ?? hz))
        case .highest(let low, let held):
            guard Semitone.nearest(hz: hz) > Semitone.nearest(hz: low) else { return }
            step = .highest(low: low, held: max(hz, held ?? hz))
        case .finished:
            break
        }
    }

    /// True when the step has its held note.
    public var canAdvance: Bool {
        switch step {
        case .lowest(let held), .highest(_, let held): held != nil
        case .finished: false
        }
    }

    /// Goes to the next step. Without a held note the step stays.
    public mutating func advance() {
        switch step {
        case .lowest(let held?):
            step = .highest(low: held, held: nil)
        case .highest(let low, let held?):
            step = .finished(low: low, high: held)
        default:
            return
        }
        detector.reset()
        latest = nil
    }

    /// The range of a finished check.
    public func result(date: Date) -> VocalRange? {
        guard case .finished(let low, let high) = step else { return nil }
        return VocalRange(lowHz: low, highHz: high, date: date)
    }
}
