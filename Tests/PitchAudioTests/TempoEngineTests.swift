import Foundation
import Testing
import PitchAudio
import PitchCore

private let noNotes = Analysis(interval: 0.01, samples: [], notes: [])
private let sampleRate = StereoAudio.sampleRate

private func engine(
    _ song: SongAudio,
    analysis: Analysis = noNotes,
    tempo: Int,
    semitones: Int = 0,
    microphone: SynthesizedMicrophone = SynthesizedMicrophone()
) throws -> PracticeEngine {
    let engine = try PracticeEngine(song: song, analysis: analysis, microphone: microphone, output: .offline)
    engine.settings = PracticeSettings(transposeSemitones: semitones, tempoPercent: tempo)
    engine.monitoring.isOn = false
    return engine
}

private let pitchToleranceCents = 3.0
private let levelToleranceDB = 1.5
private let timeToleranceSeconds = 0.005

@Test func rateOfTheUnitIsTheStepNearestToTheTempo() throws {
    let song = SongAudio(vocals: stereo(tone(440, seconds: 1)), accompaniment: stereo(tone(440, seconds: 1)))
    for tempo in stride(from: Tempo.range.lowerBound, through: Tempo.range.upperBound, by: Tempo.step) {
        let engine = try engine(song, tempo: tempo)
        let rate = engine.playbackRate
        #expect(abs(rate - Tempo.rate(percent: tempo)) <= 1.0 / 1024)
        #expect((rate * 512).rounded() == rate * 512)
    }
    #expect(try engine(song, tempo: 100).playbackRate == 1)
    #expect(try engine(song, tempo: 50).playbackRate == 0.5)
    #expect(try engine(song, tempo: 60).playbackRate == 307.0 / 512)
}

@Test func knownToneKeepsItsPitchAtALowerTempo() throws {
    let song = SongAudio(vocals: stereo(tone(440, seconds: 2)), accompaniment: stereo(tone(196, seconds: 2)))
    var worstCents = 0.0
    var worstLevel = 0.0

    for (tempo, semitones) in [(50, 0), (60, 0), (95, 0), (65, 3), (80, -12)] {
        for (signal, hz) in [("vocals", 440.0), ("accompaniment", 196.0)] {
            if signal == "accompaniment", tempo != 60 { continue }
            let engine = try engine(song, tempo: tempo, semitones: semitones)
            playOnly(signal, in: engine)
            try engine.start()
            let output = try engine.render(frameCount: Int(88_200 / engine.playbackRate)).left
            let steady = output[22_050..<(output.count - 22_050)]

            let cents = centsFrom(hz * Transposition.ratio(semitones: Double(semitones)), in: steady.suffix(22_050))
            #expect(cents.count > 40)
            let error = cents.map(abs).max() ?? .infinity
            #expect(error < pitchToleranceCents, "\(tempo) % and \(semitones) semitones on \(signal)")
            worstCents = max(worstCents, error)

            let level = 20 * log10(rms(steady) / (0.5 / 2.0.squareRoot()))
            #expect(abs(level) < levelToleranceDB, "\(tempo) % and \(semitones) semitones on \(signal)")
            worstLevel = abs(level) > abs(worstLevel) ? level : worstLevel
        }
    }
    print("tempo: the largest pitch error is \(worstCents) cents and the largest level change is \(worstLevel) dB")
}

@Test func renderedDurationIsTheSongDurationDividedByTheRate() throws {
    let silence = [Float](repeating: 0, count: 44_100)
    let signal = stereo(silence + tone(330, seconds: 3) + silence)
    let song = SongAudio(vocals: signal, accompaniment: signal)

    for (tempo, semitones) in [(50, 0), (60, 0), (85, 0), (70, -4)] {
        let engine = try engine(song, tempo: tempo, semitones: semitones)
        let rate = engine.playbackRate
        try engine.start()

        let songFrames = 5 * 44_100
        let output = try engine.render(frameCount: Int((Double(songFrames) / rate).rounded(.down))).left
        #expect(abs(engine.songTime - 5) < 1e-4)
        #expect(engine.state == .playing)

        let start = try #require(levelCrossing(in: output, rising: true))
        let end = try #require(levelCrossing(in: output, from: start + 4410, rising: false))
        let startError = Double(start) / sampleRate - 1 / rate
        let endError = Double(end) / sampleRate - 4 / rate
        #expect(abs(startError) < timeToleranceSeconds, "\(tempo) %")
        #expect(abs(endError) < timeToleranceSeconds, "\(tempo) %")
        print("tempo \(tempo) % with \(semitones) semitones: rate \(rate), the tone starts \(startError * 1000) ms and ends \(endError * 1000) ms from its time")

        let tail = try engine.render(frameCount: 44_100).left
        #expect(rms(tail[8820...]) < 1e-3)
        #expect(engine.songTime == 5)
        #expect(engine.state == .finished)
    }
}

