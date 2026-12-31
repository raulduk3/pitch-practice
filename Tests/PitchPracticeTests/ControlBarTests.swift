import AppKit
import Foundation
import SwiftUI
import Testing
import PitchAudio
import PitchCore
@testable import PitchPractice

@MainActor
private final class Session {
    let model: PracticeModel
    private let microphone: SentMicrophone
    private let made: Made

    @MainActor private final class Made {
        var engines: [PracticeEngine] = []
        var hasPermission = true
        var tones: [TonePlayer] = []
    }

    init(seconds: Double = 3) async {
        let (microphone, made) = (SentMicrophone(), Made())
        (self.microphone, self.made) = (microphone, made)
        model = PracticeModel(
            song: Song(id: "bar", title: "Tone", duration: seconds, state: .ready, originalFile: "Tone.wav"),
            dependencies: PracticeModel.Dependencies(
                load: { _ in toneMaterial(seconds: seconds) },
                permission: { await made.hasPermission },
                makeEngine: {
                    let engine = try PracticeEngine(song: $0.audio, analysis: $0.analysis, microphone: microphone, output: .offline, toleranceCents: $1)
                    made.engines.append(engine)
                    return engine
                },
                makeTonePlayer: {
                    let tone = try TonePlayer(output: .offline)
                    made.tones.append(tone)
                    return tone
                }
            )
        )
        await model.load()
    }

    func sing(blocks: Range<Int>) throws {
        try PitchPracticeTests.sing(made.engines[made.engines.count - 1], microphone: microphone, hz: 222, blocks: blocks)
        model.refresh()
    }

    var tones: [TonePlayer] { made.tones }

    func refusePermission() { made.hasPermission = false }
}

@MainActor private let minimum = RootView.minimumSize

@MainActor
private func host(_ view: some View, size: CGSize) -> NSView {
    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    host.frame = CGRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    return host
}

@MainActor
private func views<V: NSView>(_ type: V.Type, in view: NSView) -> [V] {
    view.subviews.flatMap { ($0 as? V).map { [$0] } ?? views(type, in: $0) }
}

/// A control or a text as VoiceOver reads it.
@MainActor
private struct Element {
    let node: NSObject
    var role: String { attribute("accessibilityRole") as? String ?? "" }
    var label: String { attribute("accessibilityLabel") as? String ?? "" }
    var value: String { attribute("accessibilityValue").map { "\($0)" } ?? "" }
    var spokenValue: String { attribute("accessibilityValueDescription") as? String ?? value }
    var help: String { attribute("accessibilityHelp") as? String ?? "" }
    var isEnabled: Bool { attribute("isAccessibilityEnabled") as? Bool ?? false }
    /// In the coordinates of the screen.
    var frame: CGRect { (attribute("accessibilityFrame") as? NSValue)?.rectValue ?? .zero }
    var children: [Any] { attribute("accessibilityChildren") as? [Any] ?? [] }

    private func attribute(_ name: String) -> Any? {
        node.responds(to: NSSelectorFromString(name)) ? node.value(forKey: name) : nil
    }

    func perform(_ action: String) {
        _ = node.perform(NSSelectorFromString("accessibilityPerform\(action)"))
    }
}

/// The elements of a view that is in no window or in a window that does not show. SwiftUI makes them only for a client such as VoiceOver.
@MainActor
private func elements(of view: some View, size: CGSize, inWindow: Bool = false) async throws -> (elements: [Element], host: NSView) {
    NSApplication.shared.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true, with: "AXEnhancedUserInterface")
    let host = host(view, size: size)
    if inWindow {
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
    }
    func collect(_ node: Any) -> [Element] {
        guard let element = (node as? NSObject).map(Element.init) else { return [] }
        return [element] + element.children.flatMap(collect)
    }
    for _ in 0..<100 where collect(host).count < 2 {
        try await Task.sleep(for: .milliseconds(20))
    }
    return (collect(host), host)
}

private let controlRoles: Set = ["AXButton", "AXCheckBox", "AXToggle", "AXSlider", "AXIncrementor"]

