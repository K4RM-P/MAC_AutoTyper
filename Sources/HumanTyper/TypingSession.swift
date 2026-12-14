import AppKit
import HumanTyperEngine
import Observation
import Synchronization
import SwiftUI
import UserNotifications

struct DisplayLine: Identifiable, Equatable {
    let id: Int
    let text: String
    let start: Int          // offset in characters from the start of the text
    var bold: [Range<Int>] = []   // bold runs, relative to the start of this line
    var marker: String?     // list marker shown in front of the line (display only)
    var length: Int { text.count }
}

private struct PreparedRun: Sendable {
    let plan: Plan
    let events: [Event]
    let committed: [Int]     // text already typed that will never be erased, by number of strokes sent
    let duration: Double
}

/// The frontmost app's process id, readable from the player thread.
private final class FrontmostBox: Sendable {
    private let pid = Mutex<pid_t>(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0)
    func set(_ p: pid_t) { pid.withLock { $0 = p } }
    func get() -> pid_t { pid.withLock { $0 } }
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
    var profile = AppDefaults.loadProfile()
    private(set) var attributed = NSAttributedString()     // what the editor holds, formatting included
    private(set) var document = RichDocument("")           // the same, as the engine sees it
    private(set) var hasText = false
    private(set) var editRevision = 0                      // bumped when the text is replaced from outside the editor
    var text: String { document.string }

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
    private(set) var waitingForTarget = false    // a shortcut (bold) is waiting for the target app to be in front
    var showPermissionSheet = false
    var accessGranted = false

