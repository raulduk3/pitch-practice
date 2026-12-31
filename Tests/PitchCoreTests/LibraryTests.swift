import Foundation
import Testing
import PitchCore

private func temporaryRoot() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("pitch-core-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
}

private func song(_ state: SongState, id: String = "a1") -> Song {
    Song(id: id, title: "Clip", duration: 2, state: state, originalFile: "original.wav")
}

private let tracks: Set<String> = ["song.json", "original.wav", "vocals.wav", "accompaniment.wav"]

@Test func newFileIsTaken() {
    let files = [IntakeFile(name: "a.mp3", id: "1"), IntakeFile(name: "b.mp3", id: "2")]
    #expect(LibraryDecision.newFiles(files, known: ["1"]) == [files[1]])
}

@Test func sameContentTwiceGivesOneFile() {
    let files = [IntakeFile(name: "a.mp3", id: "1"), IntakeFile(name: "copy of a.mp3", id: "1")]
    #expect(LibraryDecision.newFiles(files, known: []) == [files[0]])
    #expect(LibraryDecision.newFiles(files, known: ["1"]).isEmpty)
}

@Test func onlyAudioFilesAreTaken() {
    #expect(LibraryDecision.isAudioFile("Song.MP3"))
    #expect(LibraryDecision.isAudioFile("take 1.wav"))
    #expect(!LibraryDecision.isAudioFile(".DS_Store"))
    #expect(!LibraryDecision.isAudioFile("._song.mp3"))
    #expect(!LibraryDecision.isAudioFile("song.mp3.crdownload"))
    #expect(!LibraryDecision.isAudioFile("notes"))
}

@Test func completeSongNeedsNoWork() {
    #expect(LibraryDecision.work(for: song(.ready), files: tracks.union(["analysis.json"])) == .none)
}

@Test func songThatStoppedAfterSeparationNeedsOnlyAnalysis() {
    #expect(LibraryDecision.work(for: song(.analyzing), files: tracks) == .analysis)
    #expect(LibraryDecision.work(for: song(.failed(reason: "x")), files: tracks) == .analysis)
}

@Test func songThatStoppedBeforeTheEndOfSeparationNeedsSeparation() {
    #expect(LibraryDecision.work(for: song(.imported), files: ["song.json", "original.wav"]) == .separation)
    #expect(LibraryDecision.work(for: song(.separating), files: ["song.json", "original.wav", "vocals.wav"]) == .separation)
    #expect(LibraryDecision.work(for: song(.failed(reason: "x")), files: ["song.json", "original.wav"]) == .separation)
}

@Test func readySongWithAnAbsentFileGetsThatWorkAgain() {
    #expect(LibraryDecision.work(for: song(.ready), files: tracks) == .analysis)
    #expect(LibraryDecision.work(for: song(.ready), files: ["song.json", "analysis.json"]) == .separation)
}

@Test func fileIsStableWhenTwoObservationsGiveTheSameSize() {
    var sizes = StableSizes()
    #expect(sizes.stable(["a.mp3": 10]).isEmpty)
    #expect(sizes.stable(["a.mp3": 20, "b.mp3": 5]).isEmpty)
    #expect(sizes.stable(["a.mp3": 20, "b.mp3": 9]) == ["a.mp3"])
    #expect(sizes.stable(["a.mp3": 20, "b.mp3": 9, "empty.mp3": 0]) == ["a.mp3", "b.mp3"])
    #expect(sizes.stable(["a.mp3": 20, "b.mp3": 9, "empty.mp3": 0]) == ["a.mp3", "b.mp3"])
}

@Test func libraryKeepsEachSongInItsOwnFolder() throws {
    let library = Library(root: try temporaryRoot())
    defer { try? FileManager.default.removeItem(at: library.root) }
    try library.createFolders()
    #expect(library.songs().isEmpty)

    try library.save(song(.failed(reason: "The file has no audio."), id: "b2"))
    var first = song(.imported)
    first.title = "Aria"
    try library.save(first)
    try FileManager.default.createDirectory(at: library.folder(of: "no-song"), withIntermediateDirectories: true)

    #expect(library.songs().map(\.id) == ["a1", "b2"])
    #expect(library.song(id: "b2")?.state == .failed(reason: "The file has no audio."))
    #expect(library.files(of: "a1") == ["song.json"])
    #expect(library.folder(of: "a1").path == library.root.path + "/Library/a1")
    #expect(library.inbox.path == library.root.path + "/Inbox")

    let analysis = Analysis(
        interval: 0.01,
        samples: [PitchSample(time: 0.02, hz: 220, confidence: 0.9), PitchSample(time: 0.03, hz: nil, confidence: 0.1)],
        notes: [Note(start: 0.02, end: 0.03, hz: 220, uncertain: false)]
    )
    try library.save(analysis, of: "a1")
    #expect(try library.analysis(of: "a1") == analysis)
}
