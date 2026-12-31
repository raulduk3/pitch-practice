import AppKit
import Foundation
import SwiftUI
import Testing
import PitchAudio
import PitchCore
@testable import PitchPractice

private let interval = 0.01
private let song = Song(id: "quality", title: "Tone", duration: 3, state: .ready, originalFile: "Tone.wav")

private let held = NoteQuality(voicedSeconds: 2.1, longestRunSeconds: 1.8, levelDBFS: -18.2, steadinessDB: 1.23, vibrato: Vibrato(rateHz: 5.62, extentCents: 35.4))
private let plain = NoteQuality(voicedSeconds: 0.62, longestRunSeconds: 0.62, levelDBFS: -31.6, steadinessDB: 4.06)

@Test func textsOfTheQualityOfANoteAreShortAndPlain() {
    #expect(QualityText.readout(held).map(\.caption) == ["Held", "Strength", "Vibrato"])
    #expect(QualityText.readout(held).map(\.value) == ["1.8 s", "-18 dBFS, steady ±1.2 dB", "5.6 Hz, ±35 cents"])
    #expect(QualityText.readout(plain).map(\.value) == ["0.6 s", "-32 dBFS, steady ±4.1 dB", "none"])
    #expect(QualityText.readout(nil).map(\.value) == [PracticeText.none, PracticeText.none, PracticeText.none])

    #expect(QualityText.cells(held) == ["1.8 of 2.1 s", "-18 dBFS ±1.2 dB", "5.6 Hz ±35 cents"])
    #expect(QualityText.cells(plain) == ["0.6 s", "-32 dBFS ±4.1 dB", "None"])
    #expect(QualityText.cells(nil) == [PracticeText.none, PracticeText.none, PracticeText.none])
    // 9.96 s and 10.04 s are the same text, and 2.94 s and 2.96 s differ by less than 0.05 s, so the row shows one value.
    #expect(QualityText.length(NoteQuality(voicedSeconds: 10.04, longestRunSeconds: 9.96, levelDBFS: -20, steadinessDB: 0)) == "10.0 s")
    #expect(QualityText.length(NoteQuality(voicedSeconds: 2.96, longestRunSeconds: 2.94, levelDBFS: -20, steadinessDB: 0)) == "2.9 s")

    let readout = NoteDisplayReadout(content: NoteDisplayContent(quality: held))
    #expect(readout.spoken.hasSuffix("held 1.8 s, strength -18 dBFS, steady ±1.2 dB, vibrato 5.6 Hz, ±35 cents"))
}

/// A tone of 220 Hz with a vibrato of 5.5 Hz and 40 cents, in pieces of 0.1 s at 48 000 Hz.
private func vibratoPieces(count: Int) -> [[Float]] {
    var phase = 0.0
    let signal = (0..<count * 4800).map { index -> Float in
        let time = Double(index) / 48_000
        phase += 2 * Double.pi * 220 * pow(2, 40 * sin(2 * .pi * 5.5 * time) / 1200) / 48_000
        return Float(0.5 * sin(phase))
    }
    return (0..<count).map { Array(signal[$0 * 4800..<($0 + 1) * 4800]) }
}

