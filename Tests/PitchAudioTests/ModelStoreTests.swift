import Foundation
import Testing
@testable import PitchAudio

private actor StateLog {
    private(set) var states: [ModelState] = []
    func add(_ state: ModelState) { states.append(state) }
}

private func archive(in folder: URL) throws -> URL {
    let package = folder.appendingPathComponent("source/fake.mlpackage", isDirectory: true)
    try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
    try Data("weights".utf8).write(to: package.appendingPathComponent("weight.bin"))
    let archive = folder.appendingPathComponent("source/fake.mlpackage.zip")
    let ditto = Process()
    ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    ditto.arguments = ["-c", "-k", "--keepParent", package.path, archive.path]
    try ditto.run()
    ditto.waitUntilExit()
    return archive
}

@Test func storeGetsTheArchiveAndUnpacksItWhenTheChecksumIsCorrect() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = try archive(in: folder)
    let models = folder.appendingPathComponent("Models")
    let store = ModelStore(
        directory: models,
        artifact: ModelArtifact(url: source, sha256: try FileDigest.sha256(of: source), name: "fake")
    )

    let package = try await store.installedPackage()
    #expect(try Data(contentsOf: package.appendingPathComponent("weight.bin")) == Data("weights".utf8))
    #expect(try FileManager.default.contentsOfDirectory(atPath: models.path) == ["fake.mlpackage"])

    try FileManager.default.removeItem(at: source)
    #expect(try await store.installedPackage() == package)
}

@Test func storeDeletesAnArchiveWithAWrongChecksum() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = try archive(in: folder)
    let models = folder.appendingPathComponent("Models")
    let store = ModelStore(
        directory: models,
        artifact: ModelArtifact(url: source, sha256: String(repeating: "0", count: 64), name: "fake")
    )

    await #expect(throws: ModelError.checksum) { try await store.installedPackage() }
    #expect(try FileManager.default.contentsOfDirectory(atPath: models.path).isEmpty)
}

@Test func absentServerFileGivesADownloadError() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = ModelStore(
        directory: folder.appendingPathComponent("Models"),
        artifact: ModelArtifact(url: folder.appendingPathComponent("absent.zip"), sha256: "", name: "fake")
    )

    do {
        _ = try await store.model()
        Issue.record("the store gave a model")
    } catch let error as ModelError {
        guard case .download = error else {
            Issue.record("unexpected error \(error)")
            return
        }
        #expect(error.localizedDescription.hasPrefix("The download of the separation model failed"))
    }
}

@Test func namedModelFolderPermitsNoDownload() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = ModelStore.standard(environment: ["PITCH_MODEL_DIR": folder.path])

    await #expect(throws: ModelError.absent(folder: folder.path)) { try await store.model() }
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
}

@Test(.enabled(
    if: ProcessInfo.processInfo.environment["PITCH_TEST_DOWNLOAD"] != nil,
    "PITCH_TEST_DOWNLOAD is not set. This test downloads the model of 287 MB."
))
func firstUseDownloadsChecksCompilesAndLoadsTheModel() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let log = StateLog()
    let (states, continuation) = AsyncStream.makeStream(of: ModelState.self)
    let store = ModelStore(directory: folder) { continuation.yield($0) }

    let started = Date()
    let loaded = try await store.model()
    continuation.finish()
    for await state in states { await log.add(state) }

    let fractions = await log.states.compactMap { state -> Double? in
        if case .downloading(let fraction) = state { return fraction }
        return nil
    }
    print(String(
        format: "model download: %.1f s, %d progress reports, last %.3f, inputs %@",
        Date().timeIntervalSince(started), fractions.count, fractions.last ?? -1,
        loaded.model.modelDescription.inputDescriptionsByName.keys.sorted().joined(separator: ",")
    ))
    #expect(fractions.count > 10)
    #expect(fractions == fractions.sorted())
    #expect(fractions.last == 1)
    #expect(await log.states.last == .ready)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["htdemucs.mlmodelc"])
}
