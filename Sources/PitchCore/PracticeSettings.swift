/// What one practice session keeps the same from its start to its end.
public struct PracticeSettings: Codable, Sendable, Equatable {
    public let transposeSemitones: Int
    public let tempoPercent: Int

    /// A value outside its range becomes the nearest limit.
    public init(transposeSemitones: Int = 0, tempoPercent: Int = 100) {
        self.transposeSemitones = Transposition.clamped(transposeSemitones)
        self.tempoPercent = Tempo.clamped(tempoPercent)
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            transposeSemitones: try values.decodeIfPresent(Int.self, forKey: .transposeSemitones) ?? 0,
            tempoPercent: try values.decodeIfPresent(Int.self, forKey: .tempoPercent) ?? 100
        )
    }

    /// The seconds of song in one second of clock.
    public var rate: Double { Tempo.rate(percent: tempoPercent) }
}
