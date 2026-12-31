import Foundation
import Synchronization

/// Gives the song signal, the sum of the vocals and the accompaniment, from one frame position.
/// Both tracks are read at it, so a change of a level cannot move the song time.
/// `render` runs on the audio thread: it takes no lock and makes no allocation.
final class SongRenderer: @unchecked Sendable {
    /// 10 ms for a change over the full range of a gain. A change with no ramp gives a click.
    static let rampFrames = 441

    let frameCount: Int
    private let song: SongAudio

    private let position = Atomic<Int>(0)
    private let playing = Atomic<Bool>(false)
    private let vocalsTarget = Atomic<UInt32>(Float(0).bitPattern)
    private let accompanimentTarget = Atomic<UInt32>(Float(1).bitPattern)
    private let snap = Atomic<Bool>(true)
    /// The gains of the last frame. Only `render` uses these two.
    private var vocalsLevel: Float = 0
    private var accompanimentLevel: Float = 1

    /// The count of the frames that `render` gave, song and silence. A time-pitch unit takes frames
    /// before the output sounds them, so the output sounds an earlier index of this stream.
    private let stream = Atomic<Int>(0)
    private let jumped = Atomic<Bool>(true)
    /// Only `render` uses these two.
    private var expectedStart = 0
    private var wasPlaying = false

    /// The section that repeats, as it was set. A sequence lock keeps the two frames one pair.
    /// `render` does not wait for the writer: it takes a new section at a later call.
    private let loopSequence = Atomic<Int>(0)
    private let loopStart = Atomic<Int>(0)
    private let loopEnd = Atomic<Int>(0)
    /// Only `render` uses these three.
    private var loop = Loop()
    private var seenLoop = 0
    private var pass = 0

    private struct Loop {
        var id = 0
        var start = 0
        var end = 0

        var isActive: Bool { end > start }
    }

    /// A run is a part of the stream in which the song position does not jump and the play state does not change.
    /// The last two runs stay, because the output can still sound the run before the current one.
    struct Run: Equatable {
        var stream = 0
        var frame = 0
        var plays = false
        /// The number of the pass of a repeated section that the run starts in. 0 outside a repeated section.
        var pass = 0
        /// The value that `setLoop` gave for the section of the pass.
        var loop = 0
    }

    private final class RunCell: Sendable {
        let stream = Atomic<Int>(0)
        let frame = Atomic<Int>(0)
        let plays = Atomic<Bool>(false)
        let pass = Atomic<Int>(0)
        let loop = Atomic<Int>(0)

