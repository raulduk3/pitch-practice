import Foundation
import Testing
import PitchAudio
import PitchCore

private let sampleRate = StereoAudio.sampleRate

private struct Move {
    /// The block of 0.1 s of clock before which the singer moves.
    var block: Int
    var time: Double
}

private func melodySong(seconds: Double) -> (song: SongAudio, analysis: Analysis) {
    let analysis = Analysis(
        interval: 0.01,
        samples: (0..<Int(seconds * 100)).map {
            PitchSample(time: Double($0) / 100, hz: melodyHz(at: Double($0) / 100), confidence: 1)
        },
        notes: (0..<Int(seconds)).map {
            Note(start: Double($0), end: Double($0) + 0.9, hz: melodyHz(at: Double($0) + 0.45)!, uncertain: false)
        }
    )
    let voice = melody(seconds: seconds, sampleRate: sampleRate, amplitude: 0.4)
    return (SongAudio(vocals: stereo(voice), accompaniment: stereo(tone(110, seconds: seconds, amplitude: 0.3))), analysis)
}

/// A singer who sings each song time when the output sounds it. The microphone gives the voice late by `delay`.
private func voice(along timeline: TakeTimeline, blocks: Int, semitones: Int, delay: Double) -> [Float] {
    var phase = 0.0
    var run = 0
    return (0..<(blocks * 4800)).map { index in
        let stream = (Double(index) / 48_000 - delay) * timeline.rate
        while run + 1 < timeline.runs.count, timeline.runs[run + 1].stream <= stream { run += 1 }
        let place = timeline.runs[run]
        guard place.plays, stream >= place.stream, let hz = melodyHz(at: place.songTime + stream - place.stream) else { return 0 }
        phase += 2 * Double.pi * hz * Transposition.ratio(semitones: Double(semitones)) / 48_000
        return Float(0.5 * sin(phase))
    }
}

@Test(arguments: [(100, 0, 0.0), (100, 0, 0.15), (70, -3, 0.15), (50, 2, 0.12)])
func comparisonStaysAlignedAfterAMoveForwardAndAMoveBack(tempo: Int, semitones: Int, delay: Double) throws {
    let (song, analysis) = melodySong(seconds: 6)
    let moves = [Move(block: 12, time: 3.2), Move(block: 26, time: 1.1)]
    let blocks = 44

    func session(voice: [Float]) throws -> PracticeEngine {
        let microphone = SynthesizedMicrophone(sampleRate: 48_000, latency: delay)
        let engine = try PracticeEngine(song: song, analysis: analysis, microphone: microphone, output: .offline)
        engine.settings = PracticeSettings(transposeSemitones: semitones, tempoPercent: tempo)
        engine.monitoring.isOn = false
        try engine.start()
        try practice(engine, microphone: microphone, voice: voice, blocks: blocks) { block in
            for move in moves where move.block == block { engine.seek(to: move.time) }
        }
        engine.stop()
        return engine
    }
    // The first session gives the times at which the output goes to each new place.
    let timeline = try session(voice: []).timeline
    #expect(timeline.runs.map(\.songTime) == [0, 3.2, 1.1])
    let engine = try session(voice: voice(along: timeline, blocks: blocks, semitones: semitones, delay: delay))
    #expect(engine.timeline == timeline)

    let ends = timeline.runs.dropFirst().map(\.stream) + [timeline.end]
    var samples = engine.result.samples[...]
    for (run, end) in zip(timeline.runs, ends) {
        let last = run.songTime + end - run.stream
        let part = samples.prefix { $0.time >= run.songTime - 0.02 && $0.time <= last + 0.02 }
        samples = samples.dropFirst(part.count)
        // The voice of the last moments before a move arrives after the move, and it belongs to the place before the move.
        let heard = run == timeline.runs.last ? last - delay * timeline.rate : last
        #expect(try #require(part.last).time > heard - 0.05)
        #expect(try #require(part.first).time < run.songTime + 0.05)
        let cents = part.compactMap(\.cents).map(abs)
        #expect(cents.count > 40)
        #expect(median(cents) < 2, "\(tempo) %, the place \(run.songTime)")
        #expect(Double(cents.filter { $0 < 5 }.count) / Double(cents.count) > 0.85, "\(tempo) %, the place \(run.songTime)")
        print("move at \(tempo) %, \(semitones) semitones, delay \(delay) s: from \(run.songTime) s the median error is \(median(cents)) cents")
    }
    #expect(samples.isEmpty)
}

