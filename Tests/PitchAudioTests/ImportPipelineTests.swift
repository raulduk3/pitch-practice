import Foundation
import Testing
import PitchCore
import PitchAudio

private struct Rig {
    let library: Library
    let separator: SubstituteSeparator
    let log = EventLog()
    let watcher: IntakeWatcher

    init(root: URL, failure: (any Error)? = nil) throws {
        library = Library(root: root)
        try library.createFolders()
        separator = SubstituteSeparator(failure: failure)
        let log = log
        let pipeline = ImportPipeline(library: library, separator: separator) { event in
            Task { await log.add(event) }
        }
        watcher = IntakeWatcher(pipeline: pipeline)
    }

    func putClip(_ name: String, hz: Double = 220) throws {
        let samples = tone(hz, seconds: 2)
        try WAVWriter.write(StereoAudio(left: samples, right: samples), to: library.inbox.appendingPathComponent(name))
    }

    func pollUntilTaken() async {
        await watcher.poll()
        await watcher.poll()
    }
}

private func modified(_ url: URL) throws -> Date {
    try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)
}

@Test func clipInTheIntakeFolderBecomesACompleteEntry() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let rig = try Rig(root: root)
    try rig.putClip("My Clip.wav")

    await rig.pollUntilTaken()

    let songs = rig.library.songs()
    #expect(songs.count == 1)
    let song = try #require(songs.first)
    #expect(song.title == "My Clip")
    #expect(song.state == .ready)
    #expect(song.duration == 2)
    #expect(song.id == (try FileDigest.songID(of: rig.library.inbox.appendingPathComponent("My Clip.wav"))))
    #expect(rig.library.files(of: song.id) == ["song.json", "original.wav", "vocals.wav", "accompaniment.wav", "analysis.json"])
    #expect(try AudioDecoder.decode(rig.library.vocals(of: song.id)).frameCount == 88_200)
    #expect(try AudioDecoder.decode(rig.library.accompaniment(of: song.id)).frameCount == 88_200)

    let analysis = try rig.library.analysis(of: song.id)
    #expect(analysis.interval == 0.01)
    #expect(analysis.notes.count == 1)
    let note = try #require(analysis.notes.first)
    #expect(!note.uncertain)
    #expect(abs(Cents.between(note.hz, and: 220)) < 1)
    #expect(note.end - note.start > 1.9)
    #expect(await rig.separator.calls.value == 1)
}

@Test func secondStartRepeatsNoSeparationAndNoAnalysis() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let first = try Rig(root: root)
    try first.putClip("clip.wav")
    await first.pollUntilTaken()
    let id = try #require(first.library.songs().first?.id)
    let files = [first.library.vocals(of: id), first.library.folder(of: id).appendingPathComponent("analysis.json")]
    let before = try files.map(modified)

    let second = try Rig(root: root)
    await second.pollUntilTaken()
    await second.watcher.poll()

    #expect(await second.separator.calls.value == 0)
    #expect(try files.map(modified) == before)
    #expect(second.library.songs().map(\.state) == [.ready])
    #expect(await second.log.events.isEmpty)
}

@Test func songThatStoppedAfterSeparationGetsOnlyTheAnalysis() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let first = try Rig(root: root)
    try first.putClip("clip.wav")
    await first.pollUntilTaken()
    var song = try #require(first.library.songs().first)
    song.state = .analyzing
    try first.library.save(song)
    try FileManager.default.removeItem(at: first.library.folder(of: song.id).appendingPathComponent("analysis.json"))

    let second = try Rig(root: root)
    await second.watcher.poll()

    #expect(await second.separator.calls.value == 0)
    #expect(second.library.song(id: song.id)?.state == .ready)
    #expect(try second.library.analysis(of: song.id).notes.count == 1)
}

@Test func songThatStoppedInTheSeparationIsSeparatedAgain() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let first = try Rig(root: root)
    try first.putClip("clip.wav")
    await first.pollUntilTaken()
    var song = try #require(first.library.songs().first)
    song.state = .separating
    try first.library.save(song)

    let second = try Rig(root: root)
    await second.watcher.poll()

    #expect(await second.separator.calls.value == 1)
    #expect(second.library.song(id: song.id)?.state == .ready)
}

@Test func sameFileTwiceGivesOneEntry() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let rig = try Rig(root: root)
    try rig.putClip("clip.wav")
    try FileManager.default.copyItem(
        at: rig.library.inbox.appendingPathComponent("clip.wav"),
        to: rig.library.inbox.appendingPathComponent("clip copy.wav")
    )
    await rig.pollUntilTaken()
    try FileManager.default.copyItem(
        at: rig.library.inbox.appendingPathComponent("clip.wav"),
        to: rig.library.inbox.appendingPathComponent("later copy.wav")
    )
    await rig.pollUntilTaken()

    #expect(rig.library.songs().count == 1)
    #expect(await rig.separator.calls.value == 1)
}

@Test func fileIsNotTakenWhileItsSizeChanges() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let rig = try Rig(root: root)
    let source = root.appendingPathComponent("source.wav")
    let samples = tone(330, seconds: 1)
    try WAVWriter.write(StereoAudio(left: samples, right: samples), to: source)
    let data = try Data(contentsOf: source)
    let target = rig.library.inbox.appendingPathComponent("slow.wav")

    try data.prefix(data.count / 2).write(to: target)
    await rig.watcher.poll()
    try data.write(to: target)
    await rig.watcher.poll()
    #expect(rig.library.songs().isEmpty)

    await rig.watcher.poll()
    #expect(rig.library.songs().map(\.state) == [.ready])
    #expect(rig.library.songs().first?.duration == 1)
}

