import Foundation

/// One part of the song stream of a session in which the song time has no jump and the play state does not change.
public struct TakeRun: Codable, Sendable, Equatable {
    /// The start of the run in seconds of the song stream, from the start of the session.
    /// The stream moves at the tempo of the session, also during a pause.
    public var stream: Double
    /// The song time at the start of the run.
    public var songTime: Double
    /// False during a pause.
    public var plays: Bool

    public init(stream: Double, songTime: Double, plays: Bool) {
        self.stream = stream
        self.songTime = songTime
        self.plays = plays
    }
}

/// How the song played against the clock in one session. The playback of a take gives the same song stream again.
public struct TakeTimeline: Codable, Sendable, Equatable {
    /// The seconds of song in one second of clock: the rate step of the time-pitch unit.
    public var rate: Double
    /// The time of the first sample of the voice file, in seconds of clock from the start of the session.
    public var voiceStart: Double
    /// The part of the output latency that the time-pitch unit gave. The playback of a take has it again.
    public var unitLatency: Double
    /// The end of the session in seconds of the song stream.
    public var end: Double
    public var runs: [TakeRun]

    public init(rate: Double = 1, voiceStart: Double = 0, unitLatency: Double = 0, end: Double = 0, runs: [TakeRun] = []) {
        self.rate = rate
        self.voiceStart = voiceStart
        self.unitLatency = unitLatency
        self.end = end
        self.runs = runs
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            rate: try values.decodeIfPresent(Double.self, forKey: .rate) ?? 1,
            voiceStart: try values.decodeIfPresent(Double.self, forKey: .voiceStart) ?? 0,
            unitLatency: try values.decodeIfPresent(Double.self, forKey: .unitLatency) ?? 0,
            end: try values.decodeIfPresent(Double.self, forKey: .end) ?? 0,
            runs: try values.decodeIfPresent([TakeRun].self, forKey: .runs) ?? []
        )
    }

    /// The voice file starts this many seconds before the sample that belongs to the start of the song stream.
    /// The singer hears the song later by the output latency, and the microphone gives the voice later by the input latency.
    /// In the playback of a take, the song passes the time-pitch unit again, so that part of the delay stays.
    public func voiceLead(delay: DeviceDelay) -> Double {
        delay.total - unitLatency - voiceStart
    }
}

public struct TakeAudio: Codable, Sendable, Equatable {
    /// The name of the file in the folder of the take.
    public var file: String
    public var sampleRate: Double
    public var frameCount: Int

    public init(file: String, sampleRate: Double, frameCount: Int) {
        self.file = file
        self.sampleRate = sampleRate
        self.frameCount = frameCount
    }

    public var duration: Double { sampleRate > 0 ? Double(frameCount) / sampleRate : 0 }
}

/// What a list of takes shows of one take. It is the part of `take.json` without the samples and the scores.
public struct TakeInfo: Codable, Sendable, Equatable, Identifiable {
    /// The name of the folder of the take.
    public var id: String
    public var date: Date
    public var settings: PracticeSettings
    public var toleranceCents: Double
    public var delay: DeviceDelay
    /// Nil in a take that has no summary.
    public var summary: ScoreSummary?
    /// The section of the last pass, when the take has a repeated section.
    public var section: SongSection?
    public var passCount: Int
    public var audio: TakeAudio?
    public var timeline: TakeTimeline

    public init(
        id: String,
        date: Date,
        settings: PracticeSettings = PracticeSettings(),
        toleranceCents: Double = NoteScorer.defaultToleranceCents,
        delay: DeviceDelay = DeviceDelay(),
        summary: ScoreSummary? = nil,
        section: SongSection? = nil,
        passCount: Int = 0,
        audio: TakeAudio? = nil,
        timeline: TakeTimeline = TakeTimeline()
    ) {
        self.id = id
        // The file holds whole seconds.
        self.date = Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
        self.settings = settings
        self.toleranceCents = toleranceCents
        self.delay = delay
        self.summary = summary
        self.section = section
        self.passCount = passCount
        self.audio = audio
        self.timeline = timeline
    }

