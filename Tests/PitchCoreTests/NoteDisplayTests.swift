import Foundation
import Testing
import PitchCore

private let rules = NoteDisplayRules()

private func geometry(_ range: PitchRange = PitchRange(low: 60, high: 72)) -> NoteDisplayGeometry {
    NoteDisplayGeometry(width: 800, height: 360, range: range)
}

private func samples(from start: Double, to end: Double, hz: Double?, interval: Double = 0.01) -> [PitchSample] {
    let first = Int((start / interval).rounded())
    let count = Int(((end - start) / interval).rounded())
    return (first..<(first + count)).map { PitchSample(time: Double($0) * interval, hz: hz, confidence: hz == nil ? 0 : 1) }
}

private func curve(_ samples: [PitchSample], notes: [Note] = [], now: Double) -> [CurvePart] {
    NoteDisplay.curve(of: Analysis(interval: 0.01, samples: samples, notes: notes), in: NoteDisplay.window(now: now))
}

private func bars(_ notes: [Note], now: Double) -> [JoinedNote] {
    NoteDisplay.bars(of: Phrase.phrases(of: notes), in: NoteDisplay.window(now: now))
}

private func second(_ index: Int, semitone: Int) -> Note {
    let start = Double(index)
    return Note(start: start, end: start + 0.8, hz: Semitone.hz(Double(semitone)), uncertain: false)
}

@Test func sharpVoiceIsAboveItsTargetNoteAtTheTimeMarker() throws {
    let note = Note(start: 4, end: 6, hz: 440, uncertain: false)
    let now = 5.0
    let sharp = ComparisonSample(time: now, hz: 440 * pow(2, 40.0 / 1200), referenceHz: 440, level: 0.2, confidence: 0.95)
    let window = NoteDisplay.window(now: now)
    let geometry = geometry(NoteDisplay.range(of: [note], at: now))

    let bar = try #require(bars([note], now: now).first)
    let trace = NoteDisplay.liveTrace(of: [sharp], interval: 0.01, toleranceCents: 25, in: window)
    let point = try #require(trace.first?.points.first)

    #expect(geometry.x(time: point.time, now: now) == geometry.markerX)
    #expect(geometry.x(time: bar.start, now: now) < geometry.markerX)
    #expect(geometry.x(time: bar.end, now: now) > geometry.markerX)
    #expect(geometry.y(semitone: point.semitone) < geometry.y(semitone: bar.semitone))
    #expect(abs((geometry.y(semitone: bar.semitone) - geometry.y(semitone: point.semitone)) - 0.4 * geometry.semitoneHeight) < 1e-9)
    #expect(trace.first?.deviation == .sharp)
}

@Test func deviationStatesTheSideOfTheError() {
    #expect(Deviation(cents: 25, toleranceCents: 25) == .inTolerance)
    #expect(Deviation(cents: -25, toleranceCents: 25) == .inTolerance)
    #expect(Deviation(cents: 26, toleranceCents: 25) == .sharp)
    #expect(Deviation(cents: -26, toleranceCents: 25) == .flat)
    #expect(Deviation(cents: nil, toleranceCents: 25) == .noReference)
}

@Test func eachSemitoneHasTheSameHeight() {
    let geometry = geometry(PitchRange(low: 45.5, high: 70.25))
    let lines = (46...70).map { geometry.y(semitone: Double($0)) }
    for (upper, lower) in zip(lines.dropFirst(), lines) {
        #expect(abs((lower - upper) - geometry.semitoneHeight) < 1e-9)
    }
    #expect(geometry.gridSemitones == Array(46...70))
    #expect(abs(geometry.y(hz: 440) - geometry.y(hz: 220) + 12 * geometry.semitoneHeight) < 1e-9)
    #expect(geometry.y(semitone: 70.25) == 0)
    #expect(abs(geometry.y(semitone: 45.5) - geometry.height) < 1e-9)
}

@Test func timeMovesFromRightToLeftPastTheFixedMarker() {
    let geometry = geometry()
    #expect(geometry.markerX == 240)
    #expect(geometry.x(time: 10, now: 10) == geometry.markerX)
    #expect(geometry.x(time: 10, now: 3) == geometry.x(time: 107, now: 100))
    #expect(geometry.x(time: 12, now: 10) > geometry.markerX)
    #expect(geometry.x(time: 12, now: 11) < geometry.x(time: 12, now: 10))
    let window = geometry.window(now: 10)
    #expect(abs(geometry.x(time: window.lowerBound, now: 10)) < 1e-9)
    #expect(abs(geometry.x(time: window.upperBound, now: 10) - geometry.width) < 1e-9)
}

@Test func noteLeavesTheWindowWhenItsEndPassesTheLeftSide() {
    let note = Note(start: 4, end: 6, hz: 440, uncertain: false)
    let leaves = note.end + rules.secondsBeforeMarker
    let enters = note.start - rules.secondsAfterMarker

    #expect(bars([note], now: leaves - 0.001).count == 1)
    #expect(bars([note], now: leaves + 0.001).isEmpty)
    #expect(abs(geometry().x(time: note.end, now: leaves)) < 1e-9)
    #expect(bars([note], now: enters - 0.001).isEmpty)
    #expect(bars([note], now: enters + 0.001).count == 1)
}

