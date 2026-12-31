import AVFoundation

/// Calls `handler` when the devices of an engine change, for example when headphones connect.
/// The system stops the engine before it posts the notification. `handler` runs on the thread of the notification.
final class DeviceChange {
    private let token: any NSObjectProtocol

    init(of engine: AVAudioEngine, handler: @escaping @Sendable () -> Void) {
        token = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { _ in handler() }
    }

    deinit {
        NotificationCenter.default.removeObserver(token)
    }
}
