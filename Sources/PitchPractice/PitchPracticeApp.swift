import AppKit
import SwiftUI

let windowTitle = "Pitch Practice"
let isSmokeTest = CommandLine.arguments.contains("--smoke-test")

@main
struct PitchPracticeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var library = isSmokeTest ? nil : LibraryModel()

    var body: some Scene {
        WindowGroup(windowTitle) {
            RootView(library: library)
                .task { library?.start() }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // An executable outside a bundle gets no window and no Dock icon without this policy.
        NSApp.setActivationPolicy(.regular)
        guard isSmokeTest else {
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
