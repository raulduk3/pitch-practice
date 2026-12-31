/// Fades out the signal that a move or a pause cuts, while the signal after the cut fades in. A start in the middle also fades in.
/// The signal after the cut keeps its time. A cut during a fade adds its tail to the tails before it.
/// Only one thread uses it after the init. It takes no lock, and only the init makes an allocation.
final class CutFade: @unchecked Sendable {
    /// 10 ms for a change over the full range of a gain. A change with no ramp gives a click.
    static let frames = 441

    private var level: Float = 1
    /// The sum of the tails that did not sound yet, from `head` around the end.
    private let left = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    private let right = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    private var head = 0
    private var remaining = 0

    init() {
        left.initialize(repeating: 0, count: Self.frames)
        right.initialize(repeating: 0, count: Self.frames)
    }

    deinit {
        left.deallocate()
        right.deallocate()
    }

    /// False when `next` does not change a playing signal.
    var isActive: Bool { level < 1 || remaining > 0 }

    /// `signal` gives the frames that would follow with no cut, from 0.
    func cut(_ signal: (Int) -> (left: Float, right: Float)) {
        for index in 0..<Self.frames {
            let gain = level - Float(index + 1) / Float(Self.frames)
            guard gain > 0 else { break }
            let frame = signal(index)
            let target = (head + index) % Self.frames
            left[target] += frame.left * gain
            right[target] += frame.right * gain
            remaining = max(remaining, index + 1)
        }
        level = 0
    }

    /// The signal starts after silence.
    func start() { level = 0 }

    /// The next frame of the output. The signal fades in while `plays` is true.
    func next(_ frame: (left: Float, right: Float), plays: Bool) -> (left: Float, right: Float) {
        if plays { level = min(level + 1 / Float(Self.frames), 1) }
        var output = (left: frame.left * level, right: frame.right * level)
        if remaining > 0 {
            output.left += left[head]
            output.right += right[head]
            left[head] = 0
            right[head] = 0
            head = (head + 1) % Self.frames
            remaining -= 1
        }
        return output
    }
}
