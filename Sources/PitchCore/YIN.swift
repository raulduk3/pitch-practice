import Foundation

/// One analysis window. `hz` is always the best estimate; `isVoiced` says whether to trust it.
public struct YINFrame: Sendable, Equatable {
    public var time: Double
    public var hz: Double
    public var confidence: Double
    public var rms: Double

    public init(time: Double, hz: Double, confidence: Double, rms: Double) {
        self.time = time
        self.hz = hz
        self.confidence = confidence
        self.rms = rms
    }

    public var isSilent: Bool { rms < YIN.silenceRMS }
    public var isVoiced: Bool { !isSilent && confidence >= YIN.voicedConfidence }

    public var sample: PitchSample {
        PitchSample(time: time, hz: isVoiced ? hz : nil, confidence: confidence)
    }
}

/// YIN (de Cheveigné and Kawahara, 2002), steps 1 to 5.
public struct YIN: Sendable {
    public static let voicedConfidence = 0.75
    /// -50 dBFS.
    public static let silenceRMS = 0.0031622776601683794

    public let sampleRate: Double
    public let window: Int
    public let hop: Int
    public let threshold: Double
    let tauMin: Int
    let tauMax: Int
    let integration: Int
    private let fft: FFT

    /// The default hop is 10 ms.
    public init(
        sampleRate: Double = 44_100,
        window: Int = 2048,
        hop: Int? = nil,
        minHz: Double = 65,
        maxHz: Double = 1100,
        threshold: Double = 0.15
    ) {
        self.sampleRate = sampleRate
        self.window = window
        self.hop = hop ?? Int((sampleRate / 100).rounded())
        self.threshold = threshold
        tauMax = Int((sampleRate / minHz).rounded(.up))
        tauMin = max(2, Int(sampleRate / maxHz))
        integration = window - tauMax
        precondition(integration > 0, "the window is too short for the lowest frequency")
        var size = 1
        while size < window + integration { size *= 2 }
        fft = FFT(size: size)
    }

    public var interval: Double { Double(hop) / sampleRate }

    /// The number of leading samples that a live caller drops after `frames(in:)`. The caller gives the other samples again with the next ones.
    public func consumed(sampleCount: Int) -> Int {
        sampleCount < window ? 0 : (1 + (sampleCount - window) / hop) * hop
    }

    public func pitchSamples(in samples: [Float], startTime: Double = 0) -> [PitchSample] {
        frames(in: samples, startTime: startTime).map(\.sample)
    }

    /// One frame for each complete window. `startTime` is the time of `samples[0]`.
    public func frames(in samples: [Float], startTime: Double = 0) -> [YINFrame] {
        guard samples.count >= window else { return [] }
        let count = 1 + (samples.count - window) / hop
        let size = fft.size
        var allRe = [Double](repeating: 0, count: size)
        var allIm = [Double](repeating: 0, count: size)
        var headRe = [Double](repeating: 0, count: size)
        var headIm = [Double](repeating: 0, count: size)
        var energy = [Double](repeating: 0, count: window + 1)
        var normalized = [Double](repeating: 1, count: tauMax + 1)
        var result: [YINFrame] = []
        result.reserveCapacity(count)

        samples.withUnsafeBufferPointer { samples in
            allRe.withUnsafeMutableBufferPointer { allRe in
            allIm.withUnsafeMutableBufferPointer { allIm in
            headRe.withUnsafeMutableBufferPointer { headRe in
            headIm.withUnsafeMutableBufferPointer { headIm in
            energy.withUnsafeMutableBufferPointer { energy in
            normalized.withUnsafeMutableBufferPointer { normalized in
                for frame in 0..<count {
                    let start = frame * hop
                    for index in 0..<size {
                        let value = index < window ? Double(samples[start + index]) : 0
                        allRe[index] = value
                        allIm[index] = 0
                        headRe[index] = index < integration ? value : 0
                        headIm[index] = 0
                    }
                    for index in 0..<window {
                        energy[index + 1] = energy[index] + allRe[index] * allRe[index]
                    }
                    let rms = (energy[window] / Double(window)).squareRoot()

                    fft.transform(allRe.baseAddress!, allIm.baseAddress!, inverse: false)
                    fft.transform(headRe.baseAddress!, headIm.baseAddress!, inverse: false)
                    for index in 0..<size {
                        let re = allRe[index] * headRe[index] + allIm[index] * headIm[index]
                        let im = allIm[index] * headRe[index] - allRe[index] * headIm[index]
                        allRe[index] = re
                        allIm[index] = im
                    }
                    fft.transform(allRe.baseAddress!, allIm.baseAddress!, inverse: true)

                    let scale = 1 / Double(size)
                    let head = energy[integration]
                    var running = 0.0
                    for tau in 1...tauMax {
                        let shifted = energy[tau + integration] - energy[tau]
                        let difference = head + shifted - 2 * allRe[tau] * scale
                        running += difference
                        normalized[tau] = difference * Double(tau) / max(running, 1e-20)
                    }

                    var tau = -1
                    var candidate = tauMin
                    while candidate < tauMax {
                        if normalized[candidate] < threshold {
                            while candidate + 1 < tauMax, normalized[candidate + 1] < normalized[candidate] {
                                candidate += 1
                            }
                            tau = candidate
                            break
                        }
                        candidate += 1
                    }
                    if tau < 0 {
                        tau = tauMin
                        for other in tauMin..<tauMax where normalized[other] < normalized[tau] {
                            tau = other
                        }
                    }

                    let before = normalized[tau - 1]
                    let at = normalized[tau]
                    let after = normalized[tau + 1]
                    let curvature = before - 2 * at + after
                    let shift = curvature > 0 ? min(max(0.5 * (before - after) / curvature, -1), 1) : 0
                    let best = at - 0.25 * (before - after) * shift
                    let period = Double(tau) + shift

                    result.append(YINFrame(
                        // The estimate belongs to the middle of the samples that the selected lag compares.
                        time: startTime + (Double(start) + (Double(integration) + period) / 2) / sampleRate,
                        hz: sampleRate / period,
                        confidence: min(max(1 - best, 0), 1),
                        rms: rms
                    ))
                }
            }}}}}}
        }
        return result
    }
}
