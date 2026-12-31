/// The time in seconds from the song signal at the playback clock to the same moment in the microphone signal.
public struct DeviceDelay: Codable, Sendable, Equatable {
    public var inputLatency: Double
    public var outputLatency: Double
    /// The correction that the singer sets. A positive value moves the voice to an earlier song time.
    public var offset: Double

    public init(inputLatency: Double = 0, outputLatency: Double = 0, offset: Double = 0) {
        self.inputLatency = inputLatency
        self.outputLatency = outputLatency
        self.offset = offset
    }

    public var total: Double { inputLatency + outputLatency + offset }

    /// The song time that reaches the ear when the output sounds `songTime`. `rate` is the seconds of song in one second of clock.
    public func heardSongTime(at songTime: Double, rate: Double = 1) -> Double {
        songTime - outputLatency * rate
    }
}
