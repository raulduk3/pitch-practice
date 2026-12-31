import PitchAudio
import PitchCore
import SwiftUI

struct PracticeView: View {
    @Bindable var model: PracticeModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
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
                Transport(model: model)
                if let message = model.message {
                    Text(message)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                NoteDisplayArea(model: model)
                    .movesSongByDrag(model)
                SongBar(model: model)
                Divider()
                // The priority gives the note display its minimum height first. The controls scroll in the height that stays.
                ViewThatFits(in: .vertical) {
                    PracticeControls(model: model)
                        .fixedSize(horizontal: false, vertical: true)
                    ScrollView {
                        PracticeControls(model: model)
                    }
                }
                .layoutPriority(1)
            }
        }
        .padding(16)
        .background(PlaybackKeys { model.perform($0) })
        .task { await model.load() }
    }
}

private struct PracticeControls: View {
    let model: PracticeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PlaybackControls(model: model)
            SectionControls(model: model)
            SoundControls(model: model)
            if !model.sectionLoop.passes.isEmpty {
                Divider()
                SectionPassesView(loop: model.sectionLoop)
            } else if !model.rows.isEmpty {
                Divider()
                ScoreList(rows: model.rows)
                    .frame(minHeight: 120, idealHeight: 180)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Transport: View {
    let model: PracticeModel

    var body: some View {
        HStack(spacing: 12) {
            switch model.state {
            case .idle:
                Button("Start") { Task { await model.start() } }
                    .keyboardShortcut(.defaultAction)
            case .finished:
                Button("Start Again") { Task { await model.start() } }
            case .playing:
                Button("Pause") { model.pause() }
            case .paused:
                Button("Continue") { model.resume() }
            }
            Button("Stop") { model.stop() }
                .disabled(model.state != .playing && model.state != .paused)
            Text("\(PracticeText.time(model.dragTime ?? model.songTime)) / \(PracticeText.time(model.duration))")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Spacer()
        }
    }
}

private struct SoundControls: View {
    @Bindable var model: PracticeModel

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
                Text("Original voice")
                VoiceControl(name: "Original voice", voice: $model.originalVoice)
            }
            GridRow {
                Text("Your voice")
                VoiceControl(name: "Your voice", voice: $model.monitoring)
            }
            GridRow {
                Text("Music")
                VolumeControl(name: "Music", level: $model.musicLevel)
            }
            GridRow {
                Text("Delay")
                HStack(spacing: 12) {
                    Stepper(
                        "Correction: \(PracticeText.milliseconds(model.delayOffsetMilliseconds / 1000))",
                        value: $model.delayOffsetMilliseconds,
                        in: -200...500,
                        step: 5
                    )
                    Text("Devices: \(PracticeText.milliseconds(model.delay.inputLatency + model.delay.outputLatency))")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// The volume and the switch of one voice.
struct VoiceControl: View {
    let name: String
    @Binding var voice: VoiceLevel

    var body: some View {
        HStack(spacing: 12) {
            VolumeControl(name: name, level: $voice.level)
                .disabled(!voice.isOn)
            Toggle("On", isOn: $voice.isOn)
                .accessibilityLabel(name)
        }
    }
}

struct VolumeControl: View {
    let name: String
    /// From 0 to 1.
    @Binding var level: Double

    var body: some View {
        HStack(spacing: 12) {
            Slider(value: $level, in: 0...1)
                .frame(width: 160)
                .accessibilityLabel("\(name) volume")
            Text(PracticeText.percent(level * 100))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .trailing)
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
        .frame(minHeight: 160)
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