/// The images are the visual proof of the practice view with the quality of a note, with no person, no microphone and no window.
@MainActor
@Test func practiceShowsTheQualityOfTheNoteInProgressAndOfEachNoteAfterTheSession() async throws {
    let microphone = SentMicrophone()
    var engines: [PracticeEngine] = []
    let model = PracticeModel(song: song, dependencies: PracticeModel.Dependencies(
        load: { _ in toneMaterial(seconds: 3) },
        permission: { true },
        makeEngine: {
            let engine = try PracticeEngine(song: $0.audio, analysis: $0.analysis, microphone: microphone, output: .offline, toleranceCents: $1)
            engines.append(engine)
            return engine
        }
    ))
    await model.load()
    await model.start()
    #expect(model.quality == nil)

    let pieces = vibratoPieces(count: 37)
    func sing(_ blocks: Range<Int>) throws {
        for block in blocks {
            _ = try engines[0].render(frameCount: 4410)
            microphone.send(MicrophoneBuffer(samples: pieces[block], sampleRate: 48_000, time: Double(block) / 10))
        }
    }

    try sing(0..<20)
    model.refresh()
    #expect(model.state == .playing)
    let live = try #require(model.quality)
    #expect(live.longestRunSeconds > 1.5)
    #expect(live.longestRunSeconds < 2.05)
    #expect(abs(live.levelDBFS + 9.03) < 0.5)
    let liveVibrato = try #require(live.vibrato)
    #expect(abs(liveVibrato.rateHz - 5.5) < 0.25)
    #expect(abs(liveVibrato.extentCents - 40) < 5)
    for (width, height, name) in [(640.0, 560.0, "quality-practice-live-minimum"), (900.0, 760.0, "quality-practice-live")] {
        for scheme in [ColorScheme.light, .dark] {
            _ = try controlImage(of: PracticeView(model: model) {}, width: width, height: height, scheme: scheme, name: name)
        }
    }

    try sing(20..<37)
    model.refresh()
    #expect(model.state == .finished)
    #expect(model.rows.count == 1)
    let row = try #require(model.rows.first)
    #expect(row.score == model.result?.scores[0])
    let quality = try #require(row.quality)
    #expect(quality.voicedSeconds > 2.5)
    #expect(quality.voicedSeconds <= row.note.end - row.note.start + 0.011)
    #expect(abs(quality.levelDBFS + 9.03) < 0.5)
    #expect(abs(try #require(quality.vibrato).rateHz - 5.5) < 0.25)
    // The readout keeps the values of the last note after the end of the session.
    #expect(model.quality == quality)

    for (width, height, name) in [(640.0, 560.0, "quality-practice-minimum"), (900.0, 760.0, "quality-practice")] {
        for scheme in [ColorScheme.light, .dark] {
            let bitmap = try controlImage(of: PracticeView(model: model) {}, width: width, height: height, scheme: scheme, name: name)
            #expect(bitmap.pixelsWide >= Int(width))
        }
    }
}

/// The song plays at half of its tempo, so the voice has two seconds for each second of song.
@MainActor
@Test func practiceAtALowerTempoGivesTheLengthAndTheVibratoInRealTime() async throws {
    let microphone = SentMicrophone()
    var engines: [PracticeEngine] = []
    let model = PracticeModel(song: song, dependencies: PracticeModel.Dependencies(
        load: { _ in toneMaterial(seconds: 3) },
        permission: { true },
        makeEngine: {
            let engine = try PracticeEngine(song: $0.audio, analysis: $0.analysis, microphone: microphone, output: .offline, toleranceCents: $1)
            engines.append(engine)
            return engine
        }
    ))
    await model.load()
    model.setTempo(50)
    await model.start()
    #expect(engines[0].playbackRate == 0.5)

    let pieces = vibratoPieces(count: 72)
    func sing(_ blocks: Range<Int>) throws {
        for block in blocks {
            _ = try engines[0].render(frameCount: 4410)
            microphone.send(MicrophoneBuffer(samples: pieces[block], sampleRate: 48_000, time: Double(block) / 10))
        }
    }

    try sing(0..<30)
    model.refresh()
    #expect(model.state == .playing)
    let live = try #require(model.quality)
    #expect(live.longestRunSeconds > 2.5)
    #expect(live.longestRunSeconds < 3.05)
    let liveVibrato = try #require(live.vibrato)
    #expect(abs(liveVibrato.rateHz - 5.5) < 0.25)
    #expect(abs(liveVibrato.extentCents - 40) < 5)

    try sing(30..<72)
    model.refresh()
    #expect(model.state == .finished)
    let row = try #require(model.rows.first)
    let quality = try #require(row.quality)
    let voiceSeconds = 2 * (row.note.end - row.note.start)
    #expect(quality.voicedSeconds > voiceSeconds - 0.5)
    #expect(quality.voicedSeconds <= voiceSeconds + 0.021)
    #expect(quality.longestRunSeconds > voiceSeconds - 0.5)
    let found = try #require(quality.vibrato)
    #expect(abs(found.rateHz - 5.5) < 0.25)
    #expect(abs(found.extentCents - 40) < 5)
    print("note quality at a tempo of 50 %: \(quality)")
}

