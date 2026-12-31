import Foundation
import Testing
import PitchAudio
import PitchCore

private let noNotes = Analysis(interval: 0.01, samples: [], notes: [])
private let rate = StereoAudio.sampleRate

private func engine(
    _ song: SongAudio,
    analysis: Analysis = noNotes,
    semitones: Int,
    microphone: SynthesizedMicrophone = SynthesizedMicrophone()
) throws -> PracticeEngine {
    let engine = try PracticeEngine(song: song, analysis: analysis, microphone: microphone, output: .offline)
    engine.settings = PracticeSettings(transposeSemitones: semitones)
    engine.monitoring.isOn = false
    return engine
}

/// The limit of the specification for the pitch of the transposed song.
private let pitchToleranceCents = 3.0
private let levelToleranceDB = 1.5
private let residualLimitDB = -18.0
private let timeToleranceSeconds = 0.005

@Test func knownToneMovesByTheSetIntervalInEachSongSignal() throws {
    let song = SongAudio(original: stereo(tone(440, seconds: 2)), accompaniment: stereo(tone(196, seconds: 2)))
    let accompanimentSteps = [-12, -7, -1, 1, 6, 12]
    var worstCents = 0.0
    var worstLevel = 0.0
    var worstResidual = -Double.infinity

    for semitones in Transposition.range where semitones != 0 {
        for (signal, hz) in [(SongSignal.original, 440.0), (.accompaniment, 196.0)] {
            if signal == .accompaniment, !accompanimentSteps.contains(semitones) { continue }
            let engine = try engine(song, semitones: semitones)
            engine.songSignal = signal
            try engine.start()
            let output = try engine.render(frameCount: 66_150)
            #expect(output.left == output.right)

            let expected = hz * Transposition.ratio(semitones: Double(semitones))
            let cents = centsFrom(expected, in: output.left[33_075..<55_125])
            #expect(cents.count > 40)
            let error = cents.map(abs).max() ?? .infinity
            #expect(error < pitchToleranceCents, "\(semitones) semitones on \(signal)")
            worstCents = max(worstCents, error)

            let level = 20 * log10(rms(output.left[22_050..<61_740]) / (0.5 / 2.0.squareRoot()))
            #expect(abs(level) < levelToleranceDB, "\(semitones) semitones on \(signal)")
            worstLevel = abs(level) > abs(worstLevel) ? level : worstLevel

            let residual = residualDB(of: output.left[44_100..<48_510], near: expected)
            #expect(residual < residualLimitDB, "\(semitones) semitones on \(signal)")
            worstResidual = max(worstResidual, residual)
        }
    }
    print("transposition: the largest pitch error is \(worstCents) cents and the largest level change is \(worstLevel) dB, and the largest part that is not the tone is \(worstResidual) dB")
}

@Test func targetsMoveByTheSameIntervalAsTheSong() throws {
    let voice = melody(seconds: 3, sampleRate: rate, amplitude: 0.4)
    let analysis = LeadNotes.analysis(of: voice, sampleRate: rate)
    let song = SongAudio(original: stereo(voice), accompaniment: stereo(voice))
    #expect(analysis.notes.count >= 3)

    for semitones in [-7] {
        let engine = try engine(song, analysis: analysis, semitones: semitones)
        #expect(engine.settings.transposeSemitones == semitones)
        #expect(engine.reference.notes.map(\.start) == analysis.notes.map(\.start))
        #expect(engine.reference.notes.map(\.end) == analysis.notes.map(\.end))
        for (moved, original) in zip(engine.reference.notes, analysis.notes) {
            #expect(abs(Cents.between(moved.hz, and: original.hz) - Double(semitones) * 100) < 1e-9)
        }

        try engine.start()
        let output = try engine.render(frameCount: 3 * 44_100)
        let heard = LeadNotes.analysis(of: output.left, sampleRate: rate)
        let reliable = engine.reference.notes.filter { !$0.uncertain }
        #expect(reliable.count >= 3)
        for target in reliable {
            let middle = (target.start + target.end) / 2
            let sounds = heard.samples.filter { abs($0.time - middle) < 0.1 }.compactMap(\.hz)
            let targets = engine.reference.samples.filter { abs($0.time - middle) < 0.1 }.compactMap(\.hz)
            #expect(sounds.count > 15)
            #expect(abs(Cents.between(median(sounds), and: median(targets))) < pitchToleranceCents)
        }
    }
}

@Test func transposedSongKeepsItsDurationAndItsSongTime() throws {
    let silence = [Float](repeating: 0, count: 44_100)
    let song = SongAudio(
        original: stereo(silence + tone(330, seconds: 3) + silence),
        accompaniment: stereo(silence + tone(330, seconds: 3) + silence)
    )
    var worst = 0.0

    for semitones in [-12, -5, -1, 2, 7, 12] {
        let engine = try engine(song, semitones: semitones)
        #expect(engine.duration == 5)
        try engine.start()

        var output: [Float] = []
        for block in 1...50 {
            output += try engine.render(frameCount: 4410).left
            #expect(abs(engine.songTime - Double(block) / 10) < 1e-9)
        }
        #expect(engine.state == .playing)
        output += try engine.render(frameCount: 44_100).left
        #expect(engine.songTime == 5)
        #expect(engine.state == .finished)

        let start = try #require(levelCrossing(in: output, rising: true))
        let end = try #require(levelCrossing(in: output, from: start + 4410, rising: false))
        let startError = Double(start) / rate - 1
        let endError = Double(end) / rate - 4
        #expect(abs(startError) < timeToleranceSeconds, "\(semitones) semitones")
        #expect(abs(endError) < timeToleranceSeconds, "\(semitones) semitones")
        #expect(abs(Double(end - start) / rate - 3) < timeToleranceSeconds, "\(semitones) semitones")
        worst = max(worst, abs(startError), abs(endError))
        print("transposition \(semitones): the tone starts \(startError * 1000) ms and ends \(endError * 1000) ms from its song time; the unit reports a latency of \(engine.delay.outputLatency * 1000) ms")
    }
    print("transposition: the largest time error of the song signal is \(worst * 1000) ms")
}

