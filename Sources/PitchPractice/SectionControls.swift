import PitchCore
import SwiftUI

struct SectionControls: View {
    let model: PracticeModel

    var body: some View {
        let loop = model.sectionLoop
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 4) {
            GridRow {
                Text("Section")
                    .frame(width: 72, alignment: .leading)
                HStack(spacing: 12) {
                    mark("Set Start", value: loop.start) { loop.setStart($0) }
                        .help("Set the start of the section at the song time of the moment.")
                    mark("Set End", value: loop.end) { loop.setEnd($0) }
                        .help("Set the end of the section at the song time of the moment.")
                    Button(loop.isRepeating ? "Stop Repeat" : "Repeat") { loop.toggleRepeat() }
                        .disabled(!loop.isRepeating && loop.section == nil)
                        .help(loop.isRepeating
                            ? "The song continues after the end of the section."
                            : "The song continues at the start of the section and repeats it. Each pass gets its own scores.")
                    Button("Clear") { loop.clear() }
                        .disabled(loop.start == nil && loop.end == nil)
                }
            }
            if let problem = loop.problem {
                GridRow {
                    Text("")
                    Text(problem)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    private func mark(_ title: String, value: Double?, set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 6) {
            Button(title) { set(model.heardTime) }
            Stepper(
                value: Binding(get: { value ?? 0 }, set: set),
                in: 0...max(model.duration, 0),
                step: SectionLoopModel.step
            ) {
                Text(SectionText.time(value))
                    .monospacedDigit()
                    .frame(width: 46, alignment: .leading)
            }
            .disabled(value == nil)
            .accessibilityLabel("\(title): \(SectionText.time(value))")
        }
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
