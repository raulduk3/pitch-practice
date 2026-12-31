import PitchCore
import SwiftUI

/// The marks of the section and its repeat, in the bar.
struct SectionControls: View {
    let model: PracticeModel

    var body: some View {
        let loop = model.sectionLoop
        VStack(alignment: .leading, spacing: 2) {
            if let problem = loop.problem {
                SectionProblem(text: problem)
            } else {
                Text("Section")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            HStack(spacing: 4) {
                mark("Set Start", value: loop.start, help: "Set the start of the section at the song time of the moment.") { loop.setStart($0) }
                mark("Set End", value: loop.end, help: "Set the end of the section at the song time of the moment.") { loop.setEnd($0) }
                Toggle(isOn: Binding(get: { loop.isRepeating }, set: { _ in loop.toggleRepeat() })) {
                    label("Repeat", value: loop.isRepeating ? "On" : "Off")
                }
                .toggleStyle(.button)
                .disabled(!loop.isRepeating && loop.section == nil)
                .help(loop.isRepeating
                    ? "Click to stop the repeat. The song continues after the end of the section."
                    : "Play the section again and again. Each pass gets its own scores.")
                .accessibilityLabel("Repeat the section")
                Button { loop.clear() } label: {
                    Text("Clear").frame(height: ControlSizes.labelHeight)
                }
                .disabled(loop.start == nil && loop.end == nil)
                .help("Remove the two marks of the section.")
                .accessibilityLabel("Clear the section")
            }
        }
    }

    private func mark(_ name: String, value: Double?, help: String, set: @escaping (Double) -> Void) -> some View {
        Button { set(model.heardTime) } label: { label(name, value: SectionText.time(value)) }
            .help(help)
            .accessibilityLabel(name)
            .accessibilityValue(value == nil ? "Not set" : SectionText.time(value))
    }

    private func label(_ name: String, value: String) -> some View {
        VStack(spacing: 0) {
            Text(name)
            Text(value)
                .font(.caption)
                .monospacedDigit()
        }
        .frame(height: ControlSizes.labelHeight)
    }
}

/// Why the two marks make no section.
struct SectionProblem: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(.red)
            .lineLimit(1)
    }
}

struct SectionPassesView: View {
    @Bindable var loop: SectionLoopModel

    var body: some View {
        // The two tables go side by side where the width permits it, and one below the other in a narrow window.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                SectionPassTable(passes: loop.passes, selection: $loop.selectedPass)
                Divider()
                SectionNoteTable(pass: loop.shownPass, qualities: loop.shownQualities)
            }
            VStack(alignment: .leading, spacing: 12) {
                SectionPassTable(passes: loop.passes, selection: $loop.selectedPass)
                SectionNoteTable(pass: loop.shownPass, qualities: loop.shownQualities)
            }
            VStack(alignment: .leading, spacing: 12) {
                SectionPassTable(passes: loop.passes, selection: $loop.selectedPass)
                SectionNoteTable(pass: loop.shownPass, qualities: loop.shownQualities, isNarrow: true)
            }
        }
    }
}

struct SectionPassTable: View {
    let passes: [SectionPass]
    var selection: Binding<Int?>?

    var body: some View {
        PlainTable(
            columns: [
                .init(title: "Pass", width: 34),
                .init(title: "Section", width: 104),
                .init(title: "Mean error", width: 70),
                .init(title: "Sharp or flat", width: 96),
                .init(title: "In tolerance", width: 70),
                .init(title: ""),
            ],
            rows: passes.map { PlainTable.Row(id: $0.number, cells: SectionText.passCells($0)) },
            selection: selection,
            defaultSelection: passes.last?.number
        )
    }
}

struct SectionNoteTable: View {
    let pass: SectionPass?
    /// The quality of each note of the pass. With no value, the table has no column for it.
    var qualities: [NoteQuality?]?
    /// The quality of a note goes into a second row below its scores.
    var isNarrow = false

    static let noteColumns: [PlainTable.Column] = [
        .init(title: "Note", width: 34),
        .init(title: "Time", width: 52),
        .init(title: "Pitch", width: 40),
        .init(title: "Median error"),
        .init(title: "Mean error", width: 70),
        .init(title: "In tolerance", width: 70),
    ]

    /// The cells of the scores of each note, then the cells of its quality.
    static func rows(_ pass: SectionPass?, qualities: [NoteQuality?]) -> [PlainTable.Row] {
        (pass?.notes ?? []).enumerated().map { offset, note in
            let quality = offset < qualities.count ? QualityText.cells(qualities[offset]) : []
            return PlainTable.Row(id: note.index, cells: SectionText.noteCells(note) + quality)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(pass.map { "Notes of pass \($0.number)" } ?? "Notes")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
            if let qualities, isNarrow {
                PlainTable(
                    columns: QualityText.narrowColumns,
                    rows: (pass?.notes ?? []).enumerated().flatMap { offset, note in
                        QualityText.narrowRows(id: note.index, scores: SectionText.noteCells(note), quality: offset < qualities.count ? qualities[offset] : nil)
                    }
                )
            } else {
                PlainTable(
                    columns: Self.noteColumns + (qualities == nil ? [] : QualityText.columns),
                    rows: Self.rows(pass, qualities: qualities ?? [])
                )
            }
        }
    }
}

extension NoteDisplayDrawing {
    func drawSection(in context: inout GraphicsContext) {
        let marks = content.marks
        let color = palette.text
        if let start = marks.start, let end = marks.end, end > start {
            let left = geometry.x(time: start, now: content.now)
            let right = geometry.x(time: end, now: content.now)
            let band = CGRect(x: left, y: 0, width: right - left, height: geometry.height)
            context.fill(Path(band), with: .color(color.opacity(marks.isRepeating ? 0.1 : 0.05)))
        }
        for (time, title, isStart) in [(marks.start, "Start", true), (marks.end, "End", false)] {
            guard let time else { continue }
            let x = geometry.x(time: time, now: content.now)
            guard x >= -60, x <= geometry.width + 60 else { continue }
            var line = Path()
            line.move(to: CGPoint(x: x, y: 0))
            line.addLine(to: CGPoint(x: x, y: geometry.height))
            context.stroke(line, with: .color(color.opacity(0.7)), style: StrokeStyle(lineWidth: 1.5, dash: marks.isRepeating ? [] : [5, 4]))
            let label = Text(marks.isRepeating && isStart ? "Repeat" : title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(color.opacity(0.8))
            context.draw(label, at: CGPoint(x: x + (isStart ? 4 : -4), y: geometry.height - 4), anchor: isStart ? .bottomLeading : .bottomTrailing)
        }
    }
}
