import ApplicationServices
import CoreGraphics
import Foundation

/// Global Esc and ⌘Esc. A session-level event tap sees the key in any app and can swallow it, so the app you are
/// typing into doesn't also receive the Esc. Needs Accessibility, which the app already has for typing.
@MainActor final class Hotkeys {
    enum Key { case escape, commandEscape }

    static let shared = Hotkeys()

    /// Return true if the key was acted on (it is then swallowed).
    var handler: ((Key) -> Bool)?
    private var tap: CFMachPort?
    private var swallowing = false      // a handled Esc is held down: swallow its repeats and its key-up too

    var isInstalled: Bool { tap != nil }

    func installIfPossible() {
        guard tap == nil, AXIsProcessTrusted() else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue) | CGEventMask(1 << CGEventType.keyUp.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let hotkeys = Unmanaged<Hotkeys>.fromOpaque(refcon).takeUnretainedValue()
            // Only plain values cross into the main actor; the event itself stays here.
            let keycode = event.getIntegerValueField(.keyboardEventKeycode)
            let flags = event.flags
            let swallow = MainActor.assumeIsolated { hotkeys.shouldSwallow(type: type, keycode: keycode, flags: flags) }
            return swallow ? nil : Unmanaged.passUnretained(event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        tap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    private func shouldSwallow(type: CGEventType, keycode: Int64, flags: CGEventFlags) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard keycode == 53 else { return false }
        if type == .keyUp {
            if swallowing { swallowing = false; return true }
            return false
        }
        guard type == .keyDown else { return false }
        if swallowing { return true }   // auto-repeat of a handled press
        guard flags.intersection([.maskShift, .maskAlternate, .maskControl]).isEmpty else { return false }
        let key: Key = flags.contains(.maskCommand) ? .commandEscape : .escape
        if handler?(key) == true { swallowing = true; return true }
        return false
    }
}
