import AppKit
import Foundation
import SwiftUI
import Testing
import PitchAudio
import PitchCore
@testable import PitchPractice

private let song = Song(id: "moves", title: "Moves", duration: 8, state: .ready, originalFile: "Moves.wav")

/// Four phrases. The third and the fourth have two notes, five semitones apart.
private let notes = [
    Note(start: 1, end: 2, hz: 220, uncertain: false),
    Note(start: 2.5, end: 3.5, hz: 220, uncertain: false),
    Note(start: 4, end: 5, hz: 220, uncertain: false),
    Note(start: 5, end: 5.5, hz: Semitone.hz(62), uncertain: false),
    Note(start: 6, end: 7, hz: 220, uncertain: false),
    Note(start: 7, end: 7.8, hz: Semitone.hz(52), uncertain: false),
]

private func moveMaterial() -> PracticeMaterial {
    let signal = sine(110, seconds: 8, sampleRate: 44_100)
    let audio = StereoAudio(left: signal, right: signal)
    return PracticeMaterial(
        audio: SongAudio(vocals: audio, accompaniment: audio),
        analysis: Analysis(
            interval: 0.01,
            samples: (0..<800).map { slot in
                let time = Double(slot) / 100
                return PitchSample(time: time, hz: notes.first { $0.start <= time && time < $0.end }?.hz, confidence: 1)
            },
            notes: notes
        )
    )
}

@MainActor
private final class Practice {
    let microphone = SentMicrophone()
    var engines: [PracticeEngine] = []
    private(set) var model: PracticeModel!
    private var block = 0

    init(library: Library? = nil) async {
        model = PracticeModel(song: song, dependencies: PracticeModel.Dependencies(
            load: { _ in moveMaterial() },
            permission: {
                try? await Task.sleep(for: .milliseconds(10))
                return true
            },
            makeEngine: { [unowned self] in
                let engine = try PracticeEngine(song: $0.audio, analysis: $0.analysis, microphone: microphone, output: .offline, toleranceCents: $1)
                engines.append(engine)
                block = 0
                return engine
            },
            takeKeeper: { song in library.map { TakeKeeper(library: $0, songID: song.id) } }
        ))
        await model.load()
    }

    /// The singer sings one pitch, or is silent, for some blocks of 0.1 s.
    func sing(_ hz: Double?, blocks count: Int) throws {
        for _ in 0..<count {
            _ = try engines[engines.count - 1].render(frameCount: 4410)
            let first = block * 4800
            let samples = (first..<(first + 4800)).map { index -> Float in
                guard let hz else { return 0 }
                return Float(0.5 * sin(2 * Double.pi * hz * Double(index) / 48_000))
            }
            microphone.send(MicrophoneBuffer(samples: samples, sampleRate: 48_000, time: Double(block) / 10))
            block += 1
        }
        model.refresh()
    }
}

private func sharp(_ cents: Double) -> Double { 220 * pow(2, cents / 1200) }

@MainActor
@Test func aClickOnTheSongBarAndADragOfTheDisplaySetTheSongTimeInEachState() async throws {
    let practice = await Practice()
    let model = practice.model!
    let bar = SongBarGeometry(width: 812, duration: model.duration)
    let area = NoteDisplayArea(model: model)

    /// The places that the two gestures give, as the views compute them.
    func examine() {
        model.drag(to: bar.time(x: bar.x(time: 5)))
        #expect(area.content(at: Date()).now == 5)
        model.endDrag()
        #expect(abs(model.songTime - 5) < 1e-4)
        #expect(abs(model.heardTime - 5) < 1e-4)

        // The display shows 8 s, so a quarter of its width is 2 s. A drag to the right goes back.
        let place = NoteDisplayDrag.time(from: model.heardTime, translation: 200, width: 800 + NoteDisplayDrawing.labelWidth)
        model.drag(to: place)
        #expect(abs(area.content(at: Date()).now - 3) < 1e-4)
        model.endDrag()
        #expect(abs(model.songTime - 3) < 1e-4)
        #expect(abs(area.content(at: Date()).now - 3) < 1e-4)
    }

    examine()
    #expect(model.state == .idle)
    await model.start()
    #expect(abs(model.songTime - 3) < 1e-4)
    try practice.sing(nil, blocks: 5)
    #expect(abs(model.songTime - 3.5) < 1e-4)

    examine()
    #expect(model.state == .playing)
    try practice.sing(nil, blocks: 5)
    #expect(abs(model.songTime - 3.5) < 1e-4)

    model.pause()
    examine()
    #expect(model.state == .paused)
    try practice.sing(nil, blocks: 5)
    #expect(abs(model.songTime - 3) < 1e-4)
    model.resume()
    try practice.sing(nil, blocks: 5)
    #expect(abs(model.songTime - 3.5) < 1e-4)
    #expect(practice.engines.count == 1)

    model.move(to: 99)
    #expect(model.songTime == 8)
    model.move(to: -4)
    #expect(model.songTime == 0)
    model.stop()
}

