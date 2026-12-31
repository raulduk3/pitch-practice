public struct NoteScore: Codable, Sendable, Equatable {
    public var medianSignedCents: Double?
    public var meanAbsCents: Double?
    public var percentInTolerance: Double?

    public init(medianSignedCents: Double?, meanAbsCents: Double?, percentInTolerance: Double?) {
        self.medianSignedCents = medianSignedCents
        self.meanAbsCents = meanAbsCents
        self.percentInTolerance = percentInTolerance
    }
}
