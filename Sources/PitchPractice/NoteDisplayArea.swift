import PitchCore
import SwiftUI

/// What the singer sees in practice in place of the error in cents.
struct LiveHelp {
    /// Nil when there is no voice or no original pitch to compare.
    var cue: Cue?
    /// The height of the cue in the display.
    var semitone: Double?
    var next: NextNote?
}

/// What the note display shows at one song time. It holds values only, so that an image can be made from fixed data.
struct NoteDisplayContent {
    var analysis: Analysis?
    /// The phrases of `analysis`. They come with the content, because each frame of the display makes a new content.
    var phrases: [Phrase] = []
    /// The live samples near the visible window, in the sequence of time.
    var live: [ComparisonSample] = []
    var latest: ComparisonSample?
    /// The quality of the note in progress.
    var quality: NoteQuality?
    /// Nil shows the error in cents, for example in the takes view.
    var help: LiveHelp?
    /// The song time that the singer hears.
    var now = 0.0
    var toleranceCents = NoteScorer.defaultToleranceCents
    var marks = SectionMarks()
    /// The voice of a second take, in the sequence of time.
    var second: [ComparisonSample] = []
}

struct NoteDisplayArea: View {
    let model: PracticeModel
    @State private var clock = ClockBox()

    var body: some View {
        TimelineView(.animation(paused: model.state != .playing)) { timeline in
            NoteDisplayCanvas(content: content(at: timeline.date))
        }
        .frame(minHeight: 180, maxHeight: .infinity)
    }

    func content(at date: Date) -> NoteDisplayContent {
        let now = model.state == .playing && model.dragTime == nil
            ? clock.value.time(reported: model.heardTime, wall: date.timeIntervalSinceReferenceDate)
            : model.heardTime
        let interval = model.analysis?.interval ?? 0.01
        let kept = Int(NoteDisplayRules().secondsBeforeMarker / interval) + 100
        return NoteDisplayContent(
            analysis: model.analysis,
            phrases: model.phrases,
            live: Array(model.comparisonSamples(from: max(model.comparisonSampleCount - kept, 0)).lastPlay),
            latest: model.latest,
            quality: model.quality,
            help: help(at: now),
            now: now,
            toleranceCents: Double(model.toleranceCents),
            marks: model.sectionLoop.marks
        )
    }

    private func help(at now: Double) -> LiveHelp {
        guard model.state == .playing || model.state == .paused else { return LiveHelp() }
        let marks = model.sectionLoop.marks
        // The song goes back at the end of a repeated section, so a note after it does not come.
        let end = marks.isRepeating ? marks.end ?? .infinity : .infinity
        // The cue belongs to the voice at the place that the song plays, not to the place that a drag shows.
        let cue = model.dragTime == nil ? model.cue : CueReader()
        return LiveHelp(
            cue: cue.cue,
            semitone: cue.semitone,
            next: NextNote.at(now, in: model.phrases, rate: model.settings.rate, end: end)
        )
    }
}

/// A reference type, because the clock changes while the view draws.
private final class ClockBox {
    var value = DisplayClock()
}

struct NoteDisplayCanvas: View {
    let content: NoteDisplayContent
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Canvas { context, size in
            NoteDisplayDrawing(content: content, palette: NoteDisplayPalette(colorScheme), size: size).draw(in: &context)
        }
        .accessibilityElement()
        .accessibilityLabel("Note display")
        .accessibilityValue(NoteDisplayReadout(content: content).spoken)
    }
}

struct NoteDisplayReadout {
    let sample: ComparisonSample?
    let deviation: Deviation
    let help: LiveHelp?
    let quality: [(caption: String, value: String)]

    init(content: NoteDisplayContent) {
        sample = content.latest
        help = content.help
        quality = QualityText.readout(content.quality)
        deviation = Deviation(cents: content.latest?.cents, toleranceCents: content.toleranceCents)
    }

    var note: String { PracticeText.note(sample?.note) }
    var level: String { PracticeText.level(sample) }
    var confidence: String { PracticeText.confidence(sample) }

    /// The sign and the value, with a shape and a word for the side, so that the side does not depend on color.
    var error: String {
        guard let cents = sample?.cents else { return PracticeText.none }
        let text = PracticeText.cents(cents)
        return switch deviation {
        case .sharp: "▲ \(text) sharp"
        case .flat: "▼ \(text) flat"
        case .inTolerance, .noReference: "● \(text)"
        }
    }

