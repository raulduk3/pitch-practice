import Foundation
import Testing
import PitchCore

private func glide(from start: Double, to end: Double, seconds: Double, sampleRate: Double) -> [Float] {
    var phase = 0.0
    return (0..<Int(seconds * sampleRate)).map { index in
        phase += 2 * Double.pi * start * pow(end / start, Double(index) / sampleRate / seconds) / sampleRate
        return Float(0.5 * sin(phase))
    }
}

private func tone(_ hz: Double, seconds: Double, sampleRate: Double) -> [Float] {
    (0..<Int(seconds * sampleRate)).map { Float(0.5 * sin(2 * Double.pi * hz * Double($0) / sampleRate)) }
}

/// Gives the signal to the tracker in pieces, as a microphone does. `late` is the delay of the capture clock.
private func liveFrames(_ samples: [Float], sampleRate: Double, piece: Int, late: Double = 0) -> [YINFrame] {
    var tracker = LivePitchTracker(sampleRate: sampleRate)
    var frames: [YINFrame] = []
    for start in stride(from: 0, to: samples.count, by: piece) {
        let end = min(start + piece, samples.count)
        frames += tracker.add(Array(samples[start..<end]), time: Double(start) / sampleRate + late)
    }
    return frames
}

private func slot(_ time: Double) -> Int {
    Int((time / 0.01).rounded())
}

private func median(_ values: [Double]) -> Double {
    values.sorted()[values.count / 2]
}

@Test func microphoneAt48000HzFillsEachSlotOfTheReferenceOneTime() throws {
    let reference = LeadNotes.analysis(of: glide(from: 220, to: 880, seconds: 3, sampleRate: 44_100), sampleRate: 44_100)
    let frames = liveFrames(glide(from: 220, to: 880, seconds: 3, sampleRate: 48_000), sampleRate: 48_000, piece: 4800)

    let rawSlots = frames.map { slot($0.time) }
    #expect(Set(rawSlots).count < rawSlots.count, "the raw frame times must show the fault that the grid removes")

    var session = PracticeSession(reference: reference)
    session.start()
    session.add(frames)
    let slots = session.samples.map { slot($0.time) }
    let first = try #require(slots.first)
    #expect(slots == Array(first..<(first + slots.count)))
    #expect(slots.count >= frames.count - 2)

    let referenceTimes = Dictionary(uniqueKeysWithValues: reference.samples.map { (slot($0.time), $0.time) })
    #expect(session.samples.allSatisfy { sample in referenceTimes[slot(sample.time)].map { $0 == sample.time } ?? true })

    let cents = session.samples.compactMap(\.cents)
    #expect(cents.count >= slots.count - 4)
    #expect(cents.allSatisfy { abs($0) < 3 })

    #expect(reference.notes.count == 1)
    let score = try #require(session.scores()[0])
    #expect(try #require(score.percentInTolerance) > 97)
    #expect(abs(try #require(score.medianSignedCents)) < 1)
}

@Test func rawFrameTimesAt48000HzLoseTargetTimeInTheScore() throws {
    let reference = LeadNotes.analysis(of: glide(from: 880, to: 220, seconds: 3, sampleRate: 44_100), sampleRate: 44_100)
    let frames = liveFrames(glide(from: 880, to: 220, seconds: 3, sampleRate: 48_000), sampleRate: 48_000, piece: 4800)
    let rawSlots = Set(frames.map { slot($0.time) })
    let span = try #require(rawSlots.min())...(try #require(rawSlots.max()))
    #expect(rawSlots.count < span.count, "a falling pitch leaves a slot with no raw frame")

    var session = PracticeSession(reference: reference)
    session.start()
    session.add(frames)
    let slots = session.samples.map { slot($0.time) }
    #expect(slots == Array(slots[0]..<(slots[0] + slots.count)))
}

