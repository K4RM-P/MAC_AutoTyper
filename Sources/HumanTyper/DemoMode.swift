import AppKit
import SwiftUI
import HumanTyperEngine

/// Launch-argument driven states for design review: `--demo <state>` and `--appearance light|dark`.
/// Demo runs use a silent backend and never post a key event.
enum DemoMode {
    private static func value(after flag: String) -> String? {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: flag), i + 1 < a.count else { return nil }
        return a[i + 1]
    }

    static var state: String? { value(after: "--demo") }
    /// Demo runs log what they do to stderr so a script can check it.
    static func log(_ message: String) { if isActive { FileHandle.standardError.write(Data((message + "\n").utf8)) } }
    static var isActive: Bool { state != nil }
    static var colorScheme: ColorScheme? {
        switch value(after: "--appearance") { case "dark": .dark; case "light": .light; default: nil }
    }

    static let sample = """
    The quick brown fox jumps over the lazy dog, and then it wanders down to the river. When the morning light finally reaches the valley, the old farmer, Mr. Thompson, opens the barn door and counts the sheep twice.

    Typing well is mostly a matter of rhythm. The fingers learn common pairs of letters until whole words flow out as a single motion, and the mind is free to think about what the words mean.

    Weather, of course, changes everything. On Tuesday the sky turned slate grey, the wind picked up, and by noon a steady rain was drumming on the tin roof. Nobody minded; the garden needed it.
    """

    /// Pasted-style content: a numbered list, bold words and a bulleted list.
    @MainActor static var richSample: NSAttributedString {
        let html = """
        <p>Packing list for the weekend</p>
        <ol><li>Passport and <b>tickets</b></li><li>Phone charger</li><li><b>Umbrella</b></li></ol>
        <p>Things to <b>remember</b>:</p>
        <ul><li>Water the plants</li><li>Lock the back door</li></ul>
        <p>That is everything.</p>
        """
        let a = (try? NSAttributedString(data: Data(html.utf8), options: [.documentType: NSAttributedString.DocumentType.html,
                                                                          .characterEncoding: String.Encoding.utf8.rawValue],
                                         documentAttributes: nil)) ?? NSAttributedString(string: sample)
        return RichPaste.sanitize(a)
    }

    @MainActor static func apply(to s: TypingSession) {
        guard let state else { return }
        s.profile = Profile()
        if state == "rich" { s.setAttributed(richSample) }
        else if state != "empty" { s.setPlainText(sample) }
        let chars = sample.count
        switch state {
        case "countdown": s.setDemo(phase: .countdown(3))
        case "waiting": s.setDemo(phase: .waitingForFocus)
        case "typing": s.setDemo(phase: .typing, keysDone: 410, keysTotal: 1020, typed: chars * 4 / 10, remaining: 131, wpm: 54)
        case "paused": s.setDemo(phase: .paused(auto: false), keysDone: 410, keysTotal: 1020, typed: chars * 4 / 10, remaining: 131, wpm: 54)
        case "finished": s.setDemo(phase: .finished, keysDone: 1020, keysTotal: 1020, typed: chars, message: "Done · 212 words in 9:41")
        case "stopped": s.setDemo(phase: .stopped("Esc pressed"), keysDone: 410, keysTotal: 1020, typed: chars * 4 / 10, message: "Stopped · Esc pressed")
        case "permission": s.showPermissionSheet = true
        case "advanced": UserDefaults.standard.set(true, forKey: AppDefaults.advancedExpanded)
        default: break
        }
    }
}
