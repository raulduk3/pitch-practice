import Foundation

/// Puts a stream of live pitch frames on the times of the reference samples, one value for each slot.
/// `NoteScorer` pairs by the slot `round(time / interval)`, so each slot must get one live value at most,
/// and a slot with live sound must not stay empty. Live frame times do not have that property.
struct LiveGrid: Sendable {
    /// Two frames further apart than this are not neighbors: the stream stopped between them.
    static let maxGap = 0.05

    let interval: Double
    private var reference: [Int: Target] = [:]
    private var previous: YINFrame?
    private var lastSlot: Int?

    private struct Target: Sendable {
        var time: Double
        var hz: Double?
    }

    init(reference analysis: Analysis) {
        interval = analysis.interval
        guard interval > 0 else { return }
        for sample in analysis.samples where sample.time.isFinite {
            let slot = Int((sample.time / interval).rounded())
            let hz = sample.hz.flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
            reference[slot] = Target(time: sample.time, hz: hz ?? reference[slot]?.hz)
        }
    }

    mutating func reset() {
        previous = nil
        lastSlot = nil
    }

    mutating func add(_ frame: YINFrame) -> [ComparisonSample] {
        defer { previous = frame }
        guard interval > 0, let before = previous else { return [] }
        guard frame.time > before.time, frame.time - before.time <= Self.maxGap else {
            lastSlot = nil
            return []
        }

        var slot = Int((before.time / interval).rounded(.down)) - 1
        while time(of: slot) < before.time { slot += 1 }
        if let lastSlot, slot <= lastSlot { slot = lastSlot + 1 }

        var result: [ComparisonSample] = []
        while time(of: slot) <= frame.time {
            if slot >= 0 {
                result.append(sample(slot: slot, between: before, and: frame))
            }
            lastSlot = slot
            slot += 1
        }
        return result
    }

    private func time(of slot: Int) -> Double {
        reference[slot]?.time ?? Double(slot) * interval
    }

    private func sample(slot: Int, between before: YINFrame, and after: YINFrame) -> ComparisonSample {
        let time = time(of: slot)
        let fraction = (time - before.time) / (after.time - before.time)
        let hz: Double?
        if before.isVoiced, after.isVoiced {
            hz = before.hz * pow(after.hz / before.hz, fraction)
        } else {
            let nearest = fraction < 0.5 ? before : after
            hz = nearest.isVoiced ? nearest.hz : nil
        }
        return ComparisonSample(
            time: time,
            hz: hz,
            referenceHz: reference[slot]?.hz,
            level: before.rms + (after.rms - before.rms) * fraction,
            confidence: before.confidence + (after.confidence - before.confidence) * fraction
        )
    }
}