/// The images are the visual proof of the note table of a session with the quality of each note.
@MainActor
@Test(arguments: [ColorScheme.light, ColorScheme.dark])
func noteTableOfASessionShowsTheQualityOfEachNoteAtEachWidth(scheme: ColorScheme) throws {
    let rows = [
        NoteRow(id: 1, note: Note(start: 2, end: 4.4, hz: 293.66, uncertain: false), score: NoteScore(medianSignedCents: 12, meanAbsCents: 18, percentInTolerance: 74), quality: plain),
        NoteRow(id: 2, note: Note(start: 4.6, end: 6.9, hz: 329.63, uncertain: false), score: NoteScore(medianSignedCents: -31, meanAbsCents: 33, percentInTolerance: 20), quality: held),
        NoteRow(id: 3, note: Note(start: 9, end: 9.6, hz: 440, uncertain: false), score: NoteScore(medianSignedCents: nil, meanAbsCents: nil, percentInTolerance: 0)),
    ]
    #expect(ScoreList.scoreCells(rows[1]) == ["2", "0:04", "E4", "-31 cents", "+33 cents", "20 %"])
    #expect(ScoreList.scoreCells(rows[2]) == ["3", "0:09", "A4", "No voice", "", "0 %"])
    #expect(QualityText.narrowRows(id: 2, scores: ScoreList.scoreCells(rows[1]), quality: held).map(\.cells) == [
        ScoreList.scoreCells(rows[1]),
        ["", "", "", "Held 1.8 of 2.1 s", "-18 dBFS ±1.2 dB", "Vibrato 5.6 Hz ±35 cents"],
    ])
    // 868 and 608 are the widths of the table in a window of the normal and of the minimum width.
    for (width, name) in [(868.0, "quality-scores"), (608.0, "quality-scores-minimum")] {
        let bitmap = try controlImage(of: ScoreList(rows: rows), width: width, height: 200, scheme: scheme, name: name)
        #expect(bitmap.pixelsWide >= Int(width))
    }
    let unclear = NoteRow(id: 4, note: Note(start: 10, end: 10.8, hz: 493.88, uncertain: true), score: nil, quality: plain)
    _ = try controlImage(of: ScoreList(rows: rows + [unclear]), width: 868, height: 240, scheme: scheme, name: "quality-scores-remark")
}

private func melody() -> Analysis {
    let steps: [(Double, Double, Double)] = [(1.0, 1.8, 60), (2.0, 4.4, 62), (4.6, 5.3, 64), (5.5, 7.6, 67)]
    var hz = [Double?](repeating: nil, count: 800)
    for (start, end, semitone) in steps {
        for slot in Int((start / interval).rounded())..<Int((end / interval).rounded()) {
            hz[slot] = Semitone.hz(semitone)
        }
    }
    return Analysis(
        interval: interval,
        samples: hz.enumerated().map { PitchSample(time: Double($0.offset) * interval, hz: $0.element, confidence: $0.element == nil ? 0.1 : 0.95) },
        notes: steps.map { Note(start: $0.0, end: $0.1, hz: Semitone.hz($0.2), uncertain: false) }
    )
}

/// A voice on the melody. `extent` is the vibrato of each note in cents, `level` its RMS; the third note has a break when `breaks` is true.
private func voice(_ analysis: Analysis, extent: [Double], level: [Double], breaks: Bool, pass: Int? = nil, until end: Double = .infinity) -> [ComparisonSample] {
    var samples: [ComparisonSample] = []
    for (index, note) in analysis.notes.enumerated() where note.start < end {
        for slot in Int((note.start / interval).rounded())..<Int((min(note.end, end) / interval).rounded()) {
            let time = Double(slot) * interval
            let isBreak = breaks && index == 2 && time >= 4.9 && time < 5.0
            let cents = 12 + extent[index] * sin(2 * .pi * 5.6 * (time - note.start))
            let swell = level[index] * (1 + 0.25 * sin(2 * .pi * 0.7 * time))
            samples.append(ComparisonSample(
                time: time,
                hz: isBreak ? nil : note.hz * pow(2, cents / 1200),
                referenceHz: note.hz,
                level: isBreak ? 0.002 : swell,
                confidence: isBreak ? 0.2 : 0.92,
                pass: pass
            ))
        }
    }
    return samples
}

