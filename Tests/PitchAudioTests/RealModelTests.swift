import Foundation
import Testing
import PitchCore
import PitchAudio

private let environment = ProcessInfo.processInfo.environment
private let hasModel = environment["PITCH_MODEL_DIR"] != nil
private let audioFolder = environment["PITCH_TEST_AUDIO_DIR"]
private let store = ModelStore.standard()

private func rms(_ samples: [Float]) -> Double {
    (samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(samples.count, 1))).squareRoot()
}

/// A sung vowel: 40 harmonics below three formants, a vibrato of 40 cents at 5.5 Hz, and a fade at each end.
/// The model puts a tone with no formants into the accompaniment.
private func vowel(_ hz: Double, seconds: Double) -> [Float] {
    let formants = [(hz: 700.0, width: 80.0, gain: 1.0), (hz: 1220, width: 90, gain: 0.5), (hz: 2600, width: 120, gain: 0.25)]
    let amplitudes = (1...40).map { harmonic -> Double in
        let frequency = hz * Double(harmonic)
        let gain = formants.reduce(0.05) { $0 + $1.gain / (1 + pow((frequency - $1.hz) / $1.width, 2)) }
        return gain / Double(harmonic)
    }
    let count = Int(seconds * StereoAudio.sampleRate)
    let fade = 2205.0
    var phase = 0.0
    return (0..<count).map { index in
        let time = Double(index) / StereoAudio.sampleRate
        phase += 2 * Double.pi * hz * pow(2, 40.0 / 1200 * sin(2 * Double.pi * 5.5 * time)) / StereoAudio.sampleRate
        let value = amplitudes.enumerated().reduce(0.0) { $0 + $1.element * sin(Double($1.offset + 1) * phase) }
        let envelope = min(1, Double(min(index, count - 1 - index)) / fade)
        return Float(0.3 * envelope * value / amplitudes.reduce(0, +))
    }
}

private func prepare(_ file: URL) async throws -> (song: Song, analysis: Analysis, seconds: Double) {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let library = Library(root: root)
    try library.createFolders()
    try FileManager.default.copyItem(at: file, to: library.inbox.appendingPathComponent(file.lastPathComponent))
    let started = Date()
    await ImportPipeline(library: library, separator: CoreMLSeparator(store: store)).run(files: [file.lastPathComponent])
    let song = try #require(library.songs().first)
    #expect(song.state == .ready)
    return (song, try library.analysis(of: song.id), Date().timeIntervalSince(started))
}

private func report(_ name: String, _ result: (song: Song, analysis: Analysis, seconds: Double)) {
    let notes = result.analysis.notes
    let uncertain = notes.filter(\.uncertain)
    let duration = { (notes: [Note]) in notes.reduce(0) { $0 + $1.end - $1.start } }
    let voiced = result.analysis.samples.filter { $0.hz != nil }.count
    print(String(
        format: "%@: duration %.1f s, prepared in %.1f s, notes %d (%.1f s), uncertain %d (%.1f s), voiced frames %d of %d",
        name, result.song.duration, result.seconds, notes.count, duration(notes), uncertain.count, duration(uncertain),
        voiced, result.analysis.samples.count
    ))
}

@Suite(
    .enabled(if: hasModel, "PITCH_MODEL_DIR is not set. The tests with the real separation model need the model folder."),
    .serialized
)
struct RealModelTests {
    @Test func vocalTrackHoldsTheVoiceAndNotTheSteadySound() async throws {
        let pitches = [220.0, 246.94, 261.63, 293.66]
        let singing = pitches.flatMap { vowel($0, seconds: 2) }
        let bass = tone(55, seconds: 8, amplitude: 0.3)
        let mixed = zip(singing, bass).map { $0 + $1 }

        let stems = try await CoreMLSeparator(store: store).separate(StereoAudio(left: mixed, right: mixed)) { _ in }

        let vocals = stems.vocals.mono
        let accompaniment = stems.accompaniment.mono
        let notes = LeadNotes.analysis(of: vocals, sampleRate: StereoAudio.sampleRate).notes
        print(String(
            format: "synthesized mix: voice rms %.4f, vocal track rms %.4f, bass rms %.4f, accompaniment track rms %.4f, notes %@",
            rms(singing), rms(vocals), rms(bass), rms(accompaniment),
            notes.map { String(format: "%.1f Hz %.2f-%.2f s%@", $0.hz, $0.start, $0.end, $0.uncertain ? " uncertain" : "") }.joined(separator: ", ")
        ))

        #expect(stems.vocals.frameCount == mixed.count)
        #expect(abs(rms(vocals) / rms(singing) - 1) < 0.1)
        #expect(abs(rms(accompaniment) / rms(bass) - 1) < 0.1)
        #expect(rms(zip(vocals, singing).map { $0 - $1 }) < 0.2 * rms(singing))
        #expect(notes.count == 4)
        for (note, pitch) in zip(notes, pitches) {
            #expect(!note.uncertain)
            #expect(abs(Cents.between(note.hz, and: pitch)) < 20)
            #expect(note.end - note.start > 1.8)
        }
    }

    @Test(.enabled(if: audioFolder != nil, "PITCH_TEST_AUDIO_DIR is not set. It names the folder with clip30.wav and duet.mp3."))
    func songClipGivesLeadNotes() async throws {
        let result = try await prepare(URL(fileURLWithPath: try #require(audioFolder)).appendingPathComponent("clip30.wav"))
        report("clip30", result)
        let certain = result.analysis.notes.filter { !$0.uncertain }
        #expect(certain.count >= 10)
        #expect(certain.allSatisfy { $0.hz > 65 && $0.hz < 1100 })
        #expect(abs(result.song.duration - 30) < 0.1)
    }

    @Test(.enabled(if: audioFolder != nil, "PITCH_TEST_AUDIO_DIR is not set. It names the folder with clip30.wav and duet.mp3."))
    func duetHasUncertainIntervals() async throws {
        let result = try await prepare(URL(fileURLWithPath: try #require(audioFolder)).appendingPathComponent("duet.mp3"))
        report("duet", result)
        #expect(result.analysis.notes.contains { !$0.uncertain })
        #expect(result.analysis.notes.filter(\.uncertain).count >= 10)
    }
}
