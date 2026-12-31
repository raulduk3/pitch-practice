import Foundation
import Observation
import PitchAudio
import PitchCore

struct SectionMarks: Equatable {
    var start: Double?
    var end: Double?
    var isRepeating = false
}

/// The section that the singer marks in one practice view, its repeat and the scores of each pass.
@MainActor
@Observable
final class SectionLoopModel {
    /// The distance between two values of a mark control, in seconds.
    static let step = 0.1

    private(set) var start: Double?
    private(set) var end: Double?
    private(set) var isRepeating = false
    /// The passes of the current or the last session. During a session, the pass in progress is not in it.
    private(set) var passes: [SectionPass] = []
    /// The quality of each note of each pass, in the sequence of `passes`.
    private(set) var qualities: [[NoteQuality?]] = []
    var selectedPass: Int?
    /// Gets the start of the section when the repeat takes the song there and no session is in progress.
    @ObservationIgnored var goToStart: (Double) -> Void = { _ in }

    @ObservationIgnored private weak var engine: PracticeEngine?
    @ObservationIgnored private var songDuration = Double.infinity
    @ObservationIgnored private var seenPassCount = 0
    @ObservationIgnored private var interval = NoteQuality.interval
    @ObservationIgnored private var rate = 1.0

    var marks: SectionMarks { SectionMarks(start: start, end: end, isRepeating: isRepeating) }

    var section: SongSection? {
        guard let start, let end else { return nil }
        return try? SongSection(start: start, end: end, songDuration: songDuration)
    }

    /// Why the two marks make no section.
    var problem: String? {
        guard let start, let end, section == nil else { return nil }
        if end <= start { return "The end of the section must be after its start." }
        if end > songDuration { return "The end of the section must be in the song." }
        return "A section must be \(SectionText.seconds(SongSection.minimumSeconds)) or longer."
    }

    /// The pass that the notes are shown of: the selected pass, or the last pass.
    var shownPass: SectionPass? {
        passes.first { $0.number == selectedPass } ?? passes.last
    }

    var shownQualities: [NoteQuality?] {
        guard let shown = shownPass, let index = passes.firstIndex(where: { $0.number == shown.number }), index < qualities.count else { return [] }
        return qualities[index]
    }

    func setStart(_ time: Double) {
        start = Self.rounded(time)
        apply()
    }

    func setEnd(_ time: Double) {
        end = Self.rounded(time)
        apply()
    }

    func clear() {
        start = nil
        end = nil
        apply()
    }

    func toggleRepeat() {
        if isRepeating {
            stopRepeat()
        } else if let section {
            isRepeating = true
            play(section)
        }
    }

    /// The place that a move to `time` gives. A move to a place outside a repeated section stops the repeat.
    func move(to time: Double) -> Double {
        guard isRepeating, let section else { return time }
        guard isInside(time, section) else {
            stopRepeat()
            return time
        }
        return max(time, section.start)
    }

    /// The place at which a session starts: `time`, or the start of a repeated section that does not hold it.
    func startPlace(_ time: Double) -> Double {
        guard isRepeating, let section, !isInside(time, section) else { return time }
        return section.start
    }

    /// A mark is rounded, so the start of a phrase can be a small time before the mark that the singer set there.
    private func isInside(_ time: Double, _ section: SongSection) -> Bool {
        time > section.start - Self.markPrecision && time < section.end - Self.markPrecision
    }

    private static let markPrecision = 0.01

    /// A new session starts. A repeat stays on.
    func attach(to engine: PracticeEngine) {
        self.engine = engine
        songDuration = engine.duration
        interval = engine.reference.interval
        rate = engine.playbackRate
        passes = []
        qualities = []
        selectedPass = nil
        seenPassCount = 0
        apply()
    }

    func refresh() {
        guard let engine else { return }
        let count = engine.passCount
        guard count != seenPassCount else { return }
        seenPassCount = count
        passes = Array(engine.passes.dropLast())
        qualities = NoteQuality.ofPasses(passes, samples: engine.samples(), interval: interval, rate: rate)
    }

    func finish(_ result: PracticeResult) {
        passes = result.passes
        qualities = NoteQuality.ofPasses(passes, samples: result.samples, interval: interval, rate: rate)
        engine = nil
    }

    private func apply() {
        guard isRepeating else { return }
        if let section {
            play(section)
        } else {
            stopRepeat()
        }
    }

    private func play(_ section: SongSection) {
        if let engine {
            engine.repeatSection(section)
        } else {
            goToStart(section.start)
        }
    }

    private func stopRepeat() {
        isRepeating = false
        engine?.stopRepeat()
    }

    private static func rounded(_ time: Double) -> Double {
        (max(time, 0) * 100).rounded() / 100
    }
}

enum SectionText {
    /// A song time with tenths of a second, for a mark.
    static func time(_ seconds: Double?) -> String {
        guard let seconds else { return PracticeText.none }
        let tenths = Int((max(seconds, 0) * 10).rounded())
        return String(format: "%d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
    }

    static func seconds(_ value: Double) -> String {
        String(format: "%.1f s", value)
    }

    /// A value that has no sign, for example a mean absolute error.
    static func absoluteCents(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded())) cents" } ?? PracticeText.none
    }

    /// The side of a mean signed error with a word, so that the side does not depend on the sign only.
    static func side(_ cents: Double?) -> String {
        guard let cents else { return PracticeText.none }
        let rounded = Int(cents.rounded())
        if rounded == 0 { return "0 cents" }
        return "\(abs(rounded)) cents \(rounded > 0 ? "sharp" : "flat")"
    }

    static func range(_ section: SongSection) -> String {
        "\(time(section.start)) to \(time(section.end))"
    }

    static func passCells(_ pass: SectionPass) -> [String] {
        let summary = pass.summary
        return [
            "\(pass.number)",
            range(pass.section),
            absoluteCents(summary.meanAbsCents),
            side(summary.meanSignedCents),
            PracticeText.percent(summary.percentInTolerance),
            pass.isComplete ? "" : "Not complete",
        ]
    }

    static func noteCells(_ note: SectionNoteScore) -> [String] {
        let row = NoteRow(id: note.index + 1, note: note.note, score: note.score)
        let remark = note.note.uncertain ? "Not scored" : PracticeText.scoreRemark(row)
        return [
            "\(row.id)",
            time(note.note.start),
            PracticeText.note(NoteLabel(hz: note.note.hz)),
            remark ?? side(note.score?.medianSignedCents),
            remark == nil ? absoluteCents(note.score?.meanAbsCents) : "",
            note.note.uncertain ? "" : PracticeText.percent(note.score?.percentInTolerance),
        ]
    }
}
