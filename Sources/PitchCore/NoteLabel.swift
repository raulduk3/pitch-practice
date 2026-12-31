import Foundation

/// The name of the nearest note in twelve-tone equal temperament with A4 at 440 Hz. For labels only.
public struct NoteLabel: Codable, Sendable, Equatable {
    public var name: String
    public var octave: Int

    public var text: String { "\(name)\(octave)" }

    public init(name: String, octave: Int) {
        self.name = name
        self.octave = octave
    }

    public init?(hz: Double) {
        guard hz > 0, hz.isFinite else { return nil }
        let midi = Int((69 + 12 * log2(hz / 440)).rounded())
        let pitchClass = ((midi % 12) + 12) % 12
        self.name = Self.names[pitchClass]
        self.octave = (midi - pitchClass) / 12 - 1
    }

    private static let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
}