@Test(arguments: [50, 60])
func soundOfTwoTonesStartsEarlyInItsLimitAndEndsOnTimeAtALowerTempo(tempo: Int) throws {
    let starts = (0..<12).map { 1 + Double($0) * 1.1137 }
    let seconds = 0.6
    let chord = zip(tone(330, seconds: seconds, amplitude: 0.25), tone(550, seconds: seconds, amplitude: 0.25)).map { $0 + $1 }
    var signal = [Float](repeating: 0, count: 15 * 44_100)
    for start in starts {
        let first = Int((start * sampleRate).rounded())
        signal.replaceSubrange(first..<(first + chord.count), with: chord)
    }
    let song = SongAudio(vocals: stereo(signal), accompaniment: stereo(signal))
    let engine = try engine(song, tempo: tempo)
    playOnly("accompaniment", in: engine)
    let rate = engine.playbackRate
    try engine.start()
    let output = try engine.render(frameCount: Int(15 / rate * sampleRate)).left

    // The level of two equal tones is the level of one tone that is larger by the square root of 2.
    let amplitude = 0.25 * 2.0.squareRoot()
    var startErrors: [Double] = []
    var endErrors: [Double] = []
    for start in starts {
        let from = Int((start / rate - 0.2) * sampleRate)
        let rise = try #require(levelCrossing(in: output, from: from, rising: true, amplitude: amplitude))
        let fall = try #require(levelCrossing(in: output, from: rise + 22_050, rising: false, amplitude: amplitude))
        startErrors.append(Double(rise) / sampleRate - start / rate)
        endErrors.append(Double(fall) / sampleRate - (start + seconds) / rate)
    }
    print("tempo \(tempo) %: the starts are \(startErrors.map { $0 * 1000 }) ms and the ends \(endErrors.map { $0 * 1000 }) ms from their time")
    #expect(startErrors.allSatisfy { $0 > -0.015 && $0 < timeToleranceSeconds })
    #expect(endErrors.allSatisfy { abs($0) < timeToleranceSeconds })
    // With no transient preservation the starts are about 1 ms early and the attack is soft.
    #expect(median(startErrors) < -timeToleranceSeconds)
}

@Test func originalVoiceStaysAlignedWithTheMusicInAnotherKeyAndAtALowerTempo() throws {
    let silence = [Float](repeating: 0, count: 44_100)
    let none = [Float](repeating: 0, count: 5 * 44_100)
    // The left channel of the output holds the original voice and the right channel holds the music.
    let song = SongAudio(
        vocals: StereoAudio(left: silence + tone(440, seconds: 3) + silence, right: none),
        accompaniment: StereoAudio(left: none, right: silence + tone(330, seconds: 3) + silence)
    )

    for (tempo, semitones) in [(100, 0), (60, 0), (100, 4), (70, -4)] {
        let engine = try engine(song, tempo: tempo, semitones: semitones)
        let rate = engine.playbackRate
        try engine.start()
        // The singer sets the voice to on while the song plays.
        var output = try engine.render(frameCount: 22_050)
        engine.originalVoice.isOn = true
        let rest = try engine.render(frameCount: Int(5 / rate * sampleRate) - 22_050)
        output = StereoAudio(left: output.left + rest.left, right: output.right + rest.right)

        func edges(_ samples: [Float], hz: Double) throws -> (start: Double, end: Double) {
            let start = try #require(levelCrossing(in: samples, rising: true))
            let end = try #require(levelCrossing(in: samples, from: start + 4410, rising: false))
            let middle = (start + end) / 2
            let cents = centsFrom(hz * Transposition.ratio(semitones: Double(semitones)), in: samples[(middle - 11_025)..<(middle + 11_025)])
            #expect(cents.count > 40)
            #expect((cents.map(abs).max() ?? .infinity) < pitchToleranceCents, "\(hz) Hz at \(tempo) % and \(semitones) semitones")
            return (Double(start) / sampleRate, Double(end) / sampleRate)
        }
        let voice = try edges(output.left, hz: 440)
        let music = try edges(output.right, hz: 330)
        #expect(abs(voice.start - music.start) < 0.002, "\(tempo) % and \(semitones) semitones")
        #expect(abs(voice.end - music.end) < 0.002, "\(tempo) % and \(semitones) semitones")
        #expect(abs((voice.end - voice.start) * rate - 3) < 0.01, "\(tempo) % and \(semitones) semitones")
        print("tempo \(tempo) % with \(semitones) semitones: the voice starts \((voice.start - music.start) * 1000) ms and ends \((voice.end - music.end) * 1000) ms from the music")
    }
}