@Test func delayIsSubtractedBeforeTheLookupAndTheEndsStayAligned() {
    let seconds = 6.0
    let delay = 0.15
    let reference = LeadNotes.analysis(of: glide(from: 220, to: 880, seconds: seconds, sampleRate: 44_100), sampleRate: 44_100)
    let frames = liveFrames(glide(from: 220, to: 880, seconds: seconds, sampleRate: 48_000), sampleRate: 48_000, piece: 1024, late: delay)

    func cents(_ delay: DeviceDelay) -> (start: [Double], end: [Double]) {
        var session = PracticeSession(reference: reference, delay: delay)
        session.start()
        session.add(frames)
        let start = session.samples.filter { $0.time < 1 }.compactMap(\.cents)
        let end = session.samples.filter { $0.time > seconds - 1 }.compactMap(\.cents)
        return (start, end)
    }

    let compensated = cents(DeviceDelay(inputLatency: 0.04, outputLatency: 0.08, offset: 0.03))
    #expect(compensated.start.count > 80)
    #expect(compensated.end.count > 80)
    #expect(compensated.start.allSatisfy { abs($0) < 3 })
    #expect(compensated.end.allSatisfy { abs($0) < 3 })

    // The glide moves 400 cents in each second, so a voice that is 0.15 s late reads 60 cents flat.
    let uncompensated = cents(DeviceDelay())
    #expect(abs(median(uncompensated.start) + 60) < 5)
    #expect(abs(median(uncompensated.end) + 60) < 5)
}

@Test func sampleGivesNoteOctaveHzCentsLevelAndConfidence() throws {
    let reference = LeadNotes.analysis(of: tone(440, seconds: 1, sampleRate: 44_100), sampleRate: 44_100)
    var session = PracticeSession(reference: reference)
    session.start()
    let sharp = 440 * pow(2, 20.0 / 1200)
    session.add(liveFrames(tone(sharp, seconds: 1, sampleRate: 48_000), sampleRate: 48_000, piece: 480))

    let sample = try #require(session.samples.first { $0.time > 0.5 })
    #expect(sample.note == NoteLabel(name: "A", octave: 4))
    #expect(abs(try #require(sample.hz) - sharp) < 0.3)
    #expect(abs(try #require(sample.referenceHz) - 440) < 0.3)
    #expect(abs(try #require(sample.cents) - 20) < 1)
    #expect(abs(sample.level - 0.5 / 2.0.squareRoot()) < 0.01)
    #expect(abs(sample.levelDBFS + 9.03) < 0.3)
    #expect(sample.confidence > 0.98)

    let score = try #require(session.result.scores[0])
    #expect(abs(try #require(score.medianSignedCents) - 20) < 1)
    #expect(try #require(score.percentInTolerance) > 97)
    #expect(session.result.samples == session.samples)
}

@Test func silenceGivesSamplesWithNoPitch() {
    let reference = LeadNotes.analysis(of: tone(440, seconds: 1, sampleRate: 44_100), sampleRate: 44_100)
    var session = PracticeSession(reference: reference)
    session.start()
    session.add(liveFrames([Float](repeating: 0, count: 48_000), sampleRate: 48_000, piece: 4800))
    #expect(session.samples.count > 90)
    #expect(session.samples.allSatisfy { $0.hz == nil && $0.note == nil && $0.cents == nil && $0.level == 0 })
    #expect(session.scores()[0] == NoteScore(medianSignedCents: nil, meanAbsCents: nil, percentInTolerance: 0))
}

