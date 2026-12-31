import Foundation
import Observation
import PitchAudio
import PitchCore

@MainActor
@Observable
final class TakesModel {
    struct Dependencies {
        var takes: @Sendable () -> [TakeInfo]
        var load: @Sendable (String) throws -> Take
        /// The analysis of the song in its original key.
        var analysis: @Sendable () throws -> Analysis
        var delete: @Sendable (String) throws -> Void
        var makePlayer: @Sendable (TakeInfo) throws -> TakePlayer

        static func system(library: Library, song: Song) -> Dependencies {
            Dependencies(
                takes: { library.takes(of: song.id) },
                load: { try library.take($0, of: song.id) },
                analysis: { try library.analysis(of: song.id) },
                delete: { try library.deleteTake($0, of: song.id) },
                makePlayer: { take in
                    guard let voice = library.voice(of: take, song: song.id) else { throw CocoaError(.fileNoSuchFile) }
                    return try TakePlayer(
                        accompaniment: try AudioDecoder.decode(library.accompaniment(of: song.id)),
                        voice: try AudioDecoder.decode(voice),
                        take: take
                    )
                }
            )
        }
    }

    struct Pair {
        var comparison: TakeComparison
        /// The analysis in the key of the first take.
        var analysis: Analysis
        /// The phrases of `analysis`.
        var phrases: [Phrase]
        var first: [ComparisonSample]
        /// The voice of the second take, moved to the key of the first take.
        var second: [ComparisonSample]
        /// The quality of each note of the song in the first take and in the second take.
        var firstQuality: [NoteQuality?]
        var secondQuality: [NoteQuality?]

        /// The quality in the first take of the note at `time`: the last note with a clear pitch that starts at or before `time`.
        func firstQuality(at time: Double) -> NoteQuality? {
            guard let index = analysis.notes.lastIndex(where: { !$0.uncertain && $0.start <= time }), index < firstQuality.count else { return nil }
            return firstQuality[index]
        }
    }

    let song: Song
    private(set) var takes: [TakeInfo] = []
    /// The takes that show together, in the sequence of their selection. Two at most.
    private(set) var selection: [String] = []
    private(set) var pair: Pair?
    private(set) var playing: String?
    private(set) var isPreparing = false
    private(set) var message: String?
    /// The take that waits for the confirmation of its delete.
    var pendingDelete: TakeInfo?

    @ObservationIgnored private let dependencies: Dependencies
    @ObservationIgnored private var player: TakePlayer?
    @ObservationIgnored private var watch: Task<Void, Never>?

    init(song: Song, dependencies: Dependencies) {
        self.song = song
        self.dependencies = dependencies
    }

    func reload() {
        takes = dependencies.takes()
        selection.removeAll { id in !takes.contains { $0.id == id } }
        compare()
    }

    func isSelected(_ take: TakeInfo) -> Bool {
        selection.contains(take.id)
    }

    /// A third take takes the place of the take that was selected first.
    func toggleSelection(_ take: TakeInfo) {
        if let index = selection.firstIndex(of: take.id) {
            selection.remove(at: index)
        } else {
            selection.append(take.id)
            if selection.count > 2 { selection.removeFirst() }
        }
        compare()
    }

    /// A take that plays stops first.
    func play(_ take: TakeInfo) async {
        stop()
        message = nil
        isPreparing = true
        defer { isPreparing = false }
        let makePlayer = dependencies.makePlayer
        do {
            let player = try await Task.detached(priority: .userInitiated) { try makePlayer(take) }.value
            try player.start()
            self.player = player
            playing = take.id
            watch = Task { [weak self] in
                while !Task.isCancelled, player.isPlaying {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                guard !Task.isCancelled else { return }
                self?.stop()
                if player.endedByDeviceChange { self?.message = "The audio device changed, and the take stopped." }
            }
        } catch {
            message = "The take did not play: \(error.localizedDescription)"
        }
    }

    func stop() {
        watch?.cancel()
        watch = nil
        player?.stop()
        player = nil
        playing = nil
    }

    func confirmDelete() {
        guard let take = pendingDelete else { return }
        pendingDelete = nil
        if playing == take.id { stop() }
        do {
            try dependencies.delete(take.id)
        } catch {
            message = "The take was not deleted: \(error.localizedDescription)"
        }
        reload()
    }

    private func compare() {
        guard selection.count == 2 else {
            pair = nil
            return
        }
        do {
            let analysis = try dependencies.analysis()
            let one = try dependencies.load(selection[0])
            let other = try dependencies.load(selection[1])
            let comparison = TakeComparison(notes: analysis.notes, one, other)
            let (first, second) = comparison.first.id == one.id ? (one, other) : (other, one)
            let semitones = comparison.first.settings.transposeSemitones - comparison.second.settings.transposeSemitones
            let ratio = Transposition.ratio(semitones: Double(semitones))
            let moved = analysis.transposed(semitones: Double(comparison.first.settings.transposeSemitones))
            pair = Pair(
                comparison: comparison,
                analysis: moved,
                phrases: Phrase.phrases(of: moved.notes),
                first: Self.curve(first.samples),
                second: Self.curve(second.samples).map { sample in
                    ComparisonSample(
                        time: sample.time,
                        hz: sample.hz.map { $0 * ratio },
                        referenceHz: sample.referenceHz.map { $0 * ratio },
                        level: sample.level,
                        confidence: sample.confidence
                    )
                },
                firstQuality: NoteQuality.ofNotes(analysis.notes, samples: first.samples, interval: analysis.interval, rate: first.info.playbackRate),
                secondQuality: NoteQuality.ofNotes(analysis.notes, samples: second.samples, interval: analysis.interval, rate: second.info.playbackRate)
            )
        } catch {
            pair = nil
            message = "The takes did not open: \(error.localizedDescription)"
        }
    }

    /// The samples in the sequence of time. Of a take with a repeated section, the last pass.
    private static func curve(_ samples: [ComparisonSample]) -> [ComparisonSample] {
        samples.lastPass.sorted { $0.time < $1.time }
    }
}