    var shortError: String? {
        guard let cents = sample?.cents else { return nil }
        let rounded = Int(cents.rounded())
        let mark = switch deviation {
        case .sharp: "▲ "
        case .flat: "▼ "
        case .inTolerance, .noReference: ""
        }
        return "\(mark)\(rounded > 0 ? "+" : "")\(rounded)"
    }

    /// What the singer must do, with a shape and a word. The arrow shows the direction to go, not the side of the voice.
    var cue: String? {
        help?.cue.map { "\(CueText.shape($0)) \(CueText.word($0))" }
    }

    /// The help in practice, or the error where there is no help.
    var guidance: (caption: String, value: String) {
        help == nil ? ("Error", error) : ("Cue", cue ?? PracticeText.none)
    }

    var levelFraction: Double {
        guard let sample, sample.level > 0 else { return 0 }
        return min(max((sample.levelDBFS + 60) / 60, 0), 1)
    }

    var confidenceFraction: Double { min(max(sample?.confidence ?? 0, 0), 1) }

    var spoken: String {
        "Note \(note), \(spokenGuidance), level \(level), confidence \(confidence), "
            + quality.map { "\($0.caption.lowercased()) \($0.value)" }.joined(separator: ", ")
    }

    private var spokenGuidance: String {
        guard let help else { return "error \(error)" }
        let cue = help.cue.map { "cue \(CueText.word($0))" } ?? "no cue"
        return help.next.map { "\(cue), next note \(CueText.spokenStep($0))" } ?? cue
    }
}

enum CueText {
    /// The word "next" and the number keep the arrow apart from the arrow of the cue.
    static func step(_ next: NextNote) -> String {
        guard next.semitones != 0 else { return "next same" }
        return "next \(next.semitones > 0 ? "▲" : "▼") \(abs(next.semitones))"
    }

    static func spokenStep(_ next: NextNote) -> String {
        guard next.semitones != 0 else { return "the same" }
        let count = abs(next.semitones)
        return "\(count) \(count == 1 ? "semitone" : "semitones") \(next.semitones > 0 ? "up" : "down")"
    }

    static func shape(_ cue: Cue) -> String {
        switch cue {
        case .higher, .octaveHigher: "▲"
        case .lower, .octaveLower: "▼"
        case .good: "●"
        }
    }

    static func word(_ cue: Cue) -> String {
        switch cue {
        case .higher: "higher"
        case .lower: "lower"
        case .good: "good"
        case .octaveHigher: "octave higher"
        case .octaveLower: "octave lower"
        }
    }
}

struct NoteDisplayPalette {
    var background: Color
    var sharpRow: Color
    var grid: Color
    var octaveLine: Color
    var text: Color
    var secondaryText: Color
    var bar: Color
    var uncertain: Color
    var curve: Color
    var inTolerance: Color
    var outOfTolerance: Color
    var noReference: Color

    init(_ scheme: ColorScheme) {
        func color(_ light: UInt32, _ dark: UInt32) -> Color {
            let hex = scheme == .dark ? dark : light
            return Color(
                red: Double((hex >> 16) & 0xFF) / 255,
                green: Double((hex >> 8) & 0xFF) / 255,
                blue: Double(hex & 0xFF) / 255
            )
        }
        background = color(0xFFFFFF, 0x1C1E21)
        sharpRow = color(0xF3F4F6, 0x24272B)
        grid = color(0xE1E4E8, 0x30353B)
        octaveLine = color(0xB4BBC3, 0x535B65)
        text = color(0x1F2328, 0xE6EDF3)
        secondaryText = color(0x57606A, 0x9AA4AF)
        bar = color(0x2F6FDE, 0x5B9BFF)
        uncertain = color(0x7B848E, 0x8B949E)
        curve = color(0x24292F, 0xE6EDF3)
        inTolerance = color(0x1A7F37, 0x3FB950)
        outOfTolerance = color(0xC4380D, 0xFF8A5C)
        noReference = color(0x8250DF, 0xB694FF)
    }

    func live(_ deviation: Deviation) -> Color {
        switch deviation {
        case .inTolerance: inTolerance
        case .sharp, .flat: outOfTolerance
        case .noReference: noReference
        }
    }
}

extension NoteDisplayPalette {
    /// The color of the voice at the time marker. In practice it is the color of the cue, so a vibrato does not change it.
    func voice(_ readout: NoteDisplayReadout) -> Color {
        guard readout.sample?.cents != nil, let cue = readout.help?.cue else { return live(readout.deviation) }
        return self.cue(cue)
    }

