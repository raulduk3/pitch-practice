import Foundation

/// The live voice against the original voice at one song time. It holds no display value.
public struct ComparisonSample: Codable, Sendable, Equatable {
    /// Song time in seconds, at the time of the reference sample of the same slot.
    public var time: Double
    /// Nil means no pitch.
    public var hz: Double?
    public var note: NoteLabel?
    public var referenceHz: Double?
    /// Positive means sharp. Nil when the voice or the original has no pitch.
    public var cents: Double?
    /// The RMS of the microphone signal, where 1 is full scale.
    public var level: Double
    public var confidence: Double

    public init(time: Double, hz: Double?, referenceHz: Double?, level: Double, confidence: Double) {
        self.time = time
        self.hz = hz
        self.note = hz.flatMap(NoteLabel.init(hz:))
        self.referenceHz = referenceHz
        self.cents = if let hz, let referenceHz { Cents.between(hz, and: referenceHz) } else { nil }
        self.level = level
        self.confidence = confidence
    }

    public var levelDBFS: Double { 20 * log10(max(level, 1e-10)) }
    public var pitchSample: PitchSample { PitchSample(time: time, hz: hz, confidence: confidence) }
}
