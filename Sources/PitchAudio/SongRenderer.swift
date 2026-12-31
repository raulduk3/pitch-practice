import Foundation
import Synchronization

/// Gives the song signal from one frame position. Both song signals are read at it,
/// so a change of the signal cannot move the song time.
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

    /// The count of the frames that `render` gave, song and silence. A time-pitch unit takes frames
    /// before the output sounds them, so the output sounds an earlier index of this stream.
    private let stream = Atomic<Int>(0)
    private let jumped = Atomic<Bool>(true)
    /// Only `render` uses these two.
    private var expectedStart = 0
    private var wasPlaying = false

    /// A run is a part of the stream in which the song position does not jump and the play state does not change.
    /// The last two runs stay, because the output can still sound the run before the current one.
    private struct Run {
        var stream = 0
        var frame = 0
        var plays = false
    }

    private final class RunCell: Sendable {
        let stream = Atomic<Int>(0)
        let frame = Atomic<Int>(0)
        let plays = Atomic<Bool>(false)

        var run: Run {
            get {
                Run(
                    stream: stream.load(ordering: .sequentiallyConsistent),
                    frame: frame.load(ordering: .sequentiallyConsistent),
                    plays: plays.load(ordering: .sequentiallyConsistent)
                )
            }
            set {
                stream.store(newValue.stream, ordering: .sequentiallyConsistent)
                frame.store(newValue.frame, ordering: .sequentiallyConsistent)
                plays.store(newValue.plays, ordering: .sequentiallyConsistent)
            }
        }
    }

    /// A sequence lock keeps the two runs one pair.
    private let runSequence = Atomic<Int>(0)
    private let current = RunCell()
    private let previous = RunCell()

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
            jumped.store(true, ordering: .sequentiallyConsistent)
        }
    }

    /// The song frame at an index of the stream, with a fraction. Nil where the stream holds no playing song.
    /// After the last frame of the song the value continues, so that a voice which arrives late still gets its song time.
    func songFrame(atStream index: Double) -> Double? {
        guard let (current, previous) = runs() else { return nil }
        let run = index >= Double(current.stream) ? current : previous
        guard run.plays, index >= Double(run.stream) else { return nil }
        return Double(run.frame) + index - Double(run.stream)
    }

    /// The song frame to show for an index of the stream. Where the stream holds no playing song, it is the frame at which the song continues.
    func shownFrame(atStream index: Double) -> Double {
        if jumped.load(ordering: .sequentiallyConsistent) { return Double(frame) }
        guard let (current, _) = runs() else { return Double(frame) }
        return min(songFrame(atStream: index) ?? Double(current.frame), Double(frameCount))
    }

    private func runs() -> (current: Run, previous: Run)? {
        while true {
            let sequence = runSequence.load(ordering: .sequentiallyConsistent)
            guard sequence > 0 else { return nil }
            guard sequence.isMultiple(of: 2) else { continue }
            let pair = (current.run, previous.run)
            guard runSequence.load(ordering: .sequentiallyConsistent) == sequence else { continue }
            return pair
        }
    }

    private func open(_ run: Run) {
        runSequence.add(1, ordering: .sequentiallyConsistent)
        previous.run = current.run
        current.run = run
        runSequence.add(1, ordering: .sequentiallyConsistent)
    }

    func render(frameCount count: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        let start = position.load(ordering: .sequentiallyConsistent)
        let isPlaying = playing.load(ordering: .sequentiallyConsistent)
        let advances = isPlaying && start < frameCount

        // The end of the song opens no run: the stream continues as if the song did.
        if jumped.exchange(false, ordering: .sequentiallyConsistent) || start != expectedStart || isPlaying != wasPlaying {
            open(Run(stream: stream.load(ordering: .sequentiallyConsistent), frame: start, plays: isPlaying))
        }
        wasPlaying = isPlaying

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
        expectedStart = start + available
        stream.add(count, ordering: .sequentiallyConsistent)
    }
}
