/// The state names the stage that is in work, so that a start after a stop knows where to continue.
public enum SongState: Codable, Sendable, Equatable {
    case imported
    case separating
    case analyzing
    case ready
    case failed(reason: String)
}

public struct Song: Codable, Sendable, Equatable, Identifiable {
    /// The first 32 hexadecimal digits of the SHA-256 of the original file.
    public var id: String
    public var title: String
    public var duration: Double
    public var state: SongState
    public var transposeSemitones: Int
    /// The name of the original file in the folder of the song.
    public var originalFile: String

    public init(
        id: String,
        title: String,
        duration: Double,
        state: SongState,
        transposeSemitones: Int = 0,
        originalFile: String
    ) {
        self.id = id
        self.title = title
        self.duration = duration
        self.state = state
        self.transposeSemitones = transposeSemitones
        self.originalFile = originalFile
    }
}
