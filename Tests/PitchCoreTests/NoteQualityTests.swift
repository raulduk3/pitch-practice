import Foundation
import Testing
import PitchCore

private let interval = 0.01
/// The tolerances that the specification states for a sine vibrato.
private let rateTolerance = 0.25
private let extentTolerance = 5.0

/// A run of samples from `start`, one for each interval. `cents` gives the pitch against 220 Hz at a time from the start of the run.
private func run(
    from start: Double = 1,
    seconds: Double,
    level: Double = 0.1,
    cents: (Double) -> Double? = { _ in 0 }
) -> [VoiceSample] {
    (0..<Int((seconds / interval).rounded())).map { index in
        let time = Double(index) * interval
        return VoiceSample(time: start + time, hz: cents(time).map { 220 * pow(2, $0 / 1200) }, level: level)
    }
}

private func vibrato(rate: Double, extent: Double, seconds: Double, glide: Double = 0) -> [VoiceSample] {
    run(seconds: seconds) { extent * sin(2 * .pi * rate * $0) + glide * $0 }
}

private struct Noise {
    var state: UInt64 = 0x2545_F491_4F6C_DD1D

    /// A value from -1 to 1.
    mutating func next() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(state >> 11) / Double(1 << 52) - 1
    }
}

@Test func toneOfAKnownLengthGivesThatLength() throws {
    let quality = try #require(NoteQuality.measure(run(seconds: 1.8)))
    #expect(abs(quality.voicedSeconds - 1.8) < 1e-9)
    #expect(abs(quality.longestRunSeconds - 1.8) < 1e-9)
    #expect(NoteQuality.measure([]) == nil)
    #expect(NoteQuality.measure(run(seconds: 1) { _ in nil }) == nil)
}

@Test func toneWithABreakGivesTheLongestRunAndTwoAbsentSamplesAreNoBreak() throws {
    #expect(NoteQuality.bridgedSamples == 2)
    func tone(absent: Int) -> [VoiceSample] {
        let gap = Double(absent) * interval
        return run(from: 1, seconds: 0.8) + run(from: 1.8, seconds: gap) { _ in nil } + run(from: 1.8 + gap, seconds: 1.2)
    }

    let broken = try #require(NoteQuality.measure(tone(absent: 3)))
    #expect(abs(broken.voicedSeconds - 2.0) < 1e-9)
    #expect(abs(broken.longestRunSeconds - 1.2) < 1e-9)

    let bridged = try #require(NoteQuality.measure(tone(absent: 2)))
    #expect(abs(bridged.voicedSeconds - 2.0) < 1e-9)
    #expect(abs(bridged.longestRunSeconds - 2.02) < 1e-9)

    // A sample that is not in the list is absent in the same way as a sample with no pitch.
    let dropped = try #require(NoteQuality.measure(tone(absent: 3).filter { $0.hz != nil }))
    #expect(abs(dropped.longestRunSeconds - 1.2) < 1e-9)
}

@Test func knownAmplitudeGivesTheLevelAndAKnownLevelChangeGivesTheSteadiness() throws {
    // A sine with an amplitude of 0.5 has an RMS of 0.5 / √2, which is -9.03 dBFS.
    let steady = try #require(NoteQuality.measure(run(seconds: 1, level: 0.5 / 2.0.squareRoot())))
    #expect(abs(steady.levelDBFS + 9.03) < 0.01)
    #expect(abs(steady.steadinessDB) < 1e-9)

    // Half of the note at -13.98 dBFS and half 6.02 dB lower. The mean of the dB values is -16.99; the mean of the power is -16.02.
    let changed = try #require(NoteQuality.measure(run(from: 1, seconds: 1, level: 0.2) + run(from: 2, seconds: 1, level: 0.1)))
    #expect(abs(changed.levelDBFS + 16.99) < 0.01)
    #expect(abs(changed.steadinessDB - 3.01) < 0.01)

    // The level of a sample with no pitch does not count.
    let withSilence = try #require(NoteQuality.measure(run(from: 1, seconds: 1, level: 0.2) + run(from: 2, seconds: 1, level: 0.0001) { _ in nil }))
    #expect(abs(withSilence.levelDBFS + 13.98) < 0.01)
    #expect(abs(withSilence.steadinessDB) < 1e-9)
}

