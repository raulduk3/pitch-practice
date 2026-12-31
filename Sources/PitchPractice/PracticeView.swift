import PitchCore
import SwiftUI

struct PracticeView: View {
    @Bindable var model: PracticeModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Button("Library") {
                    model.stop()
                    close()
                }
                Text(model.song.title)
                    .font(.title2)
                    .lineLimit(1)
                Spacer()
                if let take = model.lastTake {
                    Text(TakeText.saved(take))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(PracticeText.state(model.state))
                    .foregroundStyle(.secondary)
            }
            switch model.material {
            case .loading:
                ProgressView("Opening the song")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let reason):
                ContentUnavailableView("The song is not available", systemImage: "exclamationmark.triangle", description: Text(reason))
            case .ready:
                if let message = model.message {
                    Text(message)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                NoteDisplayArea(model: model)
                    .movesSongByDrag(model)
                if model.state == .finished, !model.rows.isEmpty {
                    // The priority gives the table the height above the minimum of the note display.
                    ScoreTables(model: model)
                        .frame(minHeight: 72, maxHeight: 220)
                        .layoutPriority(1)
                }
                SongBar(model: model)
                Divider()
                ControlBar(model: model)
            }
        }
        .padding(16)
        .background(PlaybackKeys { model.perform($0) })
        .task { await model.load() }
    }
}

/// The scores of the last session: of each pass of a repeated section, or of each note.
private struct ScoreTables: View {
    let model: PracticeModel

    var body: some View {
        if model.sectionLoop.passes.isEmpty {
            ScoreList(rows: model.rows)
        } else {
            ScrollView {
                SectionPassesView(loop: model.sectionLoop)
            }
        }
    }
}

/// The scores and the quality of each note of the last session.
struct ScoreList: View {
    let rows: [NoteRow]

    var body: some View {
        ScrollView {
            ViewThatFits(in: .horizontal) {
                PlainTable(
                    columns: SectionNoteTable.noteColumns + QualityText.columns,
                    rows: rows.map { PlainTable.Row(id: $0.id, cells: Self.scoreCells($0) + QualityText.cells($0.quality)) }
                )
                PlainTable(
                    columns: QualityText.narrowColumns,
                    rows: rows.flatMap { QualityText.narrowRows(id: $0.id, scores: Self.scoreCells($0), quality: $0.quality) }
                )
            }
        }
    }

    static func scoreCells(_ row: NoteRow) -> [String] {
        let remark = PracticeText.scoreRemark(row)
        return [
            "\(row.id)",
            PracticeText.time(row.note.start),
            PracticeText.note(NoteLabel(hz: row.note.hz)),
            remark ?? PracticeText.cents(row.score?.medianSignedCents),
            remark == nil ? PracticeText.cents(row.score?.meanAbsCents) : "",
            row.note.uncertain ? "" : PracticeText.percent(row.score?.percentInTolerance),
        ]
    }
}