@Test func targetNotesStayAlignedWithTheAudioAtBothEndsAtALowerTempo() throws {
    let seconds = 30.0
    let voice = melody(seconds: seconds, sampleRate: sampleRate, amplitude: 0.4)
    let analysis = Analysis(
        interval: 0.01,
        samples: (0..<Int(seconds * 100)).map {
            PitchSample(time: Double($0) / 100, hz: melodyHz(at: Double($0) / 100), confidence: 1)
        },
        notes: (0..<Int(seconds)).map {
            Note(start: Double($0), end: Double($0) + 0.9, hz: melodyHz(at: Double($0) + 0.45)!, uncertain: false)
        }
    )
    let song = SongAudio(vocals: stereo(voice), accompaniment: stereo(voice))

    for (tempo, semitones) in [(60, 0)] {
        let engine = try engine(song, analysis: analysis, tempo: tempo, semitones: semitones)
        let rate = engine.playbackRate
        try engine.start()

        var output: [Float] = []
        let blocks = Int(seconds / rate * 10)
        for block in 1...blocks {
            output += try engine.render(frameCount: 4410).left
            if block % 50 == 0 || block == blocks {
                #expect(abs(engine.songTime - Double(block) / 10 * rate) < 1e-6)
            }
        }

        let targets = Dictionary(
            engine.reference.samples.compactMap { sample in sample.hz.map { (Int((sample.time / 0.01).rounded()), $0) } },
            uniquingKeysWith: { first, _ in first }
        )
        let yin = YIN(sampleRate: sampleRate)
        let lastStart = Int((seconds - 3.2) / rate * sampleRate)
        let heard = (yin.frames(in: Array(output[..<Int(3 / rate * sampleRate)]))
            + yin.frames(in: Array(output[lastStart...]), startTime: Double(lastStart) / sampleRate)).filter(\.isVoiced)
        func cents(from: Double, to: Double) -> [Double] {
            heard.compactMap { frame in
                let songTime = frame.time * rate
                guard songTime >= from, songTime < to, let target = targets[Int((songTime / 0.01).rounded())] else { return nil }
                return abs(Cents.between(frame.hz, and: target))
            }
        }

        // The pitch of the melody moves 300 cents in each second of song, so 3 cents are 10 ms.
        let first = cents(from: 0.1, to: 2.9)
        let last = cents(from: seconds - 2.9, to: seconds - 0.2)
        #expect(first.count > 200)
        #expect(last.count > 200)
        #expect(median(first) < 3, "\(tempo) %")
        #expect(median(last) < 3, "\(tempo) %")
        print("tempo \(tempo) % with \(semitones) semitones: the median distance from the audio to the target notes is \(median(first)) cents at the start and \(median(last)) cents at the end")

        // The rate of the settings, and not the rate step of the unit, moves the end of the song away from its target notes.
        let nominal = Tempo.rate(percent: tempo)
        let drifted = heard.compactMap { frame -> Double? in
            let songTime = frame.time * nominal
            guard songTime >= seconds - 2.9, songTime < seconds - 0.2, let target = targets[Int((songTime / 0.01).rounded())] else { return nil }
            return abs(Cents.between(frame.hz, and: target))
        }
        #expect(median(drifted) > 2 * median(last))
    }
}

