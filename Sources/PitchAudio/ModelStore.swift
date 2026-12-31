import CoreML
import Foundation

public enum ModelState: Sendable, Equatable {
    case idle
    case downloading(fraction: Double)
    case preparing
    case ready
    case failed(String)
}

public struct ModelArtifact: Sendable {
    public var url: URL
    public var sha256: String
    /// The archive holds the folder `<name>.mlpackage`.
    public var name: String

    public init(url: URL, sha256: String, name: String) {
        self.url = url
        self.sha256 = sha256
        self.name = name
    }

    public static let htdemucs = ModelArtifact(
        url: URL(string: "https://huggingface.co/slaughters85j/htdemucs-coreml/resolve/a914c0702e346a969b1099991f93b3fceb1d38fd/htdemucs.mlpackage.zip")!,
        sha256: "753276a6bfe2013cf3b03ab33fd038cb6138e0d933ce985724d7cf385df66a98",
        name: "htdemucs"
    )
}

public enum ModelError: LocalizedError, Equatable {
    case absent(folder: String)
    case download(String)
    case checksum
    case unpack

    public var errorDescription: String? {
        switch self {
        case .absent(let folder):
            "The folder \(folder) holds no separation model, and PITCH_MODEL_DIR permits no download."
        case .download(let detail):
            "The download of the separation model failed: \(detail) Connect to the internet and try again."
        case .checksum:
            "The downloaded separation model is not the expected file. The program deleted it. Try again."
        case .unpack:
            "The downloaded separation model could not be unpacked."
        }
    }
}

public struct LoadedModel: @unchecked Sendable {
    public let model: MLModel
}

/// Gets the separation model one time into `directory`, then loads the compiled model from there.
public actor ModelStore {
    public static let directoryVariable = "PITCH_MODEL_DIR"

    private let directory: URL
    private let artifact: ModelArtifact
    private let downloads: Bool
    private let onState: @Sendable (ModelState) -> Void
    private var loaded: LoadedModel?

    public init(
        directory: URL,
        artifact: ModelArtifact = .htdemucs,
        downloads: Bool = true,
        onState: @escaping @Sendable (ModelState) -> Void = { _ in }
    ) {
        self.directory = directory
        self.artifact = artifact
        self.downloads = downloads
        self.onState = onState
    }

    /// With `PITCH_MODEL_DIR` set, the store uses the model in that folder and downloads nothing.
    public static func standard(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        onState: @escaping @Sendable (ModelState) -> Void = { _ in }
    ) -> ModelStore {
        if let folder = environment[directoryVariable], !folder.isEmpty {
            return ModelStore(directory: URL(fileURLWithPath: folder, isDirectory: true), downloads: false, onState: onState)
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return ModelStore(directory: support.appendingPathComponent("Pitch Practice/Models", isDirectory: true), onState: onState)
    }

    public func model() async throws -> LoadedModel {
        if let loaded { return loaded }
        do {
            let compiled = directory.appendingPathComponent(artifact.name + ".mlmodelc", isDirectory: true)
            if !FileManager.default.fileExists(atPath: compiled.path) {
                let package = try await installedPackage()
                onState(.preparing)
                let temporary = try await MLModel.compileModel(at: package)
                try FileManager.default.moveItem(at: temporary, to: compiled)
                if downloads { try? FileManager.default.removeItem(at: package) }
            }
            onState(.preparing)
            let configuration = MLModelConfiguration()
            configuration.computeUnits = .cpuOnly
            let model = LoadedModel(model: try MLModel(contentsOf: compiled, configuration: configuration))
            loaded = model
            onState(.ready)
            return model
        } catch {
            onState(.failed(error.localizedDescription))
            throw error
        }
    }

    func installedPackage() async throws -> URL {
        let package = directory.appendingPathComponent(artifact.name + ".mlpackage", isDirectory: true)
        if FileManager.default.fileExists(atPath: package.path) { return package }
        guard downloads else { throw ModelError.absent(folder: directory.path) }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let archive = directory.appendingPathComponent(artifact.name + ".mlpackage.zip")
        try? FileManager.default.removeItem(at: archive)
        defer { try? FileManager.default.removeItem(at: archive) }

        onState(.downloading(fraction: 0))
        let report = onState
        do {
            let response = try await Download(to: archive) { report(.downloading(fraction: $0)) }.run(from: artifact.url)
            if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
                throw ModelError.download("The server answered with the status \(status).")
            }
        } catch let error as ModelError {
            throw error
        } catch {
            throw ModelError.download(error.localizedDescription)
        }

        onState(.preparing)
        guard try FileDigest.sha256(of: archive) == artifact.sha256 else { throw ModelError.checksum }
        // An unpack that stops in the middle must not leave a folder with the name of the package.
        let partial = directory.appendingPathComponent("partial", isDirectory: true)
        try? FileManager.default.removeItem(at: partial)
        defer { try? FileManager.default.removeItem(at: partial) }
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", archive.path, partial.path]
        try ditto.run()
        ditto.waitUntilExit()
        let unpacked = partial.appendingPathComponent(package.lastPathComponent, isDirectory: true)
        guard ditto.terminationStatus == 0, FileManager.default.fileExists(atPath: unpacked.path) else {
            throw ModelError.unpack
        }
        try FileManager.default.moveItem(at: unpacked, to: package)
        return package
    }
}

/// One download with progress reports. The session calls the delegate on one serial queue, so the state needs no lock.
private final class Download: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let target: URL
    private let report: @Sendable (Double) -> Void
    private var continuation: CheckedContinuation<URLResponse?, any Error>?
    private var moveFailure: (any Error)?

    init(to target: URL, report: @escaping @Sendable (Double) -> Void) {
        self.target = target
        self.report = report
    }

    func run(from url: URL) async throws -> URLResponse? {
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            session.downloadTask(with: url).resume()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        report(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The session deletes the file at `location` when this method returns.
        do { try FileManager.default.moveItem(at: location, to: target) } catch { moveFailure = error }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let failure = error ?? moveFailure {
            continuation?.resume(throwing: failure)
        } else {
            continuation?.resume(returning: task.response)
        }
        continuation = nil
    }
}
