/// The tries of each note in the samples of one session.
/// A try is one play of the note in which the song time does not go back. A pause does not end it.
struct NoteTries<Sample> {
    /// A try with fewer pitched samples than this part of the note has no voice: a breath or a noise is not a try.
    static var voicedPart: Double { 0.1 }
    /// A full try holds the note with this part or less absent.
    static var absentPart: Double { 0.2 }
    /// The start of a play can lose this many samples, which is more than `absentPart` of a short note.
    static var absentSamples: Int { 3 }

    private struct Play {
        var bySlot: [Int: Sample] = [:]
        var first = Int.max
        var last = Int.min
    }

    private var plays: [Play] = []
    private let hasPitch: (Sample) -> Bool

    /// `samples` are in the sequence of the session. Where one play has two samples in one slot, the last one counts.
    init(
        _ samples: some Sequence<Sample>,
        interval: Double,
        time: (Sample) -> Double,
        hasPitch: @escaping (Sample) -> Bool
    ) {
        self.hasPitch = hasPitch
        var play = Play()
        var previous: Double?
        for sample in samples where time(sample).isFinite {
            let now = time(sample)
            if let previous, SongPlay.goesBack(from: previous, to: now) {
                plays.append(play)
                play = Play()
            }
            previous = now
            let slot = Int((now / interval).rounded())
            play.bySlot[slot] = sample
            play.first = min(play.first, slot)
            play.last = max(play.last, slot)
        }
        plays.append(play)
    }

    /// The samples of the try of a note that counts, by slot. The result also has samples outside `slots`.
    /// It is the last full try with a voice. With none, it is the last try with a voice, and then the last try.
    func last(in slots: Range<Int>) -> [Int: Sample] {
        let absent = max(Self.absentSamples, Int(Double(slots.count) * Self.absentPart))
        var part: Play?
        var silent: Play?
        for play in plays.reversed() where play.first < slots.upperBound && play.last >= slots.lowerBound {
            let held = slots.compactMap { play.bySlot[$0] }
            guard !held.isEmpty else { continue }
            guard Double(held.filter(hasPitch).count) >= max(Double(slots.count) * Self.voicedPart, 1) else {
                silent = silent ?? play
                continue
            }
            if slots.count - held.count <= absent { return play.bySlot }
            part = part ?? play
        }
        return (part ?? silent)?.bySlot ?? [:]
    }
}

enum SongPlay {
    /// The time of a sample can go back by a small time with no move, because the capture clock is not exact.
    static func goesBack(from previous: Double, to time: Double) -> Bool {
        time < previous - LiveGrid.maxGap
    }
}

extension NoteTries where Sample == ComparisonSample {
    init(_ samples: some Sequence<ComparisonSample>, interval: Double) {
        self.init(samples, interval: interval, time: \.time) { ($0.hz ?? 0) > 0 }
    }
}

extension Array where Element == ComparisonSample {
    /// The samples at the end with no move back and in one pass. Their times rise.
    public var lastPlay: ArraySlice<ComparisonSample> {
        guard var first = indices.last else { return [] }
        while first > startIndex, self[first - 1].pass == self[first].pass,
              !SongPlay.goesBack(from: self[first - 1].time, to: self[first].time) {
            first -= 1
        }
        return self[first...]
    }

    /// One sample for each song time, in the sequence of time: in a note, those of the try that its score comes from.
    /// Outside the notes, the last sample of a song time counts.
    public func lastTries(of notes: [Note], interval: Double) -> [ComparisonSample] {
        guard interval > 0 else { return [] }
        let slot = { (time: Double) in Int((time / interval).rounded()) }
        let tries = NoteTries(self, interval: interval)
        var curve: [Int: ComparisonSample] = [:]
        for sample in self where sample.time.isFinite {
            curve[slot(sample.time)] = sample
        }
        for note in notes {
            let slots = slot(note.start)..<Swift.max(slot(note.start), slot(note.end))
            let last = tries.last(in: slots)
            for index in slots { curve[index] = last[index] }
        }
        return curve.sorted { $0.key < $1.key }.map(\.value)
    }
}