        var run: Run {
            get {
                Run(
                    stream: stream.load(ordering: .sequentiallyConsistent),
                    frame: frame.load(ordering: .sequentiallyConsistent),
                    plays: plays.load(ordering: .sequentiallyConsistent),
                    pass: pass.load(ordering: .sequentiallyConsistent),
                    loop: loop.load(ordering: .sequentiallyConsistent)
                )
            }
            set {
                stream.store(newValue.stream, ordering: .sequentiallyConsistent)
                frame.store(newValue.frame, ordering: .sequentiallyConsistent)
                plays.store(newValue.plays, ordering: .sequentiallyConsistent)
                pass.store(newValue.pass, ordering: .sequentiallyConsistent)
                loop.store(newValue.loop, ordering: .sequentiallyConsistent)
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

    /// A gain is from 0 to 1. During playback, the signal goes to a new gain with a ramp.
    func setGains(vocals: Float, accompaniment: Float) {
        vocalsTarget.store(vocals.bitPattern, ordering: .sequentiallyConsistent)
        accompanimentTarget.store(accompaniment.bitPattern, ordering: .sequentiallyConsistent)
        if !isPlaying { snap.store(true, ordering: .sequentiallyConsistent) }
    }

    var frame: Int {
        get { position.load(ordering: .sequentiallyConsistent) }
        set {
            position.store(min(max(newValue, 0), frameCount), ordering: .sequentiallyConsistent)
            jumped.store(true, ordering: .sequentiallyConsistent)
        }
    }

    /// Repeats the frames from `start` to `end`: the song continues at `start` now, and again each time it comes to `end`.
    /// Returns a value that each run of this section holds. Call from one thread.
    func setLoop(start: Int, end: Int) -> Int {
        loopSequence.add(1, ordering: .sequentiallyConsistent)
        loopStart.store(start, ordering: .sequentiallyConsistent)
        loopEnd.store(end, ordering: .sequentiallyConsistent)
        return loopSequence.add(1, ordering: .sequentiallyConsistent).newValue
    }

    /// The song continues after the end of the section.
    func clearLoop() {
        _ = setLoop(start: 0, end: 0)
    }

    /// The song frame at an index of the stream, with a fraction. Nil where the stream holds no playing song.
    /// After the last frame of the song the value continues, so that a voice which arrives late still gets its song time.
    func songFrame(atStream index: Double) -> Double? {
        place(atStream: index)?.frame
    }

    /// The song frame at an index of the stream, with the run that holds it.
    func place(atStream index: Double) -> (frame: Double, run: Run)? {
        guard let (current, previous) = runs() else { return nil }
        let run = index >= Double(current.stream) ? current : previous
        guard run.plays, index >= Double(run.stream) else { return nil }
        return (Double(run.frame) + index - Double(run.stream), run)
    }

    /// The song frame to show for an index of the stream. Where the stream holds no playing song, it is the frame at which the song continues.
    func shownFrame(atStream index: Double) -> Double {
        if jumped.load(ordering: .sequentiallyConsistent) { return Double(frame) }
        guard let (current, _) = runs() else { return Double(frame) }
        return min(songFrame(atStream: index) ?? Double(current.frame), Double(frameCount))
    }

    /// The last two runs. Nil before the first render call.
    func runs() -> (current: Run, previous: Run)? {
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
        var start = position.load(ordering: .sequentiallyConsistent)
        let isPlaying = playing.load(ordering: .sequentiallyConsistent)
        var isJump = jumped.exchange(false, ordering: .sequentiallyConsistent) || start != expectedStart
        if takeNewLoop(), loop.isActive {
            start = loop.start
            position.store(start, ordering: .sequentiallyConsistent)
            isJump = true
        }
        let advances = isPlaying && start < frameCount
        let streamStart = stream.load(ordering: .sequentiallyConsistent)

        // The end of the song opens no run: the stream continues as if the song did.
        if isJump || isPlaying != wasPlaying {
            if isJump, loop.isActive { pass += 1 }
            open(run(stream: streamStart, frame: start, plays: isPlaying))
        }
        wasPlaying = isPlaying

        let vocalsWanted = Float(bitPattern: vocalsTarget.load(ordering: .sequentiallyConsistent))
        let accompanimentWanted = Float(bitPattern: accompanimentTarget.load(ordering: .sequentiallyConsistent))
        if snap.exchange(false, ordering: .sequentiallyConsistent) || !advances {
            vocalsLevel = vocalsWanted
            accompanimentLevel = accompanimentWanted
        }
        var written = 0
        var frame = start
        if advances {
            song.vocals.left.withUnsafeBufferPointer { vocalsLeft in
            song.vocals.right.withUnsafeBufferPointer { vocalsRight in
            song.accompaniment.left.withUnsafeBufferPointer { accompanimentLeft in
            song.accompaniment.right.withUnsafeBufferPointer { accompanimentRight in
                while written < count, frame < frameCount {
                    let wraps = loop.isActive && frame < loop.end
                    let part = min(count - written, (wraps ? loop.end : frameCount) - frame)
                    for index in 0..<part {
                        vocalsLevel = Self.ramped(vocalsLevel, to: vocalsWanted)
                        accompanimentLevel = Self.ramped(accompanimentLevel, to: accompanimentWanted)
                        let source = frame + index
                        left[written + index] = vocalsLeft[source] * vocalsLevel + accompanimentLeft[source] * accompanimentLevel
                        right[written + index] = vocalsRight[source] * vocalsLevel + accompanimentRight[source] * accompanimentLevel
                    }
                    written += part
                    frame += part
                    if wraps, frame == loop.end {
                        // The frame after the end of the section is its first frame, in the same call, so the playback has no gap.
                        frame = loop.start
                        pass += 1
                        open(run(stream: streamStart + written, frame: frame, plays: true))
                    }
                }
            }}}}
        }
        for index in written..<count {
            left[index] = 0
            right[index] = 0
        }
        if written > 0 {
            // A seek during this render wins: the exchange fails and the new position stays.
            _ = position.compareExchange(expected: start, desired: frame, ordering: .sequentiallyConsistent)
        }
        expectedStart = frame
        stream.add(count, ordering: .sequentiallyConsistent)
    }

    private static func ramped(_ level: Float, to wanted: Float) -> Float {
        let step = 1 / Float(rampFrames)
        return level < wanted ? min(wanted, level + step) : max(wanted, level - step)
    }

    private func run(stream: Int, frame: Int, plays: Bool) -> Run {
        let isInLoop = loop.isActive && frame >= loop.start && frame < loop.end
        return Run(stream: stream, frame: frame, plays: plays, pass: isInLoop ? pass : 0, loop: isInLoop ? loop.id : 0)
    }

    /// True when a section was set or cleared after the last call.
    private func takeNewLoop() -> Bool {
        let sequence = loopSequence.load(ordering: .sequentiallyConsistent)
        guard sequence != seenLoop, sequence.isMultiple(of: 2) else { return false }
        let start = loopStart.load(ordering: .sequentiallyConsistent)
        let end = min(loopEnd.load(ordering: .sequentiallyConsistent), frameCount)
        guard loopSequence.load(ordering: .sequentiallyConsistent) == sequence else { return false }
        seenLoop = sequence
        loop = Loop(id: sequence, start: max(start, 0), end: end)
        return true
    }
}
