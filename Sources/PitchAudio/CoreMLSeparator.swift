import CoreML
import Foundation

public enum SeparationError: LocalizedError {
    case unexpectedModelOutput

    public var errorDescription: String? {
        "The separation model gave an output that the program does not know."
    }
}

/// HTDemucs as a Core ML model. The model gets and gives waveforms of 343980 samples.
public struct CoreMLSeparator: Separator {
    static let segment = 343_980
    static let stride = 257_985

    private let store: ModelStore

    public init(store: ModelStore) {
        self.store = store
    }

    public func separate(_ mix: StereoAudio, progress: @escaping @Sendable (Double) -> Void) async throws -> Stems {
        let model = try await store.model().model
        let segment = Self.segment
        let input = try MLMultiArray(shape: [1, 2, NSNumber(value: segment)], dataType: .float32)

        return try SegmentedSeparation.run(mix, segment: segment, stride: Self.stride, progress: progress) { samples in
            samples.withUnsafeBufferPointer { source in
                input.dataPointer.bindMemory(to: Float.self, capacity: source.count)
                    .update(from: source.baseAddress!, count: source.count)
            }
            let prediction = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["mix": input]))
            guard
                let name = prediction.featureNames.first,
                let sources = prediction.featureValue(for: name)?.multiArrayValue,
                sources.dataType == .float32,
                sources.shape.map(\.intValue) == [1, 8, segment]
            else { throw SeparationError.unexpectedModelOutput }

            // The rows of the output have padding: the stride of a row is 343984, not 343980.
            let row = sources.strides[1].intValue
            let step = sources.strides[2].intValue
            var output = [Float](repeating: 0, count: 4 * segment)
            sources.withUnsafeBufferPointer(ofType: Float.self) { values in
                for channel in 0..<2 {
                    for index in 0..<segment {
                        let at = index * step
                        output[channel * segment + index] = values[(6 + channel) * row + at]
                        output[(2 + channel) * segment + index] =
                            values[channel * row + at] + values[(2 + channel) * row + at] + values[(4 + channel) * row + at]
                    }
                }
            }
            return output
        }
    }
}
