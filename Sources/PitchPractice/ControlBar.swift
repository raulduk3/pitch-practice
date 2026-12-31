import PitchAudio
import PitchCore
import SwiftUI

/// The controls that the singer uses during the song. The bar has a fixed height and never scrolls.
/// Its largest width keeps the play button the largest control.
struct ControlBar: View {
    @Bindable var model: PracticeModel
    @State private var showsSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Transport(model: model)
                Divider()
                // The three sliders are on one line, because each is at the bottom of its control.
                HStack(alignment: .bottom, spacing: 10) {
                    VoiceControl(name: "Original voice", symbol: "speaker.wave.2.fill", offSymbol: "speaker.slash.fill", voice: $model.originalVoice)
                    VoiceControl(name: "Your voice", symbol: "mic.fill", offSymbol: "mic.slash.fill", voice: $model.monitoring)
                    MusicControl(level: $model.musicLevel)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .bottom, spacing: 8) {
                StepControl.tempo(model)
                Divider()
                StepControl.key(model)
                Divider()
                SectionControls(model: model)
                Spacer(minLength: 0)
                Button { showsSettings = true } label: {
                    Image(systemName: "gearshape")
                        .frame(height: ControlSizes.labelHeight)
                }
                .help("Settings: tolerance, delay correction and exact section times.")
                .accessibilityLabel("Settings")
                .popover(isPresented: $showsSettings, arrowEdge: .top) { SettingsPanel(model: model) }
            }
            .fixedSize(horizontal: false, vertical: true)
            // A small button has less space around its label, so the row fits the minimum window. The text keeps its size.
            .controlSize(.small)
            .font(.body)
        }
        .buttonBorderShape(.roundedRectangle)
        .controlSize(.large)
        .frame(maxWidth: 660)
        .frame(maxWidth: .infinity)
    }
}

enum ControlSizes {
    /// The height of the label of each large button. A name and a value go in it, one above the other.
    static let labelHeight = 28.0
}

private struct Transport: View {
    let model: PracticeModel

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Button { Task { await model.togglePlayback() } } label: {
                VStack(spacing: 4) {
                    Image(systemName: model.state == .playing ? "pause.fill" : "play.fill")
                        .font(.title)
                    Text(name)
                        .fontWeight(.semibold)
                }
                .frame(width: 72, height: 50)
            }
            .keyboardShortcut(model.canStart ? .defaultAction : nil)
            .help("\(name) the song. The space bar does the same.")
            .accessibilityLabel(name)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Button { model.stop() } label: {
                        Image(systemName: "stop.fill")
                            .frame(height: ControlSizes.labelHeight)
                    }
                    .disabled(model.state != .playing && model.state != .paused)
                    .help("Stop the song and show the scores.")
                    .accessibilityLabel("Stop")
                    TargetToneButton(model: model)
                }
                Spacer(minLength: 4)
                Text("\(PracticeText.time(model.dragTime ?? model.songTime)) / \(PracticeText.time(model.duration))")
                    .monospacedDigit()
                    .accessibilityLabel("Song time")
                    .accessibilityValue(SongBar.spoken(model.dragTime ?? model.songTime, of: model.duration))
            }
            .frame(width: 92, alignment: .leading)
        }
    }

    private var name: String {
        switch model.state {
        case .idle, .finished: "Start"
        case .playing: "Pause"
        case .paused: "Continue"
        }
    }
}

/// Plays the target note at the time marker, or the next one. It shows the name of this note.
private struct TargetToneButton: View {
    let model: PracticeModel

    var body: some View {
        let label = model.target.flatMap { NoteLabel(hz: $0.hz) }
        Button { model.hearTarget() } label: {
            VStack(spacing: 0) {
                Image(systemName: "tuningfork")
                Text(PracticeText.note(label))
                    .font(.caption)
                    .lineLimit(1)
            }
            .frame(width: 26, height: ControlSizes.labelHeight)
        }
        .disabled(label == nil)
        .help("Hear the note at the time marker, or the next one. Use it before the start or in a pause.")
        .accessibilityLabel("Hear the note")
        .accessibilityValue(label?.text ?? "No note")
    }
}

