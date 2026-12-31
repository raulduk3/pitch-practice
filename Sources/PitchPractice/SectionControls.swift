import PitchCore
import SwiftUI

/// The marks of a section and the control of its repeat.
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

    /// One mark: a button that sets it at the song time of the moment, and a control that moves it in small steps.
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

/// The scores of each pass of a repeated section: one line for each pass, and the notes of one pass.
struct SectionPassesView: View {
    @Bindable var loop: SectionLoopModel

    var body: some View {
        // The two tables go side by side where the width permits it, and one below the other in a narrow window.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                SectionPassTable(passes: loop.passes, selection: $loop.selectedPass)
                Divider()
                SectionNoteTable(pass: loop.shownPass)
            }
            VStack(alignment: .leading, spacing: 12) {
                SectionPassTable(passes: loop.passes, selection: $loop.selectedPass)
                SectionNoteTable(pass: loop.shownPass)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(pass.map { "Notes of pass \($0.number)" } ?? "Notes")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
            PlainTable(
                columns: [
                    .init(title: "Note", width: 34),
                    .init(title: "Time", width: 52),
                    .init(title: "Pitch", width: 40),
                    .init(title: "Median error"),
                    .init(title: "Mean error", width: 70),
                    .init(title: "In tolerance", width: 70),
                ],
                rows: (pass?.notes ?? []).map { PlainTable.Row(id: $0.index, cells: SectionText.noteCells($0)) }
            )
        }
    }
}

extension NoteDisplayDrawing {
    /// The section as a band behind the notes, with a line at each mark.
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