@MainActor
@Test func theSongPlaysOnDuringADragAndMovesAtItsEnd() async throws {
    let practice = await Practice()
    let model = practice.model!
    await model.start()
    try practice.sing(nil, blocks: 5)
    model.drag(to: 4)
    try practice.sing(nil, blocks: 5)
    #expect(abs(model.songTime - 1) < 1e-4)
    #expect(model.heardTime == 4)
    model.endDrag()
    model.endDrag()
    #expect(model.dragTime == nil)
    #expect(abs(model.songTime - 4) < 1e-4)
    try practice.sing(nil, blocks: 1)
    model.stop()
    #expect(practice.engines[0].timeline.runs.map(\.songTime) == [0, 4])
}

@MainActor
@Test func theSpaceBarPlaysAndPausesAndTheArrowsGoToThePhrases() async throws {
    let practice = await Practice()
    let model = practice.model!
    model.perform(.nextPhrase)
    #expect(model.songTime == 1)
    model.perform(.nextPhrase)
    #expect(model.songTime == 2.5)
    await model.togglePlayback()
    #expect(model.state == .playing)
    #expect(model.songTime == 2.5)

    try practice.sing(nil, blocks: 5)
    model.perform(.previousPhrase)
    #expect(model.songTime == 1)
    model.perform(.nextPhrase)
    model.perform(.nextPhrase)
    #expect(model.songTime == 4)
    try practice.sing(nil, blocks: 12)
    model.perform(.previousPhrase)
    #expect(model.songTime == 4)

    await model.togglePlayback()
    #expect(model.state == .paused)
    model.perform(.nextPhrase)
    #expect(model.songTime == 6)
    model.perform(.nextPhrase)
    #expect(model.songTime == 6)
    await model.togglePlayback()
    #expect(model.state == .playing)
    #expect(practice.engines.count == 1)
    model.stop()
    model.perform(.previousPhrase)
    #expect(model.songTime == 4)
}

@MainActor
@Test func twoQuickStartsGiveOneSession() async {
    let practice = await Practice()
    let model = practice.model!
    async let first: Void = model.togglePlayback()
    async let second: Void = model.togglePlayback()
    _ = await (first, second)
    #expect(practice.engines.count == 1)
    model.stop()
}

@MainActor
@Test func aStopKeepsThePlaceAndTheEndOfTheSongStartsAgainFromTheStart() async throws {
    let practice = await Practice()
    let model = practice.model!
    await model.start()
    try practice.sing(nil, blocks: 20)
    model.stop()
    #expect(abs(model.songTime - 2) < 1e-4)
    await model.start()
    #expect(abs(model.songTime - 2) < 1e-4)

    try practice.sing(nil, blocks: 61)
    #expect(model.state == .finished)
    #expect(model.songTime == 8)
    #expect(model.rows.count == notes.count)

    // A move after the end starts no session and keeps the scores.
    model.move(to: 6)
    #expect(model.state == .finished)
    #expect(model.rows.count == notes.count)
    model.move(to: 8)
    await model.start()
    #expect(model.songTime == 0)
    #expect(practice.engines.count == 3)
    model.stop()
}

