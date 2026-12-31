import Foundation
import PitchAudio
import PitchCore

enum PracticeText {
    static let none = "–"
    static let deviceChanged = "The audio device changed, and the practice stopped. Start again to continue."

    static func time(_ seconds: Double) -> String {
        let total = Int(max(seconds, 0))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func cents(_ value: Double?) -> String {
        guard let value else { return none }
        let rounded = Int(value.rounded())
        return "\(rounded > 0 ? "+" : "")\(rounded) cents"
    }

    static func hz(_ value: Double?) -> String {
        value.map { String(format: "%.1f Hz", $0) } ?? none
    }

    static func note(_ label: NoteLabel?) -> String {
        label?.text ?? none
    }

    static func level(_ sample: ComparisonSample?) -> String {
        guard let sample else { return none }
        return sample.level > 0 ? String(format: "%.0f dBFS", sample.levelDBFS) : "Silence"
    }

    static func percent(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded())) %" } ?? none
    }

    static func confidence(_ sample: ComparisonSample?) -> String {
        percent(sample.map { $0.confidence * 100 })
    }

    static func milliseconds(_ seconds: Double) -> String {
        "\(Int((seconds * 1000).rounded())) ms"
    }

    static func state(_ state: PracticeState) -> String {
        switch state {
        case .idle: "Ready"
        case .playing: "Playing"
        case .paused: "Paused"
        case .finished: "Finished"
        }
    }

    static func tolerance(_ cents: Int) -> String {
        "±\(cents) cents"
    }

    static func transposition(_ semitones: Int) -> String {
        let count = abs(semitones)
        guard count > 0, count <= intervals.count else { return "Original key" }
        return "\(count) \(count == 1 ? "semitone" : "semitones") \(semitones > 0 ? "up" : "down") (\(intervals[count - 1]))"
    }

    /// The transposition for a small place: the direction with the number, and the unit.
    static func keyStep(_ semitones: Int) -> (value: String, unit: String) {
        let count = abs(semitones)
        guard count > 0 else { return ("Original", "key") }
        return ("\(semitones > 0 ? "Up" : "Down") \(count)", count == 1 ? "semitone" : "semitones")
    }

    private static let intervals = [
        "minor second", "major second", "minor third", "major third", "fourth", "tritone",
        "fifth", "minor sixth", "major sixth", "minor seventh", "major seventh", "octave",
    ]

    /// Why a note has no values, in place of the three values.
    static func scoreRemark(_ row: NoteRow) -> String? {
        if row.note.uncertain { return "Not scored: the original pitch is not clear" }
        guard let score = row.score else { return "Not scored" }
        return score.medianSignedCents == nil ? "No voice" : nil
    }
}
