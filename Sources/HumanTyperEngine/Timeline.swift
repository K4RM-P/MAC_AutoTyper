import Foundation

public enum EventKind: Int, Sendable {
    case shiftDown = 0, down = 1, up = 2, shiftUp = 3, commandDown = 4, commandUp = 5

    /// Order at equal timestamps: modifiers down, key down, key up, modifiers up.
    var rank: Int {
        switch self { case .shiftDown, .commandDown: 0; case .down: 1; case .up: 2; case .shiftUp, .commandUp: 3 }
    }
}

public struct Event: Sendable {
    public var t: Double
    public var kind: EventKind
    public var idx: Int            // stroke index (-1 for Shift events)
    public var key: StrokeKey?
    public var code: UInt16
    public var uni: String?
    public var tag: StrokeTag?
}

public enum Timeline {
    // Rollover and Shift timing (PRD).
    static let minHold = 0.012
    static let releaseBeforeRepress = 0.008
    static let noRolloverGap = 0.006
    static let shiftLead = (0.030, 0.090)
    static let shiftAfterPrevPress = 0.004
    static let shiftLag = (0.010, 0.060)
    static let shiftBeforeUnshifted = 0.004
    static let groupReleaseMargin = 0.008
    static let startLead = 0.09
    static let commandLead = (0.030, 0.080)   // ⌘ goes down this long before its letter
    static let commandLag = (0.010, 0.050)    // ⌘ comes up this long after the letter is released

    public static func build(_ plan: Plan, _ profile: Profile) -> [Event] {
        build(plan.strokes, profile, rng: plan.rng)
    }

    public static func build(_ strokes: [Stroke], _ profile: Profile, rng seed: SeededGenerator = SeededGenerator(seed: 0)) -> [Event] {
        var rng = seed
        let n = strokes.count
        guard n > 0 else { return [] }
        let nl = profile.newlineShift
        let specs = strokes.map { keySpec($0.key, newlineShift: nl) }
        var press = [Double](repeating: 0, count: n)
        var t = startLead
        for (i, s) in strokes.enumerated() { t += s.flight; press[i] = t }

        var nextSame = [Double?](repeating: nil, count: n)
        var seen: [PhysKey: Int] = [:]
        for i in stride(from: n - 1, through: 0, by: -1) {
            nextSame[i] = seen[specs[i].phys].map { press[$0] }
            seen[specs[i].phys] = i
        }
        var release = (0..<n).map { press[$0] + strokes[$0].dwell }
        for i in 0..<n {
            var r = release[i]
            if !profile.rollover, i + 1 < n { r = min(r, press[i + 1] - noRolloverGap) }
            if let ns = nextSame[i] { r = min(r, ns - releaseBeforeRepress) }
            release[i] = max(r, press[i] + minHold)
        }

        var events: [Event] = []
        events.reserveCapacity(n * 2 + 16)
        // One left-to-right pass: Shift groups and ⌘ shortcuts each look at their neighbour's timing, so Shift and ⌘
        // are never down together and a shortcut's letter never overlaps another key. Plain text has no shortcuts,
        // so its random draws and results are exactly what they always were.
        var shiftUpAfter: [Int: Double] = [:]     // last stroke index of a Shift group -> when Shift comes up
        var commandUpAfter: [Int: Double] = [:]   // shortcut stroke index -> when ⌘ comes up
        var i = 0
        while i < n {
            if specs[i].command {
                if i + 1 < n { release[i] = max(min(release[i], press[i + 1] - 0.012), press[i] + minHold) }
                var cd = press[i] - rng.uniform(commandLead.0, commandLead.1)
                if i > 0 {
                    cd = max(cd, press[i - 1] + 0.004)
                    if let su = shiftUpAfter[i - 1] { cd = max(cd, su + 0.004) }
                }
                cd = min(cd, press[i])
                var cu = max(release[i] + rng.uniform(commandLag.0, commandLag.1), release[i] + 0.004)
                if i + 1 < n { cu = min(cu, press[i + 1] - 0.004) }
                if i > 0, release[i - 1] > cd - 0.004 {
                    release[i - 1] = max(min(release[i - 1], cd - 0.004), press[i - 1] + minHold)
                }
                events.append(Event(t: cd, kind: .commandDown, idx: -1, key: nil, code: Keyboard.commandCode, uni: nil, tag: nil))
                events.append(Event(t: cu, kind: .commandUp, idx: -1, key: nil, code: Keyboard.commandCode, uni: nil, tag: nil))
                commandUpAfter[i] = cu
                i += 1
                continue
            }
            if !specs[i].shift { i += 1; continue }
            var j = i
            while j + 1 < n, specs[j + 1].shift { j += 1 }
            let nxt: Double? = j + 1 < n ? press[j + 1] : nil
            if let nxt {   // keep every shifted key up before the next unshifted press
                for q in i...j { release[q] = max(min(release[q], nxt - groupReleaseMargin), press[q] + minHold) }
            }
            let lastRel = release[i...j].max()!
            var sd = press[i] - rng.uniform(shiftLead.0, shiftLead.1)
            if i > 0 { sd = max(sd, press[i - 1] + shiftAfterPrevPress) }
            if i > 0, let cu = commandUpAfter[i - 1] { sd = max(sd, cu + 0.004) }   // ⌘ is up before Shift goes down
            var su = lastRel + rng.uniform(shiftLag.0, shiftLag.1)
            if let nxt { su = min(su, nxt - shiftBeforeUnshifted) }
            events.append(Event(t: sd, kind: .shiftDown, idx: -1, key: nil, code: Keyboard.shiftCode, uni: nil, tag: nil))
            events.append(Event(t: su, kind: .shiftUp, idx: -1, key: nil, code: Keyboard.shiftCode, uni: nil, tag: nil))
            shiftUpAfter[j] = su
            i = j + 1
        }
        for (i, s) in strokes.enumerated() {
            let sp = specs[i]
            events.append(Event(t: press[i], kind: .down, idx: i, key: s.key, code: sp.code, uni: sp.uni, tag: s.tag))
            events.append(Event(t: release[i], kind: .up, idx: i, key: s.key, code: sp.code, uni: sp.uni, tag: s.tag))
        }
        events.sort { ($0.t, $0.kind.rank, $0.idx, $0.kind.rawValue) < ($1.t, $1.kind.rank, $1.idx, $1.kind.rawValue) }
        return events
    }

    /// Fraction of key presses that happen while another key is still down.
    public static func overlapFraction(_ events: [Event]) -> Double {
        var held = 0, over = 0, downs = 0
        for e in events {
            if e.kind == .down { downs += 1; if held > 0 { over += 1 }; held += 1 }
            else if e.kind == .up { held -= 1 }
        }
        return downs > 0 ? Double(over) / Double(downs) : 0
    }
}
