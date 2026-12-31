import Foundation
import PitchCore

public enum SongSignal: String, Codable, Sendable, Equatable, CaseIterable {
    case original
    case accompaniment
}

/// The two song signals of one song, with the same number of frames.
public struct SongAudio: Sendable, Equatable {
    public let original: StereoAudio
    public let accompaniment: StereoAudio

    /// The shorter signal gets silence at its end.
    public init(original: StereoAudio, accompaniment: StereoAudio) {
        let frames = max(original.frameCount, accompaniment.frameCount)
        self.original = Self.padded(original, to: frames)
        self.accompaniment = Self.padded(accompaniment, to: frames)
    }

    public var frameCount: Int { original.frameCount }
    public var duration: Double { original.duration }

    public static func load(_ song: Song, from library: Library) throws -> SongAudio {
        SongAudio(
            original: try AudioDecoder.decode(library.original(of: song)),
            accompaniment: try AudioDecoder.decode(library.accompaniment(of: song.id))
        )
    }

    private static func padded(_ audio: StereoAudio, to frames: Int) -> StereoAudio {
        guard audio.frameCount < frames else { return audio }
        let silence = [Float](repeating: 0, count: frames - audio.frameCount)
        return StereoAudio(left: audio.left + silence, right: audio.right + silence)
    }
}