@Test(arguments: [100, 60])
func quickMovesLoseNoPlaceAndGiveNoFalseSongTime(tempo: Int) throws {
    let (song, analysis) = melodySong(seconds: 6)
    let microphone = SynthesizedMicrophone(sampleRate: 48_000, latency: 0.2)
    let engine = try PracticeEngine(song: song, analysis: analysis, microphone: microphone, output: .offline)
    engine.settings = PracticeSettings(transposeSemitones: 0, tempoPercent: tempo)
    try engine.start()

    // Nine moves in each 0.1 s, which is one piece of the microphone signal. The last place then plays for 1 s.
    var places = [0.0]
    let sung = tone(440, seconds: 2, sampleRate: 48_000)
    for block in 0..<14 {
        for step in 0..<10 {
            if block < 4, step > 0 {
                places.append(Double((block * 10 + step) * 7 % 50) / 10)
                engine.seek(to: try #require(places.last))
                #expect(abs(engine.heardTime - places.last!) < 1e-4)
            }
            _ = try engine.render(frameCount: 441)
        }
        microphone.send(MicrophoneBuffer(samples: Array(sung[(block * 4800)..<((block + 1) * 4800)]), sampleRate: 48_000, time: Double(block) / 10))
    }
    engine.stop()

    let timeline = engine.timeline
    let runs = timeline.runs
    if tempo == 100 { #expect(runs.map(\.songTime) == places) }
    #expect(runs.last?.songTime == places.last)
    #expect(zip(runs, runs.dropFirst()).allSatisfy { $0.stream < $1.stream })
    let ends = runs.dropFirst().map(\.stream) + [timeline.end]
    #expect(!engine.result.samples.isEmpty)
    for sample in engine.result.samples {
        #expect(zip(runs, ends).contains { run, end in
            sample.time >= run.songTime - 0.011 && sample.time <= run.songTime + end - run.stream + 0.011
        }, "\(sample.time)")
    }
}

@Test(arguments: [(100, 0), (70, -3)])
func markerStaysAtTheNewPlaceUntilTheOutputSoundsIt(tempo: Int, semitones: Int) throws {
    // The tone starts at the place of the move.
    let silence = [Float](repeating: 0, count: 2 * 44_100)
    let signal = stereo(silence + tone(440, seconds: 2))
    let engine = try PracticeEngine(
        song: SongAudio(vocals: signal, accompaniment: signal),
        analysis: Analysis(interval: 0.01, samples: [], notes: []),
        microphone: SynthesizedMicrophone(),
        output: .offline
    )
    engine.settings = PracticeSettings(transposeSemitones: semitones, tempoPercent: tempo)
    engine.monitoring.isOn = false
    try engine.start()
    _ = try engine.render(frameCount: 30_000)

    engine.seek(to: 2)
    #expect(engine.heardTime == 2)
    var output: [Float] = []
    var heardFrom: Int?
    var last = 2.0
    for _ in 0..<80 {
        output += try engine.render(frameCount: 256).left
        let heard = engine.heardTime
        #expect(heard >= last)
        last = heard
        if heard > 2, heardFrom == nil {
            heardFrom = output.count - Int(((heard - 2) / engine.playbackRate * sampleRate).rounded())
        }
    }
    let onset = try #require(levelCrossing(in: output, rising: true))
    #expect(abs(onset - (try #require(heardFrom))) < 256)
}