@Test func shortUncertainNotesAreHiddenAndLongOnesHaveTheirOwnForm() {
    let notes = [
        Note(start: 1.0, end: 1.5, hz: 440, uncertain: false),
        Note(start: 1.6, end: 1.7, hz: 660, uncertain: true),
        Note(start: 1.8, end: 1.84, hz: 330, uncertain: false),
        Note(start: 2.0, end: 2.24, hz: 550, uncertain: true),
        Note(start: 2.5, end: 2.75, hz: 494, uncertain: true),
        Note(start: 3.0, end: 4.0, hz: 392, uncertain: true),
    ]
    let bars = bars(notes, now: 2)

    #expect(bars.map(\.sources) == [[0], [2], [4], [5]])
    #expect(bars.map(\.uncertain) == [false, false, true, true])
}

@Test func aConnectingLineGoesFromEachNoteToTheNextNoteOfItsPhrase() {
    let notes = [
        Note(start: 1.0, end: 1.5, hz: 440, uncertain: false),
        Note(start: 1.6, end: 2.0, hz: 440, uncertain: false),
        Note(start: 2.1, end: 2.5, hz: 494, uncertain: false),
        Note(start: 2.6, end: 3.0, hz: 392, uncertain: true),
        Note(start: 3.3, end: 4.0, hz: 440, uncertain: false),
    ]
    let phrases = Phrase.phrases(of: notes)
    let lines = NoteDisplay.connections(of: phrases, in: NoteDisplay.window(now: 2))

    #expect(lines == [
        NoteConnection(start: CurvePoint(time: 2.0, semitone: 69), end: CurvePoint(time: 2.1, semitone: Semitone.of(hz: 494)), isQuiet: false),
        NoteConnection(start: CurvePoint(time: 2.5, semitone: Semitone.of(hz: 494)), end: CurvePoint(time: 2.6, semitone: Semitone.of(hz: 392)), isQuiet: true),
    ])
    let leaves = 2.1 + rules.secondsBeforeMarker
    #expect(NoteDisplay.connections(of: phrases, in: NoteDisplay.window(now: leaves - 0.01)).count == 2)
    #expect(NoteDisplay.connections(of: phrases, in: NoteDisplay.window(now: leaves + 0.01)).count == 1)
}

@Test func curveBreaksAtARest() {
    let voice = samples(from: 1, to: 2, hz: 440) + samples(from: 2, to: 2.5, hz: nil) + samples(from: 2.5, to: 3, hz: 494)
    let parts = curve(voice, now: 2)

    #expect(parts.count == 2)
    #expect(parts[0].points.count == 100)
    #expect(abs(parts[0].points.last!.time - 1.99) < 1e-9)
    #expect(abs(parts[1].points.first!.time - 2.5) < 1e-9)
    #expect(parts[1].points.allSatisfy { abs($0.semitone - Semitone.of(hz: 494)) < 1e-9 })
}

@Test func curveBreaksAtAnAbsentSampleAndAtALargeStep() {
    let gap = samples(from: 1, to: 1.5, hz: 440) + samples(from: 1.6, to: 2, hz: 440)
    #expect(curve(gap, now: 2).count == 2)

    let octave = samples(from: 1, to: 1.5, hz: 440) + samples(from: 1.5, to: 2, hz: 880)
    #expect(curve(octave, now: 2).count == 2)

    let glide = (100..<200).map { index -> PitchSample in
        let cents = Double(index - 100)
        return PitchSample(time: Double(index) * 0.01, hz: 440 * pow(2, cents / 1200), confidence: 1)
    }
    #expect(curve(glide, now: 2).count == 1)
}

@Test func curveHoldsOnlyTheSamplesOfTheWindow() {
    let song = samples(from: 0, to: 180, hz: 440)
    let window = NoteDisplay.window(now: 90)
    let parts = curve(song, now: 90)

    #expect(parts.count == 1)
    #expect(parts[0].points.count <= Int(rules.secondsVisible / 0.01) + 3)
    #expect(parts[0].points.first!.time <= window.lowerBound + 1e-6)
    #expect(parts[0].points.last!.time >= window.upperBound - 1e-6)
}

@Test func curveIsAbsentInAHiddenNoteAndQuietInAnUncertainNote() {
    let voice = samples(from: 1, to: 4, hz: 440)
    let notes = [
        Note(start: 1, end: 2.005, hz: 440, uncertain: false),
        Note(start: 2.005, end: 2.105, hz: 440, uncertain: true),
        Note(start: 2.105, end: 3.005, hz: 440, uncertain: false),
        Note(start: 3.005, end: 4, hz: 440, uncertain: true),
    ]
    let parts = curve(voice, notes: notes, now: 2)

    #expect(parts.map(\.isQuiet) == [false, false, true])
    #expect(parts.map(\.points.count) == [101, 90, 99])
    #expect(abs(parts[0].points.last!.time - 2.0) < 1e-9)
    #expect(abs(parts[1].points.first!.time - 2.11) < 1e-9)
    #expect(abs(parts[2].points.first!.time - 3.01) < 1e-9)
}

