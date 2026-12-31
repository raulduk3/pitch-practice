import AVFoundation
import Foundation
import Testing
import PitchAudio
import PitchCore

private let sampleRate = StereoAudio.sampleRate

@Test func recordedVoiceFileHasTheLengthAndTheToneOfTheMicrophoneSignal() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("takes/a/voice.wav")
    let recorder = TakeRecorder(url: url)

    let voice = tone(440, seconds: 1.5, sampleRate: 48_000)
    for start in stride(from: 0, to: voice.count, by: 1024) {
        let piece = Array(voice[start..<min(start + 1024, voice.count)])
        recorder.append(MicrophoneBuffer(samples: piece, sampleRate: 48_000, time: Double(start) / 48_000))
    }
    let audio = try #require(try recorder.finish())
    #expect(audio == TakeAudio(file: "voice.wav", sampleRate: 48_000, frameCount: 72_000))
    #expect(audio.duration == 1.5)

    let file = try AVAudioFile(forReading: url)
    #expect(file.length == 72_000)
    #expect(file.fileFormat.sampleRate == 48_000)
    #expect(file.fileFormat.channelCount == 1)
    #expect(file.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int == 16)

    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 72_000))
    try file.read(into: buffer)
    let samples = Array(UnsafeBufferPointer(start: try #require(buffer.floatChannelData)[0], count: Int(buffer.frameLength)))
    #expect(samples.count == 72_000)
    #expect(zip(samples, voice).allSatisfy { abs($0 - $1) < 1e-4 })
    let pitch = YIN(sampleRate: 48_000).frames(in: samples).filter(\.isVoiced).map { abs(Cents.between($0.hz, and: 440)) }
    #expect(pitch.count > 100)
    #expect((pitch.max() ?? .infinity) < 3)
    #expect(abs(rms(samples[...]) - 0.5 / 2.0.squareRoot()) < 0.004)
}

@Test func pieceAfterTheFinishDoesNotChangeTheVoiceFile() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("takes/a/voice.wav")
    let recorder = TakeRecorder(url: url)
    recorder.append(MicrophoneBuffer(samples: tone(440, seconds: 0.5, sampleRate: 48_000), sampleRate: 48_000, time: 0))
    let audio = try #require(try recorder.finish())
    #expect(audio.frameCount == 24_000)
    let written = try Data(contentsOf: url)

    recorder.append(MicrophoneBuffer(samples: tone(880, seconds: 0.1, sampleRate: 48_000), sampleRate: 48_000, time: 0.5))
    #expect(try recorder.finish() == audio)
    #expect(try Data(contentsOf: url) == written)
    #expect(try AVAudioFile(forReading: url).length == 24_000)
}

@Test func recorderWithNoSignalMakesNoFile() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let recorder = TakeRecorder(url: folder.appendingPathComponent("takes/a/voice.wav"))
    #expect(try recorder.finish() == nil)
    #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("takes").path))
}

/// The accompaniment has a low tone in the left channel only, from 1.0 s to 1.6 s of song time.
/// The voice goes to both channels, so the right channel of a playback holds the voice only.
private func burstSong(seconds: Double) -> (song: SongAudio, analysis: Analysis) {
    let count = Int(seconds * sampleRate)
    let burst = tone(110, seconds: 0.6, amplitude: 0.4)
    let left = [Float](repeating: 0, count: 44_100) + burst + [Float](repeating: 0, count: count - 44_100 - burst.count)
    let audio = StereoAudio(left: left, right: [Float](repeating: 0, count: count))
    let analysis = Analysis(
        interval: 0.01,
        samples: (0..<Int(seconds * 100)).map { PitchSample(time: Double($0) / 100, hz: (100..<160).contains($0) ? 440 : nil, confidence: 1) },
        notes: [Note(start: 1, end: 1.6, hz: 440, uncertain: false)]
    )
    return (SongAudio(vocals: audio, accompaniment: audio), analysis)
}

/// A voice that sings 440 Hz from each time of `starts` for 0.6 s of song, and that the microphone gives late by `delay`.
private func burstVoice(starts: [Double], seconds: Double, rate: Double, cents: Double, delay: Double) -> [Float] {
    var voice = [Float](repeating: 0, count: Int(seconds * 48_000))
    for start in starts {
        let first = Int(((start + delay) * 48_000).rounded())
        for index in 0..<Int(0.6 / rate * 48_000) where first + index < voice.count {
            voice[first + index] = Float(0.5 * sin(2 * Double.pi * 440 * pow(2, cents / 1200) * Double(index) / 48_000))
        }
    }
    return voice
}

