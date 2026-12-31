import Foundation
import PitchCore

public enum ImportError: LocalizedError, Equatable {
    case songTooLong

    public var errorDescription: String? {
        "The song is longer than \(Int(LibraryDecision.maximumSongSeconds / 60)) minutes. The program prepares only a shorter song."
    }
}

/// A file of the intake folder that did not go into the library.
public struct IntakeFailure: Sendable, Equatable {
    public var file: String
    public var reason: String

    public init(file: String, reason: String) {
        self.file = file
        self.reason = reason
    }
}

public enum ImportEvent: Sendable, Equatable {
    case song(Song)
    case separationProgress(id: String, fraction: Double)
    /// The result of a run that had new files: each file that did not go into the library. An empty list means that each file went in.
    case intakeFailures([IntakeFailure])
}

/// Takes files from the intake folder to ready songs. Each stage saves the state of the song before the next stage starts.
public struct ImportPipeline: Sendable {
    public let library: Library
    private let separator: any Separator
    private let onEvent: @Sendable (ImportEvent) -> Void

    public init(
        library: Library,
        separator: any Separator,
        onEvent: @escaping @Sendable (ImportEvent) -> Void = { _ in }
    ) {
        self.library = library
        self.separator = separator
        self.onEvent = onEvent
    }

    /// Takes the named files of the intake folder, then does the work that each song of the library needs.
    public func run(files: [String] = []) async {
        let candidates = files.filter(LibraryDecision.isAudioFile).compactMap { name in
            (try? FileDigest.songID(of: library.inbox.appendingPathComponent(name))).map { IntakeFile(name: name, id: $0) }
        }
        let known = Set(library.songs().map(\.id))
        let new = LibraryDecision.newFiles(candidates, known: known)
        // A file that failed has no song, so each later run tries it again.
        let failures = new.compactMap { file -> IntakeFailure? in
            do {
                try add(file)
                return nil
            } catch {
                return IntakeFailure(file: file.name, reason: error.localizedDescription)
            }
        }
        if !new.isEmpty { onEvent(.intakeFailures(failures)) }
        for song in library.songs() {
            await prepare(song)
        }
    }

    private func add(_ file: IntakeFile) throws {
        let source = library.inbox.appendingPathComponent(file.name)
        let folder = library.folder(of: file.id)
        let original = "original." + source.pathExtension.lowercased()
        let partial = folder.appendingPathComponent("partial-" + original)
        let target = folder.appendingPathComponent(original)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: partial)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.copyItem(at: source, to: partial)
        try FileManager.default.moveItem(at: partial, to: target)

        var song = Song(
            id: file.id,
            title: source.deletingPathExtension().lastPathComponent,
            duration: 0,
            state: .imported,
            originalFile: original
        )
        do {
            song.duration = try AudioDecoder.duration(of: target)
        } catch {
            song.state = .failed(reason: error.localizedDescription)
        }
        try save(song)
    }

    private func prepare(_ song: Song) async {
        var song = song
        let work = LibraryDecision.work(for: song, files: library.files(of: song.id))
        guard work != .none else { return }
        let id = song.id
        let report = onEvent
        do {
            if work == .separation {
                // The duration comes from the header of the file, so a long file is refused before its samples are in memory.
                guard try AudioDecoder.duration(of: library.original(of: song)) <= LibraryDecision.maximumSongSeconds else {
                    throw ImportError.songTooLong
                }
                song.state = .separating
                try save(song)
                let mix = try AudioDecoder.decode(library.original(of: song))
                song.duration = mix.duration
                let stems = try await separator.separate(mix) { report(.separationProgress(id: id, fraction: $0)) }
                try WAVWriter.write(stems.vocals, to: library.vocals(of: id))
                try WAVWriter.write(stems.accompaniment, to: library.accompaniment(of: id))
            }
            song.state = .analyzing
            try save(song)
            let vocals = try AudioDecoder.decode(library.vocals(of: id))
            try library.save(LeadNotes.analysis(of: vocals.mono, sampleRate: StereoAudio.sampleRate), of: id)
            song.state = .ready
            try save(song)
        } catch is CancellationError {
            // The saved state names the stage that stopped. The next start does that stage again.
        } catch {
            song.state = .failed(reason: error.localizedDescription)
            try? save(song)
        }
    }

    private func save(_ song: Song) throws {
        try library.save(song)
        onEvent(.song(song))
    }
}