@Test func vibratoOfAKnownRateAndExtentGivesBoth() throws {
    let found = try #require(NoteQuality.measure(vibrato(rate: 5.5, extent: 40, seconds: 2))?.vibrato)
    #expect(abs(found.rateHz - 5.5) < rateTolerance)
    #expect(abs(found.extentCents - 40) < extentTolerance)

    let onAGlide = try #require(NoteQuality.measure(vibrato(rate: 6, extent: 25, seconds: 1.5, glide: 100))?.vibrato)
    #expect(abs(onAGlide.rateHz - 6) < rateTolerance)
    #expect(abs(onAGlide.extentCents - 25) < extentTolerance)

    var noise = Noise()
    let withNoise = try #require(NoteQuality.measure(run(seconds: 1.5) { 40 * sin(2 * .pi * 5.5 * $0) + 12 * noise.next() })?.vibrato)
    #expect(abs(withNoise.rateHz - 5.5) < rateTolerance)
    #expect(abs(withNoise.extentCents - 40) < extentTolerance)
}

@Test(arguments: [4.0, 8.0])
func vibratoAtALimitOfTheRateRangeIsFound(rate: Double) throws {
    #expect(VibratoDetector.rates == 4.0...8.0)
    #expect(VibratoDetector.rateTolerance == 0.1)
    for tempo in [1.0, 0.75, 0.5] {
        for seconds in [1.0, 1.3, 2.0] {
            let found = try #require(NoteQuality.measure(run(seconds: seconds * tempo) { 30 * sin(2 * .pi * rate * $0 / tempo) }, rate: tempo)?.vibrato)
            #expect(abs(found.rateHz - rate) < rateTolerance)
            #expect(abs(found.extentCents - 30) < extentTolerance)
        }
    }
}

@Test(arguments: [2.0, 3.0, 3.5, 3.8, 8.2, 8.5, 10.0, 12.0])
func cycleOutsideTheRateRangeIsNoVibrato(rate: Double) throws {
    for seconds in [1.0, 2.0] {
        let quality = try #require(NoteQuality.measure(vibrato(rate: rate, extent: 40, seconds: seconds)))
        #expect(quality.vibrato == nil)
    }
}

@Test func pitchWithNoRegularCycleGivesNoVibrato() throws {
    func found(_ cents: (Double) -> Double) throws -> Vibrato? {
        try #require(NoteQuality.measure(run(seconds: 2, cents: { cents($0) }))).vibrato
    }
    #expect(try found({ _ in 0 }) == nil)
    #expect(try found({ 150 * $0 }) == nil)
    #expect(try found({ $0 < 1 ? 0 : 100 }) == nil)
    #expect(try found({ $0 < 0.6 ? 0 : 200 }) == nil)

    var noise = Noise()
    for _ in 0..<20 {
        let random = try found({ _ in 35 * noise.next() })
        #expect(random == nil)
        let step = try found({ ($0 < 1 ? 0 : 100) + 10 * noise.next() })
        #expect(step == nil)
    }
    var drift = 0.0
    let walk = try found({ _ in
        drift += 6 * noise.next()
        return drift
    })
    #expect(walk == nil)
}

@Test func wobbleOfOneSecondWithNoRegularCycleGivesNoVibrato() throws {
    func found(_ rate: (Double) -> Double) throws -> Vibrato? {
        var phase = 0.0
        return try #require(NoteQuality.measure(run(seconds: 1) { time in
            phase += 2 * .pi * rate(time) * interval
            return 40 * sin(phase)
        })).vibrato
    }
    // The rate changes from 5 Hz to 7 Hz in the middle of the note.
    #expect(try found({ $0 < 0.5 ? 5 : 7 }) == nil)
    // The rate rises from 4 Hz to 9 Hz through the note.
    #expect(try found({ 4 + 5 * $0 }) == nil)
    #expect(try found({ _ in 6 }) != nil)
}

