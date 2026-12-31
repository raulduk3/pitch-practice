import Foundation
import PitchCore

enum RangeText {
    static let deviceChanged = "The audio device changed, and the check stopped. Start the check again."

    static func range(_ range: VocalRange) -> String {
        "\(PracticeText.note(range.lowLabel)) to \(PracticeText.note(range.highLabel))"
    }

    static func note(hz: Double?) -> String {
        PracticeText.note(hz.flatMap(NoteLabel.init(hz:)))
    }

    static func liveNote(_ frame: YINFrame?) -> String {
        note(hz: frame.flatMap { $0.isVoiced ? $0.hz : nil })
    }

    static func liveDetail(_ frame: YINFrame?) -> String {
        guard let frame else { return "No signal" }
        guard !frame.isSilent else { return "Silence" }
        let level = String(format: "%.0f dBFS", 20 * log10(frame.rms))
        guard frame.isVoiced else { return "No clear pitch, \(level)" }
        let hint = frame.rms < HeldPitch.minimumRMS ? ", too quiet" : ""
        return String(format: "%.1f Hz, ", frame.hz) + level + hint
    }

    static func stepNumber(_ step: RangeCheck.Step) -> String {
        switch step {
        case .lowest: "Step 1 of 2"
        case .highest: "Step 2 of 2"
        case .finished: ""
        }
    }

    static func instruction(_ step: RangeCheck.Step) -> String {
        switch step {
        case .lowest: "Sing your lowest comfortable note and hold it."
        case .highest: "Sing your highest comfortable note and hold it."
        case .finished: ""
        }
    }

    static func held(_ step: RangeCheck.Step) -> String {
        switch step {
        case .lowest(let held?): "Lowest steady note: \(note(hz: held))"
        case .lowest: "No steady note yet. Hold one note for half a second."
        case .highest(_, let held?): "Highest steady note: \(note(hz: held))"
        case .highest(let low, _): "No steady note above \(note(hz: low)) yet. Hold one note for half a second."
        case .finished: ""
        }
    }

    static func measured(_ range: VocalRange, earlierChecks: Int) -> String {
        let date = "Measured on \(range.date.formatted(date: .long, time: .omitted))"
        guard earlierChecks > 0 else { return date }
        return "\(date). \(earlierChecks) earlier \(earlierChecks == 1 ? "check" : "checks")."
    }

    static func semitones(_ semitones: Int) -> String {
        let count = abs(semitones)
        guard count > 0 else { return "original key" }
        return "\(count) \(count == 1 ? "semitone" : "semitones") \(semitones > 0 ? "up" : "down")"
    }

    static func share(_ seconds: Double, of total: Double) -> String {
        let percent = total > 0 ? seconds / total * 100 : 0
        // A no-break space keeps the sign with its number at the end of a line.
        return percent < 1 ? "Less than 1\u{A0}%" : "\(Int(percent.rounded()))\u{A0}%"
    }

    /// The suggestion for a song that plays at `current` semitones.
    static func suggestion(_ suggestion: KeySuggestion, current: Int) -> String {
        switch suggestion {
        case .fits:
            return current == 0 ? "Fits your range" : "Fits your range in the original key"
        case .transpose(let semitones):
            return "Suggested: \(self.semitones(semitones))"
        case .partial(let semitones, let outside):
            let total = outside.noteTime
            let rest: String
            if outside.below > 0, outside.above > 0 {
                rest = "\(share(outside.below, of: total)) of the note time stays below your range and \(share(outside.above, of: total).lowercased()) above."
            } else {
                let side = outside.below > 0 ? "below" : "above"
                rest = "\(share(outside.below + outside.above, of: total)) of the note time stays \(side) your range."
            }
            return "Suggested: \(self.semitones(semitones)). \(rest)"
        }
    }

    /// The label of the button that applies a suggestion. Nil when the song plays at the suggestion.
    static func applyLabel(_ suggestion: KeySuggestion, current: Int) -> String? {
        guard suggestion.semitones != current else { return nil }
        return suggestion.semitones == 0 ? "Use Original Key" : "Apply"
    }

    static let permission = "The microphone is not permitted. Permit Pitch Practice in System Settings, Privacy & Security, Microphone."
}
