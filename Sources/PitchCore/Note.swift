public struct Note: Codable, Sendable, Equatable {
    public var start: Double
    public var end: Double
    public var hz: Double
    public var uncertain: Bool

    public init(start: Double, end: Double, hz: Double, uncertain: Bool) {
        self.start = start
        self.end = end
        self.hz = hz
        self.uncertain = uncertain
    }
}
