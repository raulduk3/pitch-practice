import Foundation

/// The host part of the separation: normalization, segments with overlap, and the weighted sum of the segments.
enum SegmentedSeparation {
    /// `predict` gets one normalized segment as left then right. It returns four rows of the segment length: vocals left, vocals right, accompaniment left, accompaniment right.
    static func run(
        _ mix: StereoAudio,
        segment: Int,
        stride: Int,
        progress: (Double) -> Void,
        predict: ([Float]) throws -> [Float]
    ) throws -> Stems {
        let count = mix.frameCount
        var mean = 0.0
        var squares = 0.0
        for index in 0..<count {
            let mono = Double(mix.left[index] + mix.right[index]) / 2
            mean += mono
            squares += mono * mono
        }
        mean /= Double(max(count, 1))
        let deviation = max((squares / Double(max(count, 1)) - mean * mean).squareRoot(), 1e-8)

        var sums = [[Float]](repeating: [Float](repeating: 0, count: count), count: 4)
        var weightSum = [Float](repeating: 0, count: count)
        let weight = (0..<segment).map { Float(min($0 + 1, segment - $0)) }
        var input = [Float](repeating: 0, count: 2 * segment)

        var offset = 0
        while offset < count {
            try Task.checkCancellation()
            let length = min(segment, count - offset)
            for (channel, samples) in [mix.left, mix.right].enumerated() {
                for index in 0..<segment {
                    input[channel * segment + index] =
                        index < length ? Float((Double(samples[offset + index]) - mean) / deviation) : 0
                }
            }
            let output = try predict(input)
            precondition(output.count == 4 * segment, "the separation gave a segment with a wrong length")
            for row in 0..<4 {
                for index in 0..<length {
                    sums[row][offset + index] += weight[index] * output[row * segment + index]
                }
            }
            for index in 0..<length {
                weightSum[offset + index] += weight[index]
            }
            offset += stride
            progress(min(Double(offset) / Double(count), 1))
        }

        let rows = sums.map { row in
            (0..<count).map { Float(Double(row[$0] / weightSum[$0]) * deviation + mean) }
        }
        return Stems(
            vocals: StereoAudio(left: rows[0], right: rows[1]),
            accompaniment: StereoAudio(left: rows[2], right: rows[3])
        )
    }
}
