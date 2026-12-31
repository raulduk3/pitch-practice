public struct PitchSample: Codable, Sendable, Equatable {
    public var time: Double
    public var hz: Double?
    public var confidence: Double

    public init(time: Double, hz: Double?, confidence: Double) {
        self.time = time
        self.hz = hz
        self.confidence = confidence
    }
}
