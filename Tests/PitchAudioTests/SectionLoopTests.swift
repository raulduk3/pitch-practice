import Foundation
import Testing
import PitchAudio
import PitchCore

private let noNotes = Analysis(interval: 0.01, samples: [], notes: [])
private let sampleRate = StereoAudio.sampleRate

/// Each frame has its own value, so the output names the song frame that it holds.
private func rampSong(seconds: Double) -> (song: SongAudio, frames: [Float]) {
    let count = Int(seconds * sampleRate)
    let frames = (0..<count).map { Float($0) / Float(count) - 0.5 }
    return (SongAudio(vocals: stereo(frames), accompaniment: stereo(frames)), frames)
}

@Test func sectionRepeatsWithNoGapUntilTheRepeatStops() throws {
    let (song, frames) = rampSong(seconds: 3)
    let engine = try PracticeEngine(song: song, analysis: noNotes, microphone: SynthesizedMicrophone(), output: .offline)
    engine.monitoring.isOn = false
    let section = try SongSection(start: 1, end: 2.2, songDuration: engine.duration)
    let first = 44_100
    let length = 52_920

    engine.repeatSection(section)
    try engine.start()

    let lap = try engine.render(frameCount: length + 4410)
    #expect(abs(engine.songTime - 1.1) < 1e-9)
    let rest = try engine.render(frameCount: 2 * length + 20_000 - 4410)
    let output = lap.left + rest.left
    #expect(output.count == 3 * length + 20_000)

    // Three passes and a part of the fourth: the frame after the last frame of the section is its first frame.
    let expected = output.indices.map { frames[first + $0 % length] }
    // The start in the middle of the song has a fade of 10 ms, and the repeat has none.
    #expect(output.dropFirst(450) == expected.dropFirst(450))
    #expect(output[length - 1] == frames[first + length - 1])
    #expect(output[length] == frames[first])
    #expect(lap.right + rest.right == output)
    #expect(abs(engine.songTime - (1 + 20_000 / sampleRate)) < 1e-9)
    #expect(engine.state == .playing)

    engine.stopRepeat()
    let after = try engine.render(frameCount: length).left
    #expect(after == Array(frames[(first + 20_000)..<(first + 20_000 + length)]))
    #expect(engine.songTime > section.end + 0.4)
    #expect(abs(engine.songTime - Double(first + 20_000 + length) / sampleRate) < 1e-9)
}

@Test func sectionThatIsSetDuringPlaybackStartsAtItsStartAndASecondSectionReplacesIt() throws {
    let (song, frames) = rampSong(seconds: 4)
    let engine = try PracticeEngine(song: song, analysis: noNotes, microphone: SynthesizedMicrophone(), output: .offline)
    engine.monitoring.isOn = false
    try engine.start()
    let before = try engine.render(frameCount: 8820).left
    #expect(before == Array(frames[..<8820]))

    engine.repeatSection(try SongSection(start: 2, end: 3))
    let looped = try engine.render(frameCount: 44_100 + 4410).left
    // The move to the section has a fade of 10 ms, and the repeat has none.
    #expect(looped.dropFirst(450) == (frames[88_200..<132_300] + frames[88_200..<92_610]).dropFirst(450))

    engine.repeatSection(try SongSection(start: 0.5, end: 1.5))
    let second = try engine.render(frameCount: 44_100 + 4410).left
    #expect(second.dropFirst(450) == (frames[22_050..<66_150] + frames[22_050..<26_460]).dropFirst(450))
    #expect(abs(engine.songTime - 0.6) < 1e-9)
}

@Test func sectionRepeatsWithNoGapWithATranspositionAndALowerTempo() throws {
    // Only the section holds a tone, so the output is silent where the song leaves the section.
    let silence = [Float](repeating: 0, count: 44_100)
    let signal = stereo(silence + tone(440, seconds: 1.2) + silence)
    let song = SongAudio(vocals: signal, accompaniment: signal)
    let section = try SongSection(start: 1, end: 2.2)

    for (tempo, semitones) in [(60, 0), (90, 2)] {
        let engine = try PracticeEngine(song: song, analysis: noNotes, microphone: SynthesizedMicrophone(), output: .offline)
        engine.settings = PracticeSettings(transposeSemitones: semitones, tempoPercent: tempo)
        engine.monitoring.isOn = false
        engine.repeatSection(section)
        try engine.start()
        let rate = engine.playbackRate

        let count = Int(2.4 * section.duration / rate * sampleRate)
        let output = try engine.render(frameCount: count).left
        let expectedTime = section.start + (Double(count) * rate / sampleRate).truncatingRemainder(dividingBy: section.duration)
        #expect(abs(engine.songTime - expectedTime) < 1e-6, "\(tempo) % and \(semitones) semitones")

        let window = 2205
        let levels = stride(from: 8820, to: output.count - window, by: window).map { rms(output[$0..<($0 + window)]) }
        let lowest = levels.min() ?? 0
        #expect(lowest > 0.25, "\(tempo) % and \(semitones) semitones: the lowest level is \(lowest)")

        let cents = centsFrom(440 * Transposition.ratio(semitones: Double(semitones)), in: output.suffix(22_050))
        #expect(cents.count > 40)
        #expect((cents.map(abs).max() ?? .infinity) < 3)
        print("section loop at \(tempo) % and \(semitones) semitones: the lowest level of a window of 50 ms is \(lowest), where the tone has 0.354")

        engine.stopRepeat()
        let after = try engine.render(frameCount: Int(1.5 * section.duration / rate * sampleRate)).left
        #expect(rms(after.suffix(8820)) < 1e-3)
        #expect(engine.songTime > section.end)
    }
}

