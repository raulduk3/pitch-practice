/// Detects pitch in a microphone stream that arrives in pieces.
public struct LivePitchTracker: Sendable {
    /// A piece that starts further than this from the end of the last piece starts a new stream.
    static let continuityTolerance = 0.02

    public let yin: YIN
    private var pending: [Float] = []
    private var pendingTime = 0.0

    public init(sampleRate: Double) {
        yin = YIN(sampleRate: sampleRate)
    }

    public mutating func reset() {
        pending.removeAll(keepingCapacity: true)
    }

    /// `time` is the time of `samples[0]` on the clock of the caller. Each frame gets its time on the same clock.
    public mutating func add(_ samples: [Float], time: Double) -> [YINFrame] {
        let pendingSeconds = Double(pending.count) / yin.sampleRate
        if pending.isEmpty || abs(time - (pendingTime + pendingSeconds)) > Self.continuityTolerance {
            pending.removeAll(keepingCapacity: true)
            pendingTime = time
        } else {
            // The clock of the caller is the authority. The sample count only spans the pieces.
            pendingTime = time - pendingSeconds
        }
        pending += samples
        let frames = yin.frames(in: pending, startTime: pendingTime)
        let used = yin.consumed(sampleCount: pending.count)
        pending.removeFirst(used)
        pendingTime += Double(used) / yin.sampleRate
        return frames
    }
}
