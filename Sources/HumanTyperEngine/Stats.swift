import Foundation

public struct PlanSummary: Sendable {
    public var chars: Int
    public var strokes: Int
    public var typos: Int
    public var typosByKind: [TypoKind: Int]
    public var totalTime: Double
    public var typingWPM: Double
    public var effectiveWPM: Double
}

public enum Stats {
    public static func summarize(_ p: Plan) -> PlanSummary {
        var kinds: [TypoKind: Int] = [:]
        for t in p.typos { kinds[t.kind, default: 0] += 1 }
        return PlanSummary(chars: p.text.count, strokes: p.strokes.count, typos: p.typos.count, typosByKind: kinds,
                           totalTime: p.totalTime, typingWPM: p.typingWPM, effectiveWPM: p.effectiveWPM)
    }

    /// "3:12" or "1:04:09".
    public static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        let (h, m, sec) = (s / 3600, (s % 3600) / 60, s % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    public struct Check: Sendable { public let name: String; public let value: Double; public let ok: Bool; public let detail: String }

    private static func intervals(_ p: Plan) -> [(a: Stroke, b: Stroke, d: Double)] {
        zip(p.strokes, p.strokes.dropFirst()).map { ($0, $1, $1.flight - $1.pause) }
    }

    private static func mean(_ v: [Double]) -> Double { v.reduce(0, +) / Double(v.count) }

    /// The PRD realism numbers.
    public static func realism(text: String, profile: Profile, seed: UInt64 = 1) -> [Check] {
        var out: [Check] = []
        let base = Planner.plan(text, profile: profile, seed: seed)
        let iv = intervals(base).filter { $0.b.tag != .backspace }.map(\.d)
        if iv.count > 2 {
            let m = mean(iv)
            let cv = (iv.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(iv.count)).squareRoot() / m
            out.append(Check(name: "interval_cv", value: cv, ok: (0.3...0.7).contains(cv),
                             detail: "inter-key interval CV, want 0.3-0.7 (default settings)"))
        }
        var big: [Double] = [], same: [Double] = []
        for (a, b, d) in intervals(base) {
            guard let ac = a.key.character, let bc = b.key.character, ![.backspace, .error, .fix].contains(a.tag), b.tag == .type,
                  ac.isLetter, bc.isLetter else { continue }
            if Keyboard.bigrams.contains(String([ac, bc]).lowercased()) { big.append(d) }
            if let fa = Keyboard.finger(of: ac), let fb = Keyboard.finger(of: bc), fa == fb, ac.lowercased() != bc.lowercased() {
                same.append(d)
            }
        }
        if !big.isEmpty, !same.isEmpty {
            let adv = 1 - mean(big) / mean(same)
            out.append(Check(name: "bigram_speedup", value: adv, ok: adv >= 0.15,
                             detail: "common bigrams faster than same-finger pairs, want >= 15%"))
        }
        var fast = profile; fast.wpm = max(profile.wpm, 80); fast.rollover = true
        let on = Timeline.overlapFraction(Timeline.build(Planner.plan(text, profile: fast, seed: seed), fast))
        out.append(Check(name: "overlap_on", value: on, ok: (0.05...0.25).contains(on),
                         detail: "key overlap, rollover on @\(Int(fast.wpm)) WPM, want 5-25%"))
        var off = fast; off.rollover = false
        let offV = Timeline.overlapFraction(Timeline.build(Planner.plan(text, profile: off, seed: seed), off))
        out.append(Check(name: "overlap_off", value: offV, ok: offV == 0, detail: "key overlap, rollover off, want 0%"))

        var long = ""
        while long.count < 20_000 { long += text + "\n" }
        for (label, notice) in [("notice100", 100.0), ("notice0", 0.0)] {
            var pr = profile; pr.noticing = notice; pr.typos = max(profile.typos, 6)
            let ts = Planner.plan(long, profile: pr, seed: seed).typos
            guard !ts.isEmpty else { continue }
            if notice == 100 {
                let f = Double(ts.filter { $0.k <= 1 }.count) / Double(ts.count)
                out.append(Check(name: label, value: f, ok: f >= 0.60, detail: "typos caught within 1 letter @ noticing=100, want >= 60%"))
            } else {
                let f = Double(ts.filter { $0.k >= 2 }.count) / Double(ts.count)
                out.append(Check(name: label, value: f, ok: f >= 0.30, detail: "typos caught 2+ letters late @ noticing=0, want >= 30%"))
            }
        }
        return out
    }

    public static func report(text: String, profile: Profile, seed: UInt64, withRealism: Bool) -> String {
        let p = Planner.plan(text, profile: profile, seed: seed)
        let s = summarize(p)
        var lines = [
            "characters      : \(s.chars)",
            "strokes         : \(s.strokes)",
            "typos planned   : \(s.typos)  \(s.typosByKind.map { "\($0.key.rawValue)=\($0.value)" }.sorted())",
            "ETA             : \(clock(s.totalTime)) (\(String(format: "%.1f", s.totalTime)) s)",
            "typing WPM      : \(String(format: "%.1f", s.typingWPM))  (target \(Int(profile.wpm)))",
            "effective WPM   : \(String(format: "%.1f", s.effectiveWPM))  (incl. pauses)",
            "seed / scale    : \(seed) / \(String(format: "%.3f", p.scale))",
        ]
        if withRealism {
            lines += ["", "Realism checks:"]
            for c in realism(text: text, profile: profile, seed: seed) {
                lines.append("  [\(c.ok ? "PASS" : "FAIL")] \(c.name.padding(toLength: 15, withPad: " ", startingAt: 0)) "
                    + "\(String(format: "%7.3f", c.value))  \(c.detail)")
            }
        }
        return lines.joined(separator: "\n")
    }
}
