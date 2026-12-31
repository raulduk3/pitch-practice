import AVFoundation
import AppKit
import Foundation
import SwiftUI
import Testing
import PitchAudio
import PitchCore
@testable import PitchPractice

private let rate = 48_000.0

private final class ToneMicrophone: MicrophoneSource, @unchecked Sendable {
    let latency = 0.0
    private var handler: (@Sendable (MicrophoneBuffer) -> Void)?
    private var clock = 0.0

    func attach(to engine: AVAudioEngine) -> AVAudioNode {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let node = AVAudioSourceNode(format: format) { isSilence, _, _, _ in
            isSilence.pointee = true
            return noErr
        }
        engine.attach(node)
        return node
    }

    func startCapture(_ handler: @escaping @Sendable (MicrophoneBuffer) -> Void) { self.handler = handler }
    func stopCapture() { handler = nil }

    var isCapturing: Bool { handler != nil }

    /// A tone of 0.7 s in pieces of 0.1 s.
    func sing(_ hz: Double) {
        for block in 0..<7 {
            let samples = (0..<4800).map { Float(0.3 * sin(2 * Double.pi * hz * Double(block * 4800 + $0) / rate)) }
            handler?(MicrophoneBuffer(samples: samples, sampleRate: rate, time: clock))
            clock += 0.1
        }
        clock += 1
    }
}

private actor Requests {
    private(set) var count = 0
    func add() { count += 1 }
}

/// The limit is long, because a slow machine runs all tests at the same time. A condition that is true ends the wait at once.
@MainActor
private func wait(seconds: Double = 600, until condition: () -> Bool) async {
    let end = Date().addingTimeInterval(seconds)
    while !condition(), Date() < end {
        try? await Task.sleep(for: .milliseconds(10))
    }
}

private func temporaryRoot() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("pitch-range-app-\(UUID().uuidString)")
}

private let checkDate = Date(timeIntervalSince1970: 1_800_000_000)

@MainActor
@Test func rangeCheckAsksForThePermissionAtTheStartAndStoresTheRange() async throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let requests = Requests()
    let microphone = ToneMicrophone()
    let advice = KeyAdvice(library: Library(root: root))
    let model = RangeCheckModel(advice: advice, dependencies: RangeCheckModel.Dependencies(
        permission: {
            await requests.add()
            return true
        },
        makeSource: { LivePitchSource(microphone: microphone, output: .offline) },
        now: { checkDate }
    ))

    #expect(model.screen == .introduction)
    #expect(await requests.count == 0)
    #expect(!microphone.isCapturing)

    await model.start()
    #expect(await requests.count == 1)
    #expect(microphone.isCapturing)
    #expect(model.screen == .step(.lowest(held: nil), live: nil))
    model.advance()
    #expect(model.screen == .step(.lowest(held: nil), live: nil))

    microphone.sing(110)
    await wait { model.canAdvance }
    model.advance()
    guard case .step(.highest(_, held: nil), live: nil) = model.screen else {
        Issue.record("not at the second step: \(model.screen)")
        return
    }

    microphone.sing(329.63)
    await wait { model.canAdvance }
    model.advance()

    let range = try #require(advice.range)
    #expect(model.screen == .result(range))
    #expect(RangeText.range(range) == "A2 to E4")
    #expect(range.date == checkDate)
    #expect(Library(root: root).vocalRange() == range)
    #expect(!microphone.isCapturing)
    #expect(model.message == nil)
}

@MainActor
@Test func refusedPermissionStartsNoCheck() async {
    let root = temporaryRoot()
    let microphone = ToneMicrophone()
    let model = RangeCheckModel(advice: KeyAdvice(library: Library(root: root)), dependencies: RangeCheckModel.Dependencies(
        permission: { false },
        makeSource: { LivePitchSource(microphone: microphone, output: .offline) }
    ))
    await model.start()
    #expect(model.screen == .introduction)
    #expect(model.message == RangeText.permission)
    #expect(!microphone.isCapturing)
    #expect(!FileManager.default.fileExists(atPath: root.path))
}

