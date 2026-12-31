import Foundation
import Observation
import PitchCore

/// The stored range of the singer and the key suggestion of each song of the library.
@MainActor
@Observable
final class KeyAdvice {
    let library: Library
    private(set) var range: VocalRange?
    private(set) var message: String?
    private var songRanges: [String: SongRange] = [:]
    @ObservationIgnored private var examined: Set<String> = []

    init(library: Library) {
        self.library = library
    }

    /// Reads the stored range, and the range of each ready song that was not read before.
    func load(songs: [Song]) async {
        range = library.vocalRange()
        let ids = songs.filter { $0.state == .ready && !examined.contains($0.id) }.map(\.id)
        guard !ids.isEmpty else { return }
        examined.formUnion(ids)
        let library = library
        let found = await Task.detached(priority: .utility) {
            ids.reduce(into: [String: SongRange]()) { result, id in
                result[id] = (try? library.analysis(of: id)).flatMap(SongRange.init(analysis:))
            }
        }.value
        songRanges.merge(found) { _, new in new }
    }

    /// Nil when no range is stored, or the song is not ready or has no note with a clear pitch.
    func suggestion(for song: Song) -> KeySuggestion? {
        guard song.state == .ready, let range, let songRange = songRanges[song.id] else { return nil }
        return KeySuggestion(song: songRange, singer: range)
    }

    func apply(_ suggestion: KeySuggestion, to song: Song) {
        do {
            try library.setTransposition(suggestion.semitones, of: song.id)
            message = nil
        } catch {
            message = "The key of \(song.title) was not saved: \(error.localizedDescription)"
        }
    }

    func store(_ range: VocalRange) {
        do {
            try library.save(range)
            self.range = range
            message = nil
        } catch {
            message = "The range was not saved: \(error.localizedDescription)"
        }
    }
}