@Test(arguments: [2, 3])
func octaveErrorsOfTheDetectorInANoteGiveNoVibrato(count: Int) throws {
    #expect(VibratoDetector.maximumStepCents == 300)
    // The detector reads the pitch one octave low for `width` samples, `count` times at a distance of 0.2 s.
    for width in [1, 2, 4] {
        let quality = try #require(NoteQuality.measure(run(seconds: 1.5) { time in
            let slot = Int((time / interval).rounded())
            let isError = (0..<count).contains { slot >= 30 + 20 * $0 && slot < 30 + 20 * $0 + width }
            return isError ? -1200 : 0
        }))
        #expect(quality.vibrato == nil, "\(count) errors of \(width) samples")
    }
    // A vibrato of the largest extent and rate has no step above the limit, also at half of the tempo.
    let fast = try #require(NoteQuality.measure(run(seconds: 2) { 190 * sin(2 * .pi * 8 * $0 / 0.5) }, rate: 0.5)?.vibrato)
    #expect(abs(fast.rateHz - 8) < rateTolerance)
}

@Test(arguments: [4.0, 5.0, 6.0])
func pitchCorrectionWithTwoCyclesOfOvershootGivesNoVibrato(rate: Double) throws {
    // The voice goes 200 cents up at 0.2 s and swings around the new pitch for two cycles.
    for decay in [0.15, 0.25] {
        let quality = try #require(NoteQuality.measure(run(seconds: 1.5) { time in
            let after = time - 0.2
            guard after >= 0 else { return 0 }
            let swing = after <= 2 / rate ? exp(-after / decay) * cos(2 * .pi * rate * after) : 0
            return 200 - 200 * swing
        }))
        #expect(quality.vibrato == nil, "a decay of \(decay) s")
    }
}

@Test func cycleAboveTheExtentLimitIsNoVibrato() throws {
    #expect(VibratoDetector.maximumExtentCents == 200)
    let wide = try #require(NoteQuality.measure(vibrato(rate: 6, extent: 190, seconds: 2))?.vibrato)
    #expect(abs(wide.extentCents - 190) < extentTolerance)
    for extent in [210.0, 250, 400] {
        #expect(try #require(NoteQuality.measure(vibrato(rate: 6, extent: extent, seconds: 2))).vibrato == nil)
    }
}

@Test func shortNoteAndASmallCycleGiveNoVibrato() throws {
    #expect(VibratoDetector.minimumRunSeconds == 1)
    #expect(VibratoDetector.minimumExtentCents == 10)
    #expect(try #require(NoteQuality.measure(vibrato(rate: 5.5, extent: 40, seconds: 0.99))).vibrato == nil)
    #expect(try #require(NoteQuality.measure(vibrato(rate: 5.5, extent: 40, seconds: 1.0))).vibrato != nil)
    #expect(try #require(NoteQuality.measure(vibrato(rate: 5.5, extent: 8, seconds: 2))).vibrato == nil)
    #expect(try #require(NoteQuality.measure(vibrato(rate: 5.5, extent: 12, seconds: 2))).vibrato != nil)

    // Two runs of 0.7 s with a break between them: no run is long enough.
    let broken = vibrato(rate: 5.5, extent: 40, seconds: 1.5).filter { $0.time < 1.7 || $0.time > 1.8 }
    #expect(try #require(NoteQuality.measure(broken)).vibrato == nil)
}

/// A tone with a vibrato of its frequency, as a voice has it.
private func vibratoTone(hz: Double, rate: Double, extent: Double, seconds: Double, sampleRate: Double, amplitude: Double) -> [Float] {
    var phase = 0.0
    return (0..<Int(seconds * sampleRate)).map { index in
        let time = Double(index) / sampleRate
        phase += 2 * Double.pi * hz * pow(2, extent * sin(2 * .pi * rate * time) / 1200) / sampleRate
        return Float(amplitude * sin(phase))
    }
}

private func flatReference(hz: Double, seconds: Double, notes: [Note]) -> Analysis {
    Analysis(
        interval: interval,
        samples: (0..<Int(seconds / interval)).map { PitchSample(time: Double($0) * interval, hz: hz, confidence: 0.95) },
        notes: notes
    )
}

