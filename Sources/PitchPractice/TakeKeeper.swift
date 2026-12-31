import Foundation
import PitchAudio
import PitchCore

/// Saves each session of one practice view as a take of the song.
@MainActor
final class TakeKeeper {
    private let library: Library
    private let songID: String
    private var current: (id: String, recorder: TakeRecorder)?

    init(library: Library, songID: String) {
        self.library = library
        self.songID = songID
    }

    /// Call before the start of the engine. The voice file gets each piece of the microphone signal from the start.
    func begin(_ engine: PracticeEngine) {
        library.removeIncompleteTakes(of: songID)
        let id = TakeInfo.makeID()
        let folder = library.folder(ofTake: id, song: songID)
        let recorder = TakeRecorder(url: folder.appendingPathComponent(Library.voiceFile))
        engine.microphoneTap = { recorder.append($0) }
        current = (id, recorder)
    }

    /// Call after the stop of the engine. Returns the take, or nil when the session has no note with a voice.
    /// When the voice file fails, the take is saved with no audio and the error is thrown.
    func finish(_ engine: PracticeEngine) throws -> TakeInfo? {
        guard let (id, recorder) = current else { return nil }
        current = nil
        let recorded = Result { try recorder.finish() }
        let take = Take(
            id: id,
            date: Date(),
            result: engine.result,
            notes: engine.reference.notes,
            delay: engine.delay,
            timeline: engine.timeline,
            audio: try? recorded.get()
        )
        guard take.hasScoredNote else {
            try? FileManager.default.removeItem(at: library.folder(ofTake: id, song: songID))
            return nil
        }
        try library.save(take, of: songID)
        _ = try recorded.get()
        return take.info
    }
}
