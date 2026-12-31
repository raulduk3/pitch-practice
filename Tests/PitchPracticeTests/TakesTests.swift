import AVFoundation
import Foundation
import SwiftUI
import Synchronization
import Testing
import PitchAudio
import PitchCore
@testable import PitchPractice

private let song = Song(id: "tone", title: "Tone", duration: 2, state: .ready, originalFile: "Tone.wav")

private func temporaryRoot() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("pitch-app-takes-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

@MainActor
private final class Session {
    let microphone = SentMicrophone()
    var engines: [PracticeEngine] = []
}

@MainActor
private func practiceModel(_ session: Session, library: Library) -> PracticeModel {
    PracticeModel(song: song, dependencies: PracticeModel.Dependencies(
        load: { _ in toneMaterial() },
        permission: { true },
        makeEngine: {
            let engine = try PracticeEngine(song: $0.audio, analysis: $0.analysis, microphone: session.microphone, output: .offline, toleranceCents: $1)
            session.engines.append(engine)
            return engine
        },
        takeKeeper: { TakeKeeper(library: library, songID: $0.id) }
    ))
}

@MainActor
@Test func sessionIsSavedAsATakeThatStaysAfterARestartWithItsAudioItsCurveAndItsScores() async throws {
    let root = try temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let session = Session()
    let model = practiceModel(session, library: Library(root: root))
    await model.load()
    model.setTempo(80)
    model.delayOffsetMilliseconds = 20
    #expect(model.lastTake == nil)

    await model.start()
    try sing(session.engines[0], microphone: session.microphone, hz: 220, blocks: 0..<27)
    model.refresh()
    #expect(model.state == .finished)
    let saved = try #require(model.lastTake)
    #expect(model.message == nil)

    // A new library value reads the files, as the program does after a restart.
    let library = Library(root: root)
    #expect(library.takes(of: song.id) == [saved])
    let take = try library.take(saved.id, of: song.id)
    #expect(take.info.settings == PracticeSettings(transposeSemitones: 0, tempoPercent: 80))
    #expect(take.info.delay.offset == 0.02)
    #expect(take.info.toleranceCents == NoteScorer.defaultToleranceCents)
    #expect(take.samples.count > 150)
    #expect(take.samples == model.result?.samples)
    #expect(take.scores == model.result?.scores)
    let within = try #require(take.scores.first??.percentInTolerance)
    #expect(within > 90)
    let summary = try #require(take.info.summary)
    #expect(summary.scoredNotes == 1)
    #expect(summary.percentInTolerance == within)

    let audio = try #require(take.info.audio)
    let voice = try #require(library.voice(of: take.info, song: song.id))
    #expect(audio.sampleRate == 48_000)
    #expect(audio.frameCount > 100_000)
    #expect(audio.frameCount <= 27 * 4800)
    #expect(try AVAudioFile(forReading: voice).length == Int64(audio.frameCount))
    let heard = try AudioDecoder.decode(voice).left
    let pitch = YIN(sampleRate: 44_100).frames(in: Array(heard[4410..<48_510])).filter(\.isVoiced).map { abs(Cents.between($0.hz, and: 220)) }
    #expect(pitch.count > 50)
    #expect((pitch.max() ?? .infinity) < 3)
}

@MainActor
@Test func toleranceOfTheSingerScoresTheSessionAndIsSavedWithTheTake() async throws {
    let root = try temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let library = Library(root: root)
    let session = Session()
    let model = practiceModel(session, library: library)
    await model.load()
    #expect(model.toleranceCents == 25)
    model.setTolerance(400)
    #expect(model.toleranceCents == 100)
    model.setTolerance(1)
    #expect(model.toleranceCents == 5)
    model.setTolerance(50)
    let sharpBy40Cents = 220 * pow(2, 40.0 / 1200)

    await model.start()
    try sing(session.engines[0], microphone: session.microphone, hz: sharpBy40Cents, blocks: 0..<10)
    model.setTolerance(25)
    #expect(session.engines.count == 2)
    #expect(session.engines[0].state == .finished)
    #expect(model.state == .playing)
    let wide = try library.take(try #require(model.lastTake).id, of: song.id)
    #expect(wide.info.toleranceCents == 50)
    #expect(try #require(wide.scores.first??.percentInTolerance) > 40)

    try sing(session.engines[1], microphone: session.microphone, hz: sharpBy40Cents, blocks: 0..<10)
    model.stop()
    #expect(model.result?.toleranceCents == 25)
    let narrow = try library.take(try #require(model.lastTake).id, of: song.id)
    #expect(narrow.id != wide.id)
    #expect(narrow.info.toleranceCents == 25)
    let score = try #require(narrow.scores.first ?? nil)
    #expect(score.percentInTolerance == 0)
    #expect(abs(try #require(score.medianSignedCents) - 40) < 3)

    model.setTolerance(30)
    #expect(session.engines.count == 2)
}

@MainActor
@Test func deviceChangeDuringPracticeEndsTheSessionWithATextAndKeepsTheTake() async throws {
    let root = try temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let library = Library(root: root)
    let session = Session()
    let model = practiceModel(session, library: library)
    await model.load()
    await model.start()
    try sing(session.engines[0], microphone: session.microphone, hz: 220, blocks: 0..<10)
    model.refresh()
    #expect(model.state == .playing)
    #expect(model.message == nil)

    NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: session.engines[0].deviceChangeSender)
    model.refresh()
    #expect(model.state == .finished)
    #expect(model.message == PracticeText.deviceChanged)
    #expect(model.rows.count == 1)
    let take = try #require(model.lastTake)
    #expect(library.takes(of: song.id).map(\.id) == [take.id])
    #expect(take.audio?.frameCount == 48_000)
    #expect(model.canStart)

    await model.start()
    #expect(model.state == .playing)
    #expect(model.message == nil)
    model.stop()
}

@MainActor
@Test func sessionWithNoVoiceMakesNoTakeAndAStopWithAVoiceMakesOne() async throws {
    let root = try temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let library = Library(root: root)
    let session = Session()
    let model = practiceModel(session, library: library)
    await model.load()

    await model.start()
    for block in 0..<8 {
        _ = try session.engines[0].render(frameCount: 4410)
        session.microphone.send(MicrophoneBuffer(samples: [Float](repeating: 0, count: 4800), sampleRate: 48_000, time: Double(block) / 10))
    }
    model.stop()
    #expect(model.state == .finished)
    #expect(model.lastTake == nil)
    #expect(library.takes(of: song.id).isEmpty)
    #expect(((try? FileManager.default.contentsOfDirectory(atPath: library.takesFolder(of: song.id).path)) ?? []).isEmpty)

    await model.start()
    try sing(session.engines[1], microphone: session.microphone, hz: 220, blocks: 0..<10)
    model.stop()
    let take = try #require(model.lastTake)
    #expect(library.takes(of: song.id).map(\.id) == [take.id])
    #expect(take.audio?.frameCount == 48_000)
}

private let interval = 0.01

private func melodyAnalysis() -> Analysis {
    let steps: [(Double, Double, Double)] = [(1.0, 1.8, 60), (2.0, 2.6, 62), (2.8, 3.9, 64), (4.1, 4.8, 65), (5.0, 6.4, 67), (6.6, 7.2, 64), (7.4, 8.6, 62)]
    var hz = [Double?](repeating: nil, count: 900)
    for (start, end, semitone) in steps {
        for slot in Int((start / interval).rounded())..<Int((end / interval).rounded()) {
            hz[slot] = Semitone.hz(semitone + 0.2 * sin(2 * .pi * 5.5 * Double(slot) * interval))
        }
    }
    return Analysis(
        interval: interval,
        samples: hz.enumerated().map { PitchSample(time: Double($0.offset) * interval, hz: $0.element, confidence: $0.element == nil ? 0.1 : 0.95) },
        notes: steps.map { Note(start: $0.0, end: $0.1, hz: Semitone.hz($0.2), uncertain: false) }
    )
}

/// A take of the melody in a key. The voice has the error of `cents` in each note, in the sequence of the notes.
private func melodyTake(id: String, at seconds: Double, semitones: Int, tempo: Int, cents: [Double]) -> Take {
    let reference = melodyAnalysis().transposed(semitones: Double(semitones))
    var samples: [ComparisonSample] = []
    for (index, note) in reference.notes.enumerated() {
        for slot in Int((note.start / interval).rounded())..<Int((note.end / interval).rounded()) {
            let time = Double(slot) * interval
            let target = reference.samples[slot].hz
            let error = cents[index] + 7 * sin(time * 9)
            samples.append(ComparisonSample(time: time, hz: target.map { $0 * pow(2, error / 1200) }, referenceHz: target, level: 0.1, confidence: 0.9))
        }
    }
    let result = PracticeResult(
        samples: samples,
        scores: NoteScorer.score(reference: reference, live: samples.map(\.pitchSample)),
        toleranceCents: NoteScorer.defaultToleranceCents,
        settings: PracticeSettings(transposeSemitones: semitones, tempoPercent: tempo)
    )
    return Take(
        id: id,
        date: Date(timeIntervalSince1970: seconds),
        result: result,
        notes: reference.notes,
        delay: DeviceDelay(inputLatency: 0.01, outputLatency: 0.02),
        timeline: TakeTimeline(rate: Tempo.rate(percent: tempo), end: 9, runs: [TakeRun(stream: 0, songTime: 0, plays: true)]),
        audio: TakeAudio(file: Library.voiceFile, sampleRate: 44_100, frameCount: 44_100)
    )
}

private struct Fixture {
    var library: Library
    var early: Take
    var middle: Take
    var late: Take
}

private func fixture(root: URL) throws -> Fixture {
    let library = Library(root: root)
    try library.save(melodyAnalysis(), of: song.id)
    let early = melodyTake(id: "20261229T180000Z-aaaaaaaa", at: 1_798_567_200, semitones: 0, tempo: 80, cents: [38, -42, 30, 12, 45, -8, 33])
    let middle = melodyTake(id: "20261230T180000Z-bbbbbbbb", at: 1_798_653_600, semitones: 0, tempo: 100, cents: [20, -25, 18, 6, 30, -4, 12])
    let late = melodyTake(id: "20261231T180000Z-cccccccc", at: 1_798_740_000, semitones: -2, tempo: 100, cents: [6, -9, 4, 3, 14, -2, 5])
    for take in [early, middle, late] {
        try library.save(take, of: song.id)
        let voice = sine(220, seconds: 1, sampleRate: 44_100)
        try WAVWriter.write(StereoAudio(left: voice, right: voice), to: try #require(library.voice(of: take.info, song: song.id)))
    }
    return Fixture(library: library, early: early, middle: middle, late: late)
}

private final class Players: Sendable {
    private let players = Mutex<[TakePlayer]>([])
    func add(_ player: TakePlayer) { players.withLock { $0.append(player) } }
    var made: [TakePlayer] { players.withLock { $0 } }
}

@MainActor
private func takesModel(_ library: Library, players: Players = Players()) -> TakesModel {
    var dependencies = TakesModel.Dependencies.system(library: library, song: song)
    dependencies.makePlayer = { take in
        let voice = try AudioDecoder.decode(try #require(library.voice(of: take, song: song.id)))
        let player = try TakePlayer(accompaniment: voice, voice: voice, take: take, output: .offline)
        players.add(player)
        return player
    }
    return TakesModel(song: song, dependencies: dependencies)
}

@MainActor
@Test func twoTakesOfOneSongShowTogetherWithTheirScoresAndADeleteNeedsAConfirmation() async throws {
    let root = try temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let fixture = try fixture(root: root)
    let model = takesModel(fixture.library)
    model.reload()
    #expect(model.takes.map(\.id) == [fixture.late.id, fixture.middle.id, fixture.early.id])
    #expect(model.pair == nil)

    model.toggleSelection(fixture.late.info)
    #expect(model.pair == nil)
    model.toggleSelection(fixture.early.info)
    let pair = try #require(model.pair)
    #expect(pair.comparison.first == fixture.early.info)
    #expect(pair.comparison.second == fixture.late.info)
    #expect(pair.comparison.rows.count == 7)

    let firstError = try #require(pair.comparison.first.summary?.meanAbsCents)
    let secondError = try #require(pair.comparison.second.summary?.meanAbsCents)
    #expect(firstError > 25)
    #expect(secondError < 12)
    let row = pair.comparison.rows[0]
    #expect(abs((row.first?.medianSignedCents ?? 0) - 38) < 6)
    #expect(abs((row.second?.medianSignedCents ?? 0) - 6) < 6)
    #expect((row.percentChange ?? 0) > 50)

    // The second take is 2 semitones lower. Its curve shows in the key of the first take.
    #expect(pair.analysis.notes[0].hz == Semitone.hz(60))
    let moved = try #require(pair.second.first?.hz)
    #expect(abs(Cents.between(moved, and: try #require(pair.first.first?.referenceHz))) < 40)

    let summary = TakeText.summaryRows(pair.comparison)
    #expect(summary[1] == ["Key", "Original", "2 semitones down", ""])
    #expect(summary[2] == ["Tempo", "80 %", "100 %", ""])
    #expect(summary[4] == ["Notes with a score", "7", "7", ""])
    #expect(summary[5][3].hasPrefix("-"))
    #expect(summary[7][3].hasPrefix("+"))
    #expect(TakeText.noteCells(row)[0...2] == ["1", "0:01.0", "C4"])
    #expect(TakeText.noteCells(row)[3].hasSuffix("cents sharp"))

    model.toggleSelection(fixture.middle.info)
    #expect(model.selection == [fixture.early.id, fixture.middle.id])
    #expect(model.pair?.comparison.second == fixture.middle.info)

    await model.play(fixture.middle.info)
    #expect(model.message == nil)
    #expect(model.playing == fixture.middle.id)
    model.stop()
    #expect(model.playing == nil)

    let players = Players()
    let changed = takesModel(fixture.library, players: players)
    changed.reload()
    await changed.play(fixture.early.info)
    NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: try #require(players.made.first).deviceChangeSender)
    for _ in 0..<500 where changed.playing != nil {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(changed.playing == nil)
    #expect(changed.message == "The audio device changed, and the take stopped.")

    model.pendingDelete = fixture.middle.info
    #expect(model.takes.count == 3)
    #expect(FileManager.default.fileExists(atPath: fixture.library.folder(ofTake: fixture.middle.id, song: song.id).path))
    model.confirmDelete()
    #expect(model.pendingDelete == nil)
    #expect(model.takes.map(\.id) == [fixture.late.id, fixture.early.id])
    #expect(!FileManager.default.fileExists(atPath: fixture.library.folder(ofTake: fixture.middle.id, song: song.id).path))
    #expect(model.selection == [fixture.early.id])
    #expect(model.pair == nil)
}

@MainActor
@Test func takeWithALowerTempoGivesTheLengthOfEachNoteInRealTime() throws {
    let root = try temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let fixture = try fixture(root: root)
    let model = takesModel(fixture.library)
    model.reload()
    model.toggleSelection(fixture.early.info)
    model.toggleSelection(fixture.late.info)
    let pair = try #require(model.pair)
    #expect(pair.comparison.first.settings.tempoPercent == 80)
    #expect(pair.comparison.second.settings.tempoPercent == 100)

    // The first note has 0.8 s of song. At a tempo of 80 % the voice holds it for 1.0 s.
    let slow = try #require(pair.firstQuality[0])
    #expect(abs(slow.voicedSeconds - 1.0) < 1e-6)
    #expect(abs(slow.longestRunSeconds - 1.0) < 1e-6)
    let full = try #require(pair.secondQuality[0])
    #expect(abs(full.voicedSeconds - 0.8) < 1e-6)
}

@MainActor
@Test func readoutAtTheTimeMarkerReadsTheValuesThatTheModelComputedForTheNote() throws {
    let root = try temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let fixture = try fixture(root: root)
    let model = takesModel(fixture.library)
    model.reload()
    model.toggleSelection(fixture.early.info)
    model.toggleSelection(fixture.late.info)
    let pair = try #require(model.pair)
    #expect(pair.firstQuality.count == 7)
    #expect(pair.firstQuality(at: 0.9) == nil)
    #expect(TakeCurves.content(pair, at: 0.9).quality == nil)

    for (index, note) in pair.analysis.notes.enumerated() {
        let expected = try #require(pair.firstQuality[index])
        // After the end of the note, the values are those of a measurement of the voice to the time marker.
        let time = note.end + 0.05
        let measured = NoteQuality.inProgress(
            notes: pair.analysis.notes,
            samples: pair.first.prefix { $0.time <= time },
            interval: pair.analysis.interval,
            rate: pair.comparison.first.playbackRate
        )
        #expect(measured == expected)
        #expect(pair.firstQuality(at: time) == expected)
        #expect(TakeCurves.content(pair, at: time).quality == expected)
        // In the note, the readout has the values of the full note, as the note table has them.
        #expect(TakeCurves.content(pair, at: note.start + 0.3).quality == expected)
    }
}

@Test func textsOfATakeArePlain() throws {
    #expect(TakeText.key(0) == "Original")
    #expect(TakeText.key(1) == "1 semitone up")
    #expect(TakeText.key(-3) == "3 semitones down")
    #expect(TakeText.shortKey(-3) == "3 down")
    #expect(TakeText.shortKey(0) == "Original")
    #expect(TakeText.cells(TakeInfo(id: "c", date: Date(), settings: PracticeSettings(transposeSemitones: 2, tempoPercent: 85))).dropFirst() == ["2 up", "85 %", PracticeText.none, PracticeText.none, PracticeText.none])
    #expect(TakeText.change(-12.4, unit: "cents") == "-12 cents")
    #expect(TakeText.change(8, unit: "%") == "+8 %")
    #expect(TakeText.change(nil, unit: "%") == PracticeText.none)
    let take = TakeInfo(id: "a", date: Date(), section: try SongSection(start: 5.2, end: 8.9), passCount: 3)
    #expect(TakeText.section(take) == "0:05.2 to 0:08.9, 3 passes")
    #expect(TakeText.section(TakeInfo(id: "b", date: Date())) == PracticeText.none)
}

/// The images are the visual proof of the takes view with no person, no window and no sound.
@MainActor
@Test(arguments: [ColorScheme.light, ColorScheme.dark])
func takesViewDrawsTheListAndTwoTakesTogether(scheme: ColorScheme) throws {
    let root = try temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let fixture = try fixture(root: root)
    let model = takesModel(fixture.library)
    model.reload()
    model.toggleSelection(fixture.early.info)
    model.toggleSelection(fixture.late.info)
    let pair = try #require(model.pair)

    let view = try controlImage(of: TakesView(model: model) {}, width: 960, height: 820, scheme: scheme, name: "takes-view")
    #expect(view.pixelsWide >= 960)
    _ = try controlImage(of: TakesView(model: model) {}, width: 640, height: 560, scheme: scheme, name: "takes-view-minimum")

    let content = TakeCurves.content(pair, at: 5.6)
    #expect(content.live.count > 300)
    #expect(content.help == nil)
    #expect(NoteDisplayReadout(content: content).guidance.caption == "Error")
    #expect(!content.phrases.isEmpty)
    #expect(content.phrases == Phrase.phrases(of: pair.analysis.notes))
    #expect(content.second.count > 300)
    let size = CGSize(width: 900, height: 300)
    let curves = try image(of: NoteDisplayCanvas(content: content), width: size.width, height: size.height, scheme: scheme, name: "takes-curves")
    var one = content
    one.second = []
    let alone = try image(of: NoteDisplayCanvas(content: one), width: size.width, height: size.height, scheme: scheme, name: "takes-curves-one")

    // At 5.6 s the first take is 45 cents sharp and the second take is 14 cents sharp, so the second curve is below the first.
    let drawing = NoteDisplayDrawing(content: content, palette: NoteDisplayPalette(scheme), size: size)
    let x = NoteDisplayDrawing.labelWidth + drawing.geometry.markerX - 40
    let second = try #require(content.second.last { $0.time <= 5.2 }?.hz)
    let y = NoteDisplayDrawing.readoutHeight + drawing.geometry.y(hz: second)
    var differs = false
    for dy in stride(from: -4.0, through: 4.0, by: 1) where pixel(curves, x: x, y: y + dy) != pixel(alone, x: x, y: y + dy) {
        differs = true
    }
    #expect(differs)
}
