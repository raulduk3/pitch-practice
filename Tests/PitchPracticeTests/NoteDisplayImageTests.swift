import AppKit
import Foundation
import SwiftUI
import Testing
import PitchCore
@testable import PitchPractice

private let interval = 0.01

/// A melody with vibrato, a glide, a rest, a long uncertain note and the short uncertain notes of a second voice.
private func analysis() -> Analysis {
    var notes: [Note] = []
    var hz = [Double?](repeating: nil, count: 2000)

    func hold(_ semitone: Double, from start: Double, to end: Double, uncertain: Bool = false, vibrato: Double = 0) {
        notes.append(Note(start: start, end: end, hz: Semitone.hz(semitone), uncertain: uncertain))
        for slot in Int((start / interval).rounded())..<Int((end / interval).rounded()) {
            let time = Double(slot) * interval
            hz[slot] = Semitone.hz(semitone + vibrato * sin(2 * .pi * 5.5 * (time - start)))
        }
    }

    hold(60, from: 2.0, to: 2.9)
    hold(62, from: 3.0, to: 3.7)
    hold(64, from: 3.8, to: 4.6, vibrato: 0.3)
    hold(65, from: 4.7, to: 5.3)
    for slot in 530..<560 {
        hz[slot] = Semitone.hz(65 + 2 * Double(slot - 530) / 30)
    }
    hold(67, from: 5.6, to: 7.4, vibrato: 0.35)
    hold(71, from: 8.0, to: 8.08, uncertain: true)
    hold(59, from: 8.12, to: 8.2, uncertain: true)
    hold(72, from: 8.24, to: 8.3, uncertain: true)
    hold(64, from: 8.4, to: 9.2)
    hold(69, from: 9.4, to: 10.4, uncertain: true)
    hold(62, from: 10.6, to: 11.6)
    hold(60, from: 11.8, to: 13.4, vibrato: 0.25)

    let samples = hz.enumerated().map { PitchSample(time: Double($0.offset) * interval, hz: $0.element, confidence: $0.element == nil ? 0.1 : 0.95) }
    return Analysis(interval: interval, samples: samples, notes: notes)
}

/// A voice that is in tolerance, then flat, then silent, then in tolerance, and sharp by `cents` at the end.
private func voice(against analysis: Analysis, until now: Double, cents: Double) -> [ComparisonSample] {
    let last = Int((now / interval).rounded()) - 4
    return (200...last).map { slot in
        let time = Double(slot) * interval
        let reference = analysis.samples[slot].hz
        let error: Double? = switch time {
        case ..<3.0: 8 * sin(time * 9)
        case ..<3.75: -45 + 6 * sin(time * 11)
        case ..<3.9: nil
        case ..<5.4: 10 * sin(time * 7)
        case ..<5.75: nil
        default: min(cents, (time - 5.75) * 4 * cents) + 5 * sin(time * 12)
        }
        let hz = error.flatMap { error in (reference ?? Semitone.hz(66)) * pow(2, error / 1200) }
        return ComparisonSample(time: time, hz: reference == nil && time < 5.4 ? nil : hz, referenceHz: reference, level: hz == nil ? 0.001 : 0.13, confidence: hz == nil ? 0.2 : 0.93)
    }
}

@MainActor
private func png(_ content: NoteDisplayContent, scheme: ColorScheme) throws -> NSBitmapImageRep {
    let view = NoteDisplayCanvas(content: content)
        .frame(width: 900, height: 420)
        .environment(\.colorScheme, scheme)
    let renderer = ImageRenderer(content: view)
    renderer.scale = 2
    let image = try #require(renderer.cgImage)
    return NSBitmapImageRep(cgImage: image)
}

private func color(_ bitmap: NSBitmapImageRep, x: Double, y: Double) -> [Int] {
    let color = bitmap.colorAt(x: Int(x * 2), y: Int(y * 2))?.usingColorSpace(.sRGB)
    return [color?.redComponent, color?.greenComponent, color?.blueComponent].map { Int((($0 ?? 0) * 255).rounded()) }
}