private func onsets(in samples: [Float], amplitude: Double) -> [Int] {
    var result: [Int] = []
    var position = 0
    while let rise = levelCrossing(in: samples, from: position, rising: true, amplitude: amplitude) {
        result.append(rise)
        guard let fall = levelCrossing(in: samples, from: rise + 2205, rising: false, amplitude: amplitude) else { break }
        position = fall + 2205
    }
    return result
}

private struct RecordedTake {
    var take: Take
    var player: TakePlayer
    var output: StereoAudio
}

private func recordAndPlay(
    tempo: Int,
    semitones: Int,
    delay: Double,
    section: SongSection?,
    blocks: Int,
    voiceStarts: (Double) -> [Double],
    before: (PracticeEngine, Int) -> Void = { _, _ in }
) throws -> RecordedTake {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let library = Library(root: root)
    let (song, analysis) = burstSong(seconds: 2.4)
    let id = TakeInfo.makeID()
    let recorder = TakeRecorder(url: library.folder(ofTake: id, song: "song").appendingPathComponent(Library.voiceFile))

    let microphone = SynthesizedMicrophone(sampleRate: 48_000, latency: delay)
    let engine = try PracticeEngine(song: song, analysis: analysis, microphone: microphone, output: .offline)
    engine.settings = PracticeSettings(transposeSemitones: semitones, tempoPercent: tempo)
    engine.monitoring.isOn = false
    engine.microphoneTap = { recorder.append($0) }
    if let section { engine.repeatSection(section) }
    try engine.start()
    let rate = engine.playbackRate
    let voice = burstVoice(
        starts: voiceStarts(rate),
        seconds: Double(blocks) / 10,
        rate: rate,
        cents: Double(semitones) * 100,
        delay: delay
    )
    try practice(engine, microphone: microphone, voice: voice, blocks: blocks) { before(engine, $0) }
    engine.stop()

    let take = Take(
        id: id,
        date: Date(),
        result: engine.result,
        notes: engine.reference.notes,
        delay: engine.delay,
        timeline: engine.timeline,
        audio: try recorder.finish()
    )
    try library.save(take, of: "song")

    let saved = try Library(root: root).take(id, of: "song")
    #expect(saved == take)
    let voiceFile = try #require(Library(root: root).voice(of: saved.info, song: "song"))
    #expect(saved.info.audio == TakeAudio(file: "voice.wav", sampleRate: 48_000, frameCount: blocks * 4800))
    #expect(try AVAudioFile(forReading: voiceFile).length == Int64(blocks * 4800))

    let player = try TakePlayer(
        accompaniment: song.accompaniment,
        voice: try AudioDecoder.decode(voiceFile),
        take: saved.info,
        output: .offline
    )
    #expect(!player.isPlaying)
    try player.start()
    #expect(player.isPlaying)
    let output = try player.render(frameCount: Int(player.duration * sampleRate) + 4410)
    #expect(!player.isPlaying)
    return RecordedTake(take: saved, player: player, output: output)
}