@Test func fileThatIsNoAudioGivesAFailedEntryWithTheReason() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let rig = try Rig(root: root)
    try Data("not audio".utf8).write(to: rig.library.inbox.appendingPathComponent("broken.mp3"))
    try Data("notes".utf8).write(to: rig.library.inbox.appendingPathComponent("notes.txt"))
    await rig.pollUntilTaken()

    #expect(rig.library.songs().map(\.title) == ["broken"])
    #expect(rig.library.songs().first?.state == .failed(reason: "The file is not an audio file that this Mac can read."))
    #expect(await rig.separator.calls.value == 0)
}

@Test func failedSeparationKeepsTheReasonAndTheNextStartTriesAgain() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let first = try Rig(root: root, failure: ModelError.checksum)
    try first.putClip("clip.wav")
    await first.pollUntilTaken()
    #expect(first.library.songs().first?.state == .failed(reason: ModelError.checksum.localizedDescription))

    let second = try Rig(root: root)
    await second.watcher.poll()
    #expect(second.library.songs().map(\.state) == [.ready])
}

@Test func eventsReportEachStateAndTheProgress() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let library = Library(root: root)
    try library.createFolders()
    let samples = tone(220, seconds: 1)
    try WAVWriter.write(StereoAudio(left: samples, right: samples), to: library.inbox.appendingPathComponent("clip.wav"))
    let (stream, continuation) = AsyncStream.makeStream(of: ImportEvent.self)
    let pipeline = ImportPipeline(library: library, separator: SubstituteSeparator()) { continuation.yield($0) }

    await pipeline.run(files: ["clip.wav"])
    continuation.finish()

    var states: [SongState] = []
    var fractions: [Double] = []
    var failures: [[IntakeFailure]] = []
    for await event in stream {
        switch event {
        case .song(let song): states.append(song.state)
        case .separationProgress(_, let fraction): fractions.append(fraction)
        case .intakeFailures(let list): failures.append(list)
        }
    }
    #expect(states == [.imported, .separating, .analyzing, .ready])
    #expect(fractions == [1])
    #expect(failures == [[]])
}

@Test func fileThatTheLibraryCannotCopyIsReportedWithItsReasonAndTakenAtTheNextStart() async throws {
    let root = try temporaryFolder()
    let library = Library(root: root)
    try library.createFolders()
    let readOnly = { (isReadOnly: Bool) in
        try FileManager.default.setAttributes([.posixPermissions: isReadOnly ? 0o555 : 0o755], ofItemAtPath: library.songsFolder.path)
    }
    defer {
        try? readOnly(false)
        try? FileManager.default.removeItem(at: root)
    }
    let samples = tone(220, seconds: 1)
    try WAVWriter.write(StereoAudio(left: samples, right: samples), to: library.inbox.appendingPathComponent("Locked Song.wav"))

    func run() async -> [ImportEvent] {
        let (stream, continuation) = AsyncStream.makeStream(of: ImportEvent.self)
        await ImportPipeline(library: library, separator: SubstituteSeparator()) { continuation.yield($0) }
            .run(files: ["Locked Song.wav"])
        continuation.finish()
        var events: [ImportEvent] = []
        for await event in stream { events.append(event) }
        return events
    }

    try readOnly(true)
    let refused = await run()
    #expect(refused.count == 1)
    guard case .intakeFailures(let failures) = try #require(refused.first) else {
        Issue.record("the run gave no intake failure")
        return
    }
    #expect(failures.map(\.file) == ["Locked Song.wav"])
    #expect(failures.first?.reason.contains("permission") == true)
    #expect(library.songs().isEmpty)

    try readOnly(false)
    let taken = await run()
    #expect(taken.contains(.intakeFailures([])))
    #expect(library.songs().map(\.state) == [.ready])
    #expect(library.songs().map(\.title) == ["Locked Song"])
}

/// A WAV file of silence with 8000 frames in a second. The file is sparse, so a long duration costs no time.
private func writeSilentWAV(seconds: Int, to url: URL) throws {
    let dataBytes = UInt32(seconds * 8000 * 2)
    var header = Data("RIFF".utf8)
    func append(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { header.append(contentsOf: $0) } }
    func append(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { header.append(contentsOf: $0) } }
    append(36 + dataBytes)
    header.append(Data("WAVEfmt ".utf8))
    append(UInt32(16))
    append(UInt16(1))
    append(UInt16(1))
    append(UInt32(8000))
    append(UInt32(16_000))
    append(UInt16(2))
    append(UInt16(16))
    header.append(Data("data".utf8))
    append(dataBytes)
    try header.write(to: url)
    let handle = try FileHandle(forWritingTo: url)
    try handle.truncate(atOffset: UInt64(44) + UInt64(dataBytes))
    try handle.close()
}

@Test func songLongerThanTheMaximumDurationIsRefusedBeforeTheDecode() async throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let library = Library(root: root)
    try library.createFolders()
    let separator = SubstituteSeparator()
    try writeSilentWAV(seconds: 901, to: library.inbox.appendingPathComponent("Long.wav"))
    #expect(try AudioDecoder.duration(of: library.inbox.appendingPathComponent("Long.wav")) == 901)

    await ImportPipeline(library: library, separator: separator).run(files: ["Long.wav"])

    let song = try #require(library.songs().first)
    #expect(song.duration == 901)
    #expect(song.state == .failed(reason: "The song is longer than 15 minutes. The program prepares only a shorter song."))
    #expect(await separator.calls.value == 0)
    #expect(library.files(of: song.id) == ["song.json", "original.wav"])

    await ImportPipeline(library: library, separator: separator).run()
    #expect(library.song(id: song.id)?.state == song.state)
    #expect(await separator.calls.value == 0)
}