/// The image is the visual proof of the display with no person, no microphone and no window.
/// With `PITCH_DISPLAY_IMAGE_DIR`, the test also writes the images into that folder.
@MainActor
@Test(arguments: [ColorScheme.light, ColorScheme.dark])
func noteDisplayDrawsASharpVoiceAboveItsTargetNoteAtTheMarker(scheme: ColorScheme) throws {
    let analysis = analysis()
    let now = 6.5
    let live = voice(against: analysis, until: now, cents: 40)
    let content = NoteDisplayContent(analysis: analysis, phrases: Phrase.phrases(of: analysis.notes), live: live, latest: live.last, now: now)
    let bitmap = try png(content, scheme: scheme)

    #expect(bitmap.pixelsWide == 1800)
    #expect(bitmap.pixelsHigh == 840)

    let drawing = NoteDisplayDrawing(content: content, palette: NoteDisplayPalette(scheme), size: CGSize(width: 900, height: 420))
    let markerX = NoteDisplayDrawing.labelWidth + drawing.geometry.markerX
    let barY = NoteDisplayDrawing.readoutHeight + drawing.geometry.y(semitone: 67)
    let voiceY = NoteDisplayDrawing.readoutHeight + drawing.geometry.y(hz: try #require(live.last?.hz))
    let background = color(bitmap, x: 20, y: 30)
    let bar = color(bitmap, x: markerX + 60, y: barY)
    let dot = color(bitmap, x: markerX - 3, y: voiceY)

    #expect(voiceY < barY)
    #expect(bar != background)
    #expect(dot != background)
    #expect(dot != bar)
    #expect(dot[0] > dot[2] + 60)

    if let folder = ProcessInfo.processInfo.environment["PITCH_DISPLAY_IMAGE_DIR"] {
        let url = URL(fileURLWithPath: folder).appendingPathComponent("note-display-\(scheme == .dark ? "dark" : "light").png")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }
}

/// The song has no samples, so each mark between two bars is a connecting line.
@MainActor
@Test(arguments: [ColorScheme.light, ColorScheme.dark])
func aPhraseIsOneConnectedLineThatBreaksAtAStop(scheme: ColorScheme) throws {
    let notes = [
        Note(start: 4.0, end: 4.6, hz: Semitone.hz(60), uncertain: false),
        Note(start: 4.8, end: 5.4, hz: Semitone.hz(60.4), uncertain: false),
        Note(start: 5.6, end: 6.2, hz: Semitone.hz(64), uncertain: false),
        Note(start: 6.4, end: 7.0, hz: Semitone.hz(67), uncertain: true),
        Note(start: 7.6, end: 8.4, hz: Semitone.hz(67), uncertain: false),
    ]
    let now = 5.0
    let content = NoteDisplayContent(analysis: Analysis(interval: interval, samples: [], notes: notes), phrases: Phrase.phrases(of: notes), now: now)
    let size = CGSize(width: 900, height: 420)
    let phrases = try image(of: NoteDisplayCanvas(content: content), width: size.width, height: size.height, scheme: scheme, name: "phrases")
    var none = content
    none.phrases = []
    let plain = try image(of: NoteDisplayCanvas(content: none), width: size.width, height: size.height, scheme: scheme, name: "phrases-none")

    let geometry = NoteDisplayDrawing(content: content, palette: NoteDisplayPalette(scheme), size: size).geometry
    /// The height in points of the marks of the phrases at one song time.
    func markedHeight(at time: Double) -> Int {
        let x = NoteDisplayDrawing.labelWidth + geometry.x(time: time, now: now)
        return stride(from: NoteDisplayDrawing.readoutHeight, to: size.height, by: 1).filter { y in
            color(phrases, x: x, y: y) != color(plain, x: x, y: y)
        }.count
    }
    #expect(markedHeight(at: 4.7) == markedHeight(at: 4.3))
    #expect(markedHeight(at: 5.5) >= 5)
    #expect(markedHeight(at: 7.3) == 0)
    let quiet = stride(from: 6.22, to: 6.38, by: 0.01).map { markedHeight(at: $0) }
    #expect(quiet.contains { $0 > 0 })
    #expect(quiet.allSatisfy { $0 < markedHeight(at: 5.5) })

    // An uncertain bar is a thin broken line with no fill. A certain bar of the same pitch is full.
    let uncertain = stride(from: 6.45, to: 6.95, by: 0.01).map { markedHeight(at: $0) }
    #expect(uncertain.contains { $0 > 0 })
    #expect(uncertain.allSatisfy { 2 * $0 < markedHeight(at: 8) })
}

@MainActor
@Test func practiceShowsTheCueWithAShapeAndAWordAndNoCents() {
    func readout(_ cue: Cue?, hz: Double? = 430) -> NoteDisplayReadout {
        let sample = ComparisonSample(time: 1, hz: hz, referenceHz: 440, level: 0.1, confidence: 0.9)
        return NoteDisplayReadout(content: NoteDisplayContent(latest: sample, help: LiveHelp(cue: cue, semitone: 69)))
    }
    #expect(readout(.higher).cue == "▲ higher")
    #expect(readout(.lower).cue == "▼ lower")
    #expect(readout(.good).cue == "● good")
    #expect(readout(.octaveHigher).cue == "▲ octave higher")
    #expect(readout(.octaveLower).cue == "▼ octave lower")
    #expect(readout(.higher).guidance == ("Cue", "▲ higher"))
    #expect(readout(nil).guidance == ("Cue", PracticeText.none))
    #expect(readout(.higher).spoken == "Note A4, cue higher, level -20 dBFS, confidence 90 %, held –, strength –, vibrato –")
    #expect(readout(nil, hz: nil).spoken.hasPrefix("Note –, no cue, level"))
}

@MainActor
@Test func theNextNoteHasItsDirectionAndItsDistanceInSemitones() {
    #expect(CueText.step(NextNote(semitones: 3)) == "next ▲ 3")
    #expect(CueText.step(NextNote(semitones: -12)) == "next ▼ 12")
    #expect(CueText.step(NextNote(semitones: 0)) == "next same")
    func spoken(_ semitones: Int) -> String {
        NoteDisplayReadout(content: NoteDisplayContent(help: LiveHelp(cue: .good, next: NextNote(semitones: semitones)))).spoken
    }
    #expect(spoken(3).contains(", cue good, next note 3 semitones up, level"))
    #expect(spoken(-1).contains(", next note 1 semitone down, level"))
    #expect(spoken(0).contains(", next note the same, level"))
}

/// The images are the visual proof of the next note above and below, with a cue, at the normal and the minimum width.
@MainActor
@Test(arguments: [ColorScheme.light, ColorScheme.dark])
func theNextNoteIsAtAFixedPlaceAndTheCueDoesNotCoverIt(scheme: ColorScheme) throws {
    let analysis = analysis()
    let phrases = Phrase.phrases(of: analysis.notes)
    for (now, step, cue, cents, name) in [(4.4, 1, Cue.good, 5.0, "next-up"), (7.9, -3, .good, 5, "next-down"), (4.4, 1, .lower, 900, "next-cue-at-top")] {
        let next = try #require(NextNote.at(now, in: phrases))
        #expect(next.semitones == step)
        var live = voice(against: analysis, until: now, cents: 5)
        let semitone = 64 + cents / 100
        live[live.count - 1] = ComparisonSample(time: live[live.count - 1].time, hz: Semitone.hz(semitone), referenceHz: Semitone.hz(64), level: 0.1, confidence: 0.9)
        let content = NoteDisplayContent(
            analysis: analysis, phrases: phrases, live: live, latest: live.last,
            help: LiveHelp(cue: cue, semitone: semitone, next: next), now: now
        )
        var none = content
        none.help?.cue = nil
        for width in [900.0, 608] {
            let shown = try image(of: NoteDisplayCanvas(content: content), width: width, height: 300, scheme: scheme, name: "\(name)-\(Int(width))")
            let noCue = try image(of: NoteDisplayCanvas(content: none), width: width, height: 300, scheme: scheme, name: "\(name)-no-cue")
            let left = NoteDisplayDrawing.labelWidth + (width - NoteDisplayDrawing.labelWidth) * NoteDisplayRules().markerFraction + 10
            let top = NoteDisplayDrawing.readoutHeight
            // The label has the color of the target notes, and the cue changes no point of it.
            #expect(color(shown, x: left + 6, y: top + 13) != color(shown, x: 20, y: 30))
            for x in stride(from: left, to: left + 90, by: 1) {
                for y in stride(from: top + 4, to: top + 24, by: 1) {
                    #expect(color(shown, x: x, y: y) == color(noCue, x: x, y: y))
                }
            }
        }
    }
}

/// The images are the visual proof of the cue at the normal and the minimum width.
@MainActor
@Test(arguments: [ColorScheme.light, ColorScheme.dark])
func theCueIsNextToTheVoiceAndDoesNotFollowAVibrato(scheme: ColorScheme) throws {
    let analysis = analysis()
    let now = 6.5
    let phrases = Phrase.phrases(of: analysis.notes)
    let markerX = NoteDisplayDrawing.labelWidth + (900 - NoteDisplayDrawing.labelWidth) * NoteDisplayRules().markerFraction

    func content(cents: Double, cue: Cue?) -> NoteDisplayContent {
        let live = voice(against: analysis, until: now, cents: cents)
        return NoteDisplayContent(analysis: analysis, phrases: phrases, live: live, latest: live.last, help: LiveHelp(cue: cue, semitone: 67 + cents / 100), now: now)
    }
    func draw(_ content: NoteDisplayContent, name: String, width: Double = 900) throws -> NSBitmapImageRep {
        try image(of: NoteDisplayCanvas(content: content), width: width, height: 420, scheme: scheme, name: name)
    }
    func differs(_ first: NSBitmapImageRep, _ second: NSBitmapImageRep, x: ClosedRange<Double>, y: ClosedRange<Double>) -> Bool {
        stride(from: x.lowerBound, through: x.upperBound, by: 1).contains { x in
            stride(from: y.lowerBound, through: y.upperBound, by: 1).contains { y in color(first, x: x, y: y) != color(second, x: x, y: y) }
        }
    }

    let flat = content(cents: -45, cue: .higher)
    let drawing = NoteDisplayDrawing(content: flat, palette: NoteDisplayPalette(scheme), size: CGSize(width: 900, height: 420))
    let voiceY = NoteDisplayDrawing.readoutHeight + drawing.geometry.y(semitone: 66.55)
    let shown = try draw(flat, name: "cue-higher")
    var none = flat
    none.help = LiveHelp()
    let without = try draw(none, name: "cue-none")
    #expect(differs(shown, without, x: (markerX + 12)...(markerX + 60), y: (voiceY + 14)...(voiceY + 30)))
    #expect(!differs(shown, without, x: (markerX + 12)...(markerX + 60), y: (voiceY - 40)...(voiceY - 8)))

    // At the two ends of a vibrato of 50 cents, the label of one cue is the same.
    var low = flat
    var high = flat
    low.latest?.hz = Semitone.hz(66.05)
    high.latest?.hz = Semitone.hz(67.05)
    let label = (markerX + 12)...(markerX + 60)
    #expect(!differs(try draw(low, name: "cue-vibrato-low"), try draw(high, name: "cue-vibrato-high"), x: label, y: 70...415))

    _ = try draw(content(cents: 45, cue: .lower), name: "cue-lower")
    _ = try draw(content(cents: 4, cue: .good), name: "cue-good")
    var octave = content(cents: -1200, cue: .octaveHigher)
    octave.live = []
    _ = try draw(octave, name: "cue-octave")
    _ = try draw(octave, name: "cue-octave-minimum", width: 608)
}

@MainActor
@Test func readoutStatesTheSideOfTheErrorWithAShapeAndAWord() {
    func readout(_ hz: Double?) -> NoteDisplayReadout {
        let sample = ComparisonSample(time: 1, hz: hz, referenceHz: 440, level: 0.1, confidence: 0.9)
        return NoteDisplayReadout(content: NoteDisplayContent(latest: sample))
    }
    #expect(readout(440 * pow(2, 40.0 / 1200)).error == "▲ +40 cents sharp")
    #expect(readout(440 * pow(2, -40.0 / 1200)).error == "▼ -40 cents flat")
    #expect(readout(440 * pow(2, 10.0 / 1200)).error == "● +10 cents")
    #expect(readout(nil).error == PracticeText.none)
    #expect(readout(440 * pow(2, 40.0 / 1200)).shortError == "▲ +40")
    #expect(readout(440).note == "A4")
}
