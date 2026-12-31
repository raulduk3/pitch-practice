public struct Stems: Sendable, Equatable {
    public var vocals: StereoAudio
    public var accompaniment: StereoAudio

    public init(vocals: StereoAudio, accompaniment: StereoAudio) {
        self.vocals = vocals
        self.accompaniment = accompaniment
    }
}

public protocol Separator: Sendable {
    /// `progress` receives the completed part of the work, from 0 to 1.
    func separate(_ mix: StereoAudio, progress: @escaping @Sendable (Double) -> Void) async throws -> Stems
}