@Test func sungToneWithVibratoGivesItsLengthItsLevelAndItsVibratoThroughTheLivePitchPath() throws {
    let signal = vibratoTone(hz: 220, rate: 5.5, extent: 40, seconds: 3, sampleRate: 48_000, amplitude: 0.5)
    var tracker = LivePitchTracker(sampleRate: 48_000)
    let reference = flatReference(hz: 220, seconds: 3, notes: [Note(start: 0.2, end: 2.8, hz: 220, uncertain: false)])
    var session = PracticeSession(reference: reference)
    session.start()
    for start in stride(from: 0, to: signal.count, by: 4800) {
        session.add(tracker.add(Array(signal[start..<start + 4800]), time: Double(start) / 48_000))
    }
    let scoresBefore = session.scores()

    let quality = try #require(NoteQuality.ofNotes(reference.notes, samples: session.samples, interval: reference.interval)[0])
    #expect(abs(quality.voicedSeconds - 2.6) < 0.03)
    #expect(abs(quality.longestRunSeconds - 2.6) < 0.03)
    #expect(abs(quality.levelDBFS + 9.03) < 0.5)
    #expect(quality.steadinessDB < 0.5)
    let found = try #require(quality.vibrato)
    #expect(abs(found.rateHz - 5.5) < rateTolerance)
    #expect(abs(found.extentCents - 40) < extentTolerance)
    print("note quality through the live path: \(quality)")

    #expect(session.scores() == scoresBefore)
    #expect(session.result.scores == scoresBefore)
}

private func sample(_ time: Double, cents: Double? = 0, level: Double = 0.1, pass: Int? = nil) -> ComparisonSample {
    ComparisonSample(time: time, hz: cents.map { 220 * pow(2, $0 / 1200) }, referenceHz: 220, level: level, confidence: 0.9, pass: pass)
}

private func samples(from start: Double, to end: Double, level: Double = 0.1, pass: Int? = nil, cents: (Double) -> Double? = { _ in 0 }) -> [ComparisonSample] {
    (Int((start / interval).rounded())..<Int((end / interval).rounded())).map {
        let time = Double($0) * interval
        return sample(time, cents: cents(time - start), level: level, pass: pass)
    }
}

@Test func eachNoteOfASessionGetsTheValuesOfItsOwnSamples() throws {
    let notes = [
        Note(start: 1, end: 2.5, hz: 220, uncertain: false),
        Note(start: 3, end: 4, hz: 220, uncertain: false),
        Note(start: 5, end: 6, hz: 220, uncertain: false),
    ]
    let voice = samples(from: 0.5, to: 2.5) { 30 * sin(2 * .pi * 6 * $0) }
        + samples(from: 2.5, to: 3.4, level: 0.05) { _ in nil }
        + samples(from: 3.4, to: 4.2, level: 0.2)
        + samples(from: 5, to: 6) { _ in nil }
    let qualities = NoteQuality.ofNotes(notes, samples: voice)
    #expect(qualities.count == 3)

    let first = try #require(qualities[0])
    #expect(abs(first.voicedSeconds - 1.5) < 1e-9)
    #expect(abs(first.levelDBFS + 20) < 0.01)
    #expect(abs(try #require(first.vibrato).rateHz - 6) < rateTolerance)
    let second = try #require(qualities[1])
    #expect(abs(second.voicedSeconds - 0.6) < 1e-9)
    #expect(abs(second.levelDBFS + 13.98) < 0.01)
    #expect(second.vibrato == nil)
    #expect(qualities[2] == nil)
}

@Test func eachPassOfASectionGetsTheValuesOfItsOwnSamples() throws {
    let section = try SongSection(start: 1, end: 3)
    let note = Note(start: 1, end: 3, hz: 220, uncertain: false)
    let passes = (1...2).map {
        SectionPass(number: $0, section: section, isComplete: true, notes: [SectionNoteScore(index: 4, note: note, score: nil)])
    }
    let voice = samples(from: 1, to: 2.2, level: 0.1, pass: 1) + samples(from: 1, to: 3, level: 0.2, pass: 2) { 50 * sin(2 * .pi * 5 * $0) }
    let qualities = NoteQuality.ofPasses(passes, samples: voice)
    #expect(qualities.map(\.count) == [1, 1])

    let first = try #require(qualities[0][0])
    #expect(abs(first.voicedSeconds - 1.2) < 1e-9)
    #expect(abs(first.levelDBFS + 20) < 0.01)
    #expect(first.vibrato == nil)
    let second = try #require(qualities[1][0])
    #expect(abs(second.voicedSeconds - 2) < 1e-9)
    #expect(abs(second.levelDBFS + 13.98) < 0.01)
    #expect(abs(try #require(second.vibrato).extentCents - 50) < extentTolerance)

    // All samples together: the last sample of a song time counts, as in the scores.
    let together = try #require(NoteQuality.ofNotes([note], samples: voice)[0])
    #expect(abs(together.levelDBFS + 13.98) < 0.01)
}

