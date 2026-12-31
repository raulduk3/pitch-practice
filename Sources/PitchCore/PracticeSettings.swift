/// What one practice session keeps the same from its start to its end.
public struct PracticeSettings: Codable, Sendable, Equatable {
    public let transposeSemitones: Int

    /// A value outside its range becomes the nearest limit.
    public init(transposeSemitones: Int = 0) {
        self.transposeSemitones = Transposition.clamped(transposeSemitones)
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(transposeSemitones: try values.decodeIfPresent(Int.self, forKey: .transposeSemitones) ?? 0)
    }
}