    func cue(_ cue: Cue) -> Color {
        cue == .good ? inTolerance : outOfTolerance
    }
}

/// One frame of the note display. It makes paths only for the visible time window.
struct NoteDisplayDrawing {
    static let labelWidth = 44.0
    static let readoutHeight = 66.0
    /// Where each value of the quality of the note starts, from the left of the readout.
    static let qualityColumns = [0.0, 76, 282]
    /// The width that the longest values of the quality need.
    static let qualityWidth = 430.0
    /// The height of the place of the next note, at the top of the plot. In practice the cue stays below it.
    static let nextHeight = 26.0
    static let rules = NoteDisplayRules()

    let content: NoteDisplayContent
    let palette: NoteDisplayPalette
    let size: CGSize
    let geometry: NoteDisplayGeometry
    let readout: NoteDisplayReadout

    init(content: NoteDisplayContent, palette: NoteDisplayPalette, size: CGSize) {
        self.content = content
        self.palette = palette
        self.size = size
        readout = NoteDisplayReadout(content: content)
        geometry = NoteDisplayGeometry(
            width: max(size.width - Self.labelWidth, 1),
            height: max(size.height - Self.readoutHeight, 1),
            range: NoteDisplay.range(of: content.analysis?.notes ?? [], at: content.now, rules: Self.rules),
            rules: Self.rules
        )
    }

    func draw(in context: inout GraphicsContext) {
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(palette.background))

        var plot = context
        plot.translateBy(x: Self.labelWidth, y: Self.readoutHeight)
        plot.clip(to: Path(CGRect(x: 0, y: 0, width: geometry.width, height: geometry.height)))
        drawGrid(in: &plot)
        drawSection(in: &plot)
        drawConnections(in: &plot)
        drawBars(in: &plot)
        drawCurve(in: &plot)
        drawLive(in: &plot)
        drawSecondVoice(in: &plot)
        drawMarker(in: &plot)
        drawNext(in: &plot)