/// A song of 15 minutes with no audio, for the widest texts.
@MainActor
private func longSong() -> PracticeModel {
    PracticeModel(
        song: Song(id: "long", title: "Long", duration: 900, state: .ready, originalFile: "Long.wav"),
        dependencies: PracticeModel.Dependencies(load: { _ in toneMaterial() }, permission: { false }, makeEngine: { _, _ in throw CocoaError(.featureUnsupported) })
    )
}

@MainActor
@Test func atEachSizeTheBarIsCompleteAndNoControlScrolls() async throws {
    let session = await Session()
    let model = session.model
    func examine(controls count: Int = 20) async throws {
        for size in [minimum, CGSize(width: 900, height: 760), CGSize(width: 1600, height: 1000)] {
            // A control has a frame only in a window. The frames do not depend on the control style of the system.
            let (elements, host) = try await elements(of: PracticeView(model: model) {}, size: size, inWindow: true)
            let window = try #require(host.window)
            let controls = elements.filter { controlRoles.contains($0.role) }
            let frames = controls.map { host.convert(window.convertFromScreen($0.frame), from: nil).insetBy(dx: 3, dy: 3) }
            #expect(controls.count == count)
            #expect(frames.allSatisfy { host.bounds.insetBy(dx: 12, dy: 12).contains($0) })
            for (index, frame) in frames.enumerated() {
                #expect(frames[(index + 1)...].allSatisfy { !$0.intersects(frame) })
            }
            let sliders = controls.indices.filter { controls[$0].role == "AXSlider" }.map { frames[$0] }
            #expect(sliders.count == 3)
            #expect(try #require(sliders.map(\.minY).max()) - #require(sliders.map(\.minY).min()) < 1)
            #expect(sliders.allSatisfy { $0.width >= 100 })
            // The first control is the button to the library, and the second is play.
            let areas = frames.map { $0.width * $0.height }
            #expect(areas[1] == areas.max())
        }
    }
    try await examine()
    await model.start()
    try await examine()
    model.sectionLoop.setStart(2)
    model.sectionLoop.setEnd(1)
    model.setTransposition(-12)
    try await examine()
    model.stop()
    try await examine()
}

@MainActor
@Test func theLongestTextsOfTheBarFitTheMinimumWidth() {
    let model = longSong()
    let width = minimum.width - 32
    func size() -> CGSize {
        NSHostingController(rootView: ControlBar(model: model).fixedSize()).sizeThatFits(in: CGSize(width: 4000, height: 4000))
    }
    let height = size().height
    model.move(to: 900)
    model.originalVoice.isOn = true
    model.monitoring.level = 1
    for semitones in Transposition.range {
        model.setTransposition(semitones)
        #expect(size().width <= width)
    }
    model.setTransposition(-12)
    model.sectionLoop.setStart(888.8)
    model.sectionLoop.setEnd(888.9)
    #expect(model.sectionLoop.problem == "A section must be 1.0 s or longer.")
    #expect(size().width <= width)
    model.sectionLoop.setEnd(888.8)
    #expect(model.sectionLoop.problem == "The end of the section must be after its start.")
    #expect(size().width <= width)
    #expect(abs(size().height - height) < 1)
    model.sectionLoop.setEnd(899.9)
    model.sectionLoop.toggleRepeat()
    #expect(size().width <= width)
}

/// The note display has a minimum of 180 points and the table one of 72 points. A view with no place for them is larger than the window.
@MainActor
@Test func theNoteDisplayTheTableAndTheBarFitTheMinimumHeightWithAText() async throws {
    let session = await Session()
    let model = session.model
    func size() -> CGSize { NSHostingController(rootView: PracticeView(model: model) {}).sizeThatFits(in: minimum) }
    #expect(size() == minimum)
    await model.start()
    try session.sing(blocks: 0..<13)
    model.stop()
    session.refusePermission()
    await model.start()
    #expect(model.message != nil)
    #expect(!model.rows.isEmpty)
    #expect(size() == minimum)
}

