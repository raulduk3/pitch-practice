import Foundation
import SwiftUI
import Testing
import PitchAudio
import PitchCore
@testable import PitchPractice

private let song = Song(id: "a", title: "Tone", duration: 3, state: .ready, originalFile: "Tone.wav")

@MainActor
private final class Made {
    var engines: [PracticeEngine] = []
    let microphone = SentMicrophone()
}

@MainActor
private func model(_ made: Made, seconds: Double = 3) -> PracticeModel {
    PracticeModel(song: song, dependencies: PracticeModel.Dependencies(
        load: { _ in toneMaterial(seconds: seconds) },
        permission: { true },
        makeEngine: {
            let engine = try PracticeEngine(song: $0.audio, analysis: $0.analysis, microphone: made.microphone, output: .offline, toleranceCents: $1)
            made.engines.append(engine)
            return engine
        }
    ))
}

@MainActor
@Test func sectionBelowTheMinimumLengthStartsNoRepeatAndShowsAText() async {
    let model = model(Made())
    await model.load()
    let loop = model.sectionLoop
    #expect(loop.problem == nil)

    loop.setStart(0.5)
    loop.setEnd(1.2)
    #expect(loop.section == nil)
    #expect(loop.problem == "A section must be 1.0 s or longer.")
    loop.toggleRepeat()
    #expect(!loop.isRepeating)

    loop.setEnd(0.3)
    #expect(loop.problem == "The end of the section must be after its start.")

    loop.setEnd(1.5)
    #expect(loop.problem == nil)
    #expect(loop.section == (try? SongSection(start: 0.5, end: 1.5)))
    #expect(loop.marks == SectionMarks(start: 0.5, end: 1.5, isRepeating: false))

    loop.clear()
    #expect(loop.marks == SectionMarks())
}

@MainActor
@Test func markedSectionRepeatsUntilTheSingerStopsTheRepeatAndEachPassShowsItsScores() async throws {
    let made = Made()
    let model = model(made)
    await model.load()
    let loop = model.sectionLoop
    loop.setStart(0.5)
    loop.setEnd(1.5)
    loop.toggleRepeat()
    #expect(loop.isRepeating)

    await model.start()
    let engine = try #require(made.engines.first)
    #expect(model.state == .playing)

    // 2.3 s of clock: two passes of 1 s and 0.3 s of the third pass.
    try sing(engine, microphone: made.microphone, hz: 220, blocks: 0..<13)
    try sing(engine, microphone: made.microphone, hz: 220 * pow(2, 60.0 / 1200), blocks: 13..<23)
    model.refresh()
    #expect(abs(model.songTime - 0.8) < 1e-9)
    #expect(loop.passes.isEmpty)
    #expect(model.rows.isEmpty)

    loop.toggleRepeat()
    #expect(!loop.isRepeating)
    try sing(engine, microphone: made.microphone, hz: 220, blocks: 23..<33)
    model.refresh()
    #expect(abs(model.songTime - 1.8) < 1e-9)

    model.stop()
    #expect(model.state == .finished)
    #expect(loop.passes.map(\.number) == [1, 2, 3])
    #expect(loop.passes.map(\.isComplete) == [true, true, true])
    #expect(model.result?.passes == loop.passes)
    #expect(loop.shownPass?.number == 3)
    let first = try #require(loop.passes[0].summary.meanSignedCents)
    let second = try #require(loop.passes[1].summary.meanSignedCents)
    #expect(abs(first) < 5)
    #expect(second > 15)
    loop.selectedPass = 1
    #expect(loop.shownPass?.number == 1)

    let view = PracticeView(model: model) {}
    for (width, height, name) in [(640.0, 560.0, "practice-with-passes-minimum"), (900.0, 760.0, "practice-with-passes")] {
        let bitmap = try controlImage(of: view, width: width, height: height, scheme: .light, name: name)
        #expect(bitmap.pixelsWide >= Int(width))
    }
}

@MainActor
@Test func repeatThatIsOnAtTheStartPlaysFromTheStartOfTheSection() async throws {
    let made = Made()
    let model = model(made)
    await model.load()
    model.sectionLoop.setStart(1)
    model.sectionLoop.setEnd(2.5)
    model.sectionLoop.toggleRepeat()
    await model.start()
    _ = try made.engines[0].render(frameCount: 4410)
    model.refresh()
    #expect(abs(model.songTime - 1.1) < 1e-9)

    model.sectionLoop.setStart(0.2)
    _ = try made.engines[0].render(frameCount: 4410)
    model.refresh()
    #expect(abs(model.songTime - 0.3) < 1e-9)
    model.stop()
}

/// The length of the song is not a multiple of 0.01 s, so a rounded mark can be after its end.
@MainActor
@Test func aMarkAtTheEndOfTheSongStaysInTheSongAndKeepsTheRepeatAtTheStart() async {
    let model = model(Made(), seconds: 3.017)
    await model.load()
    let loop = model.sectionLoop
    loop.setStart(1)
    model.move(to: model.duration)
    loop.setEnd(model.heardTime)
    #expect(loop.end == model.duration)
    loop.toggleRepeat()

    await model.start()
    #expect(loop.isRepeating)
    #expect(loop.problem == nil)
    #expect(model.songTime == 1)
    loop.setEnd(99)
    #expect(loop.end == model.duration)
    #expect(loop.isRepeating)
    model.stop()
}

