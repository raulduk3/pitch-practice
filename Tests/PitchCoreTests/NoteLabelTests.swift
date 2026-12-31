import Testing
@testable import PitchCore

@Test func labelOf440HzIsA4() {
    #expect(NoteLabel(hz: 440) == NoteLabel(name: "A", octave: 4))
    #expect(NoteLabel(hz: 440)?.text == "A4")
}

@Test func labelChangesOctaveAtC() {
    #expect(NoteLabel(hz: 261.63)?.text == "C4")
    #expect(NoteLabel(hz: 246.94)?.text == "B3")
}

@Test func labelIsTheNearestNote() {
    #expect(NoteLabel(hz: 450)?.text == "A4")
    #expect(NoteLabel(hz: 466.16)?.text == "A#4")
    #expect(NoteLabel(hz: 16.35)?.text == "C0")
    #expect(NoteLabel(hz: 8.18)?.text == "C-1")
}

@Test func noLabelWithoutAPitch() {
    #expect(NoteLabel(hz: 0) == nil)
    #expect(NoteLabel(hz: -1) == nil)
    #expect(NoteLabel(hz: .nan) == nil)
}
