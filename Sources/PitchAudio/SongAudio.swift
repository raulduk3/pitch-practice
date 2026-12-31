import Foundation
import PitchCore

/// The two separated tracks of one song, with the same number of frames.
public struct SongAudio: Sendable, Equatable {
    public let vocals: StereoAudio
    public let accompaniment: StereoAudio

    /// The shorter track gets silence at its end.
    public init(vocals: StereoAudio, accompaniment: StereoAudio) {
        let frames = max(vocals.frameCount, accompaniment.frameCount)
        self.vocals = Self.padded(vocals, to: frames)
        self.accompaniment = Self.padded(accompaniment, to: frames)
    }

    public var frameCount: Int { vocals.frameCount }
    public var duration: Double { vocals.duration }

    public static func load(_ song: Song, from library: Library) throws -> SongAudio {
        SongAudio(
            vocals: try AudioDecoder.decode(library.vocals(of: song.id)),
            accompaniment: try AudioDecoder.decode(library.accompaniment(of: song.id))
        )
    }

    private static func padded(_ audio: StereoAudio, to frames: Int) -> StereoAudio {
        guard audio.frameCount < frames else { return audio }
        let silence = [Float](repeating: 0, count: frames - audio.frameCount)
        return StereoAudio(left: audio.left + silence, right: audio.right + silence)
    }
}