@Test(arguments: [(100, 0), (70, -3)])
func playbackOfATakeAlignsTheVoiceWithTheAccompanimentByTheDeviceDelay(tempo: Int, semitones: Int) throws {
    let delay = 0.15
    let recorded = try recordAndPlay(
        tempo: tempo,
        semitones: semitones,
        delay: delay,
        section: nil,
        blocks: Int(2 / Tempo.rate(percent: tempo) * 10) + 3,
        voiceStarts: { rate in [1 / rate] }
    )
    let take = recorded.take
    #expect(take.info.settings == PracticeSettings(transposeSemitones: semitones, tempoPercent: tempo))
    #expect(take.info.delay.inputLatency == delay)
    #expect(take.info.timeline.runs.first == TakeRun(stream: 0, songTime: 0, plays: true))
    #expect(take.hasScoredNote)
    let score = try #require(take.scores[0])
    let within = try #require(score.percentInTolerance)
    #expect(within > 85)
    #expect(take.samples.count > 150)

    // In the voice file, the voice is late by the injected delay. In the playback, it starts with the accompaniment.
    let rate = take.info.timeline.rate
    let voice = recorded.output.right
    let band = zip(recorded.output.left, recorded.output.right).map { $0 - $1 }
    let voiceStart = Double(try #require(onsets(in: voice, amplitude: 0.5).first)) / sampleRate
    let bandStart = Double(try #require(onsets(in: band, amplitude: 0.4).first)) / sampleRate
    #expect(abs(voiceStart - bandStart) < 0.005, "\(tempo) %")
    #expect(abs(bandStart - 1 / rate) < 0.005 + take.info.timeline.unitLatency)
    print("take playback at \(tempo) % and \(semitones) semitones: the voice starts \((voiceStart - bandStart) * 1000) ms from the accompaniment")

    let sung = centsFrom(440 * Transposition.ratio(semitones: Double(semitones)), in: voice[Int((voiceStart + 0.1) * sampleRate)..<Int((voiceStart + 0.5) * sampleRate)])
    #expect(sung.count > 20)
    #expect((sung.map(abs).max() ?? .infinity) < 3)
    let played = centsFrom(110 * Transposition.ratio(semitones: Double(semitones)), in: band[Int((bandStart + 0.1 / rate) * sampleRate)..<Int((bandStart + 0.5 / rate) * sampleRate)])
    #expect(played.count > 20)
    #expect((played.map(abs).max() ?? .infinity) < 3)
    #expect(abs(recorded.player.duration - take.info.timeline.end / rate) < 1e-6)
    #expect(abs(recorded.player.duration - Double(take.info.audio?.frameCount ?? 0) / 48_000) < 1e-6)
}

@Test func playbackOfATakeRepeatsEachPassAndEachPauseOfTheSession() throws {
    let delay = 0.12
    let section = try SongSection(start: 1, end: 2.2)
    // The song starts at the section. A pause from 2.0 s to 2.5 s of clock moves each later pass by 0.5 s.
    let starts = [0.0, 1.2, 2.9]
    let recorded = try recordAndPlay(
        tempo: 100,
        semitones: 0,
        delay: delay,
        section: section,
        blocks: 37,
        voiceStarts: { _ in starts },
        before: { engine, block in
            if block == 20 { engine.pause() }
            if block == 25 { engine.resume() }
        }
    )
    let take = recorded.take
    #expect(take.info.section == section)
    #expect(take.info.passCount == 3)
    #expect(take.passes.map(\.number) == [1, 2, 3])
    #expect(take.passes.map(\.isComplete) == [true, true, false])
    #expect(take.info.timeline.runs == [
        TakeRun(stream: 0, songTime: 1, plays: true),
        TakeRun(stream: 1.2, songTime: 1, plays: true),
        TakeRun(stream: 2, songTime: 1.8, plays: false),
        TakeRun(stream: 2.5, songTime: 1.8, plays: true),
        TakeRun(stream: 2.9, songTime: 1, plays: true),
    ])
    for pass in take.passes {
        let within = try #require(pass.notes.first?.score?.percentInTolerance)
        #expect(within > 85, "pass \(pass.number)")
    }

    let voice = onsets(in: recorded.output.right, amplitude: 0.5).map { Double($0) / sampleRate }
    let band = onsets(in: zip(recorded.output.left, recorded.output.right).map { $0 - $1 }, amplitude: 0.4).map { Double($0) / sampleRate }
    #expect(voice.count == 3)
    #expect(band.count == 3)
    for (index, start) in starts.enumerated() where index < voice.count && index < band.count {
        #expect(abs(band[index] - start) < 0.005)
        #expect(abs(voice[index] - band[index]) < 0.005)
    }
}

