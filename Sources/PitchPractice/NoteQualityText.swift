import PitchCore
import SwiftUI

/// The texts of the quality of a note. They are information only.
enum QualityText {
    /// The longest run with no break.
    static func held(_ quality: NoteQuality?) -> String {
        quality.map { SectionText.seconds($0.longestRunSeconds) } ?? PracticeText.none
    }

    /// The longest run, and the voiced time when a break makes it longer than the run by 0.05 s or more.
    static func length(_ quality: NoteQuality?) -> String {
        guard let quality else { return PracticeText.none }
        let run = (quality.longestRunSeconds * 10).rounded() / 10
        let voiced = (quality.voicedSeconds * 10).rounded() / 10
        let hasBreak = quality.voicedSeconds - quality.longestRunSeconds >= 0.05 && voiced > run
        return hasBreak ? String(format: "%.1f of %.1f s", run, voiced) : String(format: "%.1f s", run)
    }

    /// `steady` goes between the level and its spread.
    static func strength(_ quality: NoteQuality?, steady: String = " ") -> String {
        guard let quality else { return PracticeText.none }
        return String(format: "%.0f dBFS%@±%.1f dB", quality.levelDBFS, steady, quality.steadinessDB)
    }

    static func vibrato(_ quality: NoteQuality?, none: String = "None", separator: String = " ") -> String {
        guard let quality else { return PracticeText.none }
        guard let vibrato = quality.vibrato else { return none }
        return String(format: "%.1f Hz%@±%.0f cents", vibrato.rateHz, separator, vibrato.extentCents)
    }

    static func readout(_ quality: NoteQuality?) -> [(caption: String, value: String)] {
        [
            ("Held", held(quality)),
            ("Strength", strength(quality, steady: ", steady ")),
            ("Vibrato", vibrato(quality, none: "none", separator: ", ")),
        ]
    }

    static func cells(_ quality: NoteQuality?) -> [String] {
        [length(quality), strength(quality), vibrato(quality)]
    }

    static let columns: [PlainTable.Column] = [
        .init(title: "Held", width: 84),
        .init(title: "Strength", width: 116),
        .init(title: "Vibrato", width: 112),
    ]

    /// The columns of a note table for a width that does not hold the columns of the quality.
    /// Each note has two rows there: its scores, then its quality below them.
    static let narrowColumns: [PlainTable.Column] = [
        .init(title: "Note", width: 34),
        .init(title: "Time", width: 52),
        .init(title: "Pitch", width: 40),
        .init(title: "Median error", width: 130),
        .init(title: "Mean error", width: 124),
        .init(title: "In tolerance"),
    ]

    /// `scores` are the six cells of the scores of the note `id`.
    static func narrowRows(id: Int, scores: [String], quality: NoteQuality?) -> [PlainTable.Row] {
        [
            PlainTable.Row(id: id * 2, cells: scores),
            PlainTable.Row(id: id * 2 + 1, cells: ["", "", "", "Held \(length(quality))", strength(quality), "Vibrato \(vibrato(quality, none: "none"))"]),
        ]
    }

    /// The cells of one note in two takes: one row for each take.
    static func takeRows(_ row: TakeComparison.Row, first: NoteQuality?, second: NoteQuality?) -> [[String]] {
        let note = Array(TakeText.noteCells(row).prefix(3))
        return [note + ["Take 1"] + cells(first), ["", "", "", "Take 2"] + cells(second)]
    }
}

/// The quality of each note in two takes. Both takes are in one row where the width permits it.
struct TakeQualityTable: View {
    let pair: TakesModel.Pair

    private static let noteColumns: [PlainTable.Column] = [
        .init(title: "Note", width: 34),
        .init(title: "Time", width: 48),
        .init(title: "Pitch", width: 38),
    ]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            PlainTable(
                columns: Self.noteColumns + Self.titled("Take 1") + Self.titled("Take 2") + [.init(title: "")],
                rows: rows.map { row in
                    PlainTable.Row(id: row.index, cells: Array(row.cells[0].prefix(3)) + Array(row.cells[0].suffix(3)) + Array(row.cells[1].suffix(3)) + [""])
                }
            )
            PlainTable(
                columns: Self.noteColumns + [.init(title: "", width: 52)] + QualityText.columns + [.init(title: "")],
                rows: rows.flatMap { row in
                    row.cells.enumerated().map { PlainTable.Row(id: row.index * 2 + $0.offset, cells: $0.element + [""]) }
                }
            )
        }
    }

    private var rows: [(index: Int, cells: [[String]])] {
        pair.comparison.rows.map { row in
            (row.index, QualityText.takeRows(row, first: pair.firstQuality[row.index], second: pair.secondQuality[row.index]))
        }
    }

    private static func titled(_ take: String) -> [PlainTable.Column] {
        var columns = QualityText.columns
        columns[0].title = "\(take) held"
        return columns
    }
}
