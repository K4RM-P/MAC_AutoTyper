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

    init(targetPID: pid_t? = nil, stopWithEsc: Bool = true) {
        self.targetPID = targetPID
        self.stopWithEsc = stopWithEsc
    }

    private func post(code: UInt16, down: Bool, shift: Bool, unicode: String? = nil) {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down) else { return }
        if let unicode {
            let units = Array(unicode.utf16)
            event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        }
        event.flags = shift ? [.maskShift, .maskNonCoalesced] : [.maskNonCoalesced]
        if let targetPID { event.postToPid(targetPID) } else { event.post(tap: .cghidEventTap) }
    }

    func keyDown(_ event: Event, shift: Bool) { post(code: event.code, down: true, shift: shift, unicode: event.uni) }
    func keyUp(_ event: Event, shift: Bool) { post(code: event.code, down: false, shift: shift, unicode: event.uni) }
    func shiftDown() { post(code: Keyboard.shiftCode, down: true, shift: true) }
    func shiftUp() { post(code: Keyboard.shiftCode, down: false, shift: false) }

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
    func keyDown(_ event: Event, shift: Bool) {}
    func keyUp(_ event: Event, shift: Bool) {}
    func shiftDown() {}
    func shiftUp() {}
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