/// The images are the visual proof of the readout with the quality of a note, at the normal and the minimum width.
@MainActor
@Test(arguments: [ColorScheme.light, ColorScheme.dark])
func readoutShowsTheQualityOfTheNoteAndFitsTheMinimumWidth(scheme: ColorScheme) throws {
    let analysis = melody()
    let live = voice(analysis, extent: [0, 35, 0, 60], level: [0.1, 0.12, 0.03, 0.2], breaks: true, until: 3.8)
    let quality = try #require(NoteQuality.inProgress(notes: analysis.notes, samples: live))
    #expect(QualityText.readout(quality).map(\.value) == ["1.8 s", "-19 dBFS, steady ±1.5 dB", "5.6 Hz, ±35 cents"])
    let content = NoteDisplayContent(analysis: analysis, phrases: Phrase.phrases(of: analysis.notes), live: live, latest: live.last, quality: quality, now: 3.8)
    var none = content
    none.quality = nil
    var widest = content
    widest.quality = NoteQuality(voicedSeconds: 28.8, longestRunSeconds: 28.8, levelDBFS: -28.4, steadinessDB: 12.6, vibrato: Vibrato(rateHz: 7.8, extentCents: 118))

    // 608 is the width of the display in a window of the minimum width.
    for (width, name) in [(868.0, "quality-readout"), (608.0, "quality-readout-minimum")] {
        let with = try image(of: NoteDisplayCanvas(content: content), width: width, height: 300, scheme: scheme, name: name)
        let without = try image(of: NoteDisplayCanvas(content: none), width: width, height: 300, scheme: scheme, name: "\(name)-none")
        let wide = try image(of: NoteDisplayCanvas(content: widest), width: width, height: 300, scheme: scheme, name: "\(name)-widest")
        let background = pixel(with, x: 2, y: 2)
        var differs = false
        for x in stride(from: 4.0, to: width, by: 1) where pixel(with, x: x, y: 54) != pixel(without, x: x, y: 54) {
            differs = true
        }
        #expect(differs)
        // No text of the widest values reaches the right edge, where the canvas cuts it.
        for bitmap in [with, wide] {
            for y in stride(from: 46.0, to: 62, by: 0.5) {
                #expect(pixel(bitmap, x: width - 1, y: y) == background)
                #expect(pixel(bitmap, x: width - 3, y: y) == background)
            }
        }
    }
}

/// The images are the visual proof of the note tables with the quality of each note.
@MainActor
@Test(arguments: [ColorScheme.light, ColorScheme.dark])
func noteTablesShowTheQualityOfEachNoteAtEachWidth(scheme: ColorScheme) throws {
    let analysis = melody()
    let section = try SongSection(start: 2, end: 7.6)
    let (part, indices) = analysis.cut(to: section)
    let first = voice(analysis, extent: [0, 20, 0, 0], level: [0.1, 0.06, 0.03, 0.1], breaks: true, pass: 1).filter { $0.time >= 2 }
    let second = voice(analysis, extent: [0, 35, 0, 60], level: [0.1, 0.12, 0.05, 0.2], breaks: false, pass: 2).filter { $0.time >= 2 }
    let passes = [first, second].enumerated().map { offset, samples in
        SectionPass(
            number: offset + 1,
            section: section,
            isComplete: true,
            notes: zip(indices, zip(part.notes, NoteScorer.score(reference: part, live: samples.map(\.pitchSample)))).map {
                SectionNoteScore(index: $0, note: $1.0, score: $1.1)
            }
        )
    }
    let loop = SectionLoopModel()
    loop.finish(PracticeResult(samples: first + second, scores: [], toleranceCents: 25, passes: passes))
    #expect(loop.qualities.map(\.count) == [3, 3])
    #expect(loop.shownPass?.number == 2)
    #expect(loop.shownQualities.map { QualityText.cells($0) } == [
        ["2.4 s", "-19 dBFS ±1.5 dB", "5.6 Hz ±35 cents"],
        ["0.7 s", "-26 dBFS ±1.5 dB", "None"],
        ["2.1 s", "-14 dBFS ±1.5 dB", "5.6 Hz ±60 cents"],
    ])
    loop.selectedPass = 1
    #expect(loop.shownQualities.map { QualityText.length($0) } == ["2.4 s", "0.3 of 0.6 s", "2.1 s"])
    #expect(loop.shownQualities[0]?.vibrato != nil)
    #expect(loop.shownQualities[2]?.vibrato == nil)
    loop.selectedPass = nil

    // The scores of a note are the same cells with and without the quality.
    let rows = SectionNoteTable.rows(passes[1], qualities: loop.shownQualities)
    #expect(rows.map { Array($0.cells.prefix(6)) } == passes[1].notes.map(SectionText.noteCells))
    #expect(rows.allSatisfy { $0.cells.count == 9 })

    for (width, name) in [(1240.0, "quality-passes-wide"), (868.0, "quality-passes"), (608.0, "quality-passes-minimum")] {
        let bitmap = try image(of: SectionPassesView(loop: loop), width: width, scheme: scheme, name: name)
        #expect(bitmap.pixelsWide == Int(width) * 2)
    }
}