@MainActor
@Test func cancelledCheckKeepsTheStoredRange() async throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let stored = try #require(VocalRange(lowHz: 98, highHz: 392, date: checkDate))
    try Library(root: root).save(stored)
    let microphone = ToneMicrophone()
    let advice = KeyAdvice(library: Library(root: root))
    await advice.load(songs: [])
    let model = RangeCheckModel(advice: advice, dependencies: RangeCheckModel.Dependencies(
        permission: { true },
        makeSource: { LivePitchSource(microphone: microphone, output: .offline) }
    ))
    #expect(model.screen == .result(stored))

    await model.start()
    microphone.sing(110)
    await wait { model.canAdvance }
    model.stop()

    #expect(!microphone.isCapturing)
    #expect(model.screen == .result(stored))
    #expect(Library(root: root).vocalRange() == stored)
}

@MainActor
@Test func finishedCheckKeepsARangeFileThatIsNotReadableAndShowsAText() async throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("range.json")
    // The file of a history whose end is absent, as after a write that did not complete.
    let bytes = Data("{\"checks\":[{\"date\":\"2027-01-10T08:00:00Z\",\"highHz\":392,\"lowHz\":98},{\"date\":\"2027-01-11T08:00".utf8)
    try bytes.write(to: file)

    let microphone = ToneMicrophone()
    let advice = KeyAdvice(library: Library(root: root))
    await advice.load(songs: [])
    #expect(advice.range == nil)
    let model = RangeCheckModel(advice: advice, dependencies: RangeCheckModel.Dependencies(
        permission: { true },
        makeSource: { LivePitchSource(microphone: microphone, output: .offline) },
        now: { checkDate }
    ))
    await model.start()
    microphone.sing(110)
    await wait { model.canAdvance }
    model.advance()
    microphone.sing(329.63)
    await wait { model.canAdvance }
    model.advance()

    #expect(try Data(contentsOf: file) == bytes)
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["range.json"])
    #expect(try #require(model.message).hasPrefix("The range was not saved: "))
    #expect(advice.range == nil)
    #expect(!microphone.isCapturing)
}

private final class Clock: @unchecked Sendable {
    var date = checkDate
}

@MainActor
@Test func eachFinishedCheckIsAddedToTheHistoryAndTheSuggestionUsesTheLatest() async throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let library = Library(root: root)
    let song = Song(id: "high", title: "High", duration: 8, state: .ready, originalFile: "high.wav")
    try library.save(song)
    try library.save(analysis(semitones: 60...67), of: song.id)
    // The file of a program from before the history: one range, G2 to G4.
    try Data("{\"date\":\"2027-01-10T08:00:00Z\",\"highHz\":392,\"lowHz\":98}".utf8)
        .write(to: root.appendingPathComponent("range.json"))

    let microphone = ToneMicrophone()
    let clock = Clock()
    let advice = KeyAdvice(library: library)
    await advice.load(songs: [song])
    let old = try #require(advice.range)
    #expect(RangeText.range(old) == "G2 to G4")
    #expect(advice.earlierChecks == 0)
    #expect(advice.suggestion(for: song) == .fits)
    let model = RangeCheckModel(advice: advice, dependencies: RangeCheckModel.Dependencies(
        permission: { true },
        makeSource: { LivePitchSource(microphone: microphone, output: .offline) },
        now: { clock.date }
    ))

    func check(_ low: Double, _ high: Double) async {
        await model.start()
        #expect(model.quality == nil)
        microphone.sing(low)
        await wait { model.canAdvance }
        model.advance()
        microphone.sing(high)
        await wait { model.canAdvance }
        model.advance()
    }

    await model.start()
    microphone.sing(110)
    await wait { model.canAdvance }
    let held = try #require(model.quality)
    #expect(held.longestRunSeconds >= 0.5)
    #expect(held.longestRunSeconds < 0.75)
    #expect(abs(held.levelDBFS - 20 * log10(0.3 / 2.0.squareRoot())) < 0.5)
    #expect(held.vibrato == nil)
    model.stop()
    #expect(model.quality == nil)
    #expect(library.rangeHistory() == [old])
    #expect(advice.range == old)

    await check(110, 329.63)
    let first = try #require(advice.range)
    #expect(RangeText.range(first) == "A2 to E4")
    #expect(first.date == checkDate)
    #expect(try #require(first.lowQuality).longestRunSeconds >= 0.5)
    #expect(try #require(first.highQuality).vibrato == nil)
    #expect(library.rangeHistory() == [old, first])
    #expect(advice.earlierChecks == 1)
    #expect(advice.suggestion(for: song) == .transpose(semitones: -3))

    clock.date = checkDate.addingTimeInterval(86_400)
    await check(130.81, 261.63)
    let second = try #require(advice.range)
    #expect(RangeText.range(second) == "C3 to C4")
    #expect(second.date == clock.date)
    #expect(library.rangeHistory() == [old, first, second])
    #expect(library.vocalRange() == second)
    #expect(advice.earlierChecks == 2)
    #expect(advice.suggestion(for: song) == .transpose(semitones: -7))
    #expect(RangeText.measured(second, earlierChecks: 2).hasSuffix(". 2 earlier checks."))
    #expect(!RangeText.measured(second, earlierChecks: 0).contains("earlier"))

    let other = KeyAdvice(library: Library(root: root))
    await other.load(songs: [song])
    #expect(other.range == second)
    #expect(other.earlierChecks == 2)
    #expect(other.suggestion(for: song) == .transpose(semitones: -7))
}

