import Foundation
import Synchronization

/// What the player drives. Implemented by the Quartz backend and by test recorders.
public protocol KeyboardBackend: AnyObject, Sendable {
    func keyDown(_ event: Event, shift: Bool, command: Bool)
    func keyUp(_ event: Event, shift: Bool, command: Bool)
    func shiftDown()
    func shiftUp()
    func commandDown()
    func commandUp()
    /// Why the run should abort right now (Esc, pointer in the corner), if it should.
    func abortReason() -> String?
    /// Whether a ⌘ shortcut would take effect right now. Apps ignore menu shortcuts while they are in the background.
    func shortcutsReady() -> Bool
}

public extension KeyboardBackend {
    func shortcutsReady() -> Bool { true }
}

public protocol PlayerClock: Sendable {
    func now() -> Double
    func sleep(_ seconds: Double)
}

public struct SystemClock: PlayerClock {
    private let origin = ContinuousClock.now
    public init() {}
    public func now() -> Double {
        let d = ContinuousClock.now - origin
        return Double(d.components.seconds) + Double(d.components.attoseconds) * 1e-18
    }
    public func sleep(_ seconds: Double) { if seconds > 0 { Thread.sleep(forTimeInterval: seconds) } }
}

public enum PlayerOutcome: Equatable, Sendable {
    case done
    case stopped
    case aborted(String)
}

/// Plays an event list through a backend with pause, resume, stop and abort.
/// Events are scheduled against absolute times; late events are sent, never dropped.
public final class Player: @unchecked Sendable {
    public static let slice = 0.015

    private struct Controls { var stop = false; var paused = false; var autoPaused = false }

    private let events: [Event]
    private let backend: any KeyboardBackend
    private let clock: any PlayerClock
    private let onProgress: (@Sendable (_ done: Int, _ total: Int, _ t: Double) -> Void)?
    private let onWaiting: (@Sendable (_ waiting: Bool) -> Void)?
    private let controls = Mutex(Controls())
    public let total: Int

    // Touched only by the thread that calls run().
    private var held: [Int: Event] = [:]
    private var wantShift = false
    private var physShift = false
    private var wantCommand = false
    private var physCommand = false

    public init(events: [Event], backend: any KeyboardBackend, clock: any PlayerClock = SystemClock(),
                onProgress: (@Sendable (Int, Int, Double) -> Void)? = nil,
                onWaiting: (@Sendable (Bool) -> Void)? = nil) {
        self.events = events; self.backend = backend; self.clock = clock; self.onProgress = onProgress; self.onWaiting = onWaiting
        total = events.reduce(0) { $0 + ($1.kind == .down ? 1 : 0) }
    }

    // MARK: controls (thread-safe)
    public func stop() { controls.withLock { $0.stop = true } }

    public func pause(auto: Bool = false) {
        controls.withLock { c in
            if !c.paused { c.autoPaused = auto } else if !auto { c.autoPaused = false }
            c.paused = true
        }
    }

    public func resume() { controls.withLock { $0.paused = false; $0.autoPaused = false } }
    public var isPaused: Bool { controls.withLock { $0.paused } }
    public var isAutoPaused: Bool { controls.withLock { $0.autoPaused } }

    /// Runs on a dedicated user-interactive thread.
    @discardableResult
    public func start(completion: @escaping @Sendable (PlayerOutcome) -> Void) -> Thread {
        let thread = Thread { completion(self.run()) }
        thread.name = "HumanTyper.Player"
        thread.qualityOfService = .userInteractive
        thread.start()
        return thread
    }

    // MARK: run
    public func run() -> PlayerOutcome {
        defer { releaseAll() }   // every exit path lets go of every key, Shift included
        return play()
    }

    private func flags() -> (stop: Bool, paused: Bool) { controls.withLock { ($0.stop, $0.paused) } }

    private func play() -> PlayerOutcome {
        let start = clock.now()
        var offset = 0.0
        for ev in events {
            var target = start + offset + ev.t
            while true {
                var f = flags()
                if f.stop { return .stopped }
                if let reason = backend.abortReason() { return .aborted(reason) }
                if f.paused {
                    let t0 = clock.now()
                    releaseAll()
                    while f.paused {
                        if f.stop { return .stopped }
                        if let reason = backend.abortReason() { return .aborted(reason) }
                        clock.sleep(Self.slice)
                        f = flags()
                    }
                    let gap = clock.now() - t0
                    offset += gap; target += gap
                    if wantShift, !physShift { backend.shiftDown(); physShift = true }
                    if wantCommand, !physCommand { backend.commandDown(); physCommand = true }
                    continue
                }
                let now = clock.now()
                if now >= target { break }
                clock.sleep(min(Self.slice, target - now))
            }
            if ev.kind == .commandDown, !backend.shortcutsReady() {
                // Hold here until the target app is in front, then carry on; later events shift by the wait, as after a pause.
                let t0 = clock.now()
                onWaiting?(true)
                defer { onWaiting?(false) }
                while !backend.shortcutsReady() {
                    if flags().stop { return .stopped }
                    if let reason = backend.abortReason() { return .aborted(reason) }
                    clock.sleep(Self.slice)
                }
                offset += clock.now() - t0
            }
            dispatch(ev)
        }
        return .done
    }

    private var done = 0

    private func dispatch(_ ev: Event) {
        switch ev.kind {
        case .shiftDown:
            wantShift = true
            if !physShift { backend.shiftDown(); physShift = true }
        case .down:
            held[ev.idx] = ev
            backend.keyDown(ev, shift: physShift, command: physCommand)
            done += 1
            onProgress?(done, total, ev.t)
        case .up:
            if held.removeValue(forKey: ev.idx) != nil { backend.keyUp(ev, shift: physShift, command: physCommand) }
        case .shiftUp:
            wantShift = false
            if physShift { backend.shiftUp(); physShift = false }
        case .commandDown:
            wantCommand = true
            if !physCommand { backend.commandDown(); physCommand = true }
        case .commandUp:
            wantCommand = false
            if physCommand { backend.commandUp(); physCommand = false }
        }
    }

    private func releaseAll() {
        for idx in held.keys.sorted(by: >) {
            if let ev = held.removeValue(forKey: idx) { backend.keyUp(ev, shift: physShift, command: physCommand) }
        }
        // wantShift / wantCommand stay set so a resume can press them again
        if physCommand { backend.commandUp(); physCommand = false }
        if physShift { backend.shiftUp(); physShift = false }
    }
}