@Test func stateMovesOnlyAlongThePracticeSequence() {
    let reference = LeadNotes.analysis(of: tone(440, seconds: 1, sampleRate: 44_100), sampleRate: 44_100)
    let frames = liveFrames(tone(440, seconds: 1, sampleRate: 44_100), sampleRate: 44_100, piece: 4410)
    var session = PracticeSession(reference: reference)

    #expect(session.state == .idle)
    var moves = [session.pause(), session.resume(), session.finish()]
    var emitted = session.add(frames)
    #expect(moves == [false, false, false])
    #expect(emitted.isEmpty)
    #expect(session.state == .idle)

    moves = [session.start(), session.start()]
    #expect(moves == [true, false])
    emitted = session.add(Array(frames[..<30]))
    #expect(!emitted.isEmpty)
    let count = session.samples.count

    moves = [session.pause()]
    emitted = session.add(Array(frames[30..<60]))
    #expect(moves == [true])
    #expect(session.state == .paused)
    #expect(emitted.isEmpty)

    moves = [session.resume()]
    emitted = session.add(Array(frames[60...]))
    #expect(moves == [true])
    #expect(!emitted.isEmpty)
    #expect(session.samples.count > count)
    #expect(session.samples.allSatisfy { $0.time < 0.3 || $0.time > 0.6 })

    moves = [session.finish(), session.start(), session.resume()]
    emitted = session.add(frames)
    #expect(moves == [true, false, false])
    #expect(session.state == .finished)
    #expect(emitted.isEmpty)
}

@Test func jumpOfTheSongTimeJoinsNoValuesAcrossTheJump() {
    let reference = LeadNotes.analysis(of: tone(440, seconds: 4, sampleRate: 44_100), sampleRate: 44_100)
    let frames = liveFrames(tone(440, seconds: 1, sampleRate: 44_100), sampleRate: 44_100, piece: 4410)
    var session = PracticeSession(reference: reference)
    session.start()
    session.add(frames)
    let later = frames.map { YINFrame(time: $0.time + 2, hz: $0.hz, confidence: $0.confidence, rms: $0.rms) }
    session.add(later)
    #expect(!session.samples.contains { $0.time > 1.05 && $0.time < 2 })

    let again = session.add(frames)
    #expect(again.count >= frames.count - 2)
    // The move back starts a new try, and that try holds one quarter of the note.
    let score = session.scores()[0]?.percentInTolerance ?? 0
    #expect(score > 20 && score < 26)
}

@Test func trackerGivesTheSameFramesForEachPieceSize() {
    let samples = glide(from: 300, to: 500, seconds: 1, sampleRate: 48_000)
    let whole = YIN(sampleRate: 48_000).frames(in: samples)
    for piece in [128, 480, 1024, 4800] {
        let live = liveFrames(samples, sampleRate: 48_000, piece: piece)
        #expect(live.count == whole.count)
        #expect(zip(live, whole).allSatisfy { abs($0.time - $1.time) < 1e-9 && abs($0.hz - $1.hz) < 1e-6 })
    }
}

@Test func trackerStartsAgainAfterAJumpOfItsClock() {
    let samples = tone(330, seconds: 0.2, sampleRate: 48_000)
    var tracker = LivePitchTracker(sampleRate: 48_000)
    #expect(tracker.add(Array(samples[..<1500]), time: 0).isEmpty)
    #expect(tracker.add(Array(samples[1500..<3000]), time: 5).isEmpty)
    let frames = tracker.add(Array(samples[3000..<4800]), time: 5 + 1500.0 / 48_000)
    #expect(frames.count == 3)
    #expect(frames.allSatisfy { $0.time > 5 })
}

@Test func transposedAnalysisMovesThePitchAndKeepsTheTimes() {
    let analysis = Analysis(
        interval: 0.01,
        samples: [PitchSample(time: 0.02, hz: 440, confidence: 1), PitchSample(time: 0.03, hz: nil, confidence: 0)],
        notes: [Note(start: 0.02, end: 0.03, hz: 440, uncertain: false)]
    )
    let down = analysis.transposed(semitones: -12)
    #expect(down.samples.map(\.hz) == [220, nil])
    #expect(down.samples.map(\.time) == [0.02, 0.03])
    #expect(down.notes == [Note(start: 0.02, end: 0.03, hz: 220, uncertain: false)])
    #expect(analysis.transposed(semitones: 0) == analysis)
    #expect(abs(analysis.transposed(semitones: 3).notes[0].hz - 523.2511) < 0.001)
}