/// The melody of the support file from one song time to a second one, as a singer gives it at a tempo.
private func melodyPart(from start: Double, to end: Double, sampleRate: Double, cents: Double, tempo: Double) -> [Float] {
    var phase = 0.0
    return (0..<Int(((end - start) / tempo * sampleRate).rounded())).map { index in
        let time = start + Double(index) / sampleRate * tempo
        guard let hz = melodyHz(at: time) else { return 0 }
        phase += 2 * Double.pi * hz * pow(2, cents / 1200) / sampleRate
        return Float(0.5 * sin(phase))
    }
}

@Test(arguments: [(100, 0, 0.0), (70, -3, 0.15)])
func eachPassHasItsOwnScoresWithALowerTempoAndAnInjectedDelay(tempo: Int, semitones: Int, delay: Double) throws {
    let seconds = 3.0
    let voice = melody(seconds: seconds, sampleRate: sampleRate, amplitude: 0.4)
    let band = tone(110, seconds: seconds, amplitude: 0.3)
    let song = SongAudio(vocals: stereo(voice), accompaniment: stereo(band))
    let analysis = Analysis(
        interval: 0.01,
        samples: (0..<Int(seconds * 100)).map {
            PitchSample(time: Double($0) / 100, hz: melodyHz(at: Double($0) / 100), confidence: 1)
        },
        notes: (0..<Int(seconds)).map {
            Note(start: Double($0), end: Double($0) + 0.9, hz: melodyHz(at: Double($0) + 0.45)!, uncertain: false)
        }
    )
    // The section ends in the middle of a note, so the voice of the end of each pass arrives after the wrap.
    let section = try SongSection(start: 1, end: 2.3)
    let sharp = [0.0, 50, 0]

    let microphone = SynthesizedMicrophone(sampleRate: 48_000, latency: delay)
    let engine = try PracticeEngine(song: song, analysis: analysis, microphone: microphone, output: .offline)
    engine.settings = PracticeSettings(transposeSemitones: semitones, tempoPercent: tempo)
    engine.monitoring.isOn = false
    engine.repeatSection(section)
    try engine.start()
    let rate = engine.playbackRate

    var sung = [Float](repeating: 0, count: Int(delay * 48_000))
    for cents in sharp {
        sung += melodyPart(from: section.start, to: section.end, sampleRate: 48_000, cents: cents + Double(semitones) * 100, tempo: rate)
    }
    let blocks = Int((3 * section.duration / rate + delay) * 10) + 1
    try practice(engine, microphone: microphone, voice: sung, blocks: blocks)
    engine.stop()

    let result = engine.result
    #expect(result.passes.count >= 3)
    #expect(engine.passes == result.passes)
    for (pass, cents) in zip(result.passes, sharp) {
        #expect(pass.section == section)
        #expect(pass.isComplete)
        #expect(pass.notes.map(\.index) == [1, 2])
        #expect(pass.notes[1].note.end == 2.3)
        for note in pass.notes {
            let score = try #require(note.score)
            let median = try #require(score.medianSignedCents)
            let within = try #require(score.percentInTolerance)
            #expect(abs(median - cents) < 6, "pass \(pass.number) at \(tempo) %")
            if cents == 0 {
                #expect(within > 85, "pass \(pass.number) at \(tempo) %")
            } else {
                #expect(within < 15, "pass \(pass.number) at \(tempo) %")
            }
        }
        let summary = pass.summary
        print("pass \(pass.number) at \(tempo) %, \(semitones) semitones, delay \(delay) s: mean signed \(summary.meanSignedCents ?? .nan) cents, in tolerance \(summary.percentInTolerance ?? .nan) %")
    }

    // Each sample of a pass holds the number of the pass, and one song time has one sample in each pass.
    let inSection = result.samples.filter { $0.time >= 1.2 && $0.time < 2.2 }
    for number in 1...3 {
        let times = inSection.filter { $0.pass == number }.map { Int(($0.time * 100).rounded()) }
        #expect(times.count >= 99)
        #expect(Set(times).count == times.count)
    }
}