@Test func noteInProgressKeepsItsValuesUntilTheNextNoteStarts() throws {
    let notes = [
        Note(start: 1, end: 2, hz: 220, uncertain: false),
        Note(start: 2.2, end: 2.3, hz: 220, uncertain: true),
        Note(start: 3, end: 4, hz: 220, uncertain: false),
    ]
    let voice = samples(from: 0.5, to: 1.8) + samples(from: 1.8, to: 3.5) { _ in nil } + samples(from: 3.5, to: 3.8, level: 0.2)
    func quality(until time: Double) -> NoteQuality? {
        NoteQuality.inProgress(notes: notes, samples: voice.filter { $0.time < time - 1e-9 })
    }

    #expect(quality(until: 0.9) == nil)
    #expect(abs(try #require(quality(until: 1.5)).longestRunSeconds - 0.5) < 1e-9)
    let ended = try #require(quality(until: 2.0))
    #expect(abs(ended.longestRunSeconds - 0.8) < 1e-9)
    #expect(quality(until: 2.25) == ended)
    #expect(quality(until: 2.99) == ended)
    #expect(quality(until: 3.2) == nil)
    let next = try #require(quality(until: 3.7))
    #expect(abs(next.longestRunSeconds - 0.2) < 1e-9)
    #expect(abs(next.levelDBFS + 13.98) < 0.01)
}

/// At a lower tempo the engine gives one sample for each interval of song, which is `interval / rate` of real time.
@Test(arguments: [0.5, 0.75, 307.0 / 512])
func noteAtALowerTempoGivesItsLengthAndItsVibratoInRealTime(rate: Double) throws {
    // The voice holds the note for 2.4 s with a vibrato of 5.5 Hz. In the song, the note has 2.4 s times the rate.
    let note = Note(start: 1, end: 1 + 2.4 * rate, hz: 220, uncertain: false)
    let voice = samples(from: note.start, to: note.end) { 40 * sin(2 * .pi * 5.5 * $0 / rate) }
    let quality = try #require(NoteQuality.ofNotes([note], samples: voice, rate: rate)[0])
    #expect(abs(quality.voicedSeconds - 2.4) < interval / rate)
    #expect(abs(quality.longestRunSeconds - 2.4) < interval / rate)
    let found = try #require(quality.vibrato)
    #expect(abs(found.rateHz - 5.5) < rateTolerance)
    #expect(abs(found.extentCents - 40) < extentTolerance)

    #expect(NoteQuality.inProgress(notes: [note], samples: voice, rate: rate) == quality)
    let pass = SectionPass(number: 1, section: try SongSection(start: 1, end: 3), isComplete: true, notes: [SectionNoteScore(index: 0, note: note, score: nil)])
    #expect(NoteQuality.ofPasses([pass], samples: voice.map { sample in
        var sample = sample
        sample.pass = 1
        return sample
    }, rate: rate) == [[quality]])

    // A cycle of 3 Hz of the voice is 6 Hz in the time of the song at half of the tempo. It is no vibrato.
    let slowCycle = samples(from: note.start, to: note.end) { 40 * sin(2 * .pi * 3 * $0 / rate) }
    #expect(try #require(NoteQuality.ofNotes([note], samples: slowCycle, rate: rate)[0]).vibrato == nil)
}

@Test func takeGivesTheRateThatItsSongPlayedAt() {
    let date = Date(timeIntervalSince1970: 1_798_567_200)
    let settings = PracticeSettings(transposeSemitones: 0, tempoPercent: 60)
    #expect(TakeInfo(id: "a", date: date, settings: settings, timeline: TakeTimeline(rate: 0.75)).playbackRate == 0.75)
    // A take with no rate in its timeline gets the rate step of its tempo, as the playback of the take does.
    #expect(TakeInfo(id: "a", date: date, settings: settings, timeline: TakeTimeline(rate: 0)).playbackRate == 307.0 / 512)
    #expect(TakeInfo(id: "a", date: date).playbackRate == 1)
}