@MainActor
@Test func eachControlOfTheBarHasANameAValueAHelpTextAndTheKeyboard() async throws {
    let session = await Session()
    let model = session.model
    await model.start()
    model.pause()
    let (elements, host) = try await elements(of: PracticeView(model: model) {}, size: minimum)
    let controls = elements.filter { controlRoles.contains($0.role) }
    #expect(controls.map(\.label) == [
        "Library", "Continue", "Stop", "Hear the note",
        "Original voice", "Original voice volume", "Your voice", "Your voice volume", "Music volume",
        "Lower the tempo", "Tempo", "Raise the tempo", "Lower the key", "Key", "Raise the key",
        "Set Start", "Set End", "Repeat the section", "Clear the section", "Settings",
    ])
    #expect(controls.dropFirst().allSatisfy { !$0.help.isEmpty })
    func value(_ label: String) -> String? { controls.first { $0.label == label }?.spokenValue }
    #expect(value("Tempo") == "100 %")
    #expect(value("Key") == "Original key")
    #expect(value("Set Start") == "Not set")
    #expect(value("Hear the note") == "A3")
    #expect(value("Your voice volume") == "50 %")
    #expect(value("Original voice") != value("Your voice"))
    #expect(views(NSControl.self, in: host).allSatisfy { !($0 as NSControl).isEnabled || $0.acceptsFirstResponder })
    model.stop()
}

@MainActor
@Test func eachButtonOfTheBarDoesItsAction() async throws {
    let session = await Session()
    let model = session.model
    func press(_ label: String) async throws {
        let (elements, host) = try await elements(of: PracticeView(model: model) {}, size: minimum)
        try withExtendedLifetime(host) {
            try #require(elements.first { $0.label == label && controlRoles.contains($0.role) }).perform("Press")
        }
    }
    try await press("Original voice")
    #expect(model.originalVoice.isOn)
    try await press("Your voice")
    #expect(!model.monitoring.isOn)
    try await press("Lower the tempo")
    #expect(model.tempoPercent == 100 - Tempo.step)
    try await press("Tempo")
    #expect(model.tempoPercent == 100)
    try await press("Raise the key")
    #expect(model.transposeSemitones == 1)
    try await press("Lower the key")
    try await press("Lower the key")
    #expect(model.transposeSemitones == -1)
    try await press("Key")
    #expect(model.transposeSemitones == 0)

    model.move(to: 0.5)
    try await press("Set Start")
    model.move(to: 0.2)
    try await press("Set End")
    let shown = try await elements(of: PracticeView(model: model) {}, size: minimum)
    #expect(shown.elements.contains { ($0.label + $0.value).contains("The end of the section must be after its start.") })
    model.move(to: 2)
    try await press("Set End")
    #expect(model.sectionLoop.marks == SectionMarks(start: 0.5, end: 2))
    try await press("Repeat the section")
    #expect(model.sectionLoop.isRepeating)
    try await press("Repeat the section")
    #expect(!model.sectionLoop.isRepeating)
    try await press("Clear the section")
    #expect(model.sectionLoop.marks == SectionMarks())

    model.move(to: 0.5)
    try await press("Hear the note")
    #expect(session.tones.count == 1)
    #expect(session.tones.first?.isPlaying == true)

    try await press("Start")
    for _ in 0..<100 where model.state != .playing { try await Task.sleep(for: .milliseconds(20)) }
    #expect(model.state == .playing)
    try await press("Stop")
    #expect(model.state == .finished)
}

@MainActor
@Test func theButtonOfTheTargetNoteIsOffWhileTheSongPlaysAndAfterTheLastNote() async throws {
    let session = await Session()
    let model = session.model
    func examine(isOn: Bool, value: String, _ place: SourceLocation = #_sourceLocation) async throws {
        let (elements, host) = try await elements(of: PracticeView(model: model) {}, size: minimum)
        let button = try #require(elements.first { $0.label == "Hear the note" })
        #expect(button.isEnabled == isOn, sourceLocation: place)
        #expect(button.spokenValue == value, sourceLocation: place)
        withExtendedLifetime(host) {}
    }
    try await examine(isOn: true, value: "A3")
    model.setTransposition(1)
    try await examine(isOn: true, value: "A#3")
    await model.start()
    try await examine(isOn: false, value: "No note")
    model.pause()
    try await examine(isOn: true, value: "A#3")
    model.stop()
    try await examine(isOn: true, value: "A#3")
    model.move(to: model.duration)
    try await examine(isOn: false, value: "No note")
}

