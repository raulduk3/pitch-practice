import AVFoundation
import Foundation
import Testing
import PitchAudio
import PitchCore

private let noNotes = Analysis(interval: 0.01, samples: [], notes: [])
private let rate = StereoAudio.sampleRate

private func maxDifference(_ a: some Collection<Float>, _ b: some Collection<Float>) -> Float {
    zip(a, b).map { abs($0 - $1) }.max() ?? 0
}

private func twoToneSong(seconds: Double = 2) -> (song: SongAudio, vocals: [Float], accompaniment: [Float]) {
    let vocals = tone(440, seconds: seconds, amplitude: 0.4)
    let accompaniment = tone(660, seconds: seconds, amplitude: 0.4)
    return (SongAudio(vocals: stereo(vocals), accompaniment: stereo(accompaniment)), vocals, accompaniment)
}

/// The largest change from one sample to the next one.
private func largestStep(_ samples: [Float]) -> Float {
    maxDifference(samples.dropFirst(), samples.dropLast())
}

/// A voiced melody of 6 s as the original voice, with a low tone as the accompaniment.
private func melodySong() -> (song: SongAudio, analysis: Analysis) {
    let voice = melody(seconds: 6, sampleRate: rate, amplitude: 0.4)
    let band = tone(110, seconds: 6, amplitude: 0.3)
    let song = SongAudio(vocals: stereo(voice), accompaniment: stereo(band))
    return (song, LeadNotes.analysis(of: voice, sampleRate: rate))
}

@Test func songStartsWithTheMusicAtFullVolumeAndNoSignalOfTheVocalTrack() throws {
    let (song, _, accompaniment) = twoToneSong()
    let engine = try PracticeEngine(song: song, analysis: noNotes, microphone: SynthesizedMicrophone(), output: .offline)
    #expect(engine.originalVoice == VoiceLevel(isOn: false, level: 1))
    #expect(engine.musicLevel == 1)
    try engine.start()
    #expect(try engine.render(frameCount: 44_100).left == Array(accompaniment[..<44_100]))
}

@Test func originalVoiceThatIsOffIsNotInTheOutput() throws {
    let (song, _, _) = twoToneSong()
    for settings in [PracticeSettings(), PracticeSettings(transposeSemitones: -3, tempoPercent: 70)] {
        let engine = try PracticeEngine(song: song, analysis: noNotes, microphone: SynthesizedMicrophone(), output: .offline)
        engine.settings = settings
        engine.originalVoice = VoiceLevel(isOn: true, level: 0.8)
        engine.musicLevel = 0
        try engine.start()
        #expect(rms(try engine.render(frameCount: 22_050).left[8820...]) > 0.1)

        engine.originalVoice.isOn = false
        // The time-pitch unit sounds the frames that it took before the change.
        _ = try engine.render(frameCount: 17_640)
        #expect(try engine.render(frameCount: 22_050).left.allSatisfy { abs($0) < 1e-6 })
    }
}

@Test func bothTracksAtFullVolumeGiveTheirSum() throws {
    let (song, vocals, accompaniment) = twoToneSong()
    let engine = try PracticeEngine(song: song, analysis: noNotes, microphone: SynthesizedMicrophone(), output: .offline)
    engine.originalVoice = VoiceLevel(isOn: true, level: 1)
    try engine.start()
    let output = try engine.render(frameCount: 44_100)
    #expect(maxDifference(output.left, zip(vocals, accompaniment).map { $0 + $1 }) < 1e-6)
    #expect(output.left == output.right)
}

@Test func levelOutsideTheRangeIsLimited() throws {
    let (song, _, accompaniment) = twoToneSong()
    let engine = try PracticeEngine(song: song, analysis: noNotes, microphone: SynthesizedMicrophone(), output: .offline)
    engine.originalVoice = VoiceLevel(isOn: true, level: -1)
    engine.musicLevel = 3
    try engine.start()
    #expect(try engine.render(frameCount: 4410).left == Array(accompaniment[..<4410]))
}

