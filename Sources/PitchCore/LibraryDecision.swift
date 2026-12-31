import Foundation

public enum SongWork: Sendable, Equatable {
    case none
    /// The two tracks are complete. Only the analysis is necessary.
    case analysis
    /// The separation is necessary, and the analysis after it.
    case separation
}

public struct IntakeFile: Sendable, Equatable {
    public var name: String
    public var id: String

    public init(name: String, id: String) {
        self.name = name
        self.id = id
    }
}

public enum LibraryDecision {
    public static let audioExtensions: Set<String> = ["aac", "aif", "aiff", "caf", "flac", "m4a", "mp3", "mp4", "wav"]

    /// 15 minutes. The separation holds 44 bytes for each frame of a song, so this song needs 1.75 GB next to the model.
    public static let maximumSongSeconds = 900.0

    public static func isAudioFile(_ name: String) -> Bool {
        guard !name.hasPrefix("."), let dot = name.lastIndex(of: ".") else { return false }
        return audioExtensions.contains(name[name.index(after: dot)...].lowercased())
    }

    /// The files whose content is in no song, one for each content.
    public static func newFiles(_ files: [IntakeFile], known: Set<String>) -> [IntakeFile] {
        var seen = known
        return files.filter { seen.insert($0.id).inserted }
    }

    /// `files` are the names in the folder of the song. A track file is complete when it has its final name.
    public static func work(for song: Song, files: Set<String>) -> SongWork {
        let hasTracks = files.isSuperset(of: [Library.vocalsFile, Library.accompanimentFile])
        switch song.state {
        case .imported, .separating:
            return .separation
        case .analyzing, .failed:
            return hasTracks ? .analysis : .separation
        case .ready:
            guard hasTracks else { return .separation }
            return files.contains(Library.analysisFile) ? .none : .analysis
        }
    }
}

/// A file is stable when two successive observations give the same size, so that a copy in progress is not read.
public struct StableSizes: Sendable {
    private var sizes: [String: Int] = [:]

    public init() {}

    public mutating func stable(_ observed: [String: Int]) -> [String] {
        let names = observed.filter { name, size in size > 0 && sizes[name] == size }.keys.sorted()
        sizes = observed
        return names
    }
}