/// The images are the visual proof of the quality of each note in two takes.
@MainActor
@Test(arguments: [ColorScheme.light, ColorScheme.dark])
func twoTakesShowTheQualityOfEachNoteInBothTakes(scheme: ColorScheme) throws {
    let analysis = melody()
    func take(_ id: String, at seconds: Double, _ samples: [ComparisonSample]) -> Take {
        Take(
            id: id,
            date: Date(timeIntervalSince1970: seconds),
            result: PracticeResult(samples: samples, scores: NoteScorer.score(reference: analysis, live: samples.map(\.pitchSample)), toleranceCents: 25),
            notes: analysis.notes,
            delay: DeviceDelay(),
            timeline: TakeTimeline(),
            audio: nil
        )
    }
    let early = take("20261229T180000Z-aaaaaaaa", at: 1_798_567_200, voice(analysis, extent: [0, 20, 0, 0], level: [0.1, 0.06, 0.03, 0.1], breaks: true))
    let late = take("20261231T180000Z-cccccccc", at: 1_798_740_000, voice(analysis, extent: [0, 35, 0, 60], level: [0.1, 0.12, 0.05, 0.2], breaks: false, until: 7.0))
    let comparison = TakeComparison(notes: analysis.notes, late, early)
    let pair = TakesModel.Pair(
        comparison: comparison,
        analysis: analysis,
        phrases: Phrase.phrases(of: analysis.notes),
        first: early.samples,
        second: late.samples,
        firstQuality: NoteQuality.ofNotes(analysis.notes, samples: early.samples),
        secondQuality: NoteQuality.ofNotes(analysis.notes, samples: late.samples)
    )
    #expect(QualityText.takeRows(comparison.rows[2], first: pair.firstQuality[2], second: pair.secondQuality[2]) == [
        ["3", "0:04.6", "E4", "Take 1", "0.3 of 0.6 s", "-30 dBFS ±1.6 dB", "None"],
        ["", "", "", "Take 2", "0.7 s", "-26 dBFS ±1.5 dB", "None"],
    ])
    #expect(QualityText.takeRows(comparison.rows[3], first: pair.firstQuality[3], second: pair.secondQuality[3])[1].suffix(3) == ["1.5 s", "-14 dBFS ±1.6 dB", "5.6 Hz ±60 cents"])

    // The readout at the time marker has the quality of the full note of the first take, as the note table has it.
    let content = TakeCurves.content(pair, at: 3.4)
    #expect(content.quality == pair.firstQuality[1])
    #expect(QualityText.readout(content.quality).map(\.value) == ["2.4 s", "-25 dBFS, steady ±1.5 dB", "5.6 Hz, ±20 cents"])

    for (width, name) in [(928.0, "quality-takes"), (608.0, "quality-takes-minimum")] {
        let bitmap = try controlImage(of: TakePairView(pair: pair).padding(8), width: width + 16, height: 780, scheme: scheme, name: name)
        #expect(bitmap.pixelsWide >= Int(width))
    }
}
