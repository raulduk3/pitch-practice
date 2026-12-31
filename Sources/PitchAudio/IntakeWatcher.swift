import Foundation
import PitchCore

/// Looks at the intake folder at a fixed interval and gives each new stable file to the pipeline.
public actor IntakeWatcher {
    private let pipeline: ImportPipeline
    private let pollSeconds: Double
    private var sizes = StableSizes()
    private var taken: Set<String> = []
    private var runRequested = true

    public init(pipeline: ImportPipeline, pollSeconds: Double = 2) {
        self.pipeline = pipeline
        self.pollSeconds = pollSeconds
    }

    /// Runs until the task is cancelled. The first poll also continues the songs that an earlier start left incomplete.
    public func run() async {
        while !Task.isCancelled {
            await poll()
            try? await Task.sleep(for: .seconds(pollSeconds))
        }
    }

    /// Makes the next poll try each incomplete or failed song again.
    public func requestRun() {
        runRequested = true
    }

    public func poll() async {
        let observed = observedSizes()
        let stable = sizes.stable(observed)
        // The size is part of the key, so that a changed file with an old name is taken again.
        let new = stable.map { "\($0)/\(observed[$0] ?? 0)" }.filter { !taken.contains($0) }
        guard runRequested || !new.isEmpty else { return }
        runRequested = false
        taken.formUnion(new)
        await pipeline.run(files: stable)
    }

    private func observedSizes() -> [String: Int] {
        let inbox = pipeline.library.inbox
        let names = (try? FileManager.default.contentsOfDirectory(atPath: inbox.path)) ?? []
        var sizes: [String: Int] = [:]
        for name in names where LibraryDecision.isAudioFile(name) {
            let values = try? inbox.appendingPathComponent(name).resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true, let size = values?.fileSize {
                sizes[name] = size
            }
        }
        return sizes
    }
}
