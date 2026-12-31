import Foundation
import PitchAudio
import PitchCore

func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pitch-audio-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

func tone(_ hz: Double, seconds: Double, amplitude: Double = 0.5, sampleRate: Double = StereoAudio.sampleRate) -> [Float] {
    (0..<Int(seconds * sampleRate)).map {
        Float(amplitude * sin(2 * Double.pi * hz * Double($0) / sampleRate))
    }
}

func median(_ values: [Double]) -> Double {
    values.sorted()[values.count / 2]
}

actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}

actor EventLog {
    private(set) var events: [ImportEvent] = []
    func add(_ event: ImportEvent) { events.append(event) }
}

/// Gives the mix as the vocals and silence as the accompaniment.
struct SubstituteSeparator: Separator {
    let calls = Counter()
    var failure: (any Error)?

    func separate(_ mix: StereoAudio, progress: @escaping @Sendable (Double) -> Void) async throws -> Stems {
        await calls.increment()
        if let failure { throw failure }
        progress(1)
        let silence = [Float](repeating: 0, count: mix.frameCount)
        return Stems(vocals: mix, accompaniment: StereoAudio(left: silence, right: silence))
    }
}
