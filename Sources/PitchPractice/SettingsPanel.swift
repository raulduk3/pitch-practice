import PitchCore
import SwiftUI

/// The controls that the singer sets before the song, not during it.
struct SettingsPanel: View {
    @Bindable var model: PracticeModel

    var body: some View {
        let loop = model.sectionLoop
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 12) {
            GridRow {
                Text("Tolerance")
                HStack(spacing: 12) {
                    Stepper(
                        value: Binding(get: { model.toleranceCents }, set: { model.setTolerance($0) }),
                        in: Tolerance.range,
                        step: Tolerance.step
                    ) { value(PracticeText.tolerance(model.toleranceCents)) }
                        .help("The largest error that counts as correct.")
                        .accessibilityLabel("Tolerance")
                        .accessibilityValue(PracticeText.tolerance(model.toleranceCents))
                    Button("Standard Tolerance") { model.setTolerance(Tolerance.standard) }
                        .disabled(model.toleranceCents == Tolerance.standard)
                        .help("Set the tolerance to \(PracticeText.tolerance(Tolerance.standard)).")
                }
            }
            GridRow {
                Text("Delay correction")
                HStack(spacing: 12) {
                    let correction = PracticeText.milliseconds(model.delayOffsetMilliseconds / 1000)
                    Stepper(value: $model.delayOffsetMilliseconds, in: -200...500, step: 5) { value(correction) }
                        .help("A time to add to the delay that the audio devices report.")
                        .accessibilityLabel("Delay correction")
                        .accessibilityValue(correction)
                    Text("Devices: \(PracticeText.milliseconds(model.delay.inputLatency + model.delay.outputLatency))")
                        .foregroundStyle(.secondary)
                }
            }
            Divider()
            mark("Section start", loop.start) { loop.setStart($0) }
            mark("Section end", loop.end) { loop.setEnd($0) }
            if let problem = loop.problem {
                SectionProblem(text: problem)
            }
            Divider()
            Text("A change of the key, the tempo or the tolerance during practice starts a new session at the same song time.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 330, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .controlSize(.regular)
        .padding(16)
        .background(PlaybackKeys { model.perform($0) })
    }

    private func value(_ text: String) -> some View {
        Text(text)
            .monospacedDigit()
            .frame(width: 72, alignment: .leading)
    }

    private func mark(_ name: String, _ time: Double?, set: @escaping @MainActor (Double) -> Void) -> some View {
        GridRow {
            Text(name)
            Stepper(
                value: Binding(get: { time ?? 0 }, set: set),
                in: 0...max(model.duration, 0),
                step: SectionLoopModel.step
            ) { value(SectionText.time(time)) }
                .disabled(time == nil)
                .help(time == nil ? "Set the mark in the bar first." : "Move the mark in steps of 0.1 s.")
                .accessibilityLabel(name)
                .accessibilityValue(SectionText.time(time))
        }
    }
}