/// The switch of one voice with its volume. The word and the icon also show the state of the switch.
private struct VoiceControl: View {
    let name: String
    let symbol: String
    let offSymbol: String
    @Binding var voice: VoiceLevel

    var body: some View {
        VStack(spacing: 6) {
            Toggle(isOn: $voice.isOn) {
                SoundLabel(name: name, symbol: voice.isOn ? symbol : offSymbol, value: voice.isOn ? "On, \(PracticeText.percent(voice.level * 100))" : "Off")
            }
            .toggleStyle(.button)
            .help(voice.isOn ? "\(name) is on. Click to set it to off." : "\(name) is off. Click to set it to on.")
            .accessibilityLabel(name)
            VolumeSlider(name: name, level: $voice.level)
                .disabled(!voice.isOn)
        }
        .accessibilityElement(children: .contain)
    }
}

private struct MusicControl: View {
    @Binding var level: Double

    var body: some View {
        VStack(spacing: 6) {
            SoundLabel(name: "Music", symbol: "music.note", value: PracticeText.percent(level * 100))
                .padding(.vertical, 4)
                .accessibilityHidden(true)
            VolumeSlider(name: "Music", level: $level)
        }
    }
}

private struct SoundLabel: View {
    let name: String
    let symbol: String
    let value: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 0) {
                Text(name)
                Text(value)
                    .font(.caption)
                    .monospacedDigit()
            }
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: ControlSizes.labelHeight)
    }
}

private struct VolumeSlider: View {
    let name: String
    /// From 0 to 1.
    @Binding var level: Double

    var body: some View {
        Slider(value: $level, in: 0...1)
            .controlSize(.small)
            .help("\(name) volume")
            .accessibilityLabel("\(name) volume")
            .accessibilityValue(PracticeText.percent(level * 100))
    }
}

/// A value between a minus button and a plus button. A click on the value sets it to its standard.
private struct StepControl: View {
    let title: String
    let value: String
    var unit: String?
    let spoken: String
    let standardName: String
    let number: Int
    let range: ClosedRange<Int>
    var step = 1
    let standard: Int
    let width: CGFloat
    let set: (Int) -> Void

    static func tempo(_ model: PracticeModel) -> StepControl {
        let text = PracticeText.percent(Double(model.tempoPercent))
        return StepControl(
            title: "Tempo", value: text, spoken: text, standardName: "full tempo",
            number: model.tempoPercent, range: Tempo.range, step: Tempo.step, standard: Tempo.range.upperBound,
            width: 48, set: model.setTempo
        )
    }

    static func key(_ model: PracticeModel) -> StepControl {
        let text = PracticeText.keyStep(model.transposeSemitones)
        return StepControl(
            title: "Key", value: text.value, unit: text.unit, spoken: PracticeText.transposition(model.transposeSemitones), standardName: "the original key",
            number: model.transposeSemitones, range: Transposition.range, standard: 0,
            width: 62, set: model.setTransposition
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            HStack(spacing: 2) {
                button("minus", "Lower the \(title.lowercased())", to: number - step)
                Button { set(standard) } label: {
                    VStack(spacing: 0) {
                        Text(value)
                            .font(.body.weight(.semibold))
                            .monospacedDigit()
                        if let unit {
                            Text(unit).font(.caption)
                        }
                    }
                    .foregroundStyle(Color(nsColor: .labelColor))
                    .frame(width: width)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("\(title): \(spoken). Click to go back to \(standardName).")
                .accessibilityLabel(title)
                .accessibilityValue(spoken)
                .accessibilityHint("Goes back to \(standardName).")
                button("plus", "Raise the \(title.lowercased())", to: number + step)
            }
        }
    }

    private func button(_ symbol: String, _ name: String, to next: Int) -> some View {
        Button { set(next) } label: {
            Image(systemName: symbol)
                .frame(width: 12, height: ControlSizes.labelHeight)
        }
        .disabled(!range.contains(next))
        .help("\(name). A change during practice starts a new session at the same song time.")
        .accessibilityLabel(name)
    }
}
