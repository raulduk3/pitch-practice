import Foundation
import Testing
import PitchAudio
import PitchCore
@testable import PitchPractice

/// The limit is long, because a slow machine runs all tests at the same time. A condition that is true ends the wait at once.
@MainActor
private func wait(seconds: Double = 600, until condition: () -> Bool) async {
    let end = Date().addingTimeInterval(seconds)
    while !condition(), Date() < end {
        try? await Task.sleep(for: .milliseconds(20))
    }
}

@MainActor
@Test func libraryShowsTheStateOfASongAndTheErrorOfTheModel() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("pitch-app-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let models = root.appendingPathComponent("no-model")
    try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
    let model = LibraryModel(root: root, environment: ["PITCH_MODEL_DIR": models.path], pollSeconds: 0.05)

    model.start()
    #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Inbox").path))
    #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Library").path))
    #expect(model.songs.isEmpty)
    #expect(model.modelState == .idle)

    let samples = (0..<44_100).map { Float(0.5 * sin(2 * Double.pi * 220 * Double($0) / 44_100)) }
    try WAVWriter.write(StereoAudio(left: samples, right: samples), to: model.library.inbox.appendingPathComponent("Scale.wav"))

    let reason = "The folder \(models.path) holds no separation model, and PITCH_MODEL_DIR permits no download."
    await wait { model.songs.first?.state == .failed(reason: reason) && model.modelState == .failed(reason) }
    #expect(model.songs.map(\.title) == ["Scale"])
    #expect(model.songs.first?.state == .failed(reason: reason))
    #expect(model.songs.first?.duration == 1)
    #expect(model.modelState == .failed(reason))
    #expect(try FileManager.default.contentsOfDirectory(atPath: models.path).isEmpty)
}

@Test func textsOfTheListArePlain() {
    #expect(SongText.duration(181.9) == "3:02")
    #expect(SongText.duration(0) == "")
    #expect(SongText.state(.separating, progress: 0.416) == "Separating 42 %")
    #expect(SongText.state(.ready, progress: nil) == "Ready")
    #expect(SongText.intakeFailure(IntakeFailure(file: "Song.mp3", reason: "The disk is full.")) == "The file Song.mp3 did not go into the library: The disk is full.")
    #expect(SongText.model(.idle) == nil)
    #expect(SongText.model(.downloading(fraction: 0.5)) == "Downloading the separation model (287 MB, one time): 50 %")
    #expect(SongText.model(.failed("No network.")) == "No network.")
}