private final class Sources: @unchecked Sendable {
    var made: [LivePitchSource] = []
}

@MainActor
@Test func deviceChangeDuringTheCheckStopsItWithATextAndClosesTheMicrophone() async throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let microphone = ToneMicrophone()
    let sources = Sources()
    let advice = KeyAdvice(library: Library(root: root))
    await advice.load(songs: [])
    let model = RangeCheckModel(advice: advice, dependencies: RangeCheckModel.Dependencies(
        permission: { true },
        makeSource: {
            let source = LivePitchSource(microphone: microphone, output: .offline)
            sources.made.append(source)
            return source
        }
    ))
    await model.start()
    microphone.sing(110)
    await wait { model.canAdvance }
    #expect(model.message == nil)

    NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: try #require(sources.made.first).deviceChangeSender)
    await wait { model.check == nil }
    #expect(model.screen == .introduction)
    #expect(model.message == RangeText.deviceChanged)
    #expect(!microphone.isCapturing)
    #expect(Library(root: root).vocalRange() == nil)

    await model.start()
    #expect(model.check != nil)
    #expect(model.message == nil)
    model.stop()
}

private func analysis(semitones: ClosedRange<Int>) -> Analysis {
    let notes = semitones.enumerated().map {
        Note(start: Double($0.offset), end: Double($0.offset) + 1, hz: Semitone.hz(Double($0.element)), uncertain: false)
    }
    return Analysis(interval: 0.01, samples: [], notes: notes)
}

@MainActor
@Test func applyButtonWritesTheSuggestedTranspositionOfTheSong() async throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let library = Library(root: root)
    let high = Song(id: "high", title: "High", duration: 8, state: .ready, originalFile: "high.wav")
    let waiting = Song(id: "waiting", title: "Waiting", duration: 8, state: .analyzing, originalFile: "waiting.wav")
    try library.save(high)
    try library.save(waiting)
    try library.save(analysis(semitones: 60...67), of: high.id)
    try library.save(analysis(semitones: 60...67), of: waiting.id)

    let advice = KeyAdvice(library: library)
    await advice.load(songs: [high, waiting])
    #expect(advice.suggestion(for: high) == nil)

    advice.store(try #require(VocalRange(lowHz: 110, highHz: 329.63, date: checkDate)))
    let suggestion = try #require(advice.suggestion(for: high))
    #expect(suggestion == .transpose(semitones: -3))
    #expect(advice.suggestion(for: waiting) == nil)
    #expect(RangeText.suggestion(suggestion, current: 0) == "Suggested: 3 semitones down")
    #expect(RangeText.applyLabel(suggestion, current: 0) == "Apply")

    advice.apply(suggestion, to: high)
    #expect(advice.message == nil)
    let saved = try #require(Library(root: root).song(id: high.id))
    #expect(saved.transposeSemitones == -3)
    #expect(RangeText.applyLabel(suggestion, current: saved.transposeSemitones) == nil)

    let other = KeyAdvice(library: Library(root: root))
    await other.load(songs: [saved])
    #expect(other.suggestion(for: saved) == .transpose(semitones: -3))
}

