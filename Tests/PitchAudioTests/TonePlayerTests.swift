import AVFoundation
import Foundation
import Testing
import PitchAudio
import PitchCore

private let sampleRate = StereoAudio.sampleRate

private func frames(_ seconds: Double) -> Int { Int((seconds * sampleRate).rounded()) }

/// The pitch from the count of the periods between the first and the last zero crossing that goes up.
private func pitch(of samples: ArraySlice<Float>) throws -> Double {
    let crossings = samples.indices.dropFirst().filter { samples[$0 - 1] < 0 && samples[$0] >= 0 }.map {
        Double($0) - Double(samples[$0]) / Double(samples[$0] - samples[$0 - 1])
    }
    let (first, last) = (try #require(crossings.first), try #require(crossings.last))
    return Double(crossings.count - 1) * sampleRate / (last - first)
}

private func largestStep(_ samples: some Collection<Float>) -> Float {
    zip(samples, samples.dropFirst()).map { abs($1 - $0) }.max() ?? 0
}

private func rms(_ samples: some Collection<Float>) -> Double {
    sqrt(samples.reduce(0) { $0 + Double($1) * Double($1) } / Double(samples.count))
}

@Test(arguments: [82.41, 220, 233.7, 880])
func theToneHasThePitchToOneCentAndAFixedLevel(hz: Double) throws {
    let player = try TonePlayer(output: .offline)
    try player.play(hz: hz)
    let sound = try player.render(frameCount: frames(TonePlayer.seconds))
    player.close()
    let steady = sound.left[frames(0.1)..<frames(1.2)]
    #expect(abs(Cents.between(try pitch(of: steady), and: hz)) < 1)
    // -20 dBFS. The music of a song is usually from -18 dBFS to -10 dBFS.
    #expect(abs(20 * log10(rms(steady)) + 20) < 0.5)
    #expect(sound.left.allSatisfy { abs($0) < 0.5 })
    #expect(sound.left == sound.right)
}

@Test func theToneStartsAndEndsWithNoClickAndThenTheOutputIsNotNecessary() throws {
    let player = try TonePlayer(output: .offline)
    #expect(!player.isPlaying)
    try player.play(hz: 220)
    #expect(player.isPlaying)
    let sound = try player.render(frameCount: frames(TonePlayer.seconds)).left
    // A click is a step that is larger than the steps of the tone itself.
    let limit = largestStep(sound[frames(0.1)..<frames(1.2)]) * 1.05
    #expect(largestStep([0] + sound + [0]) <= limit)
    #expect(abs(sound[0]) < 0.001)
    #expect(abs(sound[sound.count - 1]) < 0.001)
    // The output stays open for the sound that is on its way to the headphones.
    #expect(player.isPlaying)
    let after = try player.render(frameCount: frames(TonePlayer.tailSeconds) + 4096).left
    #expect(after.allSatisfy { $0 == 0 })
    #expect(!player.isPlaying)
    #expect(player.isOpen)
    player.close()
    #expect(!player.isOpen)
}

@Test func aSecondToneReplacesTheFirstWithNoClick() throws {
    let player = try TonePlayer(output: .offline)
    try player.play(hz: 220)
    let first = try player.render(frameCount: frames(0.5) + 57).left
    try player.play(hz: 330)
    let second = try player.render(frameCount: frames(TonePlayer.seconds)).left
    #expect(largestStep(first + second) <= largestStep(second[frames(0.2)..<frames(1.2)]) * 1.05)
    #expect(abs(Cents.between(try pitch(of: second[frames(0.2)..<frames(1.2)]), and: 330)) < 1)
    player.close()
}

@Test func aStopEndsTheToneSoonWithNoClick() throws {
    let player = try TonePlayer(output: .offline)
    try player.play(hz: 220)
    let before = try player.render(frameCount: frames(0.5) + 57).left
    player.stop()
    let after = try player.render(frameCount: frames(0.5)).left
    #expect(largestStep(before + after) <= largestStep(before[frames(0.1)...]) * 1.05)
    #expect(after[frames(0.03)...].allSatisfy { $0 == 0 })
    #expect(!player.isPlaying)
    player.stop()
    #expect(!player.isPlaying)
    player.close()
}

@Test func deviceChangeEndsTheTone() throws {
    let player = try TonePlayer(output: .offline)
    let other = try TonePlayer(output: .offline)
    NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: player.deviceChangeSender)
    #expect(!player.isPlaying)
    try player.play(hz: 220)
    try other.play(hz: 220)
    _ = try player.render(frameCount: 4410)
    NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: player.deviceChangeSender)
    #expect(!player.isPlaying)
    #expect(other.isPlaying)
    #expect(try player.render(frameCount: 4410).left.allSatisfy { $0 == 0 })
    player.close()
    other.close()
}
