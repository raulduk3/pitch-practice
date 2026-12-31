import AVFoundation
import CoreML
import Foundation

let args = CommandLine.arguments
guard args.count >= 5 else {
    print("usage: sepbench <model.mlpackage|.mlmodelc> <input audio> <output folder> <all|cpuOnly|cpuAndGPU|cpuAndNeuralEngine>")
    exit(2)
}
let modelURL = URL(fileURLWithPath: args[1])
let inputURL = URL(fileURLWithPath: args[2])
let outURL = URL(fileURLWithPath: args[3])
let units: MLComputeUnits = ["all": .all, "cpuOnly": .cpuOnly, "cpuAndGPU": .cpuAndGPU, "cpuAndNeuralEngine": .cpuAndNeuralEngine][args[4]]!
let segment = 343_980
let overlap = 0.25

func now() -> Double { Date().timeIntervalSinceReferenceDate }
let t0 = now()

let compiledURL: URL
if modelURL.pathExtension == "mlmodelc" {
    compiledURL = modelURL
} else {
    compiledURL = try MLModel.compileModel(at: modelURL)
}
let tCompiled = now()
let config = MLModelConfiguration()
config.computeUnits = units
let model = try MLModel(contentsOf: compiledURL, configuration: config)
let tLoaded = now()
print("inputs:", model.modelDescription.inputDescriptionsByName.map { "\($0.key) \($0.value.multiArrayConstraint?.shape ?? [])" })
print("outputs:", model.modelDescription.outputDescriptionsByName.map { "\($0.key) \($0.value.multiArrayConstraint?.shape ?? [])" })

let file = try AVAudioFile(forReading: inputURL)
let format = file.processingFormat
precondition(format.sampleRate == 44100 && format.channelCount == 2, "prototype needs 44.1 kHz stereo")
let frames = Int(file.length)
let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
try file.read(into: buffer)
let n = Int(buffer.frameLength)
var mix = [[Float]](repeating: [Float](repeating: 0, count: n), count: 2)
for c in 0..<2 { mix[c] = Array(UnsafeBufferPointer(start: buffer.floatChannelData![c], count: n)) }

var mean = 0.0, sq = 0.0
for i in 0..<n { let m = Double(mix[0][i] + mix[1][i]) / 2; mean += m; sq += m * m }
mean /= Double(n)
let std = max((sq / Double(n) - mean * mean).squareRoot(), 1e-8)

var vocals = [[Float]](repeating: [Float](repeating: 0, count: n), count: 2)
var rest = [[Float]](repeating: [Float](repeating: 0, count: n), count: 2)
var weightSum = [Float](repeating: 0, count: n)
var weight = [Float](repeating: 0, count: segment)
for i in 0..<segment { weight[i] = Float(min(i + 1, segment - i)) }
let stride = Int(Double(segment) * (1 - overlap))
let input = try MLMultiArray(shape: [1, 2, NSNumber(value: segment)], dataType: .float32)
let inPtr = input.dataPointer.bindMemory(to: Float.self, capacity: 2 * segment)
var chunkTimes = [Double]()
var offset = 0
while offset < n {
    let len = min(segment, n - offset)
    for c in 0..<2 {
        for i in 0..<segment {
            inPtr[c * segment + i] = i < len ? Float((Double(mix[c][offset + i]) - mean) / std) : 0
        }
    }
    let tc = now()
    let out = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["mix": input]))
    chunkTimes.append(now() - tc)
    let name = out.featureNames.first!
    let arr = out.featureValue(for: name)!.multiArrayValue!
    precondition(arr.dataType == .float32 && arr.count == 8 * segment)
    let row = arr.strides[1].intValue
    arr.withUnsafeBufferPointer(ofType: Float.self) { p in
        if let dump = ProcessInfo.processInfo.environment["SEPBENCH_DUMP"], chunkTimes.count == 3 {
            try! Data(buffer: UnsafeBufferPointer(start: inPtr, count: 2 * segment)).write(to: URL(fileURLWithPath: dump + ".in.f32"))
            try! Data(buffer: p).write(to: URL(fileURLWithPath: dump + ".out.f32"))
            print("dump shape", arr.shape, "strides", arr.strides)
        }
        for c in 0..<2 {
            for i in 0..<len {
                let w = weight[i]
                let v = p[(6 + c) * row + i]
                let r = p[c * row + i] + p[(2 + c) * row + i] + p[(4 + c) * row + i]
                vocals[c][offset + i] += w * v
                rest[c][offset + i] += w * r
            }
        }
    }
    for i in 0..<len { weightSum[offset + i] += weight[i] }
    offset += stride
}
let tDone = now()

func write(_ data: [[Float]], _ name: String) throws {
    let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44100.0, AVNumberOfChannelsKey: 2,
                                   AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
    let outFile = try AVAudioFile(forWriting: outURL.appendingPathComponent(name), settings: settings)
    let buf = AVAudioPCMBuffer(pcmFormat: outFile.processingFormat, frameCapacity: AVAudioFrameCount(n))!
    buf.frameLength = AVAudioFrameCount(n)
    for c in 0..<2 {
        for i in 0..<n {
            buf.floatChannelData![c][i] = Float(Double(data[c][i] / weightSum[i]) * std + mean)
        }
    }
    try outFile.write(from: buf)
}
try FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)
try write(vocals, "vocals.wav")
try write(rest, "accompaniment.wav")
let tEnd = now()
let sorted = chunkTimes.sorted()
print(String(format: "units=%@ compile=%.2f load=%.2f chunks=%d first_chunk=%.2f median_chunk=%.2f inference=%.2f write=%.2f total=%.2f audio_seconds=%.1f",
             args[4], tCompiled - t0, tLoaded - tCompiled, chunkTimes.count, chunkTimes[0], sorted[sorted.count / 2], tDone - tLoaded, tEnd - tDone, tEnd - t0, Double(n) / 44100))
