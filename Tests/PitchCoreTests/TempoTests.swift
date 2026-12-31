import Foundation
import Testing
import PitchCore

/// A glide of 600 cents in each second, so that a time shift of 10 ms reads 6 cents.
private func glideHz(at time: Double) -> Double {
    220 * pow(2, 0.5 * time)
}

private let glide = Analysis(
    interval: 0.01,
    samples: (0..<300).map { PitchSample(time: Double($0) * 0.01, hz: glideHz(at: Double($0) * 0.01), confidence: 1) },
    notes: [Note(start: 0, end: 2.99, hz: glideHz(at: 1.5), uncertain: false)]
)

@Test func tempoGivesTheRateOfTheSong() throws {
    #expect(Tempo.range == 50...100)
    #expect(Tempo.rate(percent: 100) == 1)
    #expect(Tempo.rate(percent: 50) == 0.5)
    #expect(Tempo.rate(percent: 75) == 0.75)
    #expect(Tempo.clamped(20) == 50)
    #expect(Tempo.clamped(140) == 100)
    #expect(Tempo.clamped(65) == 65)

    #expect(PracticeSettings().tempoPercent == 100)
    #expect(PracticeSettings().rate == 1)
    let settings = PracticeSettings(transposeSemitones: -3, tempoPercent: 60)
    #expect(settings.rate == 0.6)
    #expect(PracticeSettings(tempoPercent: 10).tempoPercent == 50)

    let decoder = JSONDecoder()
    #expect(try decoder.decode(PracticeSettings.self, from: JSONEncoder().encode(settings)) == settings)
    #expect(try decoder.decode(PracticeSettings.self, from: Data(#"{"transposeSemitones":2}"#.utf8)) == PracticeSettings(transposeSemitones: 2))
    #expect(try decoder.decode(PracticeSettings.self, from: Data(#"{"tempoPercent":500}"#.utf8)).tempoPercent == 100)
}

@Test func trackerGivesSongTimesAtALowerTempo() {
    let samples = (0..<48_000).map { Float(0.5 * sin(2 * Double.pi * 330 * Double($0) / 48_000)) }
    let rate = 0.6

    func frames(timeScale: Double) -> [YINFrame] {
        var tracker = LivePitchTracker(sampleRate: 48_000, timeScale: timeScale)
        var frames: [YINFrame] = []
        for start in stride(from: 0, to: samples.count, by: 4800) {
            frames += tracker.add(Array(samples[start..<(start + 4800)]), time: 10 + Double(start) / 48_000 * timeScale)
        }
        return frames
    }

    let clock = frames(timeScale: 1)
    let song = frames(timeScale: rate)
    #expect(clock.count > 90)
    #expect(song.count == clock.count)
    for (slow, plain) in zip(song, clock) {
        #expect(abs((slow.time - 10) - (plain.time - 10) * rate) < 1e-9)
        #expect(slow.hz == plain.hz)
    }
}

@Test func deviceDelayIsScaledToSongTimeAtALowerTempo() throws {
    let delay = DeviceDelay(inputLatency: 0.12, outputLatency: 0.08)

    func cents(tempoPercent: Int, lateSongSeconds: Double) -> [Double] {
        var session = PracticeSession(reference: glide, delay: delay, settings: PracticeSettings(tempoPercent: tempoPercent))
        session.start()
        session.add((40..<560).map {
            let time = Double($0) * 0.005
            return YINFrame(time: time + lateSongSeconds, hz: glideHz(at: time), confidence: 1, rms: 0.3)
        })
        return session.samples.compactMap(\.cents)
    }

    // 0.2 s of clock is 0.1 s of song at 50 %.
    let slow = cents(tempoPercent: 50, lateSongSeconds: 0.1)
    #expect(slow.count > 200)
    #expect(slow.allSatisfy { abs($0) < 0.5 })

    let unscaled = cents(tempoPercent: 100, lateSongSeconds: 0.1)
    #expect(unscaled.allSatisfy { abs($0 - 60) < 0.5 })
}

@Test func heardSongTimeIsEarlierByTheOutputLatencyAtTheRateOfTheSong() {
    let delay = DeviceDelay(inputLatency: 0.3, outputLatency: 0.1, offset: 0.2)
    #expect(abs(delay.heardSongTime(at: 10) - 9.9) < 1e-12)
    #expect(abs(delay.heardSongTime(at: 10, rate: 0.5) - 9.95) < 1e-12)
    #expect(DeviceDelay().heardSongTime(at: 10, rate: 0.5) == 10)
}
