import AppKit
import ApplicationServices
import Foundation
import HumanTyperEngine

@main
enum Launcher {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--stats") { StatsCommand.run(args); return }
        if args.contains("--parse-rich") { MainActor.assumeIsolated { ParseRichCommand.run(args) }; return }
        if args.contains("--type-into") { MainActor.assumeIsolated { TypeIntoCommand.run(args) }; return }
        HumanTyperApp.main()
    }
}

/// `HumanTyper --stats [file] [--seed n] [--no-realism]` prints plan statistics and the realism checks. No UI, no keystrokes.
enum StatsCommand {
    static func run(_ args: [String]) {
        var text = "The quick brown fox jumps over the lazy dog, and then it wanders down to the river. "
        if let i = args.firstIndex(of: "--stats"), i + 1 < args.count, !args[i + 1].hasPrefix("--"),
           let s = try? String(contentsOfFile: args[i + 1], encoding: .utf8) { text = s }
        let seed = args.firstIndex(of: "--seed").flatMap { $0 + 1 < args.count ? UInt64(args[$0 + 1]) : nil } ?? 1
        print(Stats.report(text: text, profile: Profile(), seed: seed, withRealism: !args.contains("--no-realism")))
    }
}

/// Loads a .html, .htm or .rtf file as a rich document; any other file is plain text.
@MainActor enum RichFile {
    static func document(at path: String) -> RichDocument? {
        let url = URL(fileURLWithPath: path)
        switch url.pathExtension.lowercased() {
        case "html", "htm", "rtf":
            guard let a = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) else { return nil }
            return RichImport.document(from: RichPaste.sanitize(a))
        default:
            return (try? String(contentsOf: url, encoding: .utf8)).map { RichImport.document(from: RichPaste.plain($0)) }
        }
    }
}

/// `HumanTyper --parse-rich file.html|rtf` shows how a pasted document is understood: **bold** runs and list markers.
/// No UI, no keystrokes.
@MainActor enum ParseRichCommand {
    static func run(_ args: [String]) {
        guard let i = args.firstIndex(of: "--parse-rich"), i + 1 < args.count, var doc = RichFile.document(at: args[i + 1]) else {
            print("usage: HumanTyper --parse-rich file.html|rtf [--via-textview] [--events]"); return
        }
        if args.contains("--via-textview"),
           let a = try? NSAttributedString(url: URL(fileURLWithPath: args[i + 1]), options: [:], documentAttributes: nil) {
            // What the editor would hold after a paste, parsed again.
            let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
            tv.isRichText = true
            tv.textStorage?.setAttributedString(RichPaste.sanitize(a))
            doc = RichImport.document(from: tv.attributedString())
            if args.contains("--raw") {
                let ns = tv.attributedString()
                (ns.string as NSString).enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byParagraphs) { sub, r, _, _ in
                    let st = ns.attribute(.paragraphStyle, at: r.location, effectiveRange: nil) as? NSParagraphStyle
                    print("raw \(r.location): \(sub?.debugDescription ?? "") lists=\(st?.textLists.count ?? 0) head=\(st?.headIndent ?? 0)")
                }
            }
        }
        let marks = Dictionary(doc.items.map { ($0.lineStart, $0) }, uniquingKeysWith: { a, _ in a })
        let bold = doc.normalizedBoldForDisplay()
        var out = "", lineStart = 0
        for (n, line) in doc.string.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            var text = ""
            for (k, ch) in line.enumerated() {
                let at = lineStart + k
                if bold.contains(where: { $0.lowerBound == at }) { text += "**" }
                text.append(ch)
                if bold.contains(where: { $0.upperBound == at + 1 }) { text += "**" }
            }
            var tag = "   "
            if let it = marks[lineStart] {
                tag = (it.kind == .bullet ? "•" : "\(it.number).").padding(toLength: 3, withPad: " ", startingAt: 0)
                if it.startsList { tag = tag.trimmingCharacters(in: .whitespaces) + "<" }
                if it.endsList { tag += ">" }
            }
            out += "\(n + 1): [\(tag)] \(text)\n"
            lineStart += line.count + 1
        }
        print(out, terminator: "")
        if args.contains("--events") {   // the exact key events a run would send, for debugging
            var o = Profile(); o.typos = 0
            let plan = Planner.plan(doc, profile: o, options: FormatOptions(listMode: args.contains("--every-marker") ? .typeEveryMarker : .appContinues, bold: true), seed: 4)
            for e in Timeline.build(plan, o) {
                let k: String
                switch e.key { case .some(.char(let c)): k = "'\(c == "\n" ? "\\n" : String(c))'"; case .some(.command(let c)): k = "⌘\(c)"; case .some(.backspace): k = "⌫"; case .none: k = "" }
                print(String(format: "%8.3f  %-12@ %@", e.t, "\(e.kind)" as NSString, k))
            }
        }
        print("\(doc.text.count) characters, \(bold.count) bold runs, \(doc.items.count) list items   (< starts a list, > ends it)")
    }
}

/// `HumanTyper --type-into "App Name" file [--seed n] [--delay s] [--every-marker] [--no-bold]` types a file into one running
/// app without a window. .html and .rtf files keep their bold and lists. This posts real keystrokes, but only to that app's
/// process, whatever is in front.
@MainActor enum TypeIntoCommand {
    static func run(_ args: [String]) {
        guard let i = args.firstIndex(of: "--type-into"), i + 2 < args.count else {
            print("usage: HumanTyper --type-into \"App Name\" file [--seed n] [--delay s] [--every-marker] [--no-bold]"); return
        }
        let name = args[i + 1], path = args[i + 2]
        guard let doc = RichFile.document(at: path) else { print("cannot read \(path)"); return }
        guard AXIsProcessTrusted() else { print("Accessibility access is missing for this process."); return }
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == name }) else {
            print("\(name) is not running."); return
        }
        func number(_ flag: String) -> Double? { args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil } }
        let profile = Profile()
        let options = FormatOptions(listMode: args.contains("--every-marker") ? .typeEveryMarker : .appContinues,
                                    bold: !args.contains("--no-bold"))
        let plan = Planner.plan(doc, profile: profile, options: options, seed: UInt64(number("--seed") ?? 1))
        let s = Stats.summarize(plan)
        print("characters \(s.chars), typos \(s.typos), typing WPM \(String(format: "%.1f", s.typingWPM)), ETA \(Stats.clock(s.totalTime))")
        Thread.sleep(forTimeInterval: number("--delay") ?? 2)
        let pid = app.processIdentifier
        // The window list is current even though nothing here runs the main run loop (NSWorkspace would go stale).
        let backend = QuartzKeyboard(targetPID: pid, targetIsFrontmost: { frontmostWindowOwner() == pid })
        let player = Player(events: Timeline.build(plan, profile), backend: backend)
        print("result: \(player.run())")
    }
}

/// Process id that owns the frontmost normal window.
func frontmostWindowOwner() -> pid_t? {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for w in list where (w[kCGWindowLayer as String] as? Int) == 0 {
        if let pid = w[kCGWindowOwnerPID as String] as? Int { return pid_t(pid) }
    }
    return nil
}
