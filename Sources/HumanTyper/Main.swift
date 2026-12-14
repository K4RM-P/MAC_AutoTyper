import AppKit
import ApplicationServices
import Foundation
import HumanTyperEngine

@main
enum Launcher {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--stats") { StatsCommand.run(args); return }
        if args.contains("--type-into") { TypeIntoCommand.run(args); return }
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

/// `HumanTyper --type-into "App Name" file [--seed n] [--delay s]` types a file into one running app without a window.
/// This posts real keystrokes, but only to that app's process, whatever is in front.
enum TypeIntoCommand {
    static func run(_ args: [String]) {
        guard let i = args.firstIndex(of: "--type-into"), i + 2 < args.count else {
            print("usage: HumanTyper --type-into \"App Name\" file [--seed n] [--delay s]"); return
        }
        let name = args[i + 1], path = args[i + 2]
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { print("cannot read \(path)"); return }
        guard AXIsProcessTrusted() else { print("Accessibility access is missing for this process."); return }
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == name }) else {
            print("\(name) is not running."); return
        }
        func number(_ flag: String) -> Double? { args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil } }
        let profile = Profile()
        let plan = Planner.plan(text, profile: profile, seed: UInt64(number("--seed") ?? 1))
        print(Stats.report(text: text, profile: profile, seed: plan.seed, withRealism: false))
        Thread.sleep(forTimeInterval: number("--delay") ?? 2)
        let player = Player(events: Timeline.build(plan, profile), backend: QuartzKeyboard(targetPID: app.processIdentifier))
        print("result: \(player.run())")
    }
}
