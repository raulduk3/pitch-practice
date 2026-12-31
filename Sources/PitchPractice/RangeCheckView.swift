import PitchCore
import SwiftUI

struct RangeCheckView: View {
    @State private var model: RangeCheckModel
    let close: () -> Void

    init(advice: KeyAdvice, close: @escaping () -> Void) {
        _model = State(initialValue: RangeCheckModel(advice: advice))
        self.close = close
    }

    var body: some View {
        RangeCheckPanel(
            screen: model.screen,
            message: model.message,
            canAdvance: model.canAdvance,
            quality: model.quality,
            earlierChecks: model.advice.earlierChecks,
            start: { Task { await model.start() } },
            advance: model.advance,
            cancel: model.stop,
            close: close
        )
        .onDisappear { model.stop() }
    }
}

/// The content of the range check for one state, with no model.
struct RangeCheckPanel: View {
    let screen: RangeCheckModel.Screen
    var message: String?
    var canAdvance = false
    /// The quality of the last held note of a step.
    var quality: NoteQuality?
    var earlierChecks = 0
    var start: () -> Void = {}
    var advance: () -> Void = {}
    var cancel: () -> Void = {}
    var close: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Range Check")
                .font(.title2.weight(.semibold))
            content
            if let message {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Spacer()
                buttons
            }
        }
        .padding(20)
        .frame(width: 440, alignment: .leading)
    }

    @ViewBuilder private var content: some View {
        switch screen {
        case .introduction:
            Text("The check finds the lowest and the highest note that you sing with a steady pitch. The program then suggests a key for each song.")
                .fixedSize(horizontal: false, vertical: true)
            Text("The check uses the microphone. Use a quiet room, and sing each note at a moderate level.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .step(let step, let live):
            VStack(alignment: .leading, spacing: 4) {
                Text(RangeText.stepNumber(step))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(RangeText.instruction(step))
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(RangeText.liveNote(live))
                    .font(.system(size: 40, weight: .medium).monospacedDigit())
                    .frame(minWidth: 90, alignment: .leading)
                Text(RangeText.liveDetail(live))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Text(RangeText.held(step))
                .fixedSize(horizontal: false, vertical: true)
            QualityGrid(columns: [("Held note", quality)])
        case .result(let range):
            VStack(alignment: .leading, spacing: 4) {
                Text("Your range")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(RangeText.range(range))
                    .font(.system(size: 40, weight: .medium))
                Text(RangeText.measured(range, earlierChecks: earlierChecks))
                    .foregroundStyle(.secondary)
            }
            if range.lowQuality != nil || range.highQuality != nil {
                QualityGrid(columns: [
                    ("Lowest, \(PracticeText.note(range.lowLabel))", range.lowQuality),
                    ("Highest, \(PracticeText.note(range.highLabel))", range.highQuality),
                ])
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        switch screen {
        case .introduction:
            Button("Close", action: close)
                .keyboardShortcut(.cancelAction)
            Button("Start", action: start)
                .keyboardShortcut(.defaultAction)
        case .step(let step, _):
            Button("Cancel", action: cancel)
                .keyboardShortcut(.cancelAction)
            Button(step.isLowest ? "Next" : "Finish", action: advance)
                .keyboardShortcut(.defaultAction)
                .disabled(!canAdvance)
        case .result:
            Button("Check Again", action: start)
            Button("Close", action: close)
                .keyboardShortcut(.defaultAction)
        }
    }
}

/// The length, the strength and the vibrato of one note in each column, with the words of the practice readout.
private struct QualityGrid: View {
    let columns: [(title: String, quality: NoteQuality?)]

    var body: some View {
        let values = columns.map { QualityText.readout($0.quality) }
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 3) {
            GridRow {
                Text("")
                ForEach(columns.indices, id: \.self) { column in
                    Text(columns[column].title)
                }
            }
            .foregroundStyle(.secondary)
            ForEach(values[0].indices, id: \.self) { row in
                GridRow {
                    Text(values[0][row].caption)
                        .foregroundStyle(.secondary)
                    ForEach(columns.indices, id: \.self) { column in
                        Text(values[column][row].value)
                            .monospacedDigit()
                    }
                }
            }
        }
        .font(.callout)
    }
}

private extension RangeCheck.Step {
    var isLowest: Bool {
        if case .lowest = self { return true }
        return false
    }
}

struct KeySuggestionLine: View {
    let song: Song
    let library: LibraryModel

    var body: some View {
        if let suggestion = library.keys.suggestion(for: song) {
            KeySuggestionLabel(suggestion: suggestion, current: song.transposeSemitones) {
                library.keys.apply(suggestion, to: song)
                library.reload()
            }
        }
    }
}

struct KeySuggestionLabel: View {
    let suggestion: KeySuggestion
    let current: Int
    var apply: () -> Void = {}

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(RangeText.suggestion(suggestion, current: current))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let label = RangeText.applyLabel(suggestion, current: current) {
                Button(label, action: apply)
                    .controlSize(.small)
            } else if suggestion != .fits {
                Text("Applied")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct RangeFooterItem: View {
    let advice: KeyAdvice
    @State private var isOpen = false

    var body: some View {
        HStack(spacing: 8) {
            if let range = advice.range {
                Text("Range: \(RangeText.range(range))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Button("Range Check") { isOpen = true }
        }
        .sheet(isPresented: $isOpen) {
            RangeCheckView(advice: advice) { isOpen = false }
        }
    }
}
