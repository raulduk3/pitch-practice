import Foundation
import Observation
import PitchAudio
import PitchCore

struct PracticeMaterial: Sendable {
    var audio: SongAudio
    var analysis: Analysis
}

struct NoteRow: Identifiable, Equatable {
    /// The position of the note in the analysis, from 1.
    let id: Int
    let note: Note
    let score: NoteScore?
}

/// The state of one practice view. Each start makes a new engine, because one engine serves one session.
@MainActor
@Observable
final class PracticeModel {
    enum Material: Equatable {
        case loading
        case ready
        case failed(String)
    }

    struct Dependencies {
        var load: @Sendable (Song) throws -> PracticeMaterial
        /// Called only when the singer starts practice.
        var permission: @Sendable () async -> Bool
        var makeEngine: @MainActor (PracticeMaterial) throws -> PracticeEngine

        static func system(library: Library) -> Dependencies {
            Dependencies(
                load: { song in
                    PracticeMaterial(audio: try SongAudio.load(song, from: library), analysis: try library.analysis(of: song.id))
                },
                permission: { isSmokeTest ? false : await MicrophonePermission.request() },
                makeEngine: { try PracticeEngine(song: $0.audio, analysis: $0.analysis, microphone: SystemMicrophone()) }
            )
        }
    }

    let song: Song
    private(set) var material = Material.loading
    private(set) var state = PracticeState.idle
    private(set) var songTime = 0.0
    private(set) var latest: ComparisonSample?
    private(set) var delay = DeviceDelay()
    private(set) var rows: [NoteRow] = []
    private(set) var message: String?
    /// The reference of the comparison. The note display reads it.
    private(set) var analysis: Analysis?
    /// The last complete session. A take is made from it.
    private(set) var result: PracticeResult?

    var signal = SongSignal.accompaniment {
        didSet { engine?.songSignal = signal }
    }
    var monitoring = Monitoring() {
        didSet { engine?.monitoring = monitoring }
    }
    var delayOffsetMilliseconds = 0.0 {
        didSet { engine?.delayOffset = delayOffsetMilliseconds / 1000 }
    }

    @ObservationIgnored private let dependencies: Dependencies
    @ObservationIgnored private var loaded: PracticeMaterial?
    @ObservationIgnored private var engine: PracticeEngine?
    @ObservationIgnored private var poll: Task<Void, Never>?

    init(song: Song, dependencies: Dependencies) {
        self.song = song
        self.dependencies = dependencies
    }

    var duration: Double { loaded?.audio.duration ?? song.duration }
    var canStart: Bool { material == .ready && (state == .idle || state == .finished) }

    func load() async {
        guard material == .loading, loaded == nil else { return }
        let song = song
        let load = dependencies.load
        do {
            let loaded = try await Task.detached(priority: .userInitiated) { try load(song) }.value
            self.loaded = loaded
            analysis = loaded.analysis
            material = .ready
        } catch {
            material = .failed("The song could not be opened: \(error.localizedDescription)")
        }
    }

    func start() async {
        guard canStart, let loaded else { return }
        message = nil
        guard await dependencies.permission() else {
            message = "Pitch Practice has no permission to use the microphone. Give it in System Settings, Privacy & Security, Microphone."
            return
        }
        do {
            let engine = try dependencies.makeEngine(loaded)
            engine.songSignal = signal
            engine.monitoring = monitoring
            engine.delayOffset = delayOffsetMilliseconds / 1000
            try engine.start()
            self.engine = engine
            rows = []
            latest = nil
            result = nil
            delay = engine.delay
            refresh()
            poll = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(50))
                    self?.refresh()
                }
            }
        } catch {
            message = "The practice did not start: \(error.localizedDescription)"
        }
    }

    func pause() {
        engine?.pause()
        refresh()
    }

    func resume() {
        engine?.resume()
        refresh()
    }

    /// Ends the session and shows the score of each note.
    func stop() {
        engine?.stop()
        refresh()
    }

    /// The comparison samples of the current or the last session from `index`, in the sequence of their emission.
    func comparisonSamples(from index: Int = 0) -> [ComparisonSample] {
        engine?.samples(from: index) ?? Array((result?.samples ?? []).dropFirst(index))
    }

    var comparisonSampleCount: Int { engine?.snapshot.sampleCount ?? result?.samples.count ?? 0 }
    /// The song time of the audio clock at this moment. `songTime` changes only at each refresh.
    var displayTime: Double { engine?.songTime ?? songTime }

    func refresh() {
        guard let engine else { return }
        let snapshot = engine.snapshot
        state = snapshot.state
        songTime = snapshot.songTime
        latest = snapshot.latest ?? latest
        delay = engine.delay
        guard state == .finished else { return }

        engine.stop()
        let result = engine.result
        self.result = result
        rows = zip(loaded?.analysis.notes ?? [], result.scores).enumerated().map { index, pair in
            NoteRow(id: index + 1, note: pair.0, score: pair.1)
        }
        poll?.cancel()
        poll = nil
        self.engine = nil
    }
}