@Test func textsOfASectionArePlain() throws {
    #expect(SectionText.time(75.26) == "1:15.3")
    #expect(SectionText.time(nil) == PracticeText.none)
    #expect(SectionText.side(12.4) == "12 cents sharp")
    #expect(SectionText.side(-7.5) == "8 cents flat")
    #expect(SectionText.side(0.2) == "0 cents")
    #expect(SectionText.absoluteCents(18.6) == "19 cents")

    let pass = SectionPass(
        number: 2,
        section: try SongSection(start: 5.2, end: 8.9),
        isComplete: false,
        notes: [
            SectionNoteScore(
                index: 4,
                note: Note(start: 5.6, end: 7.4, hz: 392, uncertain: false),
                score: NoteScore(medianSignedCents: 31, meanAbsCents: 33, percentInTolerance: 20)
            ),
        ]
    )
    #expect(SectionText.passCells(pass) == ["2", "0:05.2 to 0:08.9", "33 cents", "31 cents sharp", "20 %", "Not complete"])
    #expect(SectionText.noteCells(pass.notes[0]) == ["5", "0:05.6", "G4", "31 cents sharp", "33 cents", "20 %"])
}

private func fixedPasses() throws -> [SectionPass] {
    let section = try SongSection(start: 5.2, end: 8.9)
    let notes = [
        (3, Note(start: 5.2, end: 5.3, hz: 349.23, uncertain: false)),
        (4, Note(start: 5.6, end: 7.4, hz: 392, uncertain: false)),
        (5, Note(start: 8.0, end: 8.08, hz: 493.88, uncertain: true)),
        (8, Note(start: 8.4, end: 8.9, hz: 329.63, uncertain: false)),
    ]
    func pass(_ number: Int, _ values: [(Double, Double, Double)?], complete: Bool = true) -> SectionPass {
        SectionPass(
            number: number,
            section: section,
            isComplete: complete,
            notes: zip(notes, values).map { note, value in
                SectionNoteScore(
                    index: note.0,
                    note: note.1,
                    score: note.1.uncertain ? nil : value.map {
                        NoteScore(medianSignedCents: $0.0, meanAbsCents: $0.1, percentInTolerance: $0.2)
                    } ?? NoteScore(medianSignedCents: nil, meanAbsCents: nil, percentInTolerance: 0)
                )
            }
        )
    }
    return [
        pass(1, [(-12, 18, 74), (38, 41, 22), nil, (-6, 11, 91)]),
        pass(2, [(-4, 9, 96), (21, 24, 58), nil, (3, 8, 97)]),
        pass(3, [(2, 7, 99), (9, 12, 93), nil, nil], complete: false),
    ]
}

/// The images are the visual proof of the section views with no person and no window.
@MainActor
@Test(arguments: [ColorScheme.light, ColorScheme.dark])
func passTablesAndSectionBandDrawFromFixedData(scheme: ColorScheme) throws {
    let passes = try fixedPasses()
    let tables = HStack(alignment: .top, spacing: 16) {
        SectionPassTable(passes: passes, selection: .constant(2))
        Divider()
        SectionNoteTable(pass: passes[1])
    }
    .padding(12)
    let bitmap = try image(of: tables, width: 900, scheme: scheme, name: "section-passes")
    #expect(bitmap.pixelsWide == 1800)
    #expect(bitmap.pixelsHigh > 200)

    let analysis = Analysis(
        interval: 0.01,
        samples: [],
        notes: [
            Note(start: 4.7, end: 5.3, hz: 349.23, uncertain: false),
            Note(start: 5.6, end: 7.4, hz: 392, uncertain: false),
            Note(start: 8.4, end: 9.2, hz: 329.63, uncertain: false),
            Note(start: 9.4, end: 10.4, hz: 440, uncertain: false),
        ]
    )
    let now = 6.5
    let size = CGSize(width: 900, height: 420)
    func display(_ marks: SectionMarks, name: String) throws -> NSBitmapImageRep {
        let content = NoteDisplayContent(analysis: analysis, phrases: Phrase.phrases(of: analysis.notes), now: now, marks: marks)
        return try image(of: NoteDisplayCanvas(content: content), width: size.width, height: size.height, scheme: scheme, name: name)
    }
    let plain = try display(SectionMarks(), name: "section-display-none")
    let marked = try display(SectionMarks(start: 5.2, end: 8.9, isRepeating: false), name: "section-display-marked")
    let repeating = try display(SectionMarks(start: 5.2, end: 8.9, isRepeating: true), name: "section-display-repeat")

    let drawing = NoteDisplayDrawing(content: NoteDisplayContent(analysis: analysis, now: now), palette: NoteDisplayPalette(scheme), size: size)
    func x(_ time: Double) -> Double { NoteDisplayDrawing.labelWidth + drawing.geometry.x(time: time, now: now) }
    let y = NoteDisplayDrawing.readoutHeight + 14
    #expect(pixel(marked, x: x(6), y: y) != pixel(plain, x: x(6), y: y))
    #expect(pixel(repeating, x: x(6), y: y) != pixel(marked, x: x(6), y: y))
    #expect(pixel(marked, x: x(9.6), y: y) == pixel(plain, x: x(9.6), y: y))
    #expect(pixel(marked, x: x(4.9), y: y) == pixel(plain, x: x(4.9), y: y))
    #expect(pixel(marked, x: x(5.2), y: y + 3) != pixel(plain, x: x(5.2), y: y + 3))
}
