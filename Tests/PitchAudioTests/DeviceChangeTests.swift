import AVFoundation
import Foundation
import Synchronization
import Testing
import PitchAudio
import PitchCore

private func postDeviceChange(from sender: AnyObject) {
    NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: sender)
}

@Test func deviceChangeEndsThePracticeSessionAndKeepsItsResult() throws {
    let voice = tone(220, seconds: 2)
    let song = SongAudio(original: stereo(voice), accompaniment: stereo(voice))
    let analysis = LeadNotes.analysis(of: voice, sampleRate: StereoAudio.sampleRate)
    let microphone = SynthesizedMicrophone()
    let engine = try PracticeEngine(song: song, analysis: analysis, microphone: microphone, output: .offline)
    let other = try PracticeEngine(song: song, analysis: analysis, microphone: SynthesizedMicrophone(), output: .offline)
    try engine.start()
    try other.start()
    try practice(engine, microphone: microphone, voice: tone(220, seconds: 1, sampleRate: 48_000), blocks: 8)
    #expect(engine.state == .playing)
    #expect(!engine.endedByDeviceChange)

    postDeviceChange(from: engine.deviceChangeSender)
    #expect(engine.state == .finished)
    #expect(engine.endedByDeviceChange)
    #expect(other.state == .playing)
    #expect(!other.endedByDeviceChange)
    let time = engine.songTime
    _ = try engine.render(frameCount: 4410)
    #expect(engine.songTime == time)

    #expect(microphone.isCapturing)
    engine.stop()
    other.stop()
    #expect(!microphone.isCapturing)
    #expect(!other.endedByDeviceChange)
    #expect(engine.result.samples.count > 40)
    #expect(try #require(engine.result.scores.first??.percentInTolerance) > 20)
}

@Test func deviceChangeBeforeTheStartAndAfterTheStopChangesNothing() throws {
    let voice = tone(220, seconds: 1)
    let song = SongAudio(original: stereo(voice), accompaniment: stereo(voice))
    let analysis = Analysis(interval: 0.01, samples: [], notes: [])
    let engine = try PracticeEngine(song: song, analysis: analysis, microphone: SynthesizedMicrophone(), output: .offline)
    postDeviceChange(from: engine.deviceChangeSender)
    #expect(engine.state == .idle)
    try engine.start()
    #expect(engine.state == .playing)
    engine.stop()
    postDeviceChange(from: engine.deviceChangeSender)
    #expect(!engine.endedByDeviceChange)
}

@Test func deviceChangeEndsThePlaybackOfATake() throws {
    let voice = stereo(tone(220, seconds: 1))
    let player = try TakePlayer(accompaniment: voice, voice: voice, take: TakeInfo(id: "a", date: Date()), output: .offline)
    postDeviceChange(from: player.deviceChangeSender)
    #expect(!player.endedByDeviceChange)

    try player.start()
    _ = try player.render(frameCount: 4410)
    #expect(player.isPlaying)
    postDeviceChange(from: player.deviceChangeSender)
    #expect(!player.isPlaying)
    #expect(player.endedByDeviceChange)
    player.stop()
}

@Test func deviceChangeIsReportedByTheLivePitchSourceUntilItsStop() throws {
    let microphone = SynthesizedMicrophone()
    let source = LivePitchSource(microphone: microphone, output: .offline)
    let changes = Atomic<Int>(0)
    try source.start({ _ in }, deviceChanged: { changes.add(1, ordering: .sequentiallyConsistent) })
    #expect(changes.load(ordering: .sequentiallyConsistent) == 0)

    postDeviceChange(from: source.deviceChangeSender)
    #expect(changes.load(ordering: .sequentiallyConsistent) == 1)
    source.stop()
    #expect(!microphone.isCapturing)
    postDeviceChange(from: source.deviceChangeSender)
    #expect(changes.load(ordering: .sequentiallyConsistent) == 1)
}
