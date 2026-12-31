import PitchCore
import SwiftUI

/// The takes of one song: hear a take, delete a take, and see two takes together.
struct TakesView: View {
    @Bindable var model: TakesModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Button("Library") {
                    model.stop()
                    close()
                }
                Text("Takes of \(model.song.title)")
                    .font(.title2)
                    .lineLimit(1)
                Spacer()
                if model.isPreparing {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            if let message = model.message {
                Text(message)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.takes.isEmpty {
                ContentUnavailableView(
                    "No takes",
                    systemImage: "waveform",
                    description: Text("The program saves a take at the end of each practice of this song.")
                )
            } else {
                ScrollView {
                    TakeList(model: model)
                }
                .frame(height: CGFloat(min(model.takes.count, 6)) * 28 + 30)
                Divider()
                if let pair = model.pair {
                    ScrollView {
                        TakePairView(pair: pair)
                    }
                } else {
                    Text("Select two takes with their check boxes to see them together.")
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(16)
        .task { model.reload() }
        .confirmationDialog(
            "Delete this take?",
            isPresented: Binding(get: { model.pendingDelete != nil }, set: { if !$0 { model.pendingDelete = nil } }),
            presenting: model.pendingDelete
        ) { _ in
            Button("Delete", role: .destructive) { model.confirmDelete() }
            Button("Cancel", role: .cancel) { model.pendingDelete = nil }
        } message: { take in
            Text("The take of \(TakeText.date(take.date)) goes away with its voice file and its scores. This cannot be undone.")
        }
    }
}

/// One line for each take, the latest first.
struct TakeList: View {
    let model: TakesModel

    private static let titles = ["", "Date", "Key", "Tempo", "Section", "Mean error", "In tolerance", "", ""]

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 5) {
            GridRow {
                ForEach(Array(Self.titles.enumerated()), id: \.offset) { _, title in
                    Text(title)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Divider()
                .gridCellUnsizedAxes(.horizontal)
            ForEach(model.takes) { take in
                GridRow {
                    Toggle(
                        "Show the take of \(TakeText.date(take.date)) together with a second take",
                        isOn: Binding(get: { model.isSelected(take) }, set: { _ in model.toggleSelection(take) })
                    )
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    ForEach(Array(TakeText.cells(take).enumerated()), id: \.offset) { index, cell in
                        Text(cell)
                            .lineLimit(1)
                            .fixedSize(horizontal: index == 0, vertical: false)
                    }
                    if model.playing == take.id {
                        Button("Stop") { model.stop() }
                            .fixedSize()
                    } else {
                        Button("Play") { Task { await model.play(take) } }
                            .fixedSize()
                            .disabled(take.audio == nil || model.isPreparing)
                            .help(take.audio == nil ? "This take has no voice file." : "Play the voice with the accompaniment.")
                    }
                    Button("Delete") { model.pendingDelete = take }
                        .fixedSize()
                }
                .monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Two takes together: the two summaries side by side, the two voice curves, and the score of each note in both takes.
struct TakePairView: View {
    let pair: TakesModel.Pair
    @State private var time: Double

    init(pair: TakesModel.Pair) {
        self.pair = pair
        _time = State(initialValue: pair.analysis.notes.first?.start ?? 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TakeSummaryTable(comparison: pair.comparison)
            TakeCurves(pair: pair, time: $time)
            TakeNoteTable(comparison: pair.comparison)
        }
    }
}

struct TakeSummaryTable: View {
    let comparison: TakeComparison

    var body: some View {
        PlainTable(
            columns: [
                .init(title: "", width: 130),
                .init(title: "Take 1", width: 190),
                .init(title: "Take 2", width: 190),
                .init(title: "Change"),
            ],
            rows: TakeText.summaryRows(comparison).enumerated().map { PlainTable.Row(id: $0.offset, cells: $0.element) }
        )
    }
}

struct TakeNoteTable: View {
    let comparison: TakeComparison

    var body: some View {
        PlainTable(
            columns: [
                .init(title: "Note", width: 34),
                .init(title: "Time", width: 48),
                .init(title: "Pitch", width: 38),
                .init(title: "Take 1 error", width: 92),
                .init(title: "In tolerance", width: 72),
                .init(title: "Take 2 error", width: 92),
                .init(title: "In tolerance", width: 72),
                .init(title: "Change"),
            ],
            rows: comparison.rows.map { PlainTable.Row(id: $0.index, cells: TakeText.noteCells($0)) }
        )
    }
}

/// The two voice curves over the target notes at one song time, which a slider sets.
struct TakeCurves: View {
    let pair: TakesModel.Pair
    @Binding var time: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            NoteDisplayCanvas(content: TakeCurves.content(pair, at: time))
                .frame(height: 220)
            HStack(spacing: 12) {
                Text("Song time")
                Slider(value: $time, in: 0...max(TakeCurves.end(pair), 1))
                Text(SectionText.time(time))
                    .monospacedDigit()
                    .frame(width: 52, alignment: .trailing)
                Text("Take 1: full line with the color of its error. Take 2: broken line.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    static func end(_ pair: TakesModel.Pair) -> Double {
        max(pair.first.last?.time ?? 0, pair.second.last?.time ?? 0, pair.analysis.notes.last?.end ?? 0)
    }

    static func content(_ pair: TakesModel.Pair, at time: Double) -> NoteDisplayContent {
        let window = NoteDisplay.window(now: time)
        func visible(_ samples: [ComparisonSample]) -> [ComparisonSample] {
            samples.filter { $0.time >= window.lowerBound - 0.1 && $0.time <= window.upperBound + 0.1 }
        }
        let atMarker = pair.first.last { $0.time <= time }
        return NoteDisplayContent(
            analysis: pair.analysis,
            live: visible(pair.first),
            // The values next to the time marker are the values of the first take.
            latest: atMarker.flatMap { time - $0.time < 0.1 ? $0 : nil },
            now: time,
            toleranceCents: pair.comparison.first.toleranceCents,
            second: visible(pair.second)
        )
    }
}

extension NoteDisplayDrawing {
    /// The voice of a second take as a broken line of one color.
    func drawSecondVoice(in context: inout GraphicsContext) {
        guard !content.second.isEmpty else { return }
        let trace = NoteDisplay.liveTrace(
            of: content.second,
            interval: content.analysis?.interval ?? 0.01,
            toleranceCents: .infinity,
            in: geometry.window(now: content.now),
            rules: Self.rules
        )
        var path = Path()
        for segment in trace {
            guard let first = segment.points.first else { continue }
            path.move(to: CGPoint(x: geometry.x(time: first.time, now: content.now), y: geometry.y(semitone: first.semitone)))
            for point in segment.points.dropFirst() {
                path.addLine(to: CGPoint(x: geometry.x(time: point.time, now: content.now), y: geometry.y(semitone: point.semitone)))
            }
        }
        context.stroke(path, with: .color(palette.noReference), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: [5, 4]))
    }
}

enum TakeText {
    static func date(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    static func key(_ semitones: Int) -> String {
        if semitones == 0 { return "Original" }
        return "\(abs(semitones)) \(abs(semitones) == 1 ? "semitone" : "semitones") \(semitones > 0 ? "up" : "down")"
    }

    /// The key in a short form, for a list.
    static func shortKey(_ semitones: Int) -> String {
        semitones == 0 ? "Original" : "\(abs(semitones)) \(semitones > 0 ? "up" : "down")"
    }

    static func section(_ take: TakeInfo) -> String {
        guard let section = take.section else { return PracticeText.none }
        return "\(SectionText.range(section)), \(take.passCount) \(take.passCount == 1 ? "pass" : "passes")"
    }

    static func cells(_ take: TakeInfo) -> [String] {
        [
            date(take.date),
            shortKey(take.settings.transposeSemitones),
            PracticeText.percent(Double(take.settings.tempoPercent)),
            section(take),
            SectionText.absoluteCents(take.summary?.meanAbsCents),
            PracticeText.percent(take.summary?.percentInTolerance),
        ]
    }

    static func saved(_ take: TakeInfo) -> String {
        "The take of \(date(take.date)) is saved."
    }

    /// A difference with its sign. `unit` follows the number.
    static func change(_ value: Double?, unit: String) -> String {
        guard let value else { return PracticeText.none }
        let rounded = Int(value.rounded())
        return "\(rounded > 0 ? "+" : "")\(rounded) \(unit)"
    }

    private static func difference(_ first: Double?, _ second: Double?) -> Double? {
        guard let first, let second else { return nil }
        return second - first
    }

    static func summaryRows(_ comparison: TakeComparison) -> [[String]] {
        let (first, second) = (comparison.first, comparison.second)
        return [
            ["Date", date(first.date), date(second.date), ""],
            ["Key", key(first.settings.transposeSemitones), key(second.settings.transposeSemitones), ""],
            ["Tempo", PracticeText.percent(Double(first.settings.tempoPercent)), PracticeText.percent(Double(second.settings.tempoPercent)), ""],
            ["Section", section(first), section(second), ""],
            ["Notes with a score", "\(first.summary?.scoredNotes ?? 0)", "\(second.summary?.scoredNotes ?? 0)", ""],
            [
                "Mean error",
                SectionText.absoluteCents(first.summary?.meanAbsCents),
                SectionText.absoluteCents(second.summary?.meanAbsCents),
                change(difference(first.summary?.meanAbsCents, second.summary?.meanAbsCents), unit: "cents"),
            ],
            ["Sharp or flat", SectionText.side(first.summary?.meanSignedCents), SectionText.side(second.summary?.meanSignedCents), ""],
            [
                "In tolerance",
                PracticeText.percent(first.summary?.percentInTolerance),
                PracticeText.percent(second.summary?.percentInTolerance),
                change(difference(first.summary?.percentInTolerance, second.summary?.percentInTolerance), unit: "%"),
            ],
        ]
    }

    static func noteCells(_ row: TakeComparison.Row) -> [String] {
        func error(_ score: NoteScore?) -> String {
            guard let score else { return "Not scored" }
            return score.medianSignedCents == nil ? "No voice" : SectionText.side(score.medianSignedCents)
        }
        return [
            "\(row.index + 1)",
            SectionText.time(row.note.start),
            PracticeText.note(NoteLabel(hz: row.note.hz)),
            error(row.first),
            PracticeText.percent(row.first?.percentInTolerance),
            error(row.second),
            PracticeText.percent(row.second?.percentInTolerance),
            change(row.percentChange, unit: "%"),
        ]
    }
}
