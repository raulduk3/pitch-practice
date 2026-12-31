import Foundation
import Observation
import PitchAudio
import PitchCore

/// The state of the library window. It owns the watcher of the intake folder.
@MainActor
@Observable
final class LibraryModel {
    private(set) var songs: [Song] = []
    private(set) var separationProgress: [String: Double] = [:]
    private(set) var modelState = ModelState.idle
    private(set) var folderError: String?
    private(set) var intakeFailures: [IntakeFailure] = []
    let library: Library
    let keys: KeyAdvice

    @ObservationIgnored private var watcher: IntakeWatcher?

    private enum Event: Sendable {
        case library(ImportEvent)
        case model(ModelState)
    }

    @ObservationIgnored private let environment: [String: String]
    @ObservationIgnored private let pollSeconds: Double

    init(
        root: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pitch Practice", isDirectory: true),
        environment: [String: String] = ProcessInfo.processInfo.environment,
        pollSeconds: Double = 2
    ) {
        library = Library(root: root)
        keys = KeyAdvice(library: library)
        self.environment = environment
        self.pollSeconds = pollSeconds
    }

    func start() {
        guard watcher == nil else { return }
        do {
            try library.createFolders()
        } catch {
            folderError = "The folder \(library.root.path) could not be made: \(error.localizedDescription)"
            return
        }
        songs = library.songs()

        let (events, continuation) = AsyncStream.makeStream(of: Event.self)
        let store = ModelStore.standard(environment: environment) { continuation.yield(.model($0)) }
        let pipeline = ImportPipeline(library: library, separator: CoreMLSeparator(store: store)) {
            continuation.yield(.library($0))
        }
        let watcher = IntakeWatcher(pipeline: pipeline, pollSeconds: pollSeconds)
        self.watcher = watcher
        Task.detached(priority: .utility) { await watcher.run() }
        Task {
            for await event in events { apply(event) }
        }
    }

    func reload() {
        songs = library.songs()
    }

    func tryAgain() {
        guard let watcher else { return }
        Task { await watcher.requestRun() }
    }

    private func apply(_ event: Event) {
        switch event {
        case .model(let state):
            modelState = state
        case .library(.separationProgress(let id, let fraction)):
            separationProgress[id] = fraction
        case .library(.intakeFailures(let failures)):
            intakeFailures = failures
        case .library(.song(let song)):
            if song.state != .separating { separationProgress[song.id] = nil }
            songs = library.songs()
        }
    }
}
