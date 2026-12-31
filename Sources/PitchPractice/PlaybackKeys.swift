import AppKit
import SwiftUI

/// A key that controls the song with no focus on a control.
enum PlaybackKey: Equatable {
    case playPause
    case previousPhrase
    case nextPhrase

    init?(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        guard modifiers.isDisjoint(with: [.command, .option, .control, .shift]) else { return nil }
        switch keyCode {
        case 49: self = .playPause
        case 123: self = .previousPhrase
        case 124: self = .nextPhrase
        default: return nil
        }
    }

    /// True when the control with the focus uses the key itself.
    /// A click also gives a control the focus. Only a singer who moves the focus with the keyboard uses the keys for controls.
    func belongs(to focus: NSResponder?, movesFocusWithKeyboard: Bool) -> Bool {
        if focus is NSText { return true }
        guard movesFocusWithKeyboard, let control = focus as? NSControl else { return false }
        return (self == .playPause) == (control is NSButton)
    }
}

/// Gives the playback keys of the window to `perform`. It has no size and no focus.
struct PlaybackKeys: NSViewRepresentable {
    let perform: (PlaybackKey) -> Void

    func makeNSView(context: Context) -> PlaybackKeyView { PlaybackKeyView() }

    func updateNSView(_ view: PlaybackKeyView, context: Context) {
        view.perform = perform
    }
}

/// A monitor sees a key before the control that has the focus, so the keys also work after a click on a control.
final class PlaybackKeyView: NSView {
    var perform: (PlaybackKey) -> Void = { _ in }
    private var monitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let window, event.window === window else { return event }
            return take(event, focus: window.firstResponder, movesFocusWithKeyboard: NSApp.isFullKeyboardAccessEnabled) ? nil : event
        }
    }

    /// True when the event was a playback key.
    func take(_ event: NSEvent, focus: NSResponder?, movesFocusWithKeyboard: Bool) -> Bool {
        guard let key = PlaybackKey(keyCode: event.keyCode, modifiers: event.modifierFlags),
              !key.belongs(to: focus, movesFocusWithKeyboard: movesFocusWithKeyboard)
        else { return false }
        // A held space bar must not start and pause again and again.
        if !(event.isARepeat && key == .playPause) { perform(key) }
        return true
    }
}
