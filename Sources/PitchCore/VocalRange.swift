import Foundation

/// The lowest and the highest note that a singer held in a range check.
public struct VocalRange: Codable, Sendable, Equatable {
    public let lowHz: Double
    public let highHz: Double
    /// The time of the check.
    public let date: Date

    /// Nil when the highest note is not above the lowest note by a semitone or more.
    public init?(lowHz: Double, highHz: Double, date: Date) {
        guard lowHz > 0, highHz.isFinite, lowHz.isFinite,
              Semitone.nearest(hz: highHz) > Semitone.nearest(hz: lowHz)
        else { return nil }
        self.lowHz = lowHz
        self.highHz = highHz
        self.date = date
    }

    private enum CodingKeys: String, CodingKey {
        case lowHz, highHz, date
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard let range = VocalRange(
            lowHz: try values.decode(Double.self, forKey: .lowHz),
            highHz: try values.decode(Double.self, forKey: .highHz),
            date: try values.decode(Date.self, forKey: .date)
        ) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "The range has no span."))
        }
        self = range
    }

    /// The semitone numbers of the two notes. 69 is A4.
    public var lowest: Int { Semitone.nearest(hz: lowHz) }
    public var highest: Int { Semitone.nearest(hz: highHz) }

    public var lowLabel: NoteLabel? { NoteLabel(hz: lowHz) }
    public var highLabel: NoteLabel? { NoteLabel(hz: highHz) }
}

extension Semitone {
    /// The number of the nearest semitone. 69 is A4.
    public static func nearest(hz: Double) -> Int {
        Int(of(hz: hz).rounded())
    }
}

extension Library {
    public static let rangeFile = "range.json"

    private var rangeURL: URL { root.appendingPathComponent(Self.rangeFile) }

    /// The stored range of the singer. Nil when no check was done or the file is not readable.
    public func vocalRange() -> VocalRange? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: rangeURL) else { return nil }
        return try? decoder.decode(VocalRange.self, from: data)
    }

    public func save(_ range: VocalRange) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(range).write(to: rangeURL, options: .atomic)
    }
}