@Test func moveInAPauseGivesThePlaceAtWhichTheSongContinues() throws {
    let (song, analysis) = melodySong(seconds: 4)
    let engine = try PracticeEngine(song: song, analysis: analysis, microphone: SynthesizedMicrophone(), output: .offline)
    engine.monitoring.isOn = false
    try engine.start()
    _ = try engine.render(frameCount: 4410)
    engine.pause()
    _ = try engine.render(frameCount: 4410)
    engine.seek(to: 2.5)
    #expect(engine.songTime == 2.5)
    #expect(engine.heardTime == 2.5)
    let silence = try engine.render(frameCount: 4410)
    #expect(silence.left.allSatisfy { $0 == 0 })
    #expect(engine.heardTime == 2.5)
    engine.resume()
    let output = try engine.render(frameCount: 4410)
    let expected = fadedIn(song.accompaniment.left[110_250..<114_660])
    #expect(zip(output.left, expected).allSatisfy { abs($0 - $1) < 1e-4 })
    #expect(output.left.dropFirst(450) == expected.dropFirst(450))
    #expect(abs(engine.songTime - 2.6) < 1e-9)
}

@Test(arguments: [100, 50])
func moveBackAtTheEndOfTheSongKeepsTheSession(tempo: Int) throws {
    let (song, analysis) = melodySong(seconds: 2)
    let microphone = SynthesizedMicrophone(sampleRate: 48_000, latency: 0.15)
    let engine = try PracticeEngine(song: song, analysis: analysis, microphone: microphone, output: .offline)
    engine.settings = PracticeSettings(transposeSemitones: 0, tempoPercent: tempo)
    try engine.start()
    // The song has sounded its last frame, and the voice of that frame did not arrive.
    let end = Int(20 / engine.playbackRate) + 1
    try practice(engine, microphone: microphone, voice: [], blocks: end + 8) { block in
        if block == end { engine.seek(to: 0.5) }
        #expect(engine.state == .playing)
    }
    #expect(engine.state == .playing)
    #expect(engine.songTime < 1.4)
    #expect(try #require(engine.samples().last).time < 1.4)
}

@Test(arguments: [100, 70])
func moveInARepeatedSectionStaysInItsPass(tempo: Int) throws {
    let (song, analysis) = melodySong(seconds: 5)
    let section = try SongSection(start: 1, end: 3)
    let microphone = SynthesizedMicrophone(sampleRate: 48_000, latency: 0.1)
    let engine = try PracticeEngine(song: song, analysis: analysis, microphone: microphone, output: .offline)
    engine.settings = PracticeSettings(transposeSemitones: 0, tempoPercent: tempo)
    engine.repeatSection(section)
    try engine.start()
    let rate = engine.playbackRate
    let blocks = { (seconds: Double) in Int((seconds / rate * 10).rounded()) }

    // Pass 1 plays to 2.8 s, goes back to 2.0 s and plays to the end. Pass 2 plays to 2.5 s.
    let back = blocks(1.8)
    let stop = back + blocks(2.5)
    try practice(engine, microphone: microphone, voice: [], blocks: stop) { block in
        if block == back { engine.seek(to: 2) }
    }
    #expect(abs(engine.songTime - 2.5) < 0.2)
    #expect(engine.passCount == 2)
    let samples = engine.samples()
    #expect(samples.filter { abs($0.time - 2.5) < 0.001 && $0.pass == 1 }.count == 2)
    #expect(engine.passes.map(\.number) == [1, 2])
    #expect(engine.passes.map(\.isComplete) == [true, false])

    engine.stopRepeat()
    engine.seek(to: 3.5)
    try practiceOn(engine, microphone: microphone, from: stop, blocks: 5)
    #expect(abs(engine.songTime - (3.5 + 0.5 * rate)) < 0.2)
    #expect(engine.passCount == 2)
    #expect(try #require(engine.samples().last).pass == nil)
    engine.stop()
}

/// A tone of 100 Hz. Its period is 441 frames, so a place with a fraction of the period gives the phase.
private let slowTone = tone(100, seconds: 4)