@MainActor
@Test func aSessionWithMovesGivesOneTakeWithTheScoreOfTheLastTry() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("pitch-moves-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let library = Library(root: root)
    let practice = await Practice(library: library)
    let model = practice.model!
    model.move(to: 0.8)
    await model.start()
    try practice.sing(sharp(60), blocks: 14)
    model.move(to: 0.8)
    try practice.sing(sharp(5), blocks: 14)
    // The singer listens to the note again, and then goes into the middle of it.
    model.move(to: 0.8)
    try practice.sing(nil, blocks: 14)
    model.move(to: 1.7)
    try practice.sing(sharp(80), blocks: 5)
    model.stop()

    #expect(practice.engines.count == 1)
    let row = try #require(model.rows.first)
    #expect(abs(try #require(row.score?.medianSignedCents) - 5) < 2)
    #expect(try #require(row.score?.percentInTolerance) > 90)
    #expect(try #require(row.quality).voicedSeconds > 0.9)

    let takes = library.takes(of: song.id)
    #expect(takes.count == 1)
    let take = try library.take(try #require(takes.first).id, of: song.id)
    #expect(take.scores.first == row.score)
    #expect(take.info.timeline.runs.count == 4)
    #expect(take.info.audio?.frameCount == 47 * 4800)
    let analysis = moveMaterial().analysis
    let curve = take.samples.lastTries(of: analysis.notes, interval: analysis.interval).filter { $0.time > 1.1 && $0.time < 1.9 }
    #expect(curve.allSatisfy { abs(($0.cents ?? 99) - 5) < 3 })
}

/// The voice is late by the device delay, so a part of it comes after the pause.
@MainActor
@Test(arguments: [0.0, 150, 250])
func aPauseKeepsTheLastTryFullAndAMoveForwardDoesNot(delay: Double) async throws {
    let practice = await Practice()
    let model = practice.model!
    model.delayOffsetMilliseconds = delay
    model.move(to: 0.5)
    await model.start()
    try practice.sing(sharp(5), blocks: 20)
    model.move(to: 0.5)
    try practice.sing(sharp(60), blocks: 10)
    model.pause()
    try practice.sing(sharp(60), blocks: 4)
    model.resume()
    try practice.sing(sharp(60), blocks: 10)
    let held = model.comparisonSamples().lastPlay.filter { $0.hz != nil && $0.time >= 1 && $0.time < 2 }
    #expect(held.count > 90)

    model.move(to: 0.5)
    try practice.sing(sharp(90), blocks: 7)
    model.move(to: 1.7)
    try practice.sing(sharp(90), blocks: 8)
    model.stop()
    #expect(abs(try #require(model.rows[0].score?.medianSignedCents) - 60) < 2)
}

@MainActor
@Test func theLateVoiceOfTheOldPlaceGivesNoValuesAfterAMoveInAPause() async throws {
    let practice = await Practice()
    let model = practice.model!
    model.delayOffsetMilliseconds = 250
    model.move(to: 1)
    await model.start()
    try practice.sing(sharp(-60), blocks: 9)
    model.pause()
    model.move(to: 4.5)
    for _ in 0..<4 {
        try practice.sing(sharp(-60), blocks: 1)
        #expect(model.latest == nil)
        #expect(model.quality == nil)
        #expect(model.cue.cue == nil)
    }
    model.resume()
    try practice.sing(sharp(-60), blocks: 5)
    #expect(try #require(model.latest).time > 4.5)
    model.stop()
}

@MainActor
@Test func aMoveOutsideTheRepeatedSectionStopsTheRepeatAndAMoveInsideKeepsIt() async throws {
    let practice = await Practice()
    let model = practice.model!
    let loop = model.sectionLoop
    loop.setStart(2.5)
    loop.setEnd(5.5)
    loop.toggleRepeat()
    #expect(model.songTime == 2.5)
    model.perform(.nextPhrase)
    #expect(loop.isRepeating)
    await model.start()
    #expect(model.songTime == 4)

    try practice.sing(sharp(0), blocks: 20)
    #expect(abs(model.songTime - 3) < 1e-4)
    model.move(to: 5)
    #expect(loop.isRepeating)
    try practice.sing(sharp(0), blocks: 10)
    #expect(abs(model.songTime - 3) < 1e-4)

    model.move(to: 6)
    #expect(!loop.isRepeating)
    #expect(loop.section != nil)
    try practice.sing(nil, blocks: 5)
    #expect(abs(model.songTime - 6.5) < 1e-4)
    model.stop()
    #expect(loop.passes.map(\.number) == [1, 2, 3])

    loop.toggleRepeat()
    #expect(model.songTime == 2.5)
    model.move(to: 0)
    #expect(!loop.isRepeating)
}

@MainActor
@Test func aMoveLeavesNoOldCueAndGivesTheNextNoteOfTheNewPlace() async throws {
    let practice = await Practice()
    let model = practice.model!
    let area = NoteDisplayArea(model: model)
    func help() throws -> LiveHelp { try #require(area.content(at: Date()).help) }
    model.move(to: 4)
    await model.start()
    try practice.sing(sharp(-60), blocks: 8)
    #expect(try help().cue == .higher)

    model.drag(to: 6.5)
    #expect(try help().cue == nil)
    #expect(try help().next == NextNote(semitones: -5))
    model.endDrag()
    #expect(try help().cue == nil)
    #expect(try help().next == NextNote(semitones: -5))
    #expect(model.latest == nil)
    #expect(model.quality == nil)
    try practice.sing(sharp(60), blocks: 5)
    #expect(try help().cue == .lower)

    // A pause shows no cue. After it, the voice needs the time of a first cue again.
    model.pause()
    #expect(try help().cue == nil)
    model.resume()
    try practice.sing(sharp(60), blocks: 2)
    #expect(try help().cue == nil)
    try practice.sing(sharp(60), blocks: 3)
    #expect(try help().cue == .lower)

    model.pause()
    model.move(to: 4.5)
    #expect(try help().cue == nil)
    #expect(try help().next == NextNote(semitones: 5))
    model.refresh()
    #expect(try help().cue == nil)
    #expect(model.latest == nil)
    model.stop()
}

@MainActor
@Test(arguments: [false, true])
func aRepeatAndANewMarkOfItLeaveNoOldCueAndNoOldValues(isPaused: Bool) async throws {
    let practice = await Practice()
    let model = practice.model!
    let loop = model.sectionLoop
    model.move(to: 4)
    await model.start()
    loop.setStart(1)
    loop.setEnd(3.5)

    let changes = [(1.0, { loop.toggleRepeat() }), (1.2, { loop.setStart(1.2) }), (1.2, { loop.setEnd(3.2) })]
    for (place, change) in changes {
        try practice.sing(sharp(-60), blocks: 8)
        #expect(model.cue.cue == .higher)
        #expect(model.latest != nil)
        #expect(model.quality != nil)
        if isPaused { model.pause() }
        change()
        #expect(abs(model.songTime - place) < 1e-4)
        for _ in 0..<2 {
            #expect(model.cue.cue == nil)
            #expect(model.latest == nil)
            #expect(model.quality == nil)
            model.refresh()
        }
        if isPaused { model.resume() }
    }
    model.stop()
}

@MainActor
@Test func aMoveAndANewKeyAfterTheStopLeaveNoOldValuesAndKeepTheScores() async throws {
    let practice = await Practice()
    let model = practice.model!
    for change in [{ model.move(to: 1) }, { model.setTransposition(2) }] {
        model.move(to: 4)
        await model.start()
        try practice.sing(sharp(-60), blocks: 8)
        model.stop()
        let rows = model.rows
        #expect(rows.count == notes.count)
        #expect(model.latest != nil)
        #expect(model.quality != nil)
        change()
        #expect(model.latest == nil)
        #expect(model.quality == nil)
        #expect(model.rows == rows)
    }
}

@MainActor
@Test func aFocusedControlKeepsItsKeysOnlyWithTheKeyboardNavigation() {
    #expect(PlaybackKey(keyCode: 49, modifiers: []) == .playPause)
    #expect(PlaybackKey(keyCode: 123, modifiers: [.function, .numericPad]) == .previousPhrase)
    #expect(PlaybackKey(keyCode: 124, modifiers: [.function, .numericPad]) == .nextPhrase)
    #expect(PlaybackKey(keyCode: 124, modifiers: [.command]) == nil)
    #expect(PlaybackKey(keyCode: 36, modifiers: []) == nil)

    let (slider, stepper, button) = (NSSlider(), NSStepper(), NSButton())
    for key in [PlaybackKey.playPause, .previousPhrase, .nextPhrase] {
        #expect(key.belongs(to: NSTextView(), movesFocusWithKeyboard: false))
        for focus in [nil, slider, stepper, button] as [NSResponder?] {
            #expect(!key.belongs(to: focus, movesFocusWithKeyboard: false))
        }
        #expect(!key.belongs(to: NSView(), movesFocusWithKeyboard: true))
        #expect(key.belongs(to: slider, movesFocusWithKeyboard: true) == (key != .playPause))
        #expect(key.belongs(to: stepper, movesFocusWithKeyboard: true) == (key != .playPause))
        #expect(key.belongs(to: button, movesFocusWithKeyboard: true) == (key == .playPause))
    }
}

@MainActor
@Test func aHeldSpaceBarIsOneKeyAndAHeldArrowMovesAgain() throws {
    func press(_ keyCode: UInt16, isRepeat: Bool) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: " ", charactersIgnoringModifiers: " ", isARepeat: isRepeat, keyCode: keyCode
        ))
    }
    let view = PlaybackKeyView()
    var keys: [PlaybackKey] = []
    view.perform = { keys.append($0) }
    for (keyCode, isRepeat) in [(UInt16(49), false), (49, true), (124, false), (124, true)] {
        #expect(view.take(try press(keyCode, isRepeat: isRepeat), focus: nil, movesFocusWithKeyboard: false))
    }
    #expect(!view.take(try press(0, isRepeat: false), focus: nil, movesFocusWithKeyboard: false))
    #expect(keys == [.playPause, .nextPhrase, .nextPhrase])
}

