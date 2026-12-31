import AppKit
import SwiftUI

let windowTitle = "Pitch Practice"

@main
struct PitchPracticeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup(windowTitle) {
            RootView()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // An executable outside a bundle gets no window and no Dock icon without this policy.
        NSApp.setActivationPolicy(.regular)
        guard CommandLine.arguments.contains("--smoke-test") else {
            NSApp.activate()
            return
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            let isOpen = NSApp.windows.contains { $0.isVisible && $0.title == windowTitle }
            print(isOpen ? "smoke test: window is open" : "smoke test: no window")
            exit(isOpen ? 0 : 1)
        }
    }
}