private func slowToneEngine() throws -> PracticeEngine {
    let engine = try PracticeEngine(
        song: SongAudio(vocals: stereo(slowTone), accompaniment: stereo(slowTone)),
        analysis: Analysis(interval: 0.01, samples: [], notes: []),
        microphone: SynthesizedMicrophone(),
        output: .offline
    )
    engine.monitoring.isOn = false
    return engine
}

/// The steps of the tone and of a full fade together.
private let largestStepWithNoClick = largestStep(slowTone) + 2 * 0.5 / 441

@Test func moveDuringPlaybackMakesNoClickAndKeepsTheTimeOfTheNewPlace() throws {
    let engine = try slowToneEngine()
    try engine.start()
    // The output goes from a peak of the tone to its opposite peak.
    var output = try engine.render(frameCount: 44_210).left
    let place = 2 * 44_100 + 331
    engine.seek(to: Double(place) / sampleRate)
    let moved = try engine.render(frameCount: 4410).left
    output += moved
    #expect(largestStep(output) < largestStepWithNoClick)
    #expect(moved.dropFirst(450) == slowTone[(place + 450)..<(place + 4410)])
    #expect(engine.timeline.runs == [
        TakeRun(stream: 0, songTime: 0, plays: true),
        TakeRun(stream: 44_210 / sampleRate, songTime: Double(place) / sampleRate, plays: true),
    ])
}

@Test func startInTheMiddleOfTheSongFadesInAndAStartAtZeroIsExact() throws {
    // A peak of the tone.
    let place = 44_210
    let engine = try slowToneEngine()
    engine.seek(to: Double(place) / sampleRate)
    try engine.start()
    let output = try engine.render(frameCount: 4410).left
    #expect(largestStep([0] + output) < largestStepWithNoClick)
    #expect(output.dropFirst(450) == slowTone[(place + 450)..<(place + 4410)])
    #expect(engine.timeline.runs == [TakeRun(stream: 0, songTime: Double(place) / sampleRate, plays: true)])

    let atZero = try slowToneEngine()
    try atZero.start()
    #expect(try atZero.render(frameCount: 4410).left == Array(slowTone[..<4410]))
}

@Test func movesThatComeBeforeTheEndOfAFadeMakeNoClick() throws {
    let engine = try slowToneEngine()
    try engine.start()
    var output = try engine.render(frameCount: 44_210).left
    for move in 1...60 {
        engine.seek(to: (Double(move % 7) * 22_050 + 331 - Double(move % 2) * 220) / sampleRate)
        output += try engine.render(frameCount: 50 + move).left
    }
    output += try engine.render(frameCount: 4410).left
    #expect(largestStep(output) < largestStepWithNoClick)
    #expect((output.map(abs).max() ?? 1) <= 0.5001)
}

@Test func pauseAndContinueMakeNoClickAndKeepTheSongTime() throws {
    let engine = try slowToneEngine()
    try engine.start()
    var output = try engine.render(frameCount: 44_210).left
    engine.pause()
    let paused = try engine.render(frameCount: 4410).left
    #expect(paused.dropFirst(441).allSatisfy { $0 == 0 })
    #expect(engine.songTime == 44_210 / sampleRate)
    engine.resume()
    let resumed = try engine.render(frameCount: 4410).left
    #expect(resumed.dropFirst(450) == slowTone[(44_210 + 450)..<(44_210 + 4410)])
    output += paused + resumed
    #expect(largestStep(output) < largestStepWithNoClick)
    #expect(engine.timeline.runs.map(\.songTime) == [0, 44_210 / sampleRate, 44_210 / sampleRate])
}

/// Continues a session with silence at the microphone.
private func practiceOn(_ engine: PracticeEngine, microphone: SynthesizedMicrophone, from first: Int, blocks: Int) throws {
    for block in first..<(first + blocks) {
        _ = try engine.render(frameCount: 4410)
        microphone.send(MicrophoneBuffer(samples: [Float](repeating: 0, count: 4800), sampleRate: 48_000, time: Double(block) / 10))
    }
}