@MainActor
@Test func theSongBarMapsAPlaceToItsPointAndBack() {
    let bar = SongBarGeometry(width: 612, duration: 300)
    for time in [0.0, 75, 299, 300] {
        #expect(abs(bar.time(x: bar.x(time: time)) - time) < 1e-9)
    }
    #expect(bar.time(x: -20) == 0)
    #expect(bar.time(x: 700) == 300)
    #expect(SongBarGeometry(width: 0, duration: 0).x(time: 1) == SongBarGeometry.inset)
    #expect(SongBar.spoken(75.9, of: 200) == "1:15 of 3:20")
}

/// Phrases of 3 s to 5 s with short stops, through a full song.
private func longSong(seconds: Double) -> [Phrase] {
    var notes: [Note] = []
    var start = 8.0
    while start < seconds - 8 {
        let index = Double(notes.count)
        let length = 3 + index.truncatingRemainder(dividingBy: 5) / 2
        notes.append(Note(start: start, end: start + length, hz: 220, uncertain: false))
        start += length + (notes.count % 12 == 0 ? 14 : 0.4)
    }
    return Phrase.phrases(of: notes)
}

@MainActor
@Test(arguments: [ColorScheme.light, ColorScheme.dark])
func theSongBarShowsEachPhraseOfALongSongTheSectionAndThePlace(scheme: ColorScheme) throws {
    let phrases = longSong(seconds: 900)
    #expect(phrases.count > 150)
    let width = 900.0
    let bar = SongBarGeometry(width: width, duration: 900)
    let marks = bar.marks(of: phrases)
    #expect(zip(marks, marks.dropFirst()).allSatisfy { $1.lowerBound - $0.upperBound > 0.99 })

    func draw(_ content: SongBarContent, name: String) throws -> NSBitmapImageRep {
        try image(of: SongBarCanvas(content: content), width: width, height: SongBar.height, scheme: scheme, name: name)
    }
    let long = SongBarContent(duration: 900, phrases: phrases, marks: SectionMarks(start: 300, end: 340, isRepeating: true), place: 455)
    let bitmap = try draw(long, name: "song-bar-long")
    var plain = long
    plain.marks = SectionMarks()
    plain.place = 0
    let without = try draw(plain, name: "song-bar-long-plain")
    let (middle, edge) = (SongBar.height / 2, 8.5)
    let place = bar.x(time: 455)
    #expect(pixel(bitmap, x: place, y: 20) != pixel(without, x: place, y: 20))
    #expect(pixel(bitmap, x: bar.x(time: 320), y: edge) != pixel(without, x: bar.x(time: 320), y: edge))
    let phrase = try #require(marks.first)
    #expect(pixel(without, x: (phrase.lowerBound + phrase.upperBound) / 2, y: middle) != pixel(without, x: phrase.lowerBound - 4, y: middle))

    let short = SongBarContent(duration: 200, phrases: longSong(seconds: 200), marks: SectionMarks(start: 60, end: 85), place: 70)
    _ = try draw(short, name: "song-bar")
}

