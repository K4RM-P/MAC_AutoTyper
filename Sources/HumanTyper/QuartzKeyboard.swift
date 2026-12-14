import ApplicationServices
import CoreGraphics
import Foundation
import HumanTyperEngine

/// Posts real key events at the HID level. Needs Accessibility access.
final class QuartzKeyboard: KeyboardBackend, @unchecked Sendable {
    private let source = CGEventSource(stateID: .hidSystemState)
    private static let cornerSize = 3.0
    /// When set, events go straight to this process instead of whichever app is frontmost.
    private let targetPID: pid_t?
    private let stopWithEsc: Bool
    private let targetIsFrontmost: @Sendable () -> Bool

    init(targetPID: pid_t? = nil, stopWithEsc: Bool = true, targetIsFrontmost: @escaping @Sendable () -> Bool = { true }) {
        self.targetPID = targetPID
        self.stopWithEsc = stopWithEsc
        self.targetIsFrontmost = targetIsFrontmost
    }

    /// Shortcuts only take effect in the frontmost app; typed characters reach a background app fine.
    func shortcutsReady() -> Bool { targetPID == nil || targetIsFrontmost() }

    private func post(code: UInt16, down: Bool, shift: Bool, command: Bool = false, unicode: String? = nil) {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down) else { return }
        if let unicode {
            let units = Array(unicode.utf16)
            event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        }
        var flags: CGEventFlags = [.maskNonCoalesced]
        if shift { flags.insert(.maskShift) }
        if command { flags.insert(.maskCommand) }
        event.flags = flags
        if let targetPID { event.postToPid(targetPID) } else { event.post(tap: .cghidEventTap) }
    }

    func keyDown(_ event: Event, shift: Bool, command: Bool) {
        post(code: event.code, down: true, shift: shift, command: command, unicode: event.uni)
    }
    func keyUp(_ event: Event, shift: Bool, command: Bool) {
        post(code: event.code, down: false, shift: shift, command: command, unicode: event.uni)
    }
    func shiftDown() { post(code: Keyboard.shiftCode, down: true, shift: true) }
    func shiftUp() { post(code: Keyboard.shiftCode, down: false, shift: false) }
    func commandDown() { post(code: Keyboard.commandCode, down: true, shift: false, command: true) }
    func commandUp() { post(code: Keyboard.commandCode, down: false, shift: false) }

    func abortReason() -> String? {
        if stopWithEsc, CGEventSource.keyState(.hidSystemState, key: CGKeyCode(Keyboard.escapeCode)) { return "Esc pressed" }
        if let pid = targetPID, kill(pid, 0) != 0, errno == ESRCH { return "Target app quit" }
        // CGEvent locations use a top-left origin on the main display, so the corner is simply (0, 0).
        if let p = CGEvent(source: nil)?.location, p.x < Self.cornerSize, p.y < Self.cornerSize {
            return "Pointer moved to corner"
        }
        return nil
    }
}

/// A backend that posts nothing; used for demo screenshots.
final class SilentKeyboard: KeyboardBackend, @unchecked Sendable {
    func keyDown(_ event: Event, shift: Bool, command: Bool) {}
    func keyUp(_ event: Event, shift: Bool, command: Bool) {}
    func shiftDown() {}
    func shiftUp() {}
    func commandDown() {}
    func commandUp() {}
    func abortReason() -> String? { nil }
}

@MainActor enum Permissions {
    static var accessibilityTrusted: Bool { AXIsProcessTrusted() }
    static var inputMonitoringGranted: Bool { CGPreflightListenEventAccess() }

    static func openAccessibilitySettings() { open("Privacy_Accessibility") }
    static func openInputMonitoringSettings() { open("Privacy_ListenEvent") }

    private static func open(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspaceBridge.open(url)
        }
    }
}
