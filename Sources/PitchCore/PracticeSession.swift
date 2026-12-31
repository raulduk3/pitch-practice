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
    /// The passes of each repeated section, in the sequence of the session.
    public var passes: [SectionPass]

    public init(
        samples: [ComparisonSample],
        scores: [NoteScore?],
        toleranceCents: Double,
        settings: PracticeSettings = PracticeSettings(),
        passes: [SectionPass] = []
    ) {
        self.samples = samples
        self.scores = scores
        self.toleranceCents = toleranceCents
        self.settings = settings
        self.passes = passes
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            samples: try values.decode([ComparisonSample].self, forKey: .samples),
            scores: try values.decode([NoteScore?].self, forKey: .scores),
            toleranceCents: try values.decode(Double.self, forKey: .toleranceCents),
            settings: try values.decodeIfPresent(PracticeSettings.self, forKey: .settings) ?? PracticeSettings(),
            passes: try values.decodeIfPresent([SectionPass].self, forKey: .passes) ?? []
        )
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
    private var run: Int?
    /// The passes in the sequence of their first sample. The number of a pass is its position from 1.
    private var passes: [SongPass] = []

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
    private mutating func discontinuity() {
        grid.reset()
        run = nil
    }

    /// The time of each frame is the song time of the playback clock at the capture.
    /// The device delay is a time of the clock, so its song time is shorter at a lower tempo.
    /// Frames outside the state `playing` are ignored.
    @discardableResult
    public mutating func add(_ frames: [YINFrame]) -> [ComparisonSample] {
        guard state == .playing else { return [] }
        return add(frames) { SongPosition(time: $0) }
    }

    /// For a song time that is not continuous, for example with a repeated section.
    /// The time of each frame is a time that continues through each jump of the song, in seconds of song.
    /// `position` gives the place in the song at such a time, or nil where the song did not play.
    /// The session subtracts the device delay first, so a voice that arrives after a jump gets the place before the jump.
    /// In a pause, a frame also counts when it has a place: the voice of the time before the pause arrives late.
    @discardableResult
    public mutating func add(_ frames: [YINFrame], position: (Double) -> SongPosition?) -> [ComparisonSample] {
        guard state == .playing || state == .paused else { return [] }
        var emitted: [ComparisonSample] = []
        for var frame in frames {
            guard let place = position(frame.time - delay.total * settings.rate) else {
                discontinuity()
                continue
            }
            if place.run != run {
                grid.reset()
                run = place.run
            }
            frame.time = place.time
            var new = grid.add(frame)
            if let pass = place.pass, !new.isEmpty {
                let number = number(of: pass)
                for index in new.indices {
                    new[index].pass = number
                }
            }
            emitted += new
        }
        samples += emitted
        return emitted
    }

    private mutating func number(of pass: SongPass) -> Int {
        if let index = passes.lastIndex(where: { $0.id == pass.id }) { return index + 1 }
        passes.append(pass)
        return passes.count
    }

    /// The count of the passes that have a sample.
    public var passCount: Int { passes.count }

    /// Each pass with the scores of its own samples, for the notes in its section. A note that did not play in the pass has no score.
    public func sectionPasses() -> [SectionPass] {
        guard !passes.isEmpty else { return [] }
        var live = [[PitchSample]](repeating: [], count: passes.count)
        for sample in samples {
            if let number = sample.pass { live[number - 1].append(sample.pitchSample) }
        }
        return passes.enumerated().map { index, pass in
            let (part, indices) = reference.cut(to: pass.section)
            let scores = NoteScorer.score(reference: part, live: live[index], toleranceCents: toleranceCents)
            let played = PlayedTimes(live[index].map(\.time))
            return SectionPass(
                number: index + 1,
                section: pass.section,
                isComplete: played.fill(pass.section),
                notes: zip(indices, zip(part.notes, scores)).map { SectionNoteScore(index: $0, note: $1.0, score: played.contain($1.0) ? $1.1 : nil) }
            )
        }
    }

    /// A note that has more than one try gets the score of its last try.
    public func scores() -> [NoteScore?] {
        NoteScorer.score(reference: reference, live: samples.map(\.pitchSample), toleranceCents: toleranceCents)
    }

    public var result: PracticeResult {
        PracticeResult(
            samples: samples,
            scores: scores(),
            toleranceCents: toleranceCents,
            settings: settings,
            passes: sectionPasses()
        )
    }

    private mutating func move(from allowed: [PracticeState], to next: PracticeState) -> Bool {
        guard allowed.contains(state) else { return false }
        state = next
        discontinuity()
        return true
    }
}
