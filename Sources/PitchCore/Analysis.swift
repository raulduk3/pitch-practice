public struct Analysis: Codable, Sendable, Equatable {
    public var interval: Double
    public var samples: [PitchSample]
    public var notes: [Note]

    public init(interval: Double, samples: [PitchSample], notes: [Note]) {
        self.interval = interval
        self.samples = samples
        self.notes = notes
    }
}
