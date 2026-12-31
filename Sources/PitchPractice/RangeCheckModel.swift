import Foundation
import Observation
import PitchAudio
import PitchCore

/// The state of the range check view. Each start makes a new pitch source.
@MainActor
@Observable
final class RangeCheckModel {
    struct Dependencies {
        /// Called only when the singer starts the check.
        var permission: @Sendable () async -> Bool
        var makeSource: @MainActor () -> LivePitchSource
        var now: @Sendable () -> Date = { Date() }

        static var system: Dependencies {
            Dependencies(
                permission: { isSmokeTest ? false : await MicrophonePermission.request() },
                makeSource: { LivePitchSource(microphone: SystemMicrophone()) }
            )
        }
    }

    enum Screen: Equatable {
        case introduction
        case step(RangeCheck.Step, live: YINFrame?)
        case result(VocalRange)
    }

    let advice: KeyAdvice
    private(set) var check: RangeCheck?
    private(set) var message: String?

    @ObservationIgnored private let dependencies: Dependencies
    @ObservationIgnored private var source: LivePitchSource?
    @ObservationIgnored private var frames: Task<Void, Never>?

    init(advice: KeyAdvice, dependencies: Dependencies = .system) {
        self.advice = advice
        self.dependencies = dependencies
    }

    var screen: Screen {
        if let check { return .step(check.step, live: check.latest) }
        return advice.range.map(Screen.result) ?? .introduction
    }

    var canAdvance: Bool { check?.canAdvance ?? false }

    /// The quality of the last held note of the step.
    var quality: NoteQuality? { check?.heldQuality }

    func start() async {
        guard check == nil else { return }
        message = nil
        guard await dependencies.permission() else {
            message = RangeText.permission
            return
        }
        guard check == nil else { return }
        let source = dependencies.makeSource()
        let (stream, continuation) = AsyncStream.makeStream(of: [YINFrame].self)
        do {
            try source.start({ continuation.yield($0) }, deviceChanged: { continuation.finish() })
        } catch {
            message = "The microphone did not start: \(error.localizedDescription)"
            return
        }
        self.source = source
        check = RangeCheck()
        frames = Task { [weak self] in
            for await pieces in stream {
                guard let self, self.check != nil else { return }
                for frame in pieces { self.check?.add(frame) }
            }
            // The stream ends only at a change of the audio devices. A stop of the singer cancels this task.
            guard let self, !Task.isCancelled, self.check != nil else { return }
            self.stop()
            self.message = RangeText.deviceChanged
        }
    }

    /// The end of the last step stores the range and closes the microphone.
    func advance() {
        check?.advance()
        guard let range = check?.result(date: dependencies.now()) else { return }
        stop()
        advice.store(range)
        message = advice.message
    }

    /// A check that is not complete changes nothing.
    func stop() {
        source?.stop()
        source = nil
        frames?.cancel()
        frames = nil
        check = nil
    }
}
