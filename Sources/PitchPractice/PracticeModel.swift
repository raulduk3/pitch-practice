import Foundation
import Observation
import PitchAudio
import PitchCore

struct PracticeMaterial: Sendable {
    var audio: SongAudio
    var analysis: Analysis
    /// The transposition that the library holds for the song. Nil gives the value of the song.
    var transposeSemitones: Int?
}

struct NoteRow: Identifiable, Equatable {
    /// The position of the note in the analysis, from 1.
    let id: Int
    let note: Note
    let score: NoteScore?
    var quality: NoteQuality?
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
        /// The second value is the tolerance of the session in cents.
        var makeEngine: @MainActor (PracticeMaterial, Double) throws -> PracticeEngine
        var saveTransposition: @Sendable (Song, Int) throws -> Void = { _, _ in }
        /// Nil saves no take.
        var takeKeeper: @MainActor (Song) -> TakeKeeper? = { _ in nil }

        static func system(library: Library) -> Dependencies {
            Dependencies(
                load: { song in
                    PracticeMaterial(
                        audio: try SongAudio.load(song, from: library),
                        analysis: try library.analysis(of: song.id),
                        transposeSemitones: library.song(id: song.id)?.transposeSemitones
                    )
                },
                permission: { isSmokeTest ? false : await MicrophonePermission.request() },
                makeEngine: {
                    try PracticeEngine(song: $0.audio, analysis: $0.analysis, microphone: SystemMicrophone(), toleranceCents: $1)
                },
                saveTransposition: { song, semitones in try library.setTransposition(semitones, of: song.id) },
                takeKeeper: { TakeKeeper(library: library, songID: $0.id) }
            )
        }
    }

    let song: Song
    private(set) var material = Material.loading
    private(set) var state = PracticeState.idle
    private(set) var songTime = 0.0
    private(set) var latest: ComparisonSample?
    /// The quality of the note in progress. The values of a note stay until the next note starts.
    private(set) var quality: NoteQuality?
    /// The live cue of the session in progress.
    private(set) var cue = CueReader()
    private(set) var delay = DeviceDelay()
    private(set) var rows: [NoteRow] = []
    private(set) var message: String?
    /// The reference of the comparison, at the transposition of the song. The note display reads it.
    private(set) var analysis: Analysis? {
        didSet { phrases = analysis.map { Phrase.phrases(of: $0.notes) } ?? [] }
    }
    private(set) var phrases: [Phrase] = []
    /// The transposition of the song in semitones. `setTransposition` changes it.
    private(set) var transposeSemitones: Int
    /// The tempo of the practice as a percentage. It belongs to this view and is not saved. `setTempo` changes it.
    private(set) var tempoPercent = 100
    /// The tolerance of the scores in cents. It belongs to this view and is not saved. `setTolerance` changes it.
    private(set) var toleranceCents = Tolerance.standard
    /// The last complete session. A take is made from it.
    private(set) var result: PracticeResult?
    let sectionLoop = SectionLoopModel()
    /// The take of the last session that has a note with a voice.
    private(set) var lastTake: TakeInfo?

    var originalVoice = VoiceLevel.originalVoice {
        didSet { engine?.originalVoice = originalVoice }
    }
    /// The volume of the accompaniment, from 0 to 1.
    var musicLevel = 1.0 {
        didSet { engine?.musicLevel = musicLevel }
    }
    var monitoring = VoiceLevel.microphone {
        didSet { engine?.monitoring = monitoring }
    }
    var delayOffsetMilliseconds = 0.0 {
        didSet { engine?.delayOffset = delayOffsetMilliseconds / 1000 }
    }

    /// The quality of the note in progress reads this many of the last samples: 30 s.
    static let qualitySamples = 3000

    @ObservationIgnored private let dependencies: Dependencies
    @ObservationIgnored private var loaded: PracticeMaterial?
    @ObservationIgnored private(set) var engine: PracticeEngine?
    @ObservationIgnored private var poll: Task<Void, Never>?
    @ObservationIgnored private lazy var takeKeeper = dependencies.takeKeeper(song)

    init(song: Song, dependencies: Dependencies) {
        self.song = song
        self.dependencies = dependencies
        transposeSemitones = Transposition.clamped(song.transposeSemitones)
    }

    var settings: PracticeSettings {
        PracticeSettings(transposeSemitones: transposeSemitones, tempoPercent: tempoPercent)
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
            transposeSemitones = Transposition.clamped(loaded.transposeSemitones ?? song.transposeSemitones)
            analysis = loaded.analysis.transposed(semitones: Double(transposeSemitones))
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
            try begin(loaded, at: 0)
        } catch {
            message = "The practice did not start: \(error.localizedDescription)"
        }
    }

    func setTempo(_ percent: Int) {
        let percent = Tempo.clamped(percent)
        guard percent != tempoPercent else { return }
        tempoPercent = percent
        restartSession()
    }

    func setTolerance(_ cents: Int) {
        let cents = Tolerance.clamped(cents)
        guard cents != toleranceCents else { return }
        toleranceCents = cents
        restartSession()
    }

    /// Saves the transposition with the song.
    func setTransposition(_ semitones: Int) {
        let semitones = Transposition.clamped(semitones)
        guard semitones != transposeSemitones else { return }
        transposeSemitones = semitones
        analysis = loaded?.analysis.transposed(semitones: Double(semitones))
        do {
            try dependencies.saveTransposition(song, semitones)
        } catch {
            message = "The transposition was not saved: \(error.localizedDescription)"
        }
        restartSession()
    }

    /// One session has one tempo, one tolerance and one transposition.
    /// So a change during practice ends the session and starts a new one at the same song time.
    private func restartSession() {
        guard let engine, let loaded, state == .playing || state == .paused else { return }
        let time = engine.songTime
        let wasPaused = state == .paused
        engine.stop()
        keepTake(of: engine)
        poll?.cancel()
        poll = nil
        self.engine = nil
        do {
            try begin(loaded, at: time)
            if wasPaused { pause() }
        } catch {
            state = .idle
            message = "The practice did not start again: \(error.localizedDescription)"
        }
    }

    private func begin(_ loaded: PracticeMaterial, at time: Double) throws {
        let engine = try dependencies.makeEngine(loaded, Double(toleranceCents))
        engine.originalVoice = originalVoice
        engine.musicLevel = musicLevel
        engine.monitoring = monitoring
        engine.delayOffset = delayOffsetMilliseconds / 1000
        engine.settings = settings
        if time > 0 { engine.seek(to: time) }
        sectionLoop.attach(to: engine)
        takeKeeper?.begin(engine)
        try engine.start()
        self.engine = engine
        rows = []
        latest = nil
        quality = nil
        cue = CueReader(toleranceCents: Double(toleranceCents), rate: engine.playbackRate)
        result = nil
        delay = engine.delay
        refresh()
        poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                self?.refresh()
            }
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

    func stop() {
        engine?.stop()
        refresh()
    }

    /// Each session that ends becomes a take, when it has a note with a voice.
    private func keepTake(of engine: PracticeEngine) {
        do {
            lastTake = try takeKeeper?.finish(engine) ?? lastTake
        } catch {
            message = "The take was not saved in full: \(error.localizedDescription)"
        }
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
        for sample in engine.samples(from: cue.sampleCount) { cue.add(sample) }
        if let analysis {
            quality = NoteQuality.inProgress(
                notes: analysis.notes,
                samples: engine.samples(from: max(snapshot.sampleCount - Self.qualitySamples, 0)).lastPass,
                interval: analysis.interval,
                rate: engine.playbackRate
            )
        }
        sectionLoop.refresh()
        guard state == .finished else { return }

        engine.stop()
        let result = engine.result
        self.result = result
        sectionLoop.finish(result)
        if engine.endedByDeviceChange { message = PracticeText.deviceChanged }
        keepTake(of: engine)
        let qualities = NoteQuality.ofNotes(engine.reference.notes, samples: result.samples, interval: engine.reference.interval, rate: engine.playbackRate)
        rows = zip(engine.reference.notes, result.scores).enumerated().map { index, pair in
            NoteRow(id: index + 1, note: pair.0, score: pair.1, quality: qualities[index])
        }
        poll?.cancel()
        poll = nil
        self.engine = nil
    }
}
