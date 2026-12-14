import Foundation
import HumanTyperEngine

@main
enum Launcher {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--stats") { StatsCommand.run(args); return }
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