@Test(arguments: [(100, 0), (70, -3)])
func playbackOfATakeFollowsEachMoveOfTheSession(tempo: Int, semitones: Int) throws {
    let settings = PracticeSettings(transposeSemitones: semitones, tempoPercent: tempo)
    let blocks = Int(4.2 / settings.rate * 10)
    // Back to a place before the burst, two times. Each move is at a song time of about 1.8 s.
    let moves = [Int(1.8 / settings.rate * 10): 0.8, Int(2.8 / settings.rate * 10): 0.5]
    let move = { (engine: PracticeEngine, block: Int) in
        if let time = moves[block] { engine.seek(to: time) }
    }
    // A session with no voice gives the times at which the output goes to each new place.
    let (song, analysis) = burstSong(seconds: 2.4)
    let microphone = SynthesizedMicrophone()
    let first = try PracticeEngine(song: song, analysis: analysis, microphone: microphone, output: .offline)
    first.settings = settings
    try first.start()
    try practice(first, microphone: microphone, voice: [], blocks: blocks) { move(first, $0) }
    first.stop()
    let runs = first.timeline.runs
    #expect(runs.map(\.songTime) == [0, 0.8, 0.5])
    let starts = runs.map { ($0.stream + 1 - $0.songTime) / first.playbackRate }

    let recorded = try recordAndPlay(
        tempo: tempo,
        semitones: semitones,
        delay: 0.12,
        section: nil,
        blocks: blocks,
        voiceStarts: { _ in starts },
        before: move
    )
    #expect(recorded.take.info.timeline.runs == runs)
    #expect(try #require(recorded.take.scores[0]?.percentInTolerance) > 85)

    let voice = onsets(in: recorded.output.right, amplitude: 0.5).map { Double($0) / sampleRate }
    let band = onsets(in: zip(recorded.output.left, recorded.output.right).map { $0 - $1 }, amplitude: 0.4).map { Double($0) / sampleRate }
    #expect(voice.count == 3)
    #expect(band.count == 3)
    for (index, start) in starts.enumerated() where index < voice.count && index < band.count {
        #expect(abs(band[index] - start) < 0.005)
        #expect(abs(voice[index] - band[index]) < 0.005)
    }
}

@Test func playbackOfATakeMakesNoClickAtAMoveAndAtAPauseAndRepeatsASectionExactly() throws {
    // Each cut is at a peak of the tone of 100 Hz, and a move goes to the opposite peak.
    let song = tone(100, seconds: 4)
    let run = { (stream: Int, frame: Int, plays: Bool) in
        TakeRun(stream: Double(stream) / sampleRate, songTime: Double(frame) / sampleRate, plays: plays)
    }
    let section = try SongSection(start: 44_431 / sampleRate, end: 88_751 / sampleRate)
    let repeatStart = 88_420 + (88_751 - 44_431)
    let timeline = TakeTimeline(end: Double(repeatStart + 22_050) / sampleRate, runs: [
        run(0, 0, true),
        run(44_210, 100_000, false),
        run(66_260, 44_210, true),
        run(88_420, 44_431, true),
        run(repeatStart, 44_431, true),
    ])
    let player = try TakePlayer(
        accompaniment: stereo(song),
        voice: stereo([Float](repeating: 0, count: repeatStart + 22_050)),
        take: TakeInfo(id: "a", date: Date(), section: section, timeline: timeline),
        output: .offline
    )
    try player.start()
    let output = try player.render(frameCount: repeatStart + 22_050).left

    #expect(largestStep(output[..<repeatStart]) < largestStep(song) + 2 * 0.5 / 441)
    #expect(output[..<44_210] == song[..<44_210])
    #expect(output[44_651..<66_260].allSatisfy { $0 == 0 })
    #expect(Array(output[66_710..<88_420]) == Array(song[44_660..<66_370]))
    #expect(Array(output[88_870..<repeatStart]) == Array(song[44_881..<88_751]))
    #expect(Array(output[repeatStart..<(repeatStart + 8820)]) == Array(song[44_431..<53_251]))
}

@Test func playbackOfATakeThatStartsInTheMiddleOfTheSongFadesIn() throws {
    // A peak of the tone.
    let place = 44_210
    let song = tone(100, seconds: 2)
    let player = try TakePlayer(
        accompaniment: stereo(song),
        voice: stereo([Float](repeating: 0, count: 8820)),
        take: TakeInfo(id: "a", date: Date(), timeline: TakeTimeline(
            end: 8820 / sampleRate,
            runs: [TakeRun(stream: 0, songTime: Double(place) / sampleRate, plays: true)]
        )),
        output: .offline
    )
    try player.start()
    let output = try player.render(frameCount: 4410).left
    #expect(largestStep([0] + output) < largestStep(song) + 2 * 0.5 / 441)
    #expect(output.dropFirst(450) == song[(place + 450)..<(place + 4410)])
}