@Test func textsOfTheSuggestionArePlain() {
    #expect(RangeText.suggestion(.fits, current: 0) == "Fits your range")
    #expect(RangeText.applyLabel(.fits, current: 0) == nil)
    #expect(RangeText.suggestion(.fits, current: -2) == "Fits your range in the original key")
    #expect(RangeText.applyLabel(.fits, current: -2) == "Use Original Key")
    #expect(RangeText.suggestion(.transpose(semitones: 1), current: 0) == "Suggested: 1 semitone up")
    #expect(
        RangeText.suggestion(.partial(semitones: -5, outside: OutsideTime(below: 0, above: 4, noteTime: 100)), current: 0)
            == "Suggested: 5 semitones down. 4\u{A0}% of the note time stays above your range."
    )
    #expect(
        RangeText.suggestion(.partial(semitones: 0, outside: OutsideTime(below: 0.5, above: 0, noteTime: 100)), current: 0)
            == "Suggested: original key. Less than 1\u{A0}% of the note time stays below your range."
    )
    #expect(
        RangeText.suggestion(.partial(semitones: 2, outside: OutsideTime(below: 3, above: 0.2, noteTime: 100)), current: 0)
            == "Suggested: 2 semitones up. 3\u{A0}% of the note time stays below your range and less than 1\u{A0}% above."
    )
    #expect(RangeText.held(.lowest(held: nil)) == "No steady note yet. Hold one note for half a second.")
    #expect(RangeText.held(.highest(low: 110, held: 329.63)) == "Highest steady note: E4")
    #expect(RangeText.liveNote(YINFrame(time: 0, hz: 110, confidence: 0.9, rms: 0.1)) == "A2")
    #expect(RangeText.liveNote(YINFrame(time: 0, hz: 110, confidence: 0.3, rms: 0.1)) == PracticeText.none)
    #expect(RangeText.liveDetail(YINFrame(time: 0, hz: 110, confidence: 0.9, rms: 0.1)) == "110.0 Hz, -20 dBFS")
    #expect(RangeText.liveDetail(YINFrame(time: 0, hz: 110, confidence: 0.9, rms: 0.005)) == "110.0 Hz, -46 dBFS, too quiet")
    #expect(RangeText.liveDetail(YINFrame(time: 0, hz: 110, confidence: 0.9, rms: 0.0001)) == "Silence")
}

