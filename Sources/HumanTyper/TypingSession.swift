import AppKit
import HumanTyperEngine
import Observation
import Synchronization
import SwiftUI
import UserNotifications

struct DisplayLine: Identifiable, Equatable {
    let id: Int
    let text: String
    let start: Int      // offset in characters from the start of the text
    var length: Int { text.count }
}

private struct PreparedRun: Sendable {
    let plan: Plan
    let events: [Event]
    let committed: [Int]     // text already typed that will never be erased, by number of strokes sent
    let duration: Double
}

private final class ProgressBox: Sendable {
    private let state = Mutex((done: 0, t: 0.0))
    func set(done: Int, t: Double) { state.withLock { $0 = (done, t) } }
    func get() -> (done: Int, t: Double) { state.withLock { $0 } }
}

@MainActor @Observable
final class TypingSession {
    enum Phase: Equatable {
        case idle, countdown(Int), waitingForFocus, typing, paused(auto: Bool), finished, stopped(String)
    }

    struct Estimate: Equatable { var duration: Double; var typos: Int; var effectiveWPM: Double }

    // MARK: inputs
    var text = ""
    var profile = AppDefaults.loadProfile()

    // MARK: state shown by the UI
    private(set) var phase: Phase = .idle
    private(set) var estimate: Estimate?
    private(set) var characterCount = 0
    private(set) var wordCount = 0
    private(set) var displayLines: [DisplayLine] = []
    private(set) var typedLength = 0
    private(set) var keysDone = 0
    private(set) var keysTotal = 0
    private(set) var secondsRemaining = 0.0
    private(set) var liveWPM = 0.0
    private(set) var resultMessage = ""
    private(set) var targetName: String?
    var showPermissionSheet = false
    var accessGranted = false

    // MARK: private
    @ObservationIgnored private var seed = UInt64.random(in: 1..<(1 << 31))
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var estimateTask: Task<Void, Never>?
    @ObservationIgnored private var focusTask: Task<Void, Never>?
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var dismissTask: Task<Void, Never>?
    @ObservationIgnored private var player: Player?
    @ObservationIgnored private var progress = ProgressBox()
    @ObservationIgnored private var prepared: PreparedRun?
    @ObservationIgnored private var startedAt = Date()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var lockedToTarget = false   // events go to one app, whatever is in front