@MainActor
@Test func theSettingsSetTheToleranceTheDelayAndTheExactSectionTimes() async throws {
    let session = await Session()
    let model = session.model
    func perform(_ action: String, _ label: String) async throws {
        let (elements, host) = try await elements(of: SettingsPanel(model: model), size: CGSize(width: 420, height: 300))
        try withExtendedLifetime(host) {
            try #require(elements.first { $0.label == label && controlRoles.contains($0.role) }).perform(action)
        }
    }
    try await perform("Increment", "Tolerance")
    #expect(model.toleranceCents == Tolerance.standard + Tolerance.step)
    try await perform("Press", "Standard Tolerance")
    #expect(model.toleranceCents == Tolerance.standard)
    try await perform("Decrement", "Delay correction")
    #expect(model.delayOffsetMilliseconds == -5)

    try await perform("Increment", "Section start")
    #expect(model.sectionLoop.start == nil)
    model.sectionLoop.setStart(0.5)
    model.sectionLoop.setEnd(2)
    try await perform("Increment", "Section start")
    try await perform("Decrement", "Section end")
    #expect(model.sectionLoop.marks == SectionMarks(start: 0.6, end: 1.9))
}

@Test func theKeyHasAShortText() {
    #expect(PracticeText.keyStep(0) == ("Original", "key"))
    #expect(PracticeText.keyStep(1) == ("Up 1", "semitone"))
    #expect(PracticeText.keyStep(-12) == ("Down 12", "semitones"))
}

@MainActor
@Test func theScoreTablesShowOnlyAfterTheStop() async throws {
    for repeats in [false, true] {
        let session = await Session()
        let model = session.model
        if repeats {
            model.sectionLoop.setStart(0.5)
            model.sectionLoop.setEnd(1.5)
            model.sectionLoop.toggleRepeat()
        }
        func tables() -> [NSScrollView] { views(NSScrollView.self, in: host(PracticeView(model: model) {}, size: minimum)) }
        await model.start()
        try session.sing(blocks: 0..<13)
        #expect(model.state == .playing)
        #expect(tables().isEmpty)
        model.pause()
        #expect(tables().isEmpty)
        model.stop()
        let table = try #require(tables().first)
        #expect(table.frame.height >= 72)
        await model.start()
        #expect(tables().isEmpty)
        model.stop()
    }
}

/// The images are the visual proof of the bar, the tables and the settings.
@MainActor
@Test(arguments: [ColorScheme.light, ColorScheme.dark])
func thePracticeViewDrawsInEachState(scheme: ColorScheme) async throws {
    let session = await Session(seconds: 12)
    let model = session.model
    func draw(_ name: String) throws {
        for (size, suffix) in [(minimum, "-minimum"), (CGSize(width: 900, height: 760), "")] {
            _ = try controlImage(of: PracticeView(model: model) {}, width: size.width, height: size.height, scheme: scheme, name: "bar-\(name)\(suffix)")
        }
    }
    try draw("ready")
    await model.start()
    try session.sing(blocks: 0..<10)
    try draw("playing")
    model.stop()
    try draw("scores")
    model.setTransposition(-12)
    model.setTempo(50)
    model.originalVoice.isOn = true
    model.sectionLoop.setStart(2)
    model.sectionLoop.setEnd(1)
    try draw("problem")
    _ = try controlImage(of: SettingsPanel(model: model), width: 420, height: 300, scheme: scheme, name: "bar-settings-problem")
    model.sectionLoop.setEnd(3.2)
    _ = try controlImage(of: SettingsPanel(model: model), width: 420, height: 300, scheme: scheme, name: "bar-settings")
    model.sectionLoop.toggleRepeat()
    await model.start()
    try draw("repeating")
    model.stop()
}
