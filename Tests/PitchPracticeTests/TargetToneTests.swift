import AVFoundation
import Foundation
import Testing
import PitchAudio
import PitchCore
@testable import PitchPractice

/// A practice of one long note of 220 Hz with a library in a temporary folder and tones with no device.
@MainActor
private final class Practice {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("pitch-tone-\(UUID().uuidString)")
    let microphone = SentMicrophone()
    private(set) var model: PracticeModel!
    private(set) var engine: PracticeEngine?
    private(set) var tones: [TonePlayer] = []
    private(set) var permissionRequests = 0
    var toneFails = false

    init() async {
        let library = Library(root: root)
        model = PracticeModel(
            song: Song(id: "tone", title: "Tone", duration: 3, state: .ready, originalFile: "Tone.wav"),
            dependencies: PracticeModel.Dependencies(
                load: { _ in toneMaterial(seconds: 3) },
                permission: { await self.permit() },
                makeEngine: { [microphone] in
                    let engine = try PracticeEngine(song: $0.audio, analysis: $0.analysis, microphone: microphone, output: .offline, toleranceCents: $1)
                    self.engine = engine
                    return engine
                },
                makeTonePlayer: {
                    if self.toneFails { throw PracticeEngineError.renderFailed }
                    let tone = try TonePlayer(output: .offline)
                    self.tones.append(tone)
                    return tone
                },
                takeKeeper: { TakeKeeper(library: library, songID: $0.id) }
            )
        )
        await model.load()
    }

    private func permit() -> Bool {
        permissionRequests += 1
        return true
    }

    func sing(blocks: Range<Int>) throws {
        try PitchPracticeTests.sing(try #require(engine), microphone: microphone, hz: 222, blocks: blocks)
        model.refresh()
    }

    /// The voice file of the last take.
    func voice() throws -> Data {
        let take = try #require(model.lastTake)
        return try Data(contentsOf: try #require(Library(root: root).voice(of: take, song: "tone")))
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

/// The pitch of 1 s of the tone, from the zero crossings that go up.
private func pitch(of tone: TonePlayer) throws -> Double {
    let samples = try tone.render(frameCount: 52_920).left[4410..<48_510]
    let crossings = samples.indices.dropFirst().filter { samples[$0 - 1] < 0 && samples[$0] >= 0 }.map {
        Double($0) - Double(samples[$0]) / Double(samples[$0] - samples[$0 - 1])
    }
    return Double(crossings.count - 1) * 44_100 / (try #require(crossings.last) - #require(crossings.first))
}

@MainActor
@Test(arguments: [0, 3, -12])
func theToneHasThePitchOfTheTargetNoteInTheKeyOfTheSong(semitones: Int) async throws {
    let practice = await Practice()
    defer { practice.remove() }
    let model = practice.model!
    model.setTransposition(semitones)
    model.hearTarget()
    let heard = try pitch(of: try #require(practice.tones.first))
    #expect(abs(Cents.between(heard, and: try #require(model.phrases.first?.notes.first).hz)) < 1)
    #expect(abs(Cents.between(heard, and: 220 * Transposition.ratio(semitones: Double(semitones)))) < 3)
}

@MainActor
@Test func theToneNeedsNoPermissionAndNoSession() async throws {
    let practice = await Practice()
    defer { practice.remove() }
    practice.model.hearTarget()
    #expect(practice.tones.count == 1)
    #expect(practice.permissionRequests == 0)
    #expect(practice.engine == nil)
    #expect(practice.model.state == .idle)
}

@MainActor
@Test func theToneOfAPauseChangesNoScoreAndNoTake() async throws {
    var results: [PracticeResult] = []
    var voices: [Data] = []
    var timelines: [TakeTimeline] = []
    for hears in [false, true] {
        let practice = await Practice()
        defer { practice.remove() }
        let model = practice.model!
        await model.start()
        try practice.sing(blocks: 0..<10)
        model.pause()
        if hears {
            model.hearTarget()
            #expect(practice.tones.first?.isPlaying == true)
        }
        let output = try #require(practice.engine).render(frameCount: 4096).left
        #expect(output.suffix(1024).allSatisfy { $0 == 0 })
        try practice.sing(blocks: 10..<15)
        _ = try practice.tones.first?.render(frameCount: 22_050)
        model.resume()
        try practice.sing(blocks: 15..<25)
        model.stop()
        #expect(model.message == nil)
        results.append(try #require(model.result))
        voices.append(try practice.voice())
        timelines.append(try #require(model.lastTake).timeline)
    }
    #expect(results[0].samples.count > 100)
    #expect(results[0].samples == results[1].samples)
    #expect(results[0].scores == results[1].scores)
    #expect(voices[0].count > 100_000)
    #expect(voices[0] == voices[1])
    #expect(timelines[0] == timelines[1])
}

@MainActor
@Test func noToneStartsWhileTheSongPlaysAndTheSongStopsATone() async throws {
    let practice = await Practice()
    defer { practice.remove() }
    let model = practice.model!
    func expectSilence() throws {
        let tone = try #require(practice.tones.last)
        let output = try tone.render(frameCount: 8820).left
        #expect(output.suffix(4410).allSatisfy { $0 == 0 })
    }
    model.hearTarget()
    _ = try practice.tones[0].render(frameCount: 4410)
    await model.start()
    try expectSilence()
    model.hearTarget()
    try expectSilence()
    #expect(practice.tones.count == 1)

    model.pause()
    model.hearTarget()
    _ = try #require(practice.tones.last).render(frameCount: 4410)
    model.resume()
    #expect(model.state == .playing)
    try expectSilence()
    model.stop()
}

@MainActor
@Test func aSecondClickUsesTheSameOutputAndTheOutputClosesAfterTheTone() async throws {
    let practice = await Practice()
    defer { practice.remove() }
    let model = practice.model!
    model.hearTarget()
    let tone = try #require(practice.tones.first)
    _ = try tone.render(frameCount: 44_100)
    model.hearTarget()
    #expect(practice.tones.count == 1)
    let second = try tone.render(frameCount: 44_100).left
    #expect(second.suffix(4410).contains { $0 != 0 })
    #expect(tone.isOpen)
    _ = try tone.render(frameCount: 44_100)
    for _ in 0..<100 where tone.isOpen { try await Task.sleep(for: .milliseconds(20)) }
    #expect(!tone.isOpen)

    model.hearTarget()
    #expect(practice.tones.count == 2)
    #expect(practice.tones[1].isPlaying)
}

@MainActor
@Test func aDeviceChangeClosesTheToneAndTheNextOnePlays() async throws {
    let practice = await Practice()
    defer { practice.remove() }
    let model = practice.model!
    model.hearTarget()
    let tone = try #require(practice.tones.first)
    NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: tone.deviceChangeSender)
    model.hearTarget()
    #expect(!tone.isOpen)
    #expect(practice.tones.count == 2)
    #expect(practice.tones[1].isPlaying)
}

@MainActor
@Test func aToneThatDoesNotStartShowsAText() async throws {
    let practice = await Practice()
    defer { practice.remove() }
    practice.toneFails = true
    practice.model.hearTarget()
    #expect(practice.model.message?.hasPrefix("The tone did not play: ") == true)
    practice.toneFails = false
    practice.model.hearTarget()
    #expect(practice.model.message == nil)
}