    /// Only the date is necessary. Each other field has a value when it is absent, so that a later version reads an earlier file.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try values.decodeIfPresent(String.self, forKey: .id) ?? "",
            date: try values.decode(Date.self, forKey: .date),
            settings: try values.decodeIfPresent(PracticeSettings.self, forKey: .settings) ?? PracticeSettings(),
            toleranceCents: try values.decodeIfPresent(Double.self, forKey: .toleranceCents) ?? NoteScorer.defaultToleranceCents,
            delay: try values.decodeIfPresent(DeviceDelay.self, forKey: .delay) ?? DeviceDelay(),
            summary: try values.decodeIfPresent(ScoreSummary.self, forKey: .summary),
            section: try values.decodeIfPresent(SongSection.self, forKey: .section),
            passCount: try values.decodeIfPresent(Int.self, forKey: .passCount) ?? 0,
            audio: try values.decodeIfPresent(TakeAudio.self, forKey: .audio),
            timeline: try values.decodeIfPresent(TakeTimeline.self, forKey: .timeline) ?? TakeTimeline()
        )
    }

    /// The seconds of song in one second of clock in the session of the take.
    /// A take with no rate in its timeline gets the rate step of its tempo.
    public var playbackRate: Double {
        timeline.rate > 0 ? timeline.rate : Tempo.unitRate(settings.rate)
    }

    /// A name that sorts by the date and is different for two takes of one second.
    public static func makeID(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return "\(formatter.string(from: date))-\(UUID().uuidString.prefix(8).lowercased())"
    }
}

/// One practice session that the program saved: `take.json` in the folder of the take.
public struct Take: Codable, Sendable, Equatable, Identifiable {
    public var info: TakeInfo
    /// One element for each note of the song, in the same sequence.
    public var scores: [NoteScore?]
    /// The pitch curve of the voice against the original voice.
    public var samples: [ComparisonSample]
    public var passes: [SectionPass]

    public var id: String { info.id }

    public init(info: TakeInfo, scores: [NoteScore?], samples: [ComparisonSample] = [], passes: [SectionPass] = []) {
        self.info = info
        self.scores = scores
        self.samples = samples
        self.passes = passes
    }

    /// The take of a session. `notes` are the notes that the session scored, in the sequence of `result.scores`.
    public init(
        id: String,
        date: Date,
        result: PracticeResult,
        notes: [Note],
        delay: DeviceDelay,
        timeline: TakeTimeline,
        audio: TakeAudio?
    ) {
        self.init(
            info: TakeInfo(
                id: id,
                date: date,
                settings: result.settings,
                toleranceCents: result.toleranceCents,
                delay: delay,
                summary: result.summary(of: notes),
                section: result.passes.last?.section,
                passCount: result.passes.count,
                audio: audio,
                timeline: timeline
            ),
            scores: result.scores,
            samples: result.samples,
            passes: result.passes
        )
    }

    private enum CodingKeys: String, CodingKey {
        case scores
        case samples
        case passes
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            info: try TakeInfo(from: decoder),
            scores: try values.decodeIfPresent([NoteScore?].self, forKey: .scores) ?? [],
            samples: try values.decodeIfPresent([ComparisonSample].self, forKey: .samples) ?? [],
            passes: try values.decodeIfPresent([SectionPass].self, forKey: .passes) ?? []
        )
    }

    /// The fields of `info` are fields of the same object, so that a list reads them without the samples.
    public func encode(to encoder: any Encoder) throws {
        try info.encode(to: encoder)
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(scores, forKey: .scores)
        try values.encode(samples, forKey: .samples)
        try values.encode(passes, forKey: .passes)
    }

    /// True when the voice has a pitch in one note or more. A session with no such note makes no take.
    public var hasScoredNote: Bool {
        scores.contains { $0?.medianSignedCents != nil }
    }
}

extension PracticeResult {
    /// The summary of the notes that the session played: each note that has a comparison sample in its time.
    /// A note after the stop, or outside a repeated section, does not count.
    public func summary(of notes: [Note]) -> ScoreSummary {
        let times = PlayedTimes(samples.map(\.time))
        var played: [Note] = []
        var playedScores: [NoteScore?] = []
        for (note, score) in zip(notes, scores) where times.contain(note) {
            played.append(note)
            playedScores.append(score)
        }
        return ScoreSummary(notes: played, scores: playedScores)
    }
}

/// The song times that played: those of the comparison samples, with a voice or with none.
struct PlayedTimes {
    /// The song played through a gap of this time. The pitch detection needs up to 0.1 s of signal at a start and after a pause.
    private static let maxGap = 0.1

    private let times: [Double]

    init(_ times: [Double]) {
        self.times = times.sorted()
    }

