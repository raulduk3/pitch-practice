import Testing
@testable import PitchCore

@Test func octaveAboveReferenceIsPlus1200Cents() {
    #expect(abs(Cents.between(880, and: 440) - 1200) < 1e-9)
}