@Test func changeOfALevelInTheMiddleOfANoteDoesNotInterruptPlayback() throws {
    let (song, vocals, accompaniment) = twoToneSong()
    let engine = try PracticeEngine(song: song, analysis: noNotes, microphone: SynthesizedMicrophone(), output: .offline)
    try engine.start()

    var output: [Float] = []
    var expected: [Float] = []
    var gains: (voice: Float, music: Float) = (0, 1)
    func play(voice: Float, music: Float) throws {
        let start = output.count
        let frames = 10_000
        output += try engine.render(frameCount: frames).left
        for index in 0..<frames {
            // A gain moves by its full range in 10 ms.
            gains.voice += min(max(voice - gains.voice, -1 / 441), 1 / 441)
            gains.music += min(max(music - gains.music, -1 / 441), 1 / 441)
            expected.append(vocals[start + index] * gains.voice + accompaniment[start + index] * gains.music)
        }
        #expect(abs(engine.songTime - Double(output.count) / rate) < 1e-9)
        #expect(engine.state == .playing)
    }

    try play(voice: 0, music: 1)
    engine.originalVoice.isOn = true
    try play(voice: 1, music: 1)
    engine.originalVoice.level = 0.6
    try play(voice: 0.6, music: 1)
    engine.musicLevel = 0.3
    try play(voice: 0.6, music: 0.3)
    engine.originalVoice.isOn = false
    try play(voice: 0, music: 0.3)
    #expect(maxDifference(output, expected) < 1e-4)
}

@Test func changeOfTheMicrophoneLevelMakesNoClick() throws {
    let silence = stereo([Float](repeating: 0, count: 88_200))
    let voice = tone(330, seconds: 2, amplitude: 0.5)
    let engine = try PracticeEngine(
        song: SongAudio(vocals: silence, accompaniment: silence), analysis: noNotes,
        microphone: SynthesizedMicrophone(samples: voice, sampleRate: rate), output: .offline
    )
    engine.monitoring = VoiceLevel(isOn: true, level: 1)
    try engine.start()

    // The voice is at a peak at the end of each part, so a step of the gain is a step of the signal.
    let part = Int((rate / 330 * 40.25).rounded())
    var output = try engine.render(frameCount: part).left
    engine.monitoring.isOn = false
    output += try engine.render(frameCount: 4 * part).left
    #expect(output.suffix(part).allSatisfy { abs($0) < 1e-6 })
    engine.monitoring.isOn = true
    output += try engine.render(frameCount: 4 * part).left
    engine.monitoring.level = 0.2
    output += try engine.render(frameCount: 4 * part).left
    #expect(maxDifference(output.suffix(part), voice[(12 * part)..<(13 * part)].map { $0 * 0.2 }) < 1e-3)
    #expect(largestStep(output) < 1.2 * largestStep(voice))
}

@Test func pauseHoldsTheSongTimeAndSeekMovesIt() throws {
    let (song, _, accompaniment) = twoToneSong()
    let engine = try PracticeEngine(song: song, analysis: noNotes, microphone: SynthesizedMicrophone(), output: .offline)
    try engine.start()
    _ = try engine.render(frameCount: 4410)

    engine.pause()
    #expect(engine.state == .paused)
    let silence = try engine.render(frameCount: 4410)
    #expect(silence.left.allSatisfy { $0 == 0 })
    #expect(engine.songTime == 0.1)

    engine.resume()
    let resumed = try engine.render(frameCount: 4410)
    #expect(maxDifference(resumed.left, accompaniment[4410..<8820]) < 1e-4)

    engine.seek(to: 1.5)
    #expect(engine.songTime == 1.5)
    let moved = try engine.render(frameCount: 4410)
    #expect(maxDifference(moved.left, accompaniment[66_150..<70_560]) < 1e-4)
    #expect(abs(engine.songTime - 1.6) < 1e-9)
}

@Test func microphoneGoesToTheOutputOnItsOwnRoute() throws {
    let (song, vocals, accompaniment) = twoToneSong(seconds: 1)
    let voice = tone(330, seconds: 1, amplitude: 0.25)

    func output(_ monitoring: VoiceLevel, _ track: String) throws -> [Float] {
        let microphone = SynthesizedMicrophone(samples: voice, sampleRate: rate)
        let engine = try PracticeEngine(song: song, analysis: noNotes, microphone: microphone, output: .offline)
        engine.monitoring = monitoring
        playOnly(track, in: engine)
        try engine.start()
        return try engine.render(frameCount: 22_050).left
    }

    #expect(maxDifference(try output(VoiceLevel(isOn: false, level: 1), "vocals"), vocals) < 1e-4)

    let full = try output(VoiceLevel(isOn: true, level: 1), "vocals")
    #expect(maxDifference(zip(full, vocals).map { $0 - $1 }, voice) < 1e-3)

    let half = try output(VoiceLevel(isOn: true, level: 0.5), "accompaniment")
    #expect(maxDifference(zip(half, accompaniment).map { $0 - $1 }, voice.map { $0 / 2 }) < 1e-3)
}

