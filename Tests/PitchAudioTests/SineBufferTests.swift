import Testing
@testable import PitchAudio

@Test func halfSecondSineHasHalfTheSampleRateInFrames() throws {
    let buffer = try #require(SineBuffer.make(hz: 440, duration: 0.5, sampleRate: 44_100))
    #expect(buffer.frameLength == 22_050)
}
