import Foundation

public struct VocalRange: Codable, Sendable, Equatable {
    public let lowHz: Double
    public let highHz: Double
    public let date: Date
    /// How the singer held the note that set each end. Nil for a check from before the program measured it.
    public let lowQuality: NoteQuality?
    public let highQuality: NoteQuality?

    /// Nil when the highest note is not above the lowest note by a semitone or more.
    public init?(lowHz: Double, highHz: Double, date: Date, lowQuality: NoteQuality? = nil, highQuality: NoteQuality? = nil) {
        guard lowHz > 0, highHz.isFinite, lowHz.isFinite,
              Semitone.nearest(hz: highHz) > Semitone.nearest(hz: lowHz)
        else { return nil }
        self.lowHz = lowHz
        self.highHz = highHz
        self.date = date
        self.lowQuality = lowQuality
        self.highQuality = highQuality
    }

    private enum CodingKeys: String, CodingKey {
        case lowHz, highHz, date, lowQuality, highQuality
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard let range = VocalRange(
            lowHz: try values.decode(Double.self, forKey: .lowHz),
            highHz: try values.decode(Double.self, forKey: .highHz),
            date: try values.decode(Date.self, forKey: .date),
            // A quality that this version does not read is absent. The range stays.
            lowQuality: (try? values.decodeIfPresent(NoteQuality.self, forKey: .lowQuality)) ?? nil,
            highQuality: (try? values.decodeIfPresent(NoteQuality.self, forKey: .highQuality)) ?? nil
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

/// The content of the range file: each finished check, the earliest first.
private struct RangeFile: Decodable {
    var checks: [VocalRange]

    private enum CodingKeys: String, CodingKey {
        case checks
    }

    /// An entry that this version does not read is absent from the list. The other entries stay.
    private struct Entry: Decodable {
        var range: VocalRange?

        init(from decoder: any Decoder) {
            range = try? VocalRange(from: decoder)
        }
    }

    /// A file from before the history holds one range and no `checks`.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        checks = try values.decodeIfPresent([Entry].self, forKey: .checks)?.compactMap(\.range) ?? [VocalRange(from: decoder)]
    }
}

extension Library {
    public static let rangeFile = "range.json"

    private var rangeURL: URL { root.appendingPathComponent(Self.rangeFile) }

    /// Each finished check that this version reads, the earliest first. Empty when no check was done or the file is not readable.
    public func rangeHistory() -> [VocalRange] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: rangeURL) else { return [] }
        return (try? decoder.decode(RangeFile.self, from: data))?.checks ?? []
    }

    /// The range of the latest check, which the key suggestion uses.
    public func vocalRange() -> VocalRange? {
        rangeHistory().last
    }

    /// Adds the range of a finished check to the history.
    /// Each entry and each other field of the file stays as it is, also an entry that this version does not read.
    /// Only an absent file is an empty history. A file that is present and is not a range file stays, and the save throws.
    public func save(_ range: VocalRange) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let entry = try JSONSerialization.jsonObject(with: encoder.encode(range))

        var file: [String: Any] = ["checks": [Any]()]
        if FileManager.default.fileExists(atPath: rangeURL.path) {
            guard let stored = try JSONSerialization.jsonObject(with: Data(contentsOf: rangeURL)) as? [String: Any] else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: rangeURL])
            }
            file = stored["checks"] == nil ? ["checks": [stored]] : stored
        }
        guard let checks = file["checks"] as? [Any] else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: rangeURL])
        }
        file["checks"] = checks + [entry]
        try JSONSerialization.data(withJSONObject: file, options: [.sortedKeys, .withoutEscapingSlashes]).write(to: rangeURL, options: .atomic)
    }
}