@Test func monitoringLevelChangesDuringPlayback() throws {
    let (song, _, accompaniment) = twoToneSong(seconds: 1)
    let voice = tone(330, seconds: 1, amplitude: 0.25)
    let engine = try PracticeEngine(
        song: song, analysis: noNotes, microphone: SynthesizedMicrophone(samples: voice, sampleRate: rate), output: .offline
    )
    #expect(engine.monitoring == VoiceLevel(isOn: true, level: 0.5))
    try engine.start()
    _ = try engine.render(frameCount: 8820)
    engine.monitoring.isOn = false
    _ = try engine.render(frameCount: 8820)
    let off = try engine.render(frameCount: 4410)
    #expect(maxDifference(off.left, accompaniment[17_640..<22_050]) < 1e-3)
}

@Test func identicalMicrophoneInputGivesIdenticalScoresAtEachSetting() throws {
    let (song, analysis) = melodySong()
    let voice = melody(seconds: 6, sampleRate: 48_000, cents: 12)

    func result(before: (PracticeEngine, Int) -> Void) throws -> PracticeResult {
        let microphone = SynthesizedMicrophone(sampleRate: 48_000)
        let engine = try PracticeEngine(song: song, analysis: analysis, microphone: microphone, output: .offline)
        before(engine, -1)
        try engine.start()
        try practice(engine, microphone: microphone, voice: voice, blocks: 62) { before(engine, $0) }
        #expect(engine.state == .finished)
        return engine.result
    }

    let standard = try result { _, _ in }
    let others: [(PracticeEngine, Int) -> Void] = [
        { engine, _ in engine.originalVoice.isOn = true },
        { engine, _ in playOnly("vocals", in: engine) },
        { engine, _ in
            engine.musicLevel = 0
            engine.monitoring = VoiceLevel(isOn: false, level: 1)
        },
        { engine, block in
            engine.originalVoice.isOn = (block / 7).isMultiple(of: 2)
            engine.musicLevel = Double(max(block, 0) % 11) / 10
            engine.monitoring.level = Double(max(block, 0) % 5) / 4
        },
    ]
    for other in others {
        let result = try result(before: other)
        #expect(result.scores == standard.scores)
        #expect(result.samples == standard.samples)
    }

    let reliable = analysis.notes.indices.filter { !analysis.notes[$0].uncertain }
    #expect(reliable.count == 6)
    #expect(standard.scores.count == analysis.notes.count)
    for index in reliable {
        let score = try #require(standard.scores[index])
        #expect(abs(try #require(score.medianSignedCents) - 12) < 2)
        #expect(try #require(score.percentInTolerance) > 90)
    }
}

@Test func injectedDelayStaysAlignedAtBothEndsOfTheSong() throws {
    let (song, analysis) = melodySong()
    let delay = 0.15
    let voice = [Float](repeating: 0, count: Int(delay * 48_000)) + melody(seconds: 6, sampleRate: 48_000)

    func ends(latency: Double, offset: Double) throws -> (delay: DeviceDelay, start: [Double], end: [Double]) {
        let microphone = SynthesizedMicrophone(sampleRate: 48_000, latency: latency)
        let engine = try PracticeEngine(song: song, analysis: analysis, microphone: microphone, output: .offline)
        engine.delayOffset = offset
        try engine.start()
        try practice(engine, microphone: microphone, voice: voice, blocks: 64)
        let samples = engine.result.samples
        return (
            engine.delay,
            samples.filter { $0.time < 0.9 }.compactMap(\.cents).map(abs),
            samples.filter { $0.time > 5 && $0.time < 5.9 }.compactMap(\.cents).map(abs)
        )
    }

    for (latency, offset) in [(delay, 0.0), (0.1, 0.05)] {
        let compensated = try ends(latency: latency, offset: offset)
        #expect(compensated.delay == DeviceDelay(inputLatency: latency, outputLatency: 0, offset: offset))
        for cents in [compensated.start, compensated.end] {
            #expect(cents.count > 70)
            #expect(median(cents) < 2)
            #expect(Double(cents.filter { $0 < 5 }.count) / Double(cents.count) > 0.9)
        }
    }

    // The pitch of the melody moves 300 cents in each second, so 0.15 s of delay reads 45 cents.
    let uncompensated = try ends(latency: 0, offset: 0)
    #expect(abs(median(uncompensated.start) - 45) < 6)
    #expect(abs(median(uncompensated.end) - 45) < 6)
}

