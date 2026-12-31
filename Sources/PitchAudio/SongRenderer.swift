import Foundation
import Synchronization

/// Gives the song signal from one frame position. That position is the one playback clock:
/// both song signals are read at it, so a change of the signal cannot move the song time.
/// `render` runs on the audio thread: it takes no lock and makes no allocation.
final class SongRenderer: @unchecked Sendable {
    /// 10 ms. A change of the signal with no cross-fade gives a click.
    static let fadeFrames = 441

    let frameCount: Int
    private let song: SongAudio

    private let position = Atomic<Int>(0)
    private let playing = Atomic<Bool>(false)
    private let accompaniment = Atomic<Bool>(false)
    private let snap = Atomic<Bool>(true)
    /// 0 is the original mix and 1 is the accompaniment. Only `render` uses it.
    private var blend: Float = 0

    /// The clock time and the frame position at the start of the last render. A sequence lock keeps them one pair.
    private let anchorSequence = Atomic<Int>(0)
    private let anchorClock = Atomic<UInt64>(0)
    private let anchorFrame = Atomic<Int>(0)
    private let anchorAdvances = Atomic<Bool>(false)
    private let framesPastEnd = Atomic<Int>(0)

    init(_ song: SongAudio) {
        self.song = song
        frameCount = song.frameCount
    }

    var isPlaying: Bool {
        get { playing.load(ordering: .sequentiallyConsistent) }
        set { playing.store(newValue, ordering: .sequentiallyConsistent) }
    }

    var signal: SongSignal {
        get { accompaniment.load(ordering: .sequentiallyConsistent) ? .accompaniment : .original }
        set {
            accompaniment.store(newValue == .accompaniment, ordering: .sequentiallyConsistent)
            if !isPlaying { snap.store(true, ordering: .sequentiallyConsistent) }
        }
    }

    var frame: Int {
        get { position.load(ordering: .sequentiallyConsistent) }
        set {
            position.store(min(max(newValue, 0), frameCount), ordering: .sequentiallyConsistent)
            framesPastEnd.store(0, ordering: .sequentiallyConsistent)
        }
    }

    var songTime: Double { Double(frame) / StereoAudio.sampleRate }
    var isAtEnd: Bool { frame >= frameCount }
    /// How long the clock continued after the last frame of the song.
    var secondsPastEnd: Double { Double(framesPastEnd.load(ordering: .sequentiallyConsistent)) / StereoAudio.sampleRate }

    /// The song time that the clock gave to the output at `clock`. Nil when the song did not advance.
    func songTime(atClock clock: Double) -> Double? {
        while true {
            let sequence = anchorSequence.load(ordering: .sequentiallyConsistent)
            guard sequence > 0 else { return nil }
            guard sequence.isMultiple(of: 2) else { continue }
            let anchor = Double(bitPattern: anchorClock.load(ordering: .sequentiallyConsistent))
            let frame = anchorFrame.load(ordering: .sequentiallyConsistent)
            let advances = anchorAdvances.load(ordering: .sequentiallyConsistent)
            guard anchorSequence.load(ordering: .sequentiallyConsistent) == sequence else { continue }
            return advances ? Double(frame) / StereoAudio.sampleRate + (clock - anchor) : nil
        }
    }

    func render(frameCount count: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, clock: Double) {
        let start = position.load(ordering: .sequentiallyConsistent)
        let isPlaying = playing.load(ordering: .sequentiallyConsistent)
        let advances = isPlaying && start < frameCount

        if isPlaying, !advances {
            // The last pair stays, so that the voice which arrives after the last frame still gets its song time.
            framesPastEnd.add(count, ordering: .sequentiallyConsistent)
        } else {
            anchorSequence.add(1, ordering: .sequentiallyConsistent)
            anchorClock.store(clock.bitPattern, ordering: .sequentiallyConsistent)
            anchorFrame.store(start, ordering: .sequentiallyConsistent)
            anchorAdvances.store(advances, ordering: .sequentiallyConsistent)
            anchorSequence.add(1, ordering: .sequentiallyConsistent)
        }

        let wanted: Float = accompaniment.load(ordering: .sequentiallyConsistent) ? 1 : 0
        if snap.exchange(false, ordering: .sequentiallyConsistent) || !advances {
            blend = wanted
        }
        let available = advances ? min(count, frameCount - start) : 0
        let step = 1 / Float(Self.fadeFrames)
        if available > 0 {
            song.original.left.withUnsafeBufferPointer { originalLeft in
            song.original.right.withUnsafeBufferPointer { originalRight in
            song.accompaniment.left.withUnsafeBufferPointer { accompanimentLeft in
            song.accompaniment.right.withUnsafeBufferPointer { accompanimentRight in
                for index in 0..<available {
                    if blend < wanted {
                        blend = min(wanted, blend + step)
                    } else if blend > wanted {
                        blend = max(wanted, blend - step)
                    }
                    let frame = start + index
                    left[index] = originalLeft[frame] + (accompanimentLeft[frame] - originalLeft[frame]) * blend
                    right[index] = originalRight[frame] + (accompanimentRight[frame] - originalRight[frame]) * blend
                }
            }}}}
        }
        for index in available..<count {
            left[index] = 0
            right[index] = 0
        }
        if available > 0 {
            // A seek during this render wins: the exchange fails and the new position stays.
            _ = position.compareExchange(expected: start, desired: start + available, ordering: .sequentiallyConsistent)
        }
    }
}
