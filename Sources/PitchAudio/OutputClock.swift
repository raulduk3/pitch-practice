import Foundation
import Synchronization

/// Counts the frames that the output of the engine rendered, and pairs that count with the clock of the engine.
/// A node on the main mixer gives it each render cycle. That node is not behind the time-pitch unit,
/// so its cycles are the cycles of the output.
final class OutputClock: @unchecked Sendable {
    private let total = Atomic<Int>(0)
    /// The clock time and the frame count at the start of the last cycle. A sequence lock keeps them one pair.
    private let sequence = Atomic<Int>(0)
    private let cycleClock = Atomic<UInt64>(0)
    private let cycleFrames = Atomic<Int>(0)

    var frames: Int { total.load(ordering: .sequentiallyConsistent) }

    /// Runs on the audio thread: it takes no lock and makes no allocation.
    func tick(clock: Double, frameCount: Int) {
        sequence.add(1, ordering: .sequentiallyConsistent)
        cycleClock.store(clock.bitPattern, ordering: .sequentiallyConsistent)
        cycleFrames.store(total.load(ordering: .sequentiallyConsistent), ordering: .sequentiallyConsistent)
        sequence.add(1, ordering: .sequentiallyConsistent)
        total.add(frameCount, ordering: .sequentiallyConsistent)
    }

    /// The count of output frames at `clock`, with a fraction. Nil before the first cycle.
    func frames(atClock clock: Double) -> Double? {
        while true {
            let before = sequence.load(ordering: .sequentiallyConsistent)
            guard before > 0 else { return nil }
            guard before.isMultiple(of: 2) else { continue }
            let anchor = Double(bitPattern: cycleClock.load(ordering: .sequentiallyConsistent))
            let frames = cycleFrames.load(ordering: .sequentiallyConsistent)
            guard sequence.load(ordering: .sequentiallyConsistent) == before else { continue }
            return Double(frames) + (clock - anchor) * StereoAudio.sampleRate
        }
    }
}