/// The images are the visual proof of the range check with no person, no microphone and no window.
/// With `PITCH_DISPLAY_IMAGE_DIR`, the test also writes the images into that folder.
@MainActor
@Test func rangeCheckDrawsEachStateAndTheSuggestions() throws {
    let range = try #require(VocalRange(lowHz: 110, highHz: 329.63, date: checkDate))
    let live = YINFrame(time: 0, hz: 111.2, confidence: 0.94, rms: 0.12)
    let heldQuality = NoteQuality(voicedSeconds: 2.1, longestRunSeconds: 2.1, levelDBFS: -18.2, steadinessDB: 1.23, vibrato: Vibrato(rateHz: 5.62, extentCents: 35.4))
    let plainQuality = NoteQuality(voicedSeconds: 0.62, longestRunSeconds: 0.62, levelDBFS: -31.6, steadinessDB: 4.06)
    let measured = try #require(VocalRange(lowHz: 110, highHz: 329.63, date: checkDate, lowQuality: heldQuality, highQuality: plainQuality))
    let panels: [(String, RangeCheckPanel)] = [
        ("introduction", RangeCheckPanel(screen: .introduction)),
        ("lowest", RangeCheckPanel(screen: .step(.lowest(held: nil), live: nil))),
        ("lowest-held", RangeCheckPanel(screen: .step(.lowest(held: 110), live: live), canAdvance: true)),
        ("highest", RangeCheckPanel(screen: .step(.highest(low: 110, held: nil), live: YINFrame(time: 0, hz: 300, confidence: 0.4, rms: 0.02)))),
        ("result", RangeCheckPanel(screen: .result(range))),
        ("lowest-quality", RangeCheckPanel(screen: .step(.lowest(held: 110), live: live), canAdvance: true, quality: heldQuality)),
        ("result-quality", RangeCheckPanel(screen: .result(measured), earlierChecks: 2)),
        ("refused", RangeCheckPanel(screen: .introduction, message: RangeText.permission)),
    ]
    let suggestions = VStack(alignment: .leading, spacing: 6) {
        KeySuggestionLabel(suggestion: .fits, current: 0)
        KeySuggestionLabel(suggestion: .fits, current: -2)
        KeySuggestionLabel(suggestion: .transpose(semitones: -3), current: 0)
        KeySuggestionLabel(suggestion: .transpose(semitones: -3), current: -3)
        KeySuggestionLabel(suggestion: .partial(semitones: -5, outside: OutsideTime(below: 0, above: 4, noteTime: 100)), current: 0)
        KeySuggestionLabel(suggestion: .partial(semitones: 2, outside: OutsideTime(below: 3, above: 0.2, noteTime: 100)), current: 0)
    }
    .padding(12)
    .frame(width: 520, alignment: .leading)

    var images: [(String, NSBitmapImageRep)] = []
    for scheme in [ColorScheme.light, ColorScheme.dark] {
        let suffix = scheme == .dark ? "dark" : "light"
        for (name, panel) in panels {
            images.append(("range-check-\(name)-\(suffix)", try bitmap(panel, scheme: scheme)))
        }
        images.append(("range-suggestions-\(suffix)", try bitmap(suggestions, scheme: scheme)))
    }

    for (name, image) in images {
        #expect(image.pixelsWide >= 440, "\(name)")
        #expect(inkShare(image) > 0.005, "\(name) shows no text")
    }

    if let folder = ProcessInfo.processInfo.environment["PITCH_DISPLAY_IMAGE_DIR"] {
        for (name, image) in images {
            let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name).png")
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try #require(image.representation(using: .png, properties: [:])).write(to: url)
        }
    }
}

/// A hosting view with no window draws the buttons. `ImageRenderer` draws a placeholder in the place of each button.
@MainActor
private func bitmap(_ view: some View, scheme: ColorScheme) throws -> NSBitmapImageRep {
    let content = view
        .background(scheme == .dark ? Color(white: 0.12) : Color(white: 0.96))
        .environment(\.colorScheme, scheme)
    let host = NSHostingView(rootView: content)
    host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
    host.frame = CGRect(origin: .zero, size: host.fittingSize)
    host.layoutSubtreeIfNeeded()
    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    return bitmap
}

/// The share of the pixels that differ clearly from the pixel at the top left corner.
private func inkShare(_ bitmap: NSBitmapImageRep) -> Double {
    guard let data = bitmap.bitmapData, bitmap.samplesPerPixel >= 3, bitmap.bitsPerSample == 8 else { return 0 }
    let step = bitmap.bitsPerPixel / 8
    func level(_ x: Int, _ y: Int) -> Int {
        let pixel = data + y * bitmap.bytesPerRow + x * step
        return Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2])
    }
    let background = level(1, 1)
    var ink = 0, total = 0
    for y in 0..<bitmap.pixelsHigh {
        for x in 0..<bitmap.pixelsWide {
            total += 1
            if abs(level(x, y) - background) > 190 { ink += 1 }
        }
    }
    return Double(ink) / Double(max(total, 1))
}
