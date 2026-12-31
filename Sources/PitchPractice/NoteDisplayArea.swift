import PitchCore
import SwiftUI

/// The place of the note display in the practice view. It shows the live values as text.
/// The display with a time axis goes into this view: it reads `model.analysis`, `model.songTime` and `model.comparisonSamples(from:)`.
struct NoteDisplayArea: View {
    let model: PracticeModel

    var body: some View {
        let sample = model.latest
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 24, verticalSpacing: 6) {
            GridRow {
                value("Note", PracticeText.note(sample?.note))
                value("Error", PracticeText.cents(sample?.cents))
                value("Voice", PracticeText.hz(sample?.hz))
            }
            GridRow {
                value("Original", PracticeText.hz(sample?.referenceHz))
                value("Level", PracticeText.level(sample))
                value("Confidence", PracticeText.confidence(sample))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func value(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(text)
                .font(.title3)
                .monospacedDigit()
        }
        .frame(minWidth: 130, alignment: .leading)
    }
}
