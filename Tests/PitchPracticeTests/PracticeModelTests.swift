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
        audio: SongAudio(vocals: audio, accompaniment: audio),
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
            try PracticeEngine(song: $0.audio, analysis: $0.analysis, microphone: SilentMicrophone(), output: .offline, toleranceCents: $1)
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

    model.originalVoice.isOn = true
    model.monitoring = VoiceLevel(isOn: false, level: 0.2)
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
@Test func levelsGoToTheSessionAtItsStartAndDuringIt() async throws {
    let model = model(requests: Requests())
    await model.load()
    #expect(model.originalVoice == VoiceLevel(isOn: false, level: 1))
    #expect(model.musicLevel == 1)
    #expect(model.monitoring == VoiceLevel(isOn: true, level: 0.5))

    model.originalVoice.level = 0.7
    model.musicLevel = 0.4
    await model.start()
    let engine = try #require(model.engine)
    #expect(engine.originalVoice == VoiceLevel(isOn: false, level: 0.7))
    #expect(engine.musicLevel == 0.4)
    #expect(engine.monitoring == VoiceLevel(isOn: true, level: 0.5))

    model.originalVoice.isOn = true
    model.musicLevel = 0.9
    model.monitoring.isOn = false
    #expect(engine.originalVoice == VoiceLevel(isOn: true, level: 0.7))
    #expect(engine.musicLevel == 0.9)
    #expect(engine.monitoring == VoiceLevel(isOn: false, level: 0.5))
    #expect(model.engine === engine)
    #expect(model.state == .playing)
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
        makeEngine: { _, _ in throw PracticeEngineError.noMicrophone }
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
    #expect(PracticeText.transposition(0) == "Original key")
    #expect(PracticeText.transposition(-1) == "1 semitone down (minor second)")
    #expect(PracticeText.transposition(-3) == "3 semitones down (minor third)")
    #expect(PracticeText.transposition(7) == "7 semitones up (fifth)")
    #expect(PracticeText.transposition(12) == "12 semitones up (octave)")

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

private final class Engines: @unchecked Sendable {
    var made: [PracticeEngine] = []
}

private final class Saved: @unchecked Sendable {
    private let lock = NSLock()
    private var semitones: [Int] = []
    func add(_ value: Int) { lock.withLock { semitones.append(value) } }
    var values: [Int] { lock.withLock { semitones } }
}

@MainActor
private func settingsModel(stored: Int? = nil, engines: Engines = Engines(), saved: Saved = Saved()) -> PracticeModel {
    PracticeModel(song: song, dependencies: PracticeModel.Dependencies(
        load: { _ in
            var material = material()
            material.transposeSemitones = stored
            return material
        },
        permission: { true },
        makeEngine: {
            let engine = try PracticeEngine(song: $0.audio, analysis: $0.analysis, microphone: SilentMicrophone(), output: .offline, toleranceCents: $1)
            engines.made.append(engine)
            return engine
        },
        saveTransposition: { _, semitones in saved.add(semitones) }
    ))
}

@MainActor
@Test func transpositionIsSavedWithTheSongAndMovesTheTargets() async throws {
    let saved = Saved()
    let model = settingsModel(stored: -2, saved: saved)
    #expect(model.transposeSemitones == 0)
    await model.load()
    #expect(model.transposeSemitones == -2)
    #expect(saved.values.isEmpty)
    let original = try #require(material().analysis.notes.first)
    #expect(abs(Cents.between(try #require(model.analysis?.notes.first).hz, and: original.hz) + 200) < 1e-9)
    #expect(abs(Cents.between(try #require(model.phrases.first?.notes.first).hz, and: original.hz) + 200) < 1e-9)

    model.setTransposition(-5)
    model.setTransposition(-5)
    #expect(saved.values == [-5])
    #expect(abs(Cents.between(try #require(model.analysis?.notes.first).hz, and: original.hz) + 500) < 1e-9)
    #expect(abs(Cents.between(try #require(model.phrases.first?.notes.first).hz, and: original.hz) + 500) < 1e-9)
    #expect(model.state == .idle)

    model.setTransposition(-40)
    #expect(model.transposeSemitones == -12)
    #expect(saved.values == [-5, -12])

    await model.start()
    model.stop()
    #expect(model.result?.settings == PracticeSettings(transposeSemitones: -12))
    #expect(abs(Cents.between(model.rows[0].note.hz, and: original.hz) + 1200) < 1e-9)
}

@MainActor
@Test func changeOfTheTranspositionDuringPracticeStartsANewSessionAtTheSameSongTime() async throws {
    let engines = Engines()
    let model = settingsModel(engines: engines)
    await model.load()
    await model.start()
    #expect(engines.made.count == 1)
    _ = try engines.made[0].render(frameCount: 44_100)
    model.refresh()
    #expect(model.songTime == 1)

    model.setTransposition(3)
    #expect(engines.made.count == 2)
    #expect(engines.made[0].state == .finished)
    #expect(engines.made[0].settings.transposeSemitones == 0)
    #expect(engines.made[1].settings.transposeSemitones == 3)
    #expect(model.state == .playing)
    #expect(model.songTime == 1)
    #expect(model.rows.isEmpty)

    model.pause()
    model.setTransposition(4)
    #expect(engines.made.count == 3)
    #expect(model.state == .paused)
    #expect(model.songTime == 1)

    model.stop()
    #expect(model.result?.settings.transposeSemitones == 4)
    model.setTransposition(5)
    #expect(engines.made.count == 3)
}

@MainActor
@Test func tempoBelongsToThePracticeAndAChangeStartsANewSessionAtTheSameSongTime() async throws {
    let engines = Engines()
    let saved = Saved()
    let model = settingsModel(stored: -2, engines: engines, saved: saved)
    await model.load()
    #expect(model.tempoPercent == 100)

    model.setTempo(20)
    #expect(model.tempoPercent == 50)
    model.setTempo(75)
    #expect(model.settings == PracticeSettings(transposeSemitones: -2, tempoPercent: 75))
    #expect(saved.values.isEmpty)

    await model.start()
    #expect(engines.made[0].settings == model.settings)
    #expect(engines.made[0].playbackRate == 0.75)
    _ = try engines.made[0].render(frameCount: 88_200)
    model.refresh()
    #expect(abs(model.songTime - 1.5) < 1e-9)

    model.setTempo(50)
    #expect(engines.made.count == 2)
    #expect(engines.made[1].playbackRate == 0.5)
    #expect(model.state == .playing)
    #expect(abs(model.songTime - 1.5) < 1e-9)

    model.stop()
    #expect(model.result?.settings == PracticeSettings(transposeSemitones: -2, tempoPercent: 50))
}

/// The song is one tone of 220 Hz. The singer sings it flat, sharp or in tolerance.
@MainActor
@Test(arguments: [(-60.0, Cue.higher, 100), (60, .lower, 100), (0, .good, 100), (-60, .higher, 50)])
func practiceGivesTheCueOfTheVoiceAndKeepsTheCentsForTheScores(cents: Double, cue: Cue, tempo: Int) async throws {
    let microphone = SentMicrophone()
    var engines: [PracticeEngine] = []
    let model = PracticeModel(song: song, dependencies: PracticeModel.Dependencies(
        load: { _ in toneMaterial() },
        permission: { true },
        makeEngine: {
            let engine = try PracticeEngine(song: $0.audio, analysis: $0.analysis, microphone: microphone, output: .offline, toleranceCents: $1)
            engines.append(engine)
            return engine
        }
    ))
    await model.load()
    model.setTempo(tempo)
    await model.start()
    #expect(model.cue.cue == nil)

    let hz = 220 * pow(2, cents / 1200)
    try sing(engines[0], microphone: microphone, hz: hz, blocks: 0..<12)
    model.refresh()
    #expect(model.state == .playing)
    #expect(model.cue.cue == cue)
    #expect(NoteDisplayArea(model: model).content(at: Date()).help?.cue == cue)

    model.stop()
    #expect(model.state == .finished)
    #expect(abs(try #require(model.rows.first?.score?.medianSignedCents) - cents) < 5)
    let after = try #require(NoteDisplayArea(model: model).content(at: Date()).help)
    #expect(after.cue == nil)
}

/// Two tones of one song, 220 Hz and three semitones above it.
@MainActor
@Test func practiceShowsTheNextNoteInTheKeyThatTheSingerSet() async throws {
    let engines = Engines()
    let notes = [Note(start: 0, end: 1, hz: 220, uncertain: false), Note(start: 1, end: 2, hz: Semitone.hz(60), uncertain: false)]
    let samples = (0..<200).map { PitchSample(time: Double($0) / 100, hz: $0 < 100 ? 220 : Semitone.hz(60), confidence: 0.9) }
    let model = PracticeModel(song: song, dependencies: PracticeModel.Dependencies(
        load: { _ in PracticeMaterial(audio: material().audio, analysis: Analysis(interval: 0.01, samples: samples, notes: notes)) },
        permission: { true },
        makeEngine: {
            let engine = try PracticeEngine(song: $0.audio, analysis: $0.analysis, microphone: SilentMicrophone(), output: .offline, toleranceCents: $1)
            engines.made.append(engine)
            return engine
        }
    ))
    await model.load()
    model.setTransposition(-5)
    #expect(model.phrases.map { $0.notes.map { Int($0.semitone.rounded()) } } == [[52, 55]])
    let area = NoteDisplayArea(model: model)
    #expect(try #require(area.content(at: Date()).help).next == nil)

    await model.start()
    _ = try engines.made[0].render(frameCount: 22_050)
    model.pause()
    #expect(area.content(at: Date()).help?.next == NextNote(semitones: 3))

    model.sectionLoop.setStart(0)
    model.sectionLoop.setEnd(1)
    model.sectionLoop.toggleRepeat()
    #expect(try #require(area.content(at: Date()).help).next == nil)
    model.stop()
}
