/// The speed of the song for practice, as a percentage of its own speed.
public enum Tempo {
    public static let range = 50...100
    public static let step = 5

    public static func clamped(_ percent: Int) -> Int {
        min(max(percent, range.lowerBound), range.upperBound)
    }

    /// The seconds of song in one second of clock.
    public static func rate(percent: Int) -> Double {
        Double(percent) / 100
    }

    /// The rate that the audio plays at for a rate of the settings. The time-pitch unit has rate steps of 1/512.
    public static func unitRate(_ rate: Double) -> Double {
        (rate * 512).rounded() / 512
    }
}