    init() {
        AppDefaults.register()
        profile = AppDefaults.loadProfile()
        let nc = NotificationCenter.default
        observers = [
            nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.appBecameActive() }
            },
            nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.appResignedActive() }
            },
        ]
        if DemoMode.isActive { DemoMode.apply(to: self) } else if !Permissions.accessibilityTrusted {
            showPermissionSheet = true
        }
    }

    // MARK: derived
    var isRunActive: Bool {
        switch phase {
        case .countdown, .waitingForFocus, .typing, .paused: true
        default: false
        }
    }
    var isTyping: Bool { phase == .typing }
    var isPaused: Bool { if case .paused = phase { true } else { false } }
    var canPause: Bool { isTyping || isPaused }
    var showsCapsule: Bool {
        switch phase {
        case .typing, .paused, .finished, .stopped: true
        default: false
        }
    }
    var canStart: Bool { !isRunActive && !text.allSatisfy(\.isWhitespace) }
    var progressFraction: Double { keysTotal > 0 ? Double(keysDone) / Double(keysTotal) : 0 }
    var currentLineID: Int {
        displayLines.last(where: { $0.start <= typedLength })?.id ?? 0
    }

    // MARK: editing
    func textChanged() {
        characterCount = text.count
        wordCount = text.split(whereSeparator: \.isWhitespace).count
        refreshEstimate()
    }

    func profileChanged() {
        AppDefaults.saveProfile(profile)
        refreshEstimate()
    }

    func applyPreset(_ preset: Preset) { profile.apply(preset) }

    func load(fileAt url: URL) {
        let loaded: String?
        if url.pathExtension.lowercased() == "rtf",
           let a = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) {
            loaded = a.string
        } else {
            loaded = try? String(contentsOf: url, encoding: .utf8)
        }
        if let loaded { text = loaded }
    }

    func refreshEstimate() {
        estimateTask?.cancel()
        let text = text, profile = profile, seed = seed
        guard !text.allSatisfy(\.isWhitespace) else { estimate = nil; return }
        estimateTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            if Task.isCancelled { return }
            let summary = await Task.detached(priority: .userInitiated) {
                Stats.summarize(Planner.plan(text, profile: profile, seed: seed))
            }.value
            if Task.isCancelled { return }
            self?.estimate = Estimate(duration: summary.totalTime, typos: summary.typos, effectiveWPM: summary.effectiveWPM)
        }
    }

    // MARK: run flow
    func start() {
        guard canStart else { return }
        guard Permissions.accessibilityTrusted else { showPermissionSheet = true; return }
        dismissTask?.cancel()
        let text = text, profile = profile, seed = seed
        let delay = max(1, UserDefaults.standard.integer(forKey: AppDefaults.startDelay))
        displayLines = Self.lines(from: String(Planner.prepareText(text, profile)))
        typedLength = 0; keysDone = 0; keysTotal = 0; liveWPM = 0
        requestNotificationAccessOnce()
        runTask = Task { [weak self] in
            async let built = Task.detached(priority: .userInitiated) { () -> PreparedRun in
                let plan = Planner.plan(text, profile: profile, seed: seed)
                let events = Timeline.build(plan, profile)
                var committed = plan.outputLengths
                for i in stride(from: committed.count - 2, through: 0, by: -1) { committed[i] = min(committed[i], committed[i + 1]) }
                return PreparedRun(plan: plan, events: events, committed: committed, duration: events.last?.t ?? 0)
            }.value
            for n in stride(from: delay, through: 1, by: -1) {
                guard let self else { return }
                self.phase = .countdown(n)
                AccessibilityNotification.Announcement("\(n)").post()
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            let run = await built
            guard let self, !Task.isCancelled else { return }
            self.prepared = run
            self.displayLines = Self.lines(from: run.plan.textString)
            self.keysTotal = run.events.reduce(0) { $0 + ($1.kind == .down ? 1 : 0) }
            self.secondsRemaining = run.duration
            if NSApp.isActive { self.phase = .waitingForFocus } else { self.beginTyping() }
        }
    }

    private func beginTyping() {
        guard let run = prepared else { return }
        focusTask?.cancel()
        let box = ProgressBox()
        progress = box
        // Whatever app is in front now is the one the user clicked into. Optionally keep typing there if they switch away.
        let defaults = UserDefaults.standard
        let front = NSWorkspace.shared.frontmostApplication
        let other = front.flatMap { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier ? $0 : nil }
        targetName = other?.localizedName
        lockedToTarget = defaults.bool(forKey: AppDefaults.keepTyping) && other != nil
        let backend: any KeyboardBackend = DemoMode.isActive ? SilentKeyboard()
            : QuartzKeyboard(targetPID: lockedToTarget ? other?.processIdentifier : nil,
                             stopWithEsc: defaults.bool(forKey: AppDefaults.stopWithEsc))
        let player = Player(events: run.events, backend: backend, onProgress: { done, _, t in box.set(done: done, t: t) })
        self.player = player
        startedAt = Date()
        phase = .typing
        player.start { [weak self] outcome in
            Task { @MainActor in self?.finish(outcome) }
        }
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                self?.syncProgress()
            }
        }
    }

    private func syncProgress() {
        guard let run = prepared else { return }
        let (done, t) = progress.get()
        keysDone = done
        typedLength = min(run.committed[min(done, run.committed.count - 1)], run.plan.text.count)
        secondsRemaining = max(0, run.duration - t)
        liveWPM = t > 1 ? (Double(typedLength) / 5) / (t / 60) : 0
    }

    private func finish(_ outcome: PlayerOutcome) {
        tickTask?.cancel(); focusTask?.cancel()
        player = nil
        lockedToTarget = false; targetName = nil
        let elapsed = Date().timeIntervalSince(startedAt)
        switch outcome {
        case .done:
            if let run = prepared { typedLength = run.plan.text.count; keysDone = keysTotal; secondsRemaining = 0 }
            let words = prepared.map { $0.plan.textString.split(whereSeparator: \.isWhitespace).count } ?? wordCount
            resultMessage = "Done · \(words.formatted()) words in \(Stats.clock(elapsed))"
            phase = .finished
        case .stopped:
            resultMessage = "Stopped"
            phase = .stopped("Stopped")
        case .aborted(let reason):
            resultMessage = "Stopped · \(reason)"
            phase = .stopped(reason)
        }
        notifyFinished()
        seed = UInt64.random(in: 1..<(1 << 31))
        refreshEstimate()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(outcome == .done ? 3 : 5))
            guard !Task.isCancelled, let self else { return }
            withAnimation(.smooth) { self.phase = .idle }
        }
    }

    func stop() {
        switch phase {
        case .countdown, .waitingForFocus:
            runTask?.cancel(); focusTask?.cancel()
            phase = .idle
        case .typing, .paused:
            player?.stop()
        default: break
        }
    }

    func togglePause() {
        switch phase {
        case .typing:
            player?.pause()
            phase = .paused(auto: false)
        case .paused:
            if NSApp.isActive && !lockedToTarget {   // never type into our own window: wait until the user clicks away
                player?.pause(auto: true)
                phase = .paused(auto: true)
            } else {
                player?.resume()
                phase = .typing
            }
        default: break
        }
    }

    // MARK: focus guard
    private func appBecameActive() {
        guard !DemoMode.isActive, !lockedToTarget else { return }
        focusTask?.cancel()
        if phase == .typing {
            player?.pause(auto: true)
            phase = .paused(auto: true)
        }
    }

    private func appResignedActive() {
        guard !DemoMode.isActive else { return }
        switch phase {
        case .waitingForFocus:
            focusTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled, let self, !NSApp.isActive, self.phase == .waitingForFocus else { return }
                self.beginTyping()
            }
        case .paused(auto: true):
            focusTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled, let self, !NSApp.isActive, self.phase == .paused(auto: true) else { return }
                self.player?.resume()
                self.phase = .typing
            }
        default: break
        }
    }

    // MARK: finish feedback
    private func requestNotificationAccessOnce() {
        guard Bundle.main.bundleIdentifier != nil, UserDefaults.standard.bool(forKey: AppDefaults.notify) else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func notifyFinished() {
        let defaults = UserDefaults.standard
        guard !NSApp.isActive else { return }
        if defaults.bool(forKey: AppDefaults.playSound) { NSSound(named: "Glass")?.play() }
        guard defaults.bool(forKey: AppDefaults.notify), Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = "Human Typer"
        content.body = resultMessage
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    // MARK: demo support
    func setDemo(phase: Phase, keysDone: Int = 0, keysTotal: Int = 0, typed: Int = 0, remaining: Double = 0,
                 wpm: Double = 0, message: String = "") {
        self.phase = phase; self.keysDone = keysDone; self.keysTotal = keysTotal; typedLength = typed
        secondsRemaining = remaining; liveWPM = wpm; resultMessage = message
        displayLines = Self.lines(from: text)
    }

    static func lines(from text: String) -> [DisplayLine] {
        var out: [DisplayLine] = []
        var start = 0
        for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            out.append(DisplayLine(id: i, text: String(line), start: start))
            start += line.count + 1
        }
        return out
    }
}
