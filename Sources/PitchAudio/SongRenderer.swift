import Foundation
import Synchronization

/// Gives the song signal, the sum of the vocals and the accompaniment, from one frame position.
/// Both tracks are read at it, so a change of a level cannot move the song time.
/// `render` runs on the audio thread: it takes no lock and makes no allocation.
final class SongRenderer: @unchecked Sendable {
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
    /// The count of the values that `frame` got.
    private let moves = Atomic<Int>(1)
    /// Only `render` uses these four.
    private var seenMove = 0
    private var expectedStart = 0
    private var wasPlaying = false
    private let fade = CutFade()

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
    struct Run: Equatable {
        var stream = 0
        var frame = 0
        var plays = false
        /// The number of the pass of a repeated section that the run starts in. 0 outside a repeated section.
        var pass = 0
        /// The value that `setLoop` gave for the section of the pass.
        var loop = 0
        /// The count of the moves at the start of the run.
        var move = 0
    }

    private final class RunCell: Sendable {
        let stream = Atomic<Int>(0)
        let frame = Atomic<Int>(0)
        let plays = Atomic<Bool>(false)
        let pass = Atomic<Int>(0)
        let loop = Atomic<Int>(0)
        let move = Atomic<Int>(0)

        var run: Run {
            get {
                Run(
                    stream: stream.load(ordering: .sequentiallyConsistent),
                    frame: frame.load(ordering: .sequentiallyConsistent),
                    plays: plays.load(ordering: .sequentiallyConsistent),
                    pass: pass.load(ordering: .sequentiallyConsistent),
                    loop: loop.load(ordering: .sequentiallyConsistent),
                    move: move.load(ordering: .sequentiallyConsistent)
                )
            }
            set {
                stream.store(newValue.stream, ordering: .sequentiallyConsistent)
                frame.store(newValue.frame, ordering: .sequentiallyConsistent)
                plays.store(newValue.plays, ordering: .sequentiallyConsistent)
                pass.store(newValue.pass, ordering: .sequentiallyConsistent)
                loop.store(newValue.loop, ordering: .sequentiallyConsistent)
                move.store(newValue.move, ordering: .sequentiallyConsistent)
            }
        }
    }

    /// The output and the microphone are later than the stream, so a voice can belong to a run before the last moves.
    /// With 256 frames in a render call, these runs hold more than 0.3 s, also when each call has a move.
    static let keptRuns = 64
    /// The count of the runs from the start. The run with the number `n` is in the cell `n % keptRuns`.
    private let opened = Atomic<Int>(0)
    private let cells = (0..<keptRuns).map { _ in RunCell() }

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
            moves.add(1, ordering: .sequentiallyConsistent)
        }
    }

    /// Repeats the frames from `start` to `end`: the song continues at `start` each time it comes to `end`. It does not move now.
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

    /// The song frame at an index of the stream, with the run that holds it. Nil also when that run is not kept.
    func place(atStream index: Double) -> (frame: Double, run: Run)? {
        var number = runCount - 1
        while let run = run(number) {
            if index >= Double(run.stream) {
                return run.plays ? (Double(run.frame) + index - Double(run.stream), run) : nil
            }
            number -= 1
        }
        return nil
    }

    /// The song frame at an index of the stream, when no move or other run comes after it. Only this place can be the end of the song.
    func lastSongFrame(atStream index: Double) -> Double? {
        guard let newest = run(runCount - 1), newest.move == moves.load(ordering: .sequentiallyConsistent),
              let place = place(atStream: index), place.run == newest
        else { return nil }
        return place.frame
    }

    /// The song frame to show for an index of the stream. Before the output sounds the place of a move, it is that place.
    /// Where the stream holds no playing song, it is the frame at which the song continues.
    func shownFrame(atStream index: Double) -> Double {
        var number = runCount - 1
        guard var shown = run(number), shown.move == moves.load(ordering: .sequentiallyConsistent) else { return Double(frame) }
        let move = shown.move
        while index < Double(shown.stream), let earlier = run(number - 1), earlier.move == move {
            shown = earlier
            number -= 1
        }
        let played = shown.plays ? max(index - Double(shown.stream), 0) : 0
        return min(Double(shown.frame) + played, Double(frameCount))
    }

    var runCount: Int { opened.load(ordering: .sequentiallyConsistent) }

    /// The run with a number from 0. Nil when it did not open or when a later run has its cell.
    func run(_ number: Int) -> Run? {
        guard number >= 0, number < runCount else { return nil }
        let run = cells[number % Self.keptRuns].run
        // The cell gets a new run before the count rises, so the oldest run is not safe to read.
        return runCount < number + Self.keptRuns ? run : nil
    }

    private func open(_ run: Run) {
        let number = opened.load(ordering: .sequentiallyConsistent)
        cells[number % Self.keptRuns].run = run
        opened.store(number + 1, ordering: .sequentiallyConsistent)
    }

    func render(frameCount count: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        // A move sets the position and then the count, so the position is not older than the count.
        let move = moves.load(ordering: .sequentiallyConsistent)
        let start = position.load(ordering: .sequentiallyConsistent)
        let isPlaying = playing.load(ordering: .sequentiallyConsistent)
        let isJump = move != seenMove || start != expectedStart
        seenMove = move
        if takeNewLoop(), loop.isActive { pass += 1 }
        let advances = isPlaying && start < frameCount
        let streamStart = stream.load(ordering: .sequentiallyConsistent)

        // The end of the song opens no run: the stream continues as if the song did.
        if isJump || isPlaying != wasPlaying {
            open(run(stream: streamStart, frame: start, plays: isPlaying))
            if wasPlaying {
                cutSignal()
            } else if isPlaying, start > 0 {
                fade.start()
            }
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
        if fade.isActive {
            for index in 0..<count {
                (left[index], right[index]) = fade.next((left[index], right[index]), plays: isPlaying)
            }
        }
        if written > 0 {
            // A seek during this render wins: the exchange fails and the new position stays.
            _ = position.compareExchange(expected: start, desired: frame, ordering: .sequentiallyConsistent)
        }
        expectedStart = frame
        stream.add(count, ordering: .sequentiallyConsistent)
    }

    /// The signal goes on for the time of the fade at the gains of its last frame. The song time does not include that part.
    private func cutSignal() {
        fade.cut { index in
            let source = expectedStart + index
            guard source < frameCount else { return (0, 0) }
            return (
                song.vocals.left[source] * vocalsLevel + song.accompaniment.left[source] * accompanimentLevel,
                song.vocals.right[source] * vocalsLevel + song.accompaniment.right[source] * accompanimentLevel
            )
        }
    }

    private static func ramped(_ level: Float, to wanted: Float) -> Float {
        let step = 1 / Float(CutFade.frames)
        return level < wanted ? min(wanted, level + step) : max(wanted, level - step)
    }

    private func run(stream: Int, frame: Int, plays: Bool) -> Run {
        let isInLoop = loop.isActive && frame >= loop.start && frame < loop.end
        return Run(stream: stream, frame: frame, plays: plays, pass: isInLoop ? pass : 0, loop: isInLoop ? loop.id : 0, move: seenMove)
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
