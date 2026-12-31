import Foundation
import Observation
import PitchCore

@MainActor
@Observable
final class KeyAdvice {
    let library: Library
    private(set) var range: VocalRange?
    /// The count of the finished checks before the check of `range`.
    private(set) var earlierChecks = 0
    private(set) var message: String?
    private var songRanges: [String: SongRange] = [:]
    @ObservationIgnored private var examined: Set<String> = []

    init(library: Library) {
        self.library = library
    }

    func load(songs: [Song]) async {
        show(library.rangeHistory())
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

    private func show(_ history: [VocalRange]) {
        range = history.last
        earlierChecks = max(history.count - 1, 0)
    }

    func store(_ range: VocalRange) {
        do {
            try library.save(range)
            show(library.rangeHistory())
            message = nil
        } catch {
            message = "The range was not saved: \(error.localizedDescription)"
        }
    }
}