        drawNoteNames(in: &context)
        drawReadout(in: &context)
    }

    private func x(_ time: Double) -> Double { geometry.x(time: time, now: content.now) }
    private func point(_ point: CurvePoint) -> CGPoint { CGPoint(x: x(point.time), y: geometry.y(semitone: point.semitone)) }
    private var window: ClosedRange<Double> { geometry.window(now: content.now) }

    private func drawGrid(in context: inout GraphicsContext) {
        let row = geometry.semitoneHeight
        for semitone in geometry.gridSemitones {
            let y = geometry.y(semitone: Double(semitone))
            let pitchClass = ((semitone % 12) + 12) % 12
            if [1, 3, 6, 8, 10].contains(pitchClass) {
                context.fill(Path(CGRect(x: 0, y: y - row / 2, width: geometry.width, height: row)), with: .color(palette.sharpRow))
            }
        }
        for semitone in geometry.gridSemitones {
            let y = geometry.y(semitone: Double(semitone))
            let isC = semitone % 12 == 0
            var line = Path()
            line.move(to: CGPoint(x: 0, y: y))
            line.addLine(to: CGPoint(x: geometry.width, y: y))
            context.stroke(line, with: .color(isC ? palette.octaveLine : palette.grid), lineWidth: 1)
        }
    }

    /// A line is wide and has the color of the bars, so that it does not look like the thin curve of the measured pitch.
    private func drawConnections(in context: inout GraphicsContext) {
        for connection in NoteDisplay.connections(of: content.phrases, in: window) {
            var line = Path()
            line.move(to: point(connection.start))
            line.addLine(to: point(connection.end))
            if connection.isQuiet {
                context.stroke(line, with: .color(palette.uncertain), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            } else {
                context.stroke(line, with: .color(palette.bar.opacity(0.6)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            }
        }
    }

    private func drawBars(in context: inout GraphicsContext) {
        let height = max(2 * content.toleranceCents / 100 * geometry.semitoneHeight, 6)
        for bar in NoteDisplay.bars(of: content.phrases, in: window) {
            let rect = CGRect(
                x: x(bar.start),
                y: geometry.y(semitone: bar.semitone) - height / 2,
                width: max(x(bar.end) - x(bar.start), 2),
                height: height
            )
            let shape = Path(roundedRect: rect, cornerRadius: 3)
            if bar.uncertain {
                context.stroke(shape, with: .color(palette.uncertain), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            } else {
                let isAtMarker = bar.start <= content.now && content.now < bar.end
                context.fill(shape, with: .color(palette.bar.opacity(isAtMarker ? 0.6 : 0.32)))
                context.stroke(shape, with: .color(palette.bar), lineWidth: 1)
            }
        }
    }

    private func drawCurve(in context: inout GraphicsContext) {
        guard let analysis = content.analysis else { return }
        var clear = Path()
        var quiet = Path()
        for part in NoteDisplay.curve(of: analysis, in: window, rules: Self.rules) {
            if part.isQuiet {
                add(part.points, to: &quiet)
            } else {
                add(part.points, to: &clear)
            }
        }
        context.stroke(clear, with: .color(palette.curve.opacity(0.85)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        context.stroke(quiet, with: .color(palette.uncertain), style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
    }

    private func drawLive(in context: inout GraphicsContext) {
        let interval = content.analysis?.interval ?? 0.01
        let trace = NoteDisplay.liveTrace(
            of: content.live,
            interval: interval,
            toleranceCents: content.toleranceCents,
            in: window,
            rules: Self.rules
        )
        for segment in trace {
            var path = Path()
            add(segment.points, to: &path)
            context.stroke(path, with: .color(palette.live(segment.deviation)), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        }
    }

    private func add(_ points: [CurvePoint], to path: inout Path) {
        guard let first = points.first else { return }
        path.move(to: point(first))
        if points.count == 1 {
            path.addLine(to: point(first))
        }
        for next in points.dropFirst() {
            path.addLine(to: point(next))
        }
    }

    private func drawMarker(in context: inout GraphicsContext) {
        let markerX = geometry.markerX
        var line = Path()
        line.move(to: CGPoint(x: markerX, y: 0))
        line.addLine(to: CGPoint(x: markerX, y: geometry.height))
        context.stroke(line, with: .color(palette.text.opacity(0.75)), lineWidth: 1.5)

        var cap = Path()
        cap.move(to: CGPoint(x: markerX - 6, y: 0))
        cap.addLine(to: CGPoint(x: markerX + 6, y: 0))
        cap.addLine(to: CGPoint(x: markerX, y: 8))
        cap.closeSubpath()
        context.fill(cap, with: .color(palette.text))

        guard let sample = content.latest, abs(content.now - sample.time) < 0.5 else { return }
        if let hz = sample.hz { drawVoice(at: geometry.y(hz: hz), in: &context) }

        if let help = content.help {
            guard let cue = help.cue, let text = readout.cue, let semitone = help.semitone else { return }
            // The label is on the side of the voice that is away from the target, so it does not hide the target.
            let isAbove = cue == .lower || cue == .octaveLower
            drawLabel(text, color: palette.cue(cue), at: geometry.y(semitone: semitone), isAbove: isAbove, in: &context)
        } else if let text = readout.shortError, let hz = sample.hz {
            drawLabel(text, color: palette.voice(readout), at: geometry.y(hz: hz), isAbove: (sample.cents ?? 0) >= 0, in: &context)
        }
    }

    /// The voice at the time marker. A voice outside the visible pitches is at the edge: a ring in practice, because an arrow there
    /// has the opposite direction of the cue, and an arrow in the takes view.
    private func drawVoice(at y: Double, in context: inout GraphicsContext) {
        let color = palette.voice(readout)
        let center = CGPoint(x: geometry.markerX, y: insideY(y))
        let isOutside = y < 0 || y > geometry.height
        if isOutside, content.help == nil {
            let tip = y < 0 ? -9.0 : 9.0
            var arrow = Path()
            arrow.move(to: CGPoint(x: center.x - 7, y: center.y))
            arrow.addLine(to: CGPoint(x: center.x + 7, y: center.y))
            arrow.addLine(to: CGPoint(x: center.x, y: center.y + tip))
            arrow.closeSubpath()
            context.fill(arrow, with: .color(color))
            return
        }
        let dot = Path(ellipseIn: CGRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12))
        context.fill(dot, with: .color(isOutside ? palette.background : color))
        context.stroke(dot, with: .color(isOutside ? color : palette.background), lineWidth: 2)
    }

    private func insideY(_ y: Double) -> Double { min(max(y, 9), geometry.height - 9) }

    private func drawLabel(_ text: String, color: Color, at y: Double, isAbove: Bool, in context: inout GraphicsContext) {
        let label = context.resolve(Text(text).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(color))
        let labelSize = label.measure(in: CGSize(width: 200, height: 40))
        let preferred = insideY(y) + (isAbove ? -1 : 1) * (14 + labelSize.height / 2)
        let top = content.help == nil ? 0 : Self.nextHeight
        let labelY = min(max(preferred, top + labelSize.height / 2 + 2), geometry.height - labelSize.height / 2 - 2)
        let box = CGRect(
            x: geometry.markerX + 10,
            y: labelY - labelSize.height / 2 - 2,
            width: labelSize.width + 10,
            height: labelSize.height + 4
        )
        let pill = Path(roundedRect: box, cornerRadius: 4)
        context.fill(pill, with: .color(palette.background.opacity(0.92)))
        context.stroke(pill, with: .color(color), lineWidth: 1)
        context.draw(label, at: CGPoint(x: box.midX, y: box.midY), anchor: .center)
    }

    /// The step to the next note is a filled label with the color of the target notes, at a fixed place. The cue is an outline at the voice.
    private func drawNext(in context: inout GraphicsContext) {
        guard let next = content.help?.next else { return }
        let label = context.resolve(Text(CueText.step(next)).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(palette.background))
        let labelSize = label.measure(in: CGSize(width: 200, height: 40))
        let box = CGRect(x: geometry.markerX + 10, y: 4, width: labelSize.width + 16, height: Self.nextHeight - 6)
        context.fill(Path(roundedRect: box, cornerRadius: box.height / 2), with: .color(palette.bar))
        context.draw(label, at: CGPoint(x: box.midX, y: box.midY), anchor: .center)
    }

    private func drawNoteNames(in context: inout GraphicsContext) {
        let row = geometry.semitoneHeight
        for semitone in geometry.gridSemitones {
            let pitchClass = ((semitone % 12) + 12) % 12
            // In a low display, only names that are two semitones or more apart have a place.
            guard row >= 12 || (row >= 7 && [2, 4, 7, 9].contains(pitchClass)) || pitchClass == 0 else { continue }
            let y = geometry.y(semitone: Double(semitone))
            guard y >= 6, y <= geometry.height - 6, let label = NoteLabel(hz: Semitone.hz(Double(semitone))) else { continue }
            let text = Text(label.text)
                .font(.system(size: 11, weight: pitchClass == 0 ? .semibold : .regular))
                .foregroundStyle(pitchClass == 0 ? palette.text : palette.secondaryText)
            context.draw(text, at: CGPoint(x: Self.labelWidth - 6, y: Self.readoutHeight + y), anchor: .trailing)
        }
    }

    private func drawReadout(in context: inout GraphicsContext) {
        let guidance = readout.guidance
        let color = if content.help != nil {
            content.help?.cue.map(palette.cue) ?? palette.text
        } else {
            content.latest?.cents == nil ? palette.text : palette.live(readout.deviation)
        }
        let columns: [(caption: String, value: String, width: Double, color: Color, meter: Double?)] = [
            ("Note", readout.note, 60, palette.text, nil),
            (guidance.caption, guidance.value, 176, color, nil),
            ("Level", readout.level, 104, palette.text, readout.levelFraction),
            ("Confidence", readout.confidence, 84, palette.text, readout.confidenceFraction),
        ]
        let total = max(columns.reduce(0) { $0 + $1.width }, Self.qualityWidth)
        let start = max(min(Self.labelWidth + geometry.markerX + 12, size.width - total - 4), 4)
        var left = start
        for column in columns {
            context.draw(
                Text(column.caption).font(.system(size: 10)).foregroundStyle(palette.secondaryText),
                at: CGPoint(x: left, y: 4),
                anchor: .topLeading
            )
            context.draw(
                Text(column.value).font(.system(size: 15, weight: .medium)).monospacedDigit().foregroundStyle(column.color),
                at: CGPoint(x: left, y: 17),
                anchor: .topLeading
            )
            if let fraction = column.meter {
                let track = CGRect(x: left, y: 40, width: column.width - 20, height: 3)
                context.fill(Path(roundedRect: track, cornerRadius: 1.5), with: .color(palette.grid))
                let filled = CGRect(x: left, y: 40, width: track.width * fraction, height: 3)
                context.fill(Path(roundedRect: filled, cornerRadius: 1.5), with: .color(palette.secondaryText))
            }
            left += column.width
        }
        left = start
        for (offset, item) in zip(Self.qualityColumns, readout.quality) {
            let text = Text("\(item.caption) ").foregroundStyle(palette.secondaryText) + Text(item.value).foregroundStyle(palette.text)
            context.draw(text.font(.system(size: 11)).monospacedDigit(), at: CGPoint(x: start + offset, y: 47), anchor: .topLeading)
        }
    }
}
