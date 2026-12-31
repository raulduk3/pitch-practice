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
        .task { await model.load() }
    }
}

/// The controls and the scores below the note display.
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
            Text("\(PracticeText.time(model.songTime)) / \(PracticeText.time(model.duration))")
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
                Text("Song")
                Picker("Song", selection: $model.signal) {
                    ForEach(SongSignal.allCases, id: \.self) { signal in
                        Text(PracticeText.signal(signal)).tag(signal)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 280)
            }
            GridRow {
                Text("Microphone")
                HStack(spacing: 12) {
                    Toggle("Hear it in the headphones", isOn: $model.monitoring.isOn)
                    Slider(value: $model.monitoring.level, in: 0...1)
                        .frame(width: 160)
                        .disabled(!model.monitoring.isOn)
                    Text(PracticeText.percent(model.monitoring.level * 100))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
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

private struct ScoreList: View {
    let rows: [NoteRow]

    var body: some View {
        Table(rows) {
            TableColumn("Note") { row in
                Text("\(row.id)").monospacedDigit()
            }
            .width(40)
            TableColumn("Time") { row in
                Text(PracticeText.time(row.note.start)).monospacedDigit()
            }
            .width(50)
            TableColumn("Pitch") { row in
                Text(PracticeText.note(NoteLabel(hz: row.note.hz)))
            }
            .width(50)
            TableColumn("Median error") { row in
                Text(PracticeText.scoreRemark(row) ?? PracticeText.cents(row.score?.medianSignedCents)).monospacedDigit()
            }
            TableColumn("Mean error") { row in
                Text(PracticeText.scoreRemark(row) == nil ? PracticeText.cents(row.score?.meanAbsCents) : "").monospacedDigit()
            }
            TableColumn("In tolerance") { row in
                Text(row.note.uncertain ? "" : PracticeText.percent(row.score?.percentInTolerance)).monospacedDigit()
            }
        }
        .frame(minHeight: 160)
    }
}