@Test func lastNoteGetsItsFullScoreWhenTheVoiceArrivesAfterTheEnd() throws {
    let (song, analysis) = melodySong()
    let delay = 0.2
    let voice = [Float](repeating: 0, count: Int(delay * 48_000)) + melody(seconds: 6, sampleRate: 48_000)
    let microphone = SynthesizedMicrophone(sampleRate: 48_000, latency: delay)
    let engine = try PracticeEngine(song: song, analysis: analysis, microphone: microphone, output: .offline)
    try engine.start()

    try practice(engine, microphone: microphone, voice: voice, blocks: 60)
    #expect(engine.songTime == 6)
    #expect(engine.state == .playing)
    try practice(engine, microphone: SynthesizedMicrophone(), voice: [], blocks: 5)
    #expect(engine.state == .playing)
    try practice(engine, microphone: SynthesizedMicrophone(), voice: [], blocks: 3)
    #expect(engine.state == .finished, "with no microphone signal, the clock ends the session")
}

@Test func timeToTheFirstPitchResultIsBelowTheLimit() throws {
    let signalLimit = 0.1
    let (song, analysis) = melodySong()
    let voice = melody(seconds: 1, sampleRate: 48_000)

    for pieceFrames in [512, 4800] {
        let microphone = SynthesizedMicrophone(sampleRate: 48_000)
        let engine = try PracticeEngine(song: song, analysis: analysis, microphone: microphone, output: .offline)
        try engine.start()
        _ = try engine.render(frameCount: 4410)

        var sent = 0
        let clock = ContinuousClock()
        let work = clock.measure {
            while engine.snapshot.sampleCount == 0, sent + pieceFrames <= voice.count {
                microphone.send(MicrophoneBuffer(
                    samples: Array(voice[sent..<(sent + pieceFrames)]), sampleRate: 48_000, time: Double(sent) / 48_000
                ))
                sent += pieceFrames
            }
        }
        let signalSeconds = Double(sent) / 48_000
        let workSeconds = Double(work.components.attoseconds) / 1e18 + Double(work.components.seconds)
        print("time to the first pitch result with pieces of \(pieceFrames) frames: signal \(signalSeconds) s, work \(workSeconds) s")
        #expect(engine.snapshot.sampleCount > 0)
        #expect(engine.snapshot.latest?.hz != nil)
        #expect(signalSeconds <= signalLimit)
    }
}

@Test func microphoneOpensAtTheStartAndClosesAtTheStop() throws {
    let (song, analysis) = melodySong()
    let microphone = SynthesizedMicrophone(sampleRate: 48_000)
    let heard = Heard()
    let engine = try PracticeEngine(song: song, analysis: analysis, microphone: microphone, output: .offline) {
        heard.add($0)
    }
    #expect(microphone.attachCount == 0)
    #expect(!microphone.isCapturing)
    #expect(engine.state == .idle)
    #expect(engine.duration == 6)

    try engine.start()
    #expect(microphone.attachCount == 1)
    #expect(microphone.isCapturing)

    let voice = melody(seconds: 1, sampleRate: 48_000)
    try practice(engine, microphone: microphone, voice: voice, blocks: 10)
    let count = engine.snapshot.sampleCount
    #expect(count > 80)
    #expect(engine.samples(from: count - 5).count == 5)
    #expect(heard.samples == voice)

    engine.stop()
    #expect(engine.state == .finished)
    #expect(!microphone.isCapturing)
    #expect(engine.result.samples.count == count)
    #expect(engine.result.scores.count == analysis.notes.count)
    let reliable = analysis.notes.indices.filter { !analysis.notes[$0].uncertain }
    #expect(engine.result.scores[reliable[0]]?.percentInTolerance ?? 0 > 90)
    #expect(engine.result.scores[reliable[3]]?.percentInTolerance == 0)
}

@Test func microphoneBufferIsTheMeanOfTheChannels() throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4))
    buffer.frameLength = 4
    let data = try #require(buffer.floatChannelData)
    for frame in 0..<4 {
        data[0][frame] = 1
        data[1][frame] = Float(frame) / 2
    }
    let piece = try #require(MicrophoneBuffer(buffer, time: 3))
    #expect(piece == MicrophoneBuffer(samples: [0.5, 0.75, 1, 1.25], sampleRate: 48_000, time: 3))

    buffer.frameLength = 0
    #expect(MicrophoneBuffer(buffer, time: 3) == nil)
}

private final class Heard: @unchecked Sendable {
    private let lock = NSLock()
    private var buffers: [MicrophoneBuffer] = []

    func add(_ buffer: MicrophoneBuffer) {
        lock.withLock { buffers.append(buffer) }
    }

    var samples: [Float] { lock.withLock { buffers.flatMap(\.samples) } }
}
