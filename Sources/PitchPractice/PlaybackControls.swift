import PitchCore
import SwiftUI

/// The controls that change how the song plays for practice.
struct PlaybackControls: View {
    let model: PracticeModel

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
                Text("Key")
                    .frame(width: 72, alignment: .leading)
                HStack(spacing: 12) {
                    Stepper(
                        PracticeText.transposition(model.transposeSemitones),
                        value: Binding(get: { model.transposeSemitones }, set: { model.setTransposition($0) }),
                        in: Transposition.range
                    )
                    Button("Original Key") { model.setTransposition(0) }
                        .disabled(model.transposeSemitones == 0)
                }
            }
            GridRow {
                Text("Tempo")
                HStack(spacing: 12) {
                    Stepper(
                        PracticeText.percent(Double(model.tempoPercent)),
                        value: Binding(get: { model.tempoPercent }, set: { model.setTempo($0) }),
                        in: Tempo.range,
                        step: Tempo.step
                    )
                    Button("Full Tempo") { model.setTempo(Tempo.range.upperBound) }
                        .disabled(model.tempoPercent == Tempo.range.upperBound)
                }
            }
            GridRow {
                Text("Tolerance")
                HStack(spacing: 12) {
                    Stepper(
                        PracticeText.tolerance(model.toleranceCents),
                        value: Binding(get: { model.toleranceCents }, set: { model.setTolerance($0) }),
                        in: Tolerance.range,
                        step: Tolerance.step
                    )
                    Button("Standard Tolerance") { model.setTolerance(Tolerance.standard) }
                        .disabled(model.toleranceCents == Tolerance.standard)
                }
            }
            GridRow {
                Text("")
                Text("A change during practice starts a new session at the same song time.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
