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

private func twoToneSong(seconds: Double = 2) -> (song: SongAudio, original: [Float], accompaniment: [Float]) {
    let original = tone(440, seconds: seconds)
    let accompaniment = tone(660, seconds: seconds)
    return (SongAudio(original: stereo(original), accompaniment: stereo(accompaniment)), original, accompaniment)
}

/// A voiced melody of 6 s as the original voice, with a low tone as the accompaniment.
private func melodySong() -> (song: SongAudio, analysis: Analysis) {
    let voice = melody(seconds: 6, sampleRate: rate, amplitude: 0.4)
    let band = tone(110, seconds: 6, amplitude: 0.3)
    let song = SongAudio(original: stereo(zip(voice, band).map { $0 + $1 }), accompaniment: stereo(band))
    return (song, LeadNotes.analysis(of: voice, sampleRate: rate))
}

@Test func switchToAccompanimentInTheMiddleOfANoteDoesNotInterruptPlayback() throws {
    let (song, original, accompaniment) = twoToneSong()
    let engine = try PracticeEngine(song: song, analysis: noNotes, microphone: SynthesizedMicrophone(), output: .offline)
    try engine.start()

    let switchFrame = 30_000
    let before = try engine.render(frameCount: switchFrame)
    #expect(engine.songTime == Double(switchFrame) / rate)
    engine.songSignal = .accompaniment
    let after = try engine.render(frameCount: 30_000)
    #expect(engine.songTime == 60_000 / rate)
    #expect(engine.state == .playing)

    let output = before.left + after.left
    #expect(before.right + after.right == output)
    #expect(maxDifference(output[..<switchFrame], original[..<switchFrame]) < 1e-4)

    let fade = 441
    let expectedFade = (0..<fade).map { index -> Float in
        let frame = switchFrame + index
        return original[frame] + (accompaniment[frame] - original[frame]) * Float(index + 1) / Float(fade)
    }
    #expect(maxDifference(output[switchFrame..<(switchFrame + fade)], expectedFade) < 1e-4)
    #expect(maxDifference(output[(switchFrame + fade)...], accompaniment[(switchFrame + fade)..<60_000]) < 1e-4)

    var quiet = 0
    var longestQuiet = 0
    for sample in output {
        quiet = abs(sample) < 0.02 ? quiet + 1 : 0
        longestQuiet = max(longestQuiet, quiet)
    }
    #expect(longestQuiet < 44, "no gap of 1 ms or more")
}

@Test func signalThatIsSetBeforeTheStartPlaysFromTheFirstFrame() throws {
    let (song, _, accompaniment) = twoToneSong()
    let engine = try PracticeEngine(song: song, analysis: noNotes, microphone: SynthesizedMicrophone(), output: .offline)
    engine.songSignal = .accompaniment
    try engine.start()
    let output = try engine.render(frameCount: 4410)
    #expect(maxDifference(output.left, accompaniment[..<4410]) < 1e-4)
}

@Test func pauseHoldsTheSongTimeAndSeekMovesIt() throws {
    let (song, original, _) = twoToneSong()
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
    #expect(maxDifference(resumed.left, original[4410..<8820]) < 1e-4)

    engine.seek(to: 1.5)
    #expect(engine.songTime == 1.5)
    let moved = try engine.render(frameCount: 4410)
    #expect(maxDifference(moved.left, original[66_150..<70_560]) < 1e-4)
    #expect(abs(engine.songTime - 1.6) < 1e-9)
}

@Test func microphoneGoesToTheOutputOnItsOwnRoute() throws {
    let (song, original, accompaniment) = twoToneSong(seconds: 1)
    let voice = tone(330, seconds: 1, amplitude: 0.25)

    func output(_ monitoring: Monitoring, _ signal: SongSignal) throws -> [Float] {
        let microphone = SynthesizedMicrophone(samples: voice, sampleRate: rate)
        let engine = try PracticeEngine(song: song, analysis: noNotes, microphone: microphone, output: .offline)
        engine.monitoring = monitoring
        engine.songSignal = signal
        try engine.start()
        return try engine.render(frameCount: 22_050).left
    }

    #expect(maxDifference(try output(Monitoring(isOn: false, level: 1), .original), original) < 1e-4)

    let full = try output(Monitoring(isOn: true, level: 1), .original)
    #expect(maxDifference(zip(full, original).map { $0 - $1 }, voice) < 1e-3)

    let half = try output(Monitoring(isOn: true, level: 0.5), .accompaniment)
    #expect(maxDifference(zip(half, accompaniment).map { $0 - $1 }, voice.map { $0 / 2 }) < 1e-3)
}

@Test func monitoringLevelChangesDuringPlayback() throws {
    let (song, original, _) = twoToneSong(seconds: 1)
    let voice = tone(330, seconds: 1, amplitude: 0.25)
    let engine = try PracticeEngine(
        song: song, analysis: noNotes, microphone: SynthesizedMicrophone(samples: voice, sampleRate: rate), output: .offline
    )
    #expect(engine.monitoring == Monitoring(isOn: true, level: 0.5))
    try engine.start()
    _ = try engine.render(frameCount: 8820)
    engine.monitoring.isOn = false
    _ = try engine.render(frameCount: 8820)
    let off = try engine.render(frameCount: 4410)
    #expect(maxDifference(off.left, original[17_640..<22_050]) < 1e-3)
}

@Test func identicalMicrophoneInputGivesIdenticalScoresInBothModes() throws {
    let (song, analysis) = melodySong()
    let voice = melody(seconds: 6, sampleRate: 48_000, cents: 12)

    func result(start: SongSignal, switchAt: Int? = nil) throws -> PracticeResult {
        let microphone = SynthesizedMicrophone(sampleRate: 48_000)
        let engine = try PracticeEngine(song: song, analysis: analysis, microphone: microphone, output: .offline)
        engine.songSignal = start
        try engine.start()
        try practice(engine, microphone: microphone, voice: voice, blocks: 62) { block in
            if block == switchAt { engine.songSignal = .accompaniment }
        }
        #expect(engine.state == .finished)
        return engine.result
    }

    let original = try result(start: .original)
    let accompaniment = try result(start: .accompaniment)
    let switched = try result(start: .original, switchAt: 23)

    #expect(original.scores == accompaniment.scores)
    #expect(original.scores == switched.scores)
    #expect(original.samples == accompaniment.samples)
    #expect(original.samples == switched.samples)

    let reliable = analysis.notes.indices.filter { !analysis.notes[$0].uncertain }
    #expect(reliable.count == 6)
    #expect(original.scores.count == analysis.notes.count)
    for index in reliable {
        let score = try #require(original.scores[index])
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
    let limit = 0.15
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
        #expect(signalSeconds + workSeconds <= limit)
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
