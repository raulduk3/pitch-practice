public enum PracticeState: String, Codable, Sendable, Equatable {
    case idle
    case playing
    case paused
    case finished
}

/// What one practice session leaves: each comparison sample in the sequence of its emission, and the score of each note.
public struct PracticeResult: Codable, Sendable, Equatable {
    public var samples: [ComparisonSample]
    /// One element for each note of the reference, in the same sequence.
    public var scores: [NoteScore?]
    public var toleranceCents: Double
    /// The transposition and the tempo of the session. The reference pitch of each sample and each score has the transposition.
    public var settings: PracticeSettings

    public init(
        samples: [ComparisonSample],
        scores: [NoteScore?],
        toleranceCents: Double,
        settings: PracticeSettings = PracticeSettings()
    ) {
        self.samples = samples
        self.scores = scores
        self.toleranceCents = toleranceCents
        self.settings = settings
    }
}

/// One practice of one song: live pitch frames go in, comparison samples and the score of each note come out.
public struct PracticeSession: Sendable {
    /// The analysis of the song at the transposition of the session.
    public let reference: Analysis
    public let settings: PracticeSettings
    public var delay: DeviceDelay
    public var toleranceCents: Double
    public private(set) var state = PracticeState.idle
    public private(set) var samples: [ComparisonSample] = []
    private var grid: LiveGrid

    /// `song` is the analysis of the song in its original key. The session moves it by the transposition of `settings`.
    public init(
        reference song: Analysis,
        delay: DeviceDelay = DeviceDelay(),
        toleranceCents: Double = NoteScorer.defaultToleranceCents,
        settings: PracticeSettings = PracticeSettings()
    ) {
        reference = song.transposed(semitones: Double(settings.transposeSemitones))
        self.settings = settings
        self.delay = delay
        self.toleranceCents = toleranceCents
        grid = LiveGrid(reference: reference)
    }

    @discardableResult
    public mutating func start() -> Bool {
        move(from: [.idle], to: .playing)
    }

    @discardableResult
    public mutating func pause() -> Bool {
        move(from: [.playing], to: .paused)
    }

    @discardableResult
    public mutating func resume() -> Bool {
        move(from: [.paused], to: .playing)
    }

    @discardableResult
    public mutating func finish() -> Bool {
        move(from: [.playing, .paused], to: .finished)
    }

    /// Call after a jump of the song time, so that no value joins the two sides of the jump.
    public mutating func discontinuity() {
        grid.reset()
    }

    /// The time of each frame is the song time of the playback clock at the capture.
    /// The device delay is a time of the clock, so its song time is shorter at a lower tempo.
    /// Frames outside the state `playing` are ignored.
    @discardableResult
    public mutating func add(_ frames: [YINFrame]) -> [ComparisonSample] {
        guard state == .playing else { return [] }
        var emitted: [ComparisonSample] = []
        for var frame in frames {
            frame.time -= delay.total * settings.rate
            emitted += grid.add(frame)
        }
        samples += emitted
        return emitted
    }

    /// Where one song time has more than one sample, the last sample counts.
    public func scores() -> [NoteScore?] {
        NoteScorer.score(reference: reference, live: samples.map(\.pitchSample), toleranceCents: toleranceCents)
    }

    public var result: PracticeResult {
        PracticeResult(samples: samples, scores: scores(), toleranceCents: toleranceCents, settings: settings)
    }

    private mutating func move(from allowed: [PracticeState], to next: PracticeState) -> Bool {
        guard allowed.contains(state) else { return false }
        state = next
        grid.reset()
        return true
    }
}