    // MARK: private
    @ObservationIgnored private var seed = UInt64.random(in: 1..<(1 << 31))
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var estimateTask: Task<Void, Never>?
    @ObservationIgnored private var rebuildTask: Task<Void, Never>?
    @ObservationIgnored private var focusTask: Task<Void, Never>?
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var dismissTask: Task<Void, Never>?
    @ObservationIgnored private var player: Player?
    @ObservationIgnored private var progress = ProgressBox()
    @ObservationIgnored private var prepared: PreparedRun?
    @ObservationIgnored private var startedAt = Date()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private let front = FrontmostBox()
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
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                MainActor.assumeIsolated { if let pid { self?.front.set(pid) } }
            },
            // Formatting settings change what a run will type, so the estimate must follow them.
            nc.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshEstimate() }
            },
        ]
        if DemoMode.isActive { DemoMode.apply(to: self) } else if !Permissions.accessibilityTrusted {
            showPermissionSheet = true
        }
        Hotkeys.shared.handler = { [weak self] key in MainActor.assumeIsolated { self?.hotkey(key) ?? false } }
        Hotkeys.shared.installIfPossible()
    }

    // MARK: hotkeys
    /// Esc pauses a running run or cancels the countdown. ⌘Esc starts a run, or resumes a paused one. Anything else is left
    /// alone, so Esc keeps working normally in other apps. Returns true if the key was used (and is swallowed).
    private func hotkey(_ key: Hotkeys.Key) -> Bool {
        guard UserDefaults.standard.bool(forKey: AppDefaults.stopWithEsc) else { return false }
        DemoMode.log("hotkey \(key) in \(phase)")
        switch (key, phase) {
        case (.escape, .countdown), (.escape, .waitingForFocus): stop(); return true
        case (.escape, .typing): togglePause(); return true
        case (.commandEscape, .idle), (.commandEscape, .finished), (.commandEscape, .stopped):
            guard canStart else { return false }
            start(); return true
        case (.commandEscape, .paused): togglePause(); return true
        default: return false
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
    var canStart: Bool { !isRunActive && hasText }
    var isEmpty: Bool { attributed.length == 0 }
    var formatOptions: FormatOptions {
        let d = UserDefaults.standard
        return FormatOptions(listMode: ListMode(rawValue: d.string(forKey: AppDefaults.listMode) ?? "") ?? .appContinues,
                             bold: d.bool(forKey: AppDefaults.formatBold))
    }
    var progressFraction: Double { keysTotal > 0 ? Double(keysDone) / Double(keysTotal) : 0 }
    var currentLineID: Int {
        displayLines.last(where: { $0.start <= typedLength })?.id ?? 0
    }

    // MARK: editing
    /// The user edited or pasted in the editor.
    func editorChanged(_ a: NSAttributedString) {
        attributed = a
        hasText = a.string.contains { !$0.isWhitespace }
        rebuildTask?.cancel()
        rebuildTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            if !Task.isCancelled { self?.rebuildDocument() }
        }
    }

    /// Replaces the text from outside the editor (file drop, demo).
    func setAttributed(_ a: NSAttributedString) {
        attributed = a
        editRevision += 1
        hasText = a.string.contains { !$0.isWhitespace }
        rebuildDocument()
    }

    func setPlainText(_ string: String) { setAttributed(RichPaste.plain(string)) }

    func rebuildDocument() {
        rebuildTask?.cancel()
        document = RichImport.document(from: attributed)
        characterCount = document.text.count
        wordCount = document.string.split(whereSeparator: \.isWhitespace).count
        refreshEstimate()
    }

    func profileChanged() {
        AppDefaults.saveProfile(profile)
        refreshEstimate()
    }

    func applyPreset(_ preset: Preset) { profile.apply(preset) }

    func load(fileAt url: URL) {
        switch url.pathExtension.lowercased() {
        case "rtf", "html", "htm":
            if let a = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) { setAttributed(RichPaste.sanitize(a)) }
        default:
            if let s = try? String(contentsOf: url, encoding: .utf8) { setPlainText(s) }
        }
    }

    func refreshEstimate() {
        estimateTask?.cancel()
        let document = document, profile = profile, seed = seed, options = formatOptions
        guard hasText else { estimate = nil; return }
        estimateTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            if Task.isCancelled { return }
            let summary = await Task.detached(priority: .userInitiated) {
                Stats.summarize(Planner.plan(document, profile: profile, options: options, seed: seed))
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
        rebuildDocument()   // pick up any edit still waiting on its debounce
        let document = document, profile = profile, seed = seed, options = formatOptions
        let delay = max(1, UserDefaults.standard.integer(forKey: AppDefaults.startDelay))
        displayLines = Self.lines(from: profile.stripIndent ? document.strippingIndent() : document)
        typedLength = 0; keysDone = 0; keysTotal = 0; liveWPM = 0
        requestNotificationAccessOnce()
        runTask = Task { [weak self] in
            async let built = Task.detached(priority: .userInitiated) { () -> PreparedRun in
                let plan = Planner.plan(document, profile: profile, options: options, seed: seed)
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
            self.displayLines = Self.lines(from: run.plan.document)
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
        let frontApp = NSWorkspace.shared.frontmostApplication
        let other = frontApp.flatMap { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier ? $0 : nil }
        targetName = other?.localizedName
        lockedToTarget = defaults.bool(forKey: AppDefaults.keepTyping) && other != nil
        let targetPID = lockedToTarget ? other?.processIdentifier : nil
        let frontBox = front
        let backend: any KeyboardBackend = DemoMode.isActive ? SilentKeyboard()
            : QuartzKeyboard(targetPID: targetPID,
                             // Esc is handled by the global hotkey; the old immediate Esc stop is only the fallback without it.
                             stopWithEsc: defaults.bool(forKey: AppDefaults.stopWithEsc) && !Hotkeys.shared.isInstalled,
                             targetIsFrontmost: { frontBox.get() == targetPID })
        let player = Player(events: run.events, backend: backend,
                            onProgress: { done, _, t in box.set(done: done, t: t) },
                            onWaiting: { [weak self] waiting in Task { @MainActor in self?.waitingForTarget = waiting } })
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
        typedLength = min(run.plan.sourceCount(forOutputLength: run.committed[min(done, run.committed.count - 1)]), run.plan.text.count)
        secondsRemaining = max(0, run.duration - t)
        liveWPM = t > 1 ? (Double(typedLength) / 5) / (t / 60) : 0
    }

    private func finish(_ outcome: PlayerOutcome) {
        tickTask?.cancel(); focusTask?.cancel()
        player = nil
        lockedToTarget = false; targetName = nil; waitingForTarget = false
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
        Hotkeys.shared.installIfPossible()   // Accessibility may have been granted while the app was running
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
        displayLines = Self.lines(from: document)
    }

    /// Lines for the run view, with bold runs and list markers (display only).
    static func lines(from doc: RichDocument) -> [DisplayLine] {
        let markers = Dictionary(doc.items.map { ($0.lineStart, $0.kind == .bullet ? "•" : "\($0.number).") },
                                 uniquingKeysWith: { first, _ in first })
        let bold = doc.normalizedBoldForDisplay()
        var out: [DisplayLine] = []
        var start = 0
        for (i, line) in doc.string.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let end = start + line.count
            let runs = bold.compactMap { r -> Range<Int>? in
                let lo = max(r.lowerBound, start), hi = min(r.upperBound, end)
                return lo < hi ? (lo - start)..<(hi - start) : nil
            }
            out.append(DisplayLine(id: i, text: String(line), start: start, bold: runs, marker: markers[start]))
            start = end + 1
        }
        return out
    }
}