@MainActor
@Test(arguments: [ColorScheme.light, ColorScheme.dark])
func thePracticeViewShowsTheSongBarAndFollowsAMoveInAPause(scheme: ColorScheme) async throws {
    let practice = await Practice()
    let model = practice.model!
    await model.start()
    try practice.sing(sharp(0), blocks: 14)
    model.pause()

    let (width, height) = (900.0, 760.0)
    let host = NSHostingView(rootView: PracticeView(model: model) {}.frame(width: width, height: height).environment(\.colorScheme, scheme))
    host.frame = CGRect(x: 0, y: 0, width: width, height: height)
    func snapshot() throws -> Data {
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return try #require(bitmap.tiffRepresentation)
    }
    // In the style of macOS 26, the first drawing of a button can differ from each later one.
    _ = try snapshot()
    let before = try snapshot()
    #expect(try snapshot() == before)
    model.move(to: 6)
    for _ in 0..<50 where try snapshot() == before {
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(try snapshot() != before)
    _ = try controlImage(of: PracticeView(model: model) {}, width: width, height: height, scheme: scheme, name: "practice-song-bar")
    _ = try controlImage(of: PracticeView(model: model) {}, width: 640, height: 560, scheme: scheme, name: "practice-song-bar-minimum")
    model.stop()
}