/// The text of a `take.json` as the program wrote it before it measured the quality of a note.
private func earlierTakeFile() -> String {
    let voice = (100..<300).map { slot -> String in
        let time = Double(slot) / 100
        let cents = 40 * sin(2 * .pi * 5.5 * (time - 1))
        let hz = 220 * pow(2, cents / 1200)
        return #"{"cents":\#(cents),"confidence":0.9,"hz":\#(hz),"level":0.1,"note":{"name":"A","octave":3},"referenceHz":220,"time":\#(time)}"#
    }
    return #"{"date":"2026-11-30T18:00:00Z","delay":{"inputLatency":0.01,"offset":0,"outputLatency":0.02},"id":"20261130T180000Z-aaaaaaaa","passCount":0,"passes":[],"#
        + #""samples":[\#(voice.joined(separator: ","))],"scores":[{"meanAbsCents":25.5,"medianSignedCents":0.5,"percentInTolerance":41}],"#
        + #""settings":{"tempoPercent":100,"transposeSemitones":0},"#
        + #""timeline":{"end":3,"rate":1,"runs":[{"plays":true,"songTime":0,"stream":0}],"unitLatency":0,"voiceStart":0},"toleranceCents":25}"#
}

@Test func earlierTakeFileGivesTheValuesAndItsBytesDoNotChange() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("pitch-quality-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let library = Library(root: root)
    let folder = library.folder(ofTake: "20261130T180000Z-aaaaaaaa", song: "song")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent(Library.takeFile)
    let bytes = Data(earlierTakeFile().utf8)
    try bytes.write(to: file)

    let take = try library.take("20261130T180000Z-aaaaaaaa", of: "song")
    #expect(take.samples.count == 200)
    #expect(take.scores == [NoteScore(medianSignedCents: 0.5, meanAbsCents: 25.5, percentInTolerance: 41)])
    let quality = try #require(NoteQuality.ofNotes([Note(start: 1, end: 3, hz: 220, uncertain: false)], samples: take.samples)[0])
    #expect(abs(quality.voicedSeconds - 2) < 1e-9)
    #expect(abs(quality.longestRunSeconds - 2) < 1e-9)
    #expect(abs(quality.levelDBFS + 20) < 0.01)
    #expect(abs(quality.steadinessDB) < 1e-9)
    let found = try #require(quality.vibrato)
    #expect(abs(found.rateHz - 5.5) < rateTolerance)
    #expect(abs(found.extentCents - 40) < extentTolerance)

    #expect(try Data(contentsOf: file) == bytes)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [Library.takeFile])

    // A take that the program saves now holds no field for the quality.
    try library.save(take, of: "song")
    let saved = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    let earlier = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    #expect(Set(saved.keys) == Set(earlier.keys))
    let savedSample = try #require((saved["samples"] as? [[String: Any]])?.first)
    #expect(Set(savedSample.keys) == ["cents", "confidence", "hz", "level", "note", "referenceHz", "time"])
}

/// The cost is a printed number only. A machine with a different speed must not change the result of the test.
@Test func costOfTheMeasurementIsPrinted() throws {
    let clock = ContinuousClock()
    let live = samples(from: 1, to: 4) { 40 * sin(2 * .pi * 5.5 * $0) }
    let notes = [Note(start: 1, end: 4, hz: 220, uncertain: false)]
    var found = 0
    let liveCost = clock.measure {
        for _ in 0..<100 where NoteQuality.inProgress(notes: notes, samples: live)?.vibrato != nil {
            found += 1
        }
    }
    #expect(found == 100)
    print("note quality cost: one live note of 3 s: \(liveCost / 100)")

    // A take of a song of 15 minutes: 90 000 samples and 450 notes of 1.8 s.
    let songNotes = (0..<450).map { Note(start: Double($0) * 2, end: Double($0) * 2 + 1.8, hz: 220, uncertain: false) }
    let take = samples(from: 0, to: 900) { 40 * sin(2 * .pi * 5.5 * $0) }
    var qualities: [NoteQuality?] = []
    let takeCost = clock.measure { qualities = NoteQuality.ofNotes(songNotes, samples: take) }
    #expect(qualities.count == 450)
    #expect(qualities.allSatisfy { $0?.vibrato != nil })
    print("note quality cost: one take of 15 minutes with 450 notes: \(takeCost)")
}