@Test func liveTraceStartsANewPartWhereTheDeviationChanges() {
    let live = (0..<20).map { index in
        ComparisonSample(
            time: 1 + Double(index) * 0.01,
            hz: index < 10 ? 440 : 440 * pow(2, 60.0 / 1200),
            referenceHz: 440,
            level: 0.2,
            confidence: 0.9
        )
    }
    let trace = NoteDisplay.liveTrace(of: live, interval: 0.01, toleranceCents: 25, in: NoteDisplay.window(now: 1.2))

    #expect(trace.map(\.deviation) == [.inTolerance, .sharp])
    #expect(trace[0].points.last == trace[1].points.first)
    #expect(trace[0].points.count + trace[1].points.count == 21)
}

@Test func liveTraceBreaksWhereTheVoiceHasNoPitch() {
    let live = [
        ComparisonSample(time: 1.00, hz: 440, referenceHz: 440, level: 0.2, confidence: 0.9),
        ComparisonSample(time: 1.01, hz: nil, referenceHz: 440, level: 0.0, confidence: 0.1),
        ComparisonSample(time: 1.02, hz: 440, referenceHz: nil, level: 0.2, confidence: 0.9),
    ]
    let trace = NoteDisplay.liveTrace(of: live, interval: 0.01, toleranceCents: 25, in: NoteDisplay.window(now: 1))

    #expect(trace.map(\.deviation) == [.inTolerance, .noReference])
    #expect(trace.map(\.points.count) == [1, 1])
}

@Test func pitchRangeHoldsEachVisibleNoteWithItsMargin() {
    let notes = (0..<60).map { index in second(index, semitone: 52 + (index * 7) % 23) }
    for step in 0..<600 {
        let now = Double(step) * 0.1
        let range = NoteDisplay.range(of: notes, at: now)
        for bar in bars(notes, now: now) {
            #expect(bar.semitone - range.low >= rules.marginSemitones - 1e-9)
            #expect(range.high - bar.semitone >= rules.marginSemitones - 1e-9)
        }
        #expect(range.span >= rules.minimumSpanSemitones - 1e-9)
    }
}

@Test func pitchRangeMovesWithNoJumpAndStaysWhereThePitchStays() {
    let low = (0..<20).map { second($0, semitone: 50 + $0 % 3) }
    let high = (20..<40).map { second($0, semitone: 70 + $0 % 3) }
    let notes = low + high

    #expect(NoteDisplay.range(of: notes, at: 4) == NoteDisplay.range(of: notes, at: 9.37))
    #expect(NoteDisplay.range(of: notes, at: 4) != NoteDisplay.range(of: notes, at: 30))

    let frame = 1.0 / 60
    var last = NoteDisplay.range(of: notes, at: 0)
    for step in 1..<2400 {
        let range = NoteDisplay.range(of: notes, at: Double(step) * frame)
        #expect(abs(range.low - last.low) < 0.5)
        #expect(abs(range.high - last.high) < 0.5)
        last = range
    }
}

@Test func pitchRangeIgnoresHiddenNotesAndHasADefault() {
    let notes = [
        Note(start: 1, end: 2, hz: 440, uncertain: false),
        Note(start: 2.1, end: 2.2, hz: 1760, uncertain: true),
    ]
    #expect(NoteDisplay.range(of: notes, at: 2) == NoteDisplay.range(of: [notes[0]], at: 2))
    #expect(NoteDisplay.range(of: notes, at: 500) == NoteDisplay.range(of: [notes[0]], at: 2))
    #expect(NoteDisplay.range(of: [], at: 3) == rules.emptyRange)
}

@Test func displayClockMovesAtEachFrameBetweenTheStepsOfTheAudioClock() {
    let buffer = 512.0 / 44_100
    for songRate in [1.0, 0.5] {
        var clock = DisplayClock()
        var last = 0.0
        for frame in 0..<720 {
            let wall = 100 + Double(frame) / 120
            let song = songRate * (wall - 100)
            let reported = (song / buffer).rounded(.down) * buffer
            let time = clock.time(reported: reported, wall: wall)
            if frame > 360 {
                #expect(time > last)
                #expect(abs((time - last) - songRate / 120) < 0.2 * songRate / 120)
                #expect(abs(time - song) < buffer)
            }
            last = time
        }
    }
}

@Test func displayClockGoesToTheReportedTimeAfterAJump() {
    var clock = DisplayClock()
    _ = clock.time(reported: 10, wall: 1)
    _ = clock.time(reported: 10.01, wall: 1.01)
    #expect(clock.time(reported: 42, wall: 1.02) == 42)
    #expect(clock.time(reported: 3, wall: 1.03) == 3)
    #expect(clock.time(reported: 3, wall: 9) == 3)
}
