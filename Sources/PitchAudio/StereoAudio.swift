/// Stereo samples at 44100 Hz, the one form of audio between the decoder, the separator and the writer.
public struct StereoAudio: Sendable, Equatable {
    public static let sampleRate = 44_100.0

    public var left: [Float]
    public var right: [Float]

    public init(left: [Float], right: [Float]) {
        precondition(left.count == right.count, "the two channels must have the same length")
        self.left = left
        self.right = right
    }

    public var frameCount: Int { left.count }
    public var duration: Double { Double(frameCount) / Self.sampleRate }
    public var mono: [Float] { zip(left, right).map { ($0 + $1) / 2 } }
}