@Test func singerOfTheTransposedMelodyGetsTheScoresOfTheOriginalKey() throws {
    let voice = melody(seconds: 3, sampleRate: rate, amplitude: 0.4)
    let band = tone(110, seconds: 3, amplitude: 0.3)
    let song = SongAudio(original: stereo(zip(voice, band).map { $0 + $1 }), accompaniment: stereo(band))
    let analysis = LeadNotes.analysis(of: voice, sampleRate: rate)
    let reliable = analysis.notes.indices.filter { !analysis.notes[$0].uncertain }
    #expect(reliable.count == 3)

    func result(semitones: Int, sungAt: Int) throws -> PracticeResult {
        let microphone = SynthesizedMicrophone(sampleRate: 48_000)
        let engine = try engine(song, analysis: analysis, semitones: semitones, microphone: microphone)
        try engine.start()
        try practice(engine, microphone: microphone, voice: melody(seconds: 3, sampleRate: 48_000, cents: Double(sungAt) * 100 + 12), blocks: 32)
        #expect(engine.state == .finished)
        return engine.result
    }

    let original = try result(semitones: 0, sungAt: 0)
    for semitones in [-5] {
        let moved = try result(semitones: semitones, sungAt: semitones)
        #expect(moved.settings == PracticeSettings(transposeSemitones: semitones))
        #expect(moved.scores.count == original.scores.count)
        for index in reliable {
            let a = try #require(moved.scores[index])
            let b = try #require(original.scores[index])
            #expect(abs(try #require(a.medianSignedCents) - (try #require(b.medianSignedCents))) < 1)
            #expect(abs(try #require(a.meanAbsCents) - (try #require(b.meanAbsCents))) < 1)
            #expect(abs(try #require(a.percentInTolerance) - (try #require(b.percentInTolerance))) < 2)
            #expect(abs(try #require(a.medianSignedCents) - 12) < 2)
        }

        let wrongKey = try result(semitones: semitones, sungAt: 0)
        for index in reliable {
            #expect(try #require(wrongKey.scores[index]).percentInTolerance == 0)
        }
    }
}

@Test func microphoneDoesNotPassTheTransposition() throws {
    let song = SongAudio(original: stereo(tone(440, seconds: 1)), accompaniment: stereo(tone(440, seconds: 1)))
    let voice = tone(330, seconds: 1, amplitude: 0.25)

    func output(monitoring: Bool) throws -> [Float] {
        let engine = try engine(song, semitones: -4, microphone: SynthesizedMicrophone(samples: voice, sampleRate: rate))
        engine.monitoring = Monitoring(isOn: monitoring, level: 1)
        try engine.start()
        return try engine.render(frameCount: 22_050).left
    }

    let songOnly = try output(monitoring: false)
    let withVoice = try output(monitoring: true)
    let difference = zip(withVoice, songOnly).map { $0 - $1 }
    #expect(zip(difference, voice).allSatisfy { abs($0 - $1) < 1e-3 })
    #expect(centsFrom(440 * Transposition.ratio(semitones: -4), in: songOnly[4410...]).allSatisfy { abs($0) < pitchToleranceCents })
}

@Test func transpositionIsFixedAtTheStart() throws {
    let song = SongAudio(original: stereo(tone(440, seconds: 1)), accompaniment: stereo(tone(440, seconds: 1)))
    let engine = try engine(song, semitones: 3)
    try engine.start()
    engine.settings = PracticeSettings(transposeSemitones: -3)
    #expect(engine.settings.transposeSemitones == 3)
    _ = try engine.render(frameCount: 4410)
    engine.stop()
    #expect(engine.result.settings.transposeSemitones == 3)
}

@Test func pauseOfATransposedSongLosesNoSoundAndKeepsTheSongTime() throws {
    let song = SongAudio(original: stereo(tone(330, seconds: 3)), accompaniment: stereo(tone(330, seconds: 3)))
    let engine = try engine(song, semitones: -3)
    try engine.start()

    var output = try engine.render(frameCount: 44_100).left
    #expect(engine.songTime == 1)
    engine.pause()
    let paused = try engine.render(frameCount: 22_050).left
    output += paused
    let held = engine.songTime
    #expect(held >= 1 && held < 1.15, "the unit sounds the frames that it took before the pause")
    #expect(rms(paused[8820...]) < 1e-3)
    #expect(engine.state == .paused)

    engine.resume()
    var endOfSongTime: Int?
    for _ in 0..<300 {
        output += try engine.render(frameCount: 441).left
        if endOfSongTime == nil, engine.songTime >= 3 { endOfSongTime = output.count }
    }
    let endOfSound = try #require(output.lastIndex { abs($0) > 0.25 })
    #expect(abs(Double(endOfSound - (try #require(endOfSongTime))) / rate) < 0.01 + timeToleranceSeconds)

    let loud = stride(from: 0, to: output.count - 441, by: 441).filter { rms(output[$0..<($0 + 441)]) > 0.17 }.count
    #expect(abs(Double(loud) / 100 - 3) < 0.03)
}
