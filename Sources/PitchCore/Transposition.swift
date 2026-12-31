import Foundation

/// A move of a song by semitones of twelve-tone equal temperament. A positive value is up.
public enum Transposition {
    public static let range = -12...12

    public static func clamped(_ semitones: Int) -> Int {
        min(max(semitones, range.lowerBound), range.upperBound)
    }

    /// The factor on each frequency.
    public static func ratio(semitones: Double) -> Double {
        pow(2, semitones / 12)
    }

    public static func cents(semitones: Int) -> Double {
        Double(semitones) * 100
    }
}