@Test func injectedDelayStaysAlignedAtBothEndsAtALowerTempo() throws {
    let voice = melody(seconds: 3, sampleRate: sampleRate, amplitude: 0.4)
    let band = tone(110, seconds: 3, amplitude: 0.3)
    let song = SongAudio(vocals: stereo(voice), accompaniment: stereo(band))
    let analysis = LeadNotes.analysis(of: voice, sampleRate: sampleRate)
    let delay = 0.15

    for (tempo, semitones, corrections) in [(60, 0, [(delay, 0.0), (0.1, 0.05)]), (50, -3, [(0.1, 0.05)])] {
        func ends(latency: Double, offset: Double) throws -> (start: [Double], end: [Double], scores: [NoteScore?]) {
            let microphone = SynthesizedMicrophone(sampleRate: 48_000, latency: latency)
            let engine = try engine(song, analysis: analysis, tempo: tempo, semitones: semitones, microphone: microphone)
            engine.delayOffset = offset
            try engine.start()
            let sung = melody(seconds: 3, sampleRate: 48_000, cents: Double(semitones) * 100, tempo: engine.playbackRate)
            let late = [Float](repeating: 0, count: Int(delay * 48_000)) + sung
            try practice(engine, microphone: microphone, voice: late, blocks: Int(3 / engine.playbackRate * 10) + 4)
            #expect(engine.state == .finished)
            let samples = engine.result.samples
            return (
                samples.filter { $0.time < 0.9 }.compactMap(\.cents).map(abs),
                samples.filter { $0.time > 2 && $0.time < 2.9 }.compactMap(\.cents).map(abs),
                engine.result.scores
            )
        }

        for (latency, offset) in corrections {
            let compensated = try ends(latency: latency, offset: offset)
            for cents in [compensated.start, compensated.end] {
                #expect(cents.count > 70)
                #expect(median(cents) < 2, "\(tempo) %")
                #expect(Double(cents.filter { $0 < 5 }.count) / Double(cents.count) > 0.9)
            }
            let reliable = analysis.notes.indices.filter { !analysis.notes[$0].uncertain }
            #expect(reliable.count == 3)
            for index in reliable {
                #expect(try #require(compensated.scores[index]?.percentInTolerance) > 90)
            }
        }

        // 0.15 s of clock is a shorter song time at a lower tempo, and the pitch moves 300 cents in each second of song.
        let expected = 300 * delay * Tempo.rate(percent: tempo)
        guard tempo == 60 else { continue }
        let uncompensated = try ends(latency: 0, offset: 0)
        #expect(abs(median(uncompensated.start) - expected) < 6)
        #expect(abs(median(uncompensated.end) - expected) < 6)
    }
}

@Test(arguments: [(70, 0), (100, 4)])
func changeOfTheOriginalVoiceInAnotherKeyOrAtALowerTempoMakesNoGap(tempo: Int, semitones: Int) throws {
    let voice = tone(440, seconds: 3)
    let song = SongAudio(vocals: stereo(voice), accompaniment: stereo([Float](repeating: 0, count: voice.count)))
    let engine = try engine(song, tempo: tempo, semitones: semitones)
    engine.originalVoice = VoiceLevel(isOn: true, level: 1)
    try engine.start()
    var output = try engine.render(frameCount: 44_100).left
    engine.originalVoice.level = 0.4
    output += try engine.render(frameCount: 44_100).left
    #expect(abs(engine.songTime - 2 * engine.playbackRate) < 1e-6)

    // The first part has the start of the unit.
    let steady = output.dropFirst(8820)
    let levels = stride(from: steady.startIndex, to: steady.endIndex - 1024, by: 1024).map { rms(steady[$0..<($0 + 1024)]) }
    let (loud, quiet) = (0.5 / 2.0.squareRoot(), 0.2 / 2.0.squareRoot())
    #expect(try #require(levels.first) > 0.9 * loud)
    #expect(try #require(levels.last) < 1.1 * quiet)
    #expect(try #require(levels.min()) > 0.9 * quiet)
    #expect(largestStep(steady) < 1.2 * largestStep(tone(440 * Transposition.ratio(semitones: Double(semitones)), seconds: 0.1)))
}