    /// True when a part of the note played.
    func contain(_ note: Note) -> Bool {
        var low = 0
        var high = times.count
        while low < high {
            let middle = (low + high) / 2
            if times[middle] < note.start { low = middle + 1 } else { high = middle }
        }
        return low < times.count && times[low] < note.end
    }

    /// True when the section played from its start to its end.
    func fill(_ section: SongSection) -> Bool {
        let edges = [section.start] + times + [section.end]
        return zip(edges, edges.dropFirst()).allSatisfy { $1 - $0 <= Self.maxGap }
    }
}

/// Two takes of one song together: the score of each note in both takes.
public struct TakeComparison: Sendable, Equatable {
    public struct Row: Sendable, Equatable, Identifiable {
        /// The position of the note in the notes of the song, from 0.
        public var index: Int
        /// The note in the original key.
        public var note: Note
        public var first: NoteScore?
        public var second: NoteScore?

        public var id: Int { index }

        /// The percentage in tolerance of the second take minus that of the first take. A positive value is an improvement.
        public var percentChange: Double? {
            guard let before = first?.percentInTolerance, let after = second?.percentInTolerance else { return nil }
            return after - before
        }
    }

    /// The earlier take.
    public var first: TakeInfo
    public var second: TakeInfo
    /// One row for each note that has a score in one take or in both.
    public var rows: [Row]

    /// The takes go in the sequence of their dates. `notes` are the notes of the song.
    public init(notes: [Note], _ one: Take, _ other: Take) {
        let (first, second) = (one.info.date, one.id) <= (other.info.date, other.id) ? (one, other) : (other, one)
        self.first = first.info
        self.second = second.info
        rows = notes.indices.compactMap { index in
            let before = index < first.scores.count ? first.scores[index] : nil
            let after = index < second.scores.count ? second.scores[index] : nil
            guard before != nil || after != nil else { return nil }
            return Row(index: index, note: notes[index], first: before, second: after)
        }
    }
}

extension Library {
    public static let takesFolder = "takes"
    public static let takeFile = "take.json"
    public static let voiceFile = "voice.wav"

    public func takesFolder(of song: String) -> URL {
        folder(of: song).appendingPathComponent(Self.takesFolder, isDirectory: true)
    }

    public func folder(ofTake take: String, song: String) -> URL {
        takesFolder(of: song).appendingPathComponent(take, isDirectory: true)
    }

    /// The voice file of a take. Nil when the take has no audio.
    public func voice(of take: TakeInfo, song: String) -> URL? {
        take.audio.map { folder(ofTake: take.id, song: song).appendingPathComponent($0.file) }
    }

    public func save(_ take: Take, of song: String) throws {
        let folder = folder(ofTake: take.id, song: song)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(take).write(to: folder.appendingPathComponent(Self.takeFile), options: .atomic)
    }

    /// The takes of a song, the latest first. A folder with no readable `take.json` is not a take.
    public func takes(of song: String) -> [TakeInfo] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: takesFolder(of: song).path)) ?? []
        return names
            .compactMap { name -> TakeInfo? in try? read(TakeInfo.self, take: name, song: song).named(name) }
            .sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    public func take(_ id: String, of song: String) throws -> Take {
        var take = try read(Take.self, take: id, song: song)
        take.info.id = id
        return take
    }

    public func deleteTake(_ id: String, of song: String) throws {
        guard !id.isEmpty, !id.contains("/"), id != ".", id != ".." else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.removeItem(at: folder(ofTake: id, song: song))
    }

    /// Removes each folder of a take that has no `take.json`: a session that did not end left it.
    public func removeIncompleteTakes(of song: String) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: takesFolder(of: song).path)) ?? []
        for name in names where !name.hasPrefix(".") {
            let folder = folder(ofTake: name, song: song)
            if !FileManager.default.fileExists(atPath: folder.appendingPathComponent(Self.takeFile).path) {
                try? FileManager.default.removeItem(at: folder)
            }
        }
    }

    private func read<Value: Decodable>(_ type: Value.Type, take: String, song: String) throws -> Value {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let url = folder(ofTake: take, song: song).appendingPathComponent(Self.takeFile)
        return try decoder.decode(type, from: Data(contentsOf: url))
    }
}

private extension TakeInfo {
    /// The name of the folder is the authority for the identifier.
    func named(_ id: String) -> TakeInfo {
        var copy = self
        copy.id = id
        return copy
    }
}
