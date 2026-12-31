import AVFoundation
import Foundation
import Testing
import PitchAudio
import PitchCore
@testable import PitchPractice

private final class SilentMicrophone: MicrophoneSource {
    let latency = 0.012

    func attach(to engine: AVAudioEngine) -> AVAudioNode {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let node = AVAudioSourceNode(format: format) { isSilence, _, _, _ in
            isSilence.pointee = true
            return noErr
        }
        engine.attach(node)
        return node
    }

    func startCapture(_ handler: @escaping @Sendable (MicrophoneBuffer) -> Void) {}
    func stopCapture() {}
}

private actor Requests {
    private(set) var count = 0
    func add() { count += 1 }
}

private let song = Song(id: "a", title: "Scale", duration: 2, state: .ready, originalFile: "Scale.wav")

private func material() -> PracticeMaterial {
    let voice = (0..<88_200).map { Float(0.5 * sin(2 * Double.pi * 220 * Double($0) / 44_100)) }
    let audio = StereoAudio(left: voice, right: voice)
    return PracticeMaterial(
        audio: SongAudio(original: audio, accompaniment: audio),
        analysis: LeadNotes.analysis(of: voice, sampleRate: 44_100)
    )
}

@MainActor
private func model(requests: Requests, permitted: Bool = true) -> PracticeModel {
    PracticeModel(song: song, dependencies: PracticeModel.Dependencies(
        load: { _ in material() },
        permission: {
            await requests.add()
            return permitted
        },
        makeEngine: {
            try PracticeEngine(song: $0.audio, analysis: $0.analysis, microphone: SilentMicrophone(), output: .offline)
        }
    ))
}

@MainActor
@Test func permissionIsRequestedOnlyWhenTheSingerStarts() async {
    let requests = Requests()
    let model = model(requests: requests)
    #expect(model.material == .loading)
    #expect(!model.canStart)

    await model.load()
    #expect(model.material == .ready)
    #expect(model.canStart)
    #expect(model.analysis?.notes.count == 1)
    #expect(await requests.count == 0)

    model.signal = .original
    model.monitoring = Monitoring(isOn: false, level: 0.2)
    model.delayOffsetMilliseconds = 35
    #expect(await requests.count == 0)

    await model.start()
    #expect(await requests.count == 1)
    #expect(model.state == .playing)
    #expect(model.delay == DeviceDelay(inputLatency: 0.012, outputLatency: 0, offset: 0.035))

    model.pause()
    #expect(model.state == .paused)
    model.resume()
    #expect(model.state == .playing)

    model.stop()
    #expect(model.state == .finished)
    #expect(model.rows.count == 1)
    #expect(model.rows[0].id == 1)
    #expect(model.rows[0].score == NoteScore(medianSignedCents: nil, meanAbsCents: nil, percentInTolerance: 0))
    #expect(model.result?.scores.count == 1)
    #expect(model.canStart)

    await model.start()
    #expect(await requests.count == 2)
    #expect(model.state == .playing)
    #expect(model.rows.isEmpty)
    model.stop()
}

@MainActor
@Test func refusedPermissionStartsNoPracticeAndShowsAText() async {
    let requests = Requests()
    let model = model(requests: requests, permitted: false)
    await model.load()
    await model.start()
    #expect(await requests.count == 1)
    #expect(model.state == .idle)
    #expect(model.message?.contains("permission to use the microphone") == true)
}

@MainActor
@Test func songThatDoesNotOpenShowsItsReason() async {
    let model = PracticeModel(song: song, dependencies: PracticeModel.Dependencies(
        load: { _ in throw AudioFileError.unreadable },
        permission: { true },
        makeEngine: { _ in throw PracticeEngineError.noMicrophone }
    ))
    await model.load()
    #expect(model.material == .failed("The song could not be opened: The file is not an audio file that this Mac can read."))
    #expect(!model.canStart)
}

@Test func textsOfThePracticeViewArePlain() {
    #expect(PracticeText.time(75.9) == "1:15")
    #expect(PracticeText.cents(12.4) == "+12 cents")
    #expect(PracticeText.cents(-7.6) == "-8 cents")
    #expect(PracticeText.cents(0.2) == "0 cents")
    #expect(PracticeText.cents(nil) == "–")
    #expect(PracticeText.hz(441.26) == "441.3 Hz")
    #expect(PracticeText.note(NoteLabel(hz: 440)) == "A4")
    #expect(PracticeText.milliseconds(0.0354) == "35 ms")
    #expect(PracticeText.percent(87.5) == "88 %")

    let sample = ComparisonSample(time: 1, hz: 440, referenceHz: 440, level: 0.1, confidence: 0.984)
    #expect(PracticeText.level(sample) == "-20 dBFS")
    #expect(PracticeText.confidence(sample) == "98 %")
    #expect(PracticeText.level(ComparisonSample(time: 1, hz: nil, referenceHz: nil, level: 0, confidence: 0)) == "Silence")

    let note = Note(start: 0, end: 1, hz: 440, uncertain: false)
    let unclear = Note(start: 0, end: 1, hz: 440, uncertain: true)
    let silent = NoteScore(medianSignedCents: nil, meanAbsCents: nil, percentInTolerance: 0)
    let sung = NoteScore(medianSignedCents: 3, meanAbsCents: 4, percentInTolerance: 100)
    #expect(PracticeText.scoreRemark(NoteRow(id: 1, note: note, score: sung)) == nil)
    #expect(PracticeText.scoreRemark(NoteRow(id: 1, note: note, score: silent)) == "No voice")
    #expect(PracticeText.scoreRemark(NoteRow(id: 1, note: unclear, score: nil)) == "Not scored: the original pitch is not clear")
}
