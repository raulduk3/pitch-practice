import Foundation

/// The folders and files of the library below one root folder.
public struct Library: Sendable {
    public static let songFile = "song.json"
    public static let vocalsFile = "vocals.wav"
    public static let accompanimentFile = "accompaniment.wav"
    public static let analysisFile = "analysis.json"

    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public var inbox: URL { root.appendingPathComponent("Inbox", isDirectory: true) }
    public var songsFolder: URL { root.appendingPathComponent("Library", isDirectory: true) }

    public func folder(of id: String) -> URL { songsFolder.appendingPathComponent(id, isDirectory: true) }
    public func original(of song: Song) -> URL { folder(of: song.id).appendingPathComponent(song.originalFile) }
    public func vocals(of id: String) -> URL { folder(of: id).appendingPathComponent(Self.vocalsFile) }
    public func accompaniment(of id: String) -> URL { folder(of: id).appendingPathComponent(Self.accompanimentFile) }

    public func createFolders() throws {
        for folder in [inbox, songsFolder] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    /// The songs in the sequence of their titles. A folder with no readable `song.json` is not a song.
    public func songs() -> [Song] {
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: songsFolder.path)) ?? []
        return ids.compactMap(song(id:)).sorted {
            ($0.title.lowercased(), $0.id) < ($1.title.lowercased(), $1.id)
        }
    }

    public func song(id: String) -> Song? {
        let url = folder(of: id).appendingPathComponent(Self.songFile)
        guard let data = try? Data(contentsOf: url), let song = try? JSONDecoder().decode(Song.self, from: data),
              song.id == id
        else { return nil }
        return song
    }

    public func save(_ song: Song) throws {
        try write(song, to: Self.songFile, id: song.id)
    }

    /// Saves the transposition of a song with the song. A value outside the range becomes the nearest limit.
    public func setTransposition(_ semitones: Int, of id: String) throws {
        guard var song = song(id: id) else { throw CocoaError(.fileNoSuchFile) }
        song.transposeSemitones = Transposition.clamped(semitones)
        try save(song)
    }

    public func files(of id: String) -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: folder(of: id).path)) ?? [])
    }

    public func analysis(of id: String) throws -> Analysis {
        let data = try Data(contentsOf: folder(of: id).appendingPathComponent(Self.analysisFile))
        return try JSONDecoder().decode(Analysis.self, from: data)
    }

    public func save(_ analysis: Analysis, of id: String) throws {
        try write(analysis, to: Self.analysisFile, id: id)
    }

    private func write(_ value: some Encodable, to file: String, id: String) throws {
        try FileManager.default.createDirectory(at: folder(of: id), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(value).write(to: folder(of: id).appendingPathComponent(file), options: .atomic)
    }
}
