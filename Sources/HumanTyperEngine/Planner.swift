import Foundation

public enum StrokeTag: String, Sendable { case type, error, backspace, fix, pause, format }

public enum TypoKind: String, CaseIterable, Sendable { case sub, swap, ins, omit, dbl, shift }

public struct Stroke: Equatable, Sendable {
    public var key: StrokeKey
    public var flight: Double   // seconds since the previous key press (includes pause)
    public var dwell: Double    // seconds the key is held
    public var tag: StrokeTag
    public var pause: Double    // portion of flight that is a pause
    public var synthetic = false   // typed for formatting (list marker, exit Return, shortcut), not part of the source text
}

public struct Typo: Equatable, Sendable {
    public var kind: TypoKind
    public var k: Int           // correct letters typed before noticing
    public var pos: Int         // index in the prepared text
}

public struct Plan: Sendable {
    public let text: [Character]
    public let strokes: [Stroke]
    public let typos: [Typo]
    public let seed: UInt64
    public let scale: Double
    let rng: SeededGenerator    // continues into the timeline
    /// The prepared document the plan was made from, so the UI can show formatting.
    public let document: RichDocument
    /// What the keystrokes produce in a plain field (text plus any markers and exit Returns).
    public let expectedOutput: [Character]
    let sourcePrefix: [Int]

    public var textString: String { String(text) }
    public var totalTime: Double { strokes.reduce(0) { $0 + $1.flight } }
    public var pauseTime: Double { strokes.reduce(0) { $0 + $1.pause } }
    public var typingTime: Double { totalTime - pauseTime }
    public var typingWPM: Double { wpm(over: typingTime) }
    public var effectiveWPM: Double { wpm(over: totalTime) }
    private func wpm(over t: Double) -> Double { t > 0 ? (Double(text.count) / 5) / (t / 60) : 0 }

    /// How many source characters are among the first `outputLength` typed characters.
    public func sourceCount(forOutputLength outputLength: Int) -> Int {
        sourcePrefix[min(max(outputLength, 0), sourcePrefix.count - 1)]
    }

    /// Output length after each stroke (index 0 = before any stroke).
    public var outputLengths: [Int] {
        var out = [0]; out.reserveCapacity(strokes.count + 1)
        var n = 0
        for s in strokes { if s.key == .backspace { n -= 1 } else { n += 1 }; out.append(n) }
        return out
    }
}

public enum Planner {
    // Tunables the PRD leaves open (see DECISIONS.md).
    static let minFlight = 0.03
    static let calibrationTolerance = 0.01
    static let calibrationMaxIters = 8
    static let lettersPerWord = 4.7
    static let wrongKeySpeed = 0.95
    /// How long a person takes to reach for ⌘ and a letter, in seconds before pause scaling.
    static let shortcutReach: ClosedRange<Double> = 0.18...0.45
    static let typoWeights: [TypoKind: Double] = [.sub: 45, .swap: 15, .ins: 12, .omit: 11, .dbl: 8, .shift: 30]

    public static func prepareText(_ text: String, _ profile: Profile) -> [Character] {
        var t = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if profile.stripIndent {
            t = t.split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.drop(while: { $0 == " " || $0 == "\t" }) }
                .joined(separator: "\n")
        }
        return Array(t)
    }

    /// What the plan types, with Backspace removing the last character.
    public static func replay(_ strokes: [Stroke]) -> [Character]? {
        var out: [Character] = []
        for s in strokes {
            switch s.key {
            case .backspace: if out.popLast() == nil { return nil }
            case .char(let c): out.append(c)
            case .command: break
            }
        }
        return out
    }

    /// Plain text. Takes exactly the path it always did: no formatting events, no extra random draws.
    public static func plan(_ text: String, profile: Profile, seed: UInt64 = 0) -> Plan {
        build(RichDocument(text: prepareText(text, profile)), profile: profile, options: FormatOptions(), seed: seed)
    }

    /// Formatted text. Line endings must already be "\n".
    public static func plan(_ document: RichDocument, profile: Profile, options: FormatOptions = FormatOptions(),
                            seed: UInt64 = 0) -> Plan {
        build(profile.stripIndent ? document.strippingIndent() : document, profile: profile, options: options, seed: seed)
    }

    private static func build(_ doc: RichDocument, profile: Profile, options: FormatOptions, seed: UInt64) -> Plan {
        let events = FormatEvents.build(doc, options)
        var b = Builder(doc, events, profile.clamped(), seed)
        b.run()
        let (strokes, scale) = b.finalise()
        let expected = FormatEvents.expectedOutput(doc, events)
        assert(replay(strokes) == expected, "plan does not reproduce the input text")
        var flags: [Bool] = []
        for s in strokes {
            switch s.key {
            case .backspace: flags.removeLast()
            case .char: flags.append(s.synthetic)
            case .command: break
            }
        }
        var prefix = [0]; prefix.reserveCapacity(flags.count + 1)
        for f in flags { prefix.append(prefix[prefix.count - 1] + (f ? 0 : 1)) }
        return Plan(text: doc.text, strokes: strokes, typos: b.typos, seed: seed, scale: scale, rng: b.rng,
                    document: doc, expectedOutput: expected, sourcePrefix: prefix)
    }
}

private func isWordChar(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "'" }
private func clamp(_ x: Double, _ lo: Double, _ hi: Double) -> Double { x < lo ? lo : (x > hi ? hi : x) }

private struct Builder {
    struct PairKey: Hashable { let prev: StrokeKey?; let ch: Character }

    let text: [Character]
    let p: Profile
    let events: [Int: [FormatEvent]]
    let eventPositions: [Int]      // sorted text positions where formatting keystrokes happen
    var rng: SeededGenerator
    let base: Double, sigma: Double, think: Double, notice: Double, pscale: Double, typoP: Double
    let dwellMed: Double, bsMed: Double, nlShift: Bool

    var keys: [StrokeKey] = [], raw: [Double] = [], fixed: [Double] = [], pauses: [Double] = []
    var dwells: [Double] = [], tags: [StrokeTag] = [], synth: [Bool] = []
    var typos: [Typo] = []
    var prev: StrokeKey?
    var drift = 1.0, wordMult = 1.0, pending = 0.0
    var pairCache: [PairKey: Double] = [:]

    init(_ doc: RichDocument, _ events: [Int: [FormatEvent]], _ p: Profile, _ seed: UInt64) {
        self.text = doc.text; self.p = p
        self.events = events; eventPositions = events.keys.sorted()
        rng = SeededGenerator(seed: seed)
        base = 60.0 / (p.wpm * 5)
        sigma = 0.10 + 0.40 * (p.variation / 100)
        think = p.thinking / 100
        notice = p.noticing / 100
        pscale = pow(60.0 / p.wpm, 0.3)
        typoP = (p.typos / 100) / Planner.lettersPerWord
        dwellMed = clamp(0.075 + 0.0007 * (80 - p.wpm), 0.045, 0.13)
        bsMed = 0.085 * pow(60.0 / p.wpm, 0.25)
        nlShift = p.newlineShift
    }

    // MARK: multipliers
    mutating func pairMult(_ prev: StrokeKey?, _ ch: Character) -> Double {
        let key = PairKey(prev: prev, ch: ch)
        if let m = pairCache[key] { return m }
        var m = 1.0
        if ch == "\n" || ch == "\t" { m *= 1.30 }
        else if ch == " " { m *= 0.90 }
        else if !ch.isASCII { m *= 2.00 }
        else if ch.isNumber { m *= 1.60 }
        else if ch.isLetter { }
        else if ".,'".contains(ch) { m *= 1.25 }
        else { m *= 1.75 }
        if let pc = prev?.character {
            if pc.isLetter, ch.isLetter, Keyboard.bigrams.contains(String([pc, ch]).lowercased()) { m *= 0.75 }
            if let fa = Keyboard.finger(of: pc), let fb = Keyboard.finger(of: ch) {
                if pc.lowercased() == ch.lowercased() { m *= 0.92 }
                else if fa.right == fb.right { m *= fa.index == fb.index ? 1.30 : 1.05 }
                else { m *= 0.88 }
            }
        }
        let prevShift = prev.map { needsShift($0, newlineShift: nlShift) } ?? false
        if needsShift(.char(ch), newlineShift: nlShift), !prevShift { m *= 1.25 }
        pairCache[key] = m
        return m
    }

    // MARK: emit
    mutating func emit(_ ch: Character, _ tag: StrokeTag, speed: Double = 1, fix: Bool = false,
                       first: Bool = false, extraFixed: Double = 0, synthetic: Bool = false) {
        var m = pairMult(prev, ch)
        if first { m *= 1.15 }
        if fix { m *= 1.08 }
        let wm = isWordChar(ch) ? wordMult : 1.0
        let eps = rng.logNormalMean1(sigma)
        let rawFlight = base * drift * wm * m * eps * speed
        var pause = 0.0
        if pending != 0, ch != " ", ch != "\n", ch != "\t" { pause = pending; pending = 0 }
        let med = dwellMed * (ch == " " ? 1.10 : 1.0)
        let dwell = clamp(med * exp(rng.gauss(0, 0.22)), 0.03, 0.25)
        push(.char(ch), rawFlight, extraFixed, pause, dwell, (pause != 0 && tag == .type) ? .pause : tag, synthetic: synthetic)
        prev = .char(ch)
    }

    mutating func backspace(_ n: Int, extraFixed: Double) {
        var gap = bsMed * exp(rng.gauss(0, 0.18)) * max(0.8, 1 - 0.04 * Double(n))
        gap = max(Planner.minFlight, gap)
        let dwell = clamp(dwellMed * 0.85 * exp(rng.gauss(0, 0.22)), 0.03, 0.25)
        push(.backspace, 0, gap + extraFixed, 0, dwell, .backspace)
        prev = .backspace
    }

    mutating func push(_ k: StrokeKey, _ r: Double, _ f: Double, _ ps: Double, _ d: Double, _ t: StrokeTag, synthetic: Bool = false) {
        keys.append(k); raw.append(r); fixed.append(f); pauses.append(ps); dwells.append(d); tags.append(t); synth.append(synthetic)
    }

    // MARK: formatting
    /// Smallest formatting position strictly greater than `p` (nil if none).
    func nextEvent(after p: Int) -> Int? { eventPositions.first { $0 > p } }
    func nextEvent(atOrAfter p: Int) -> Int? { eventPositions.first { $0 >= p } }

    mutating func emitFormatEvents(at i: Int) {
        guard let evs = events[i] else { return }
        for e in evs {
            switch e {
            case .boldOn, .boldOff: shortcut("b")
            case .exitList: emit("\n", .type, synthetic: true)
            case .marker(let m):
                wordMult = 1.0
                for c in m { emit(c, .type, synthetic: true) }
            }
        }
    }

    /// ⌘ plus a letter: a short reach for the modifier, counted as a pause so the speed setting keeps its meaning.
    mutating func shortcut(_ letter: Character) {
        let flight = rng.uniform(Planner.shortcutReach.lowerBound, Planner.shortcutReach.upperBound) * pscale
        let dwell = clamp(dwellMed * 1.2 * exp(rng.gauss(0, 0.22)), 0.05, 0.25)
        push(.command(letter), 0, 0, flight, dwell, .format, synthetic: true)
        prev = .command(letter)
    }

    // MARK: helpers
    func isWordStart(_ i: Int) -> Bool { isWordChar(text[i]) && (i == 0 || !isWordChar(text[i - 1])) }

    mutating func onWordStart(_ i: Int, seenWord: Bool) {
        var j = i
        while j < text.count, isWordChar(text[j]) { j += 1 }
        let word = text[i..<j]
        let letters = word.filter(\.isLetter).count
        if p.drift {
            drift = clamp(drift + rng.gauss(0, 0.035) + 0.08 * (1 - drift), 0.80, 1.25)
        }
        let common = Keyboard.commonWords.contains(String(word).lowercased())
        wordMult = common ? 0.82 : (letters >= 9 ? 1.12 : 1.0)
        if seenWord {
            var chance = 0.05 * think
            if letters >= 8 { chance *= 1.8 }
            if common { chance *= 0.3 }
            if rng.unit() < chance {
                let d = clamp(0.9 * exp(rng.gauss(0, 0.55)), 0.4, 5.0)
                pending += d * pscale
            }
        }
    }

    mutating func punctPause(_ i: Int, _ ch: Character) {
        guard p.punctPauses else { return }
        switch ch {
        case ",", ";", ":":
            pending += rng.uniform(0.08, 0.30) * pscale
        case ".", "!", "?":
            var d = rng.uniform(0.20, 0.75)
            if rng.unit() < 0.15 { d = rng.uniform(0.8, 1.8) }
            pending += d * pscale
        case "\n":
            var d = rng.uniform(0.5, 1.6)
            if i > 0, text[i - 1] == "\n" { d += rng.uniform(0.5, 1.5) }
            pending += d * pscale
        default: break
        }
    }

    // MARK: typos
    mutating func chooseTypo(_ i: Int) -> (TypoKind, [Character], Int)? {
        let ch = text[i]
        let nxt: Character? = i + 1 < text.count ? text[i + 1] : nil
        let lower = Character(ch.lowercased())
        var cands: [TypoKind] = []
        if let n = Keyboard.letterNeighbours[lower], !n.isEmpty { cands += [.sub, .ins] }
        if let n = nxt, ch.isLowercase, n.isLowercase, n.isASCII, ch != n { cands.append(.swap) }
        if let n = nxt, n.isLetter { cands.append(.omit) }
        if nxt == nil || nxt!.lowercased() != ch.lowercased() { cands.append(.dbl) }
        if let n = nxt, ch.isUppercase, n.isLowercase, n.isASCII { cands.append(.shift) }
        if !eventPositions.isEmpty, let p = nextEvent(after: i), p < i + 2 {
            // A formatting keystroke falls right after this letter: a correction here would run across it.
            cands.removeAll { $0 == .swap || $0 == .shift || $0 == .omit }
        }
        if cands.isEmpty { return nil }
        let total = cands.reduce(0) { $0 + Planner.typoWeights[$1]! }
        var r = rng.unit() * total
        var kind = cands[cands.count - 1]
        for c in cands { r -= Planner.typoWeights[c]!; if r < 0 { kind = c; break } }
        let up = ch.isUppercase
        func neigh(_ g: inout SeededGenerator) -> Character {
            let c = g.pick(Keyboard.letterNeighbours[lower]!)
            return up ? Character(c.uppercased()) : c
        }
        switch kind {
        case .sub: return (kind, [neigh(&rng)], 1)
        case .swap: return (kind, [nxt!, ch], 2)
        case .ins:
            let g = neigh(&rng)
            return (kind, rng.unit() < 0.5 ? [g, ch] : [ch, g], 1)
        case .omit: return (kind, [], 1)
        case .dbl: return (kind, [ch, ch], 1)
        case .shift: return (kind, [ch, Character(nxt!.uppercased())], 2)
        }
    }

    mutating func sampleK(_ kmax: Int) -> Int {
        let s = notice
        let w = [0.15 + 0.6 * s, 0.30, 0.05 + 0.2 * (1 - s), 0.02 + 0.25 * (1 - s)]
        let r = rng.unit() * w.reduce(0, +)
        let k: Int
        if r < w[0] { k = 0 }
        else if r < w[0] + w[1] { k = 1 }
        else if r < w[0] + w[1] + w[2] { k = 2 }
        else { k = rng.int(3...5) }
        return min(k, kmax)
    }

    /// Plans a typo and its correction at i. Returns the number of text characters consumed.
    mutating func doTypo(_ i: Int, first: Bool) -> Int? {
        guard let (kind, wrong, n) = chooseTypo(i) else { return nil }
        let j = i + n
        var kmax = 0
        while j + kmax < text.count {
            let c = text[j + kmax]
            if isWordChar(c) { kmax += 1 } else if c == " " { kmax += 1; break } else { break }
        }
        if !eventPositions.isEmpty, let p = nextEvent(atOrAfter: j) { kmax = min(kmax, p - j) }   // never retype across a toggle
        var k = sampleK(kmax)
        if kind == .omit { k = max(k, 1) }
        for (idx, w) in wrong.enumerated() { emit(w, .error, speed: Planner.wrongKeySpeed, first: first && idx == 0) }
        for q in 0..<k { emit(text[j + q], .type, first: isWordStart(j + q)) }
        var react = (rng.uniform(0.15, 0.45) + 0.06 * Double(k)) * pscale
        if rng.unit() < 0.10 { react += rng.uniform(0.3, 0.9) }
        let nb = wrong.count + k
        for b in 0..<nb { backspace(b, extraFixed: b == 0 ? react : 0) }
        let short = rng.uniform(0.08, 0.25)
        for (q, c) in text[i..<(j + k)].enumerated() {
            emit(c, .fix, fix: true, first: isWordStart(i + q), extraFixed: q == 0 ? short : 0)
        }
        typos.append(Typo(kind: kind, k: k, pos: i))
        return n + k
    }

    // MARK: main
    mutating func run() {
        var i = 0
        var seenWord = false
        while i < text.count {
            if !events.isEmpty { emitFormatEvents(at: i) }
            let ch = text[i]
            var first = false
            if isWordChar(ch) {
                if isWordStart(i) {
                    first = true
                    onWordStart(i, seenWord: seenWord)
                    seenWord = true
                } else if ch.isLetter, rng.unit() < 0.006 * (0.5 + think) {
                    pending += rng.uniform(0.12, 0.40) * pscale
                }
            } else {
                wordMult = 1.0
            }
            if typoP > 0, ch.isASCII, ch.isLetter, rng.unit() < typoP, let used = doTypo(i, first: first) {
                i += used
                continue
            }
            emit(ch, .type, first: first)
            punctPause(i, ch)
            i += 1
        }
        if !events.isEmpty { emitFormatEvents(at: text.count) }
    }

    // MARK: calibration
    mutating func finalise() -> ([Stroke], Double) {
        if !raw.isEmpty {   // the first key has no preceding flight
            raw[0] = 0; fixed[0] = 0; pauses[0] = 0
            if tags[0] == .pause { tags[0] = .type }
        }
        var scale = 1.0
        // Markers and exit Returns are typed characters too; shortcuts are not.
        var extraChars = 0
        for n in 0..<keys.count where synth[n] { if case .char = keys[n] { extraChars += 1 } }
        let target = (Double(text.count + extraChars) / 5) / p.wpm * 60
        let fixedTotal = fixed.reduce(0, +)
        if raw.reduce(0, +) > 0 {
            for _ in 0..<Planner.calibrationMaxIters {
                let scalable = raw.reduce(0) { $1 > 0 ? $0 + max(Planner.minFlight, scale * $1) : $0 }
                let measured = scalable + fixedTotal
                if abs(measured - target) <= Planner.calibrationTolerance * target { break }
                let want = max(target - fixedTotal, 0.05 * target)
                scale *= want / scalable
            }
        }
        var strokes: [Stroke] = []
        strokes.reserveCapacity(keys.count)
        for n in 0..<keys.count {
            let r = raw[n]
            let flight = (r > 0 ? max(Planner.minFlight, scale * r) : 0) + fixed[n] + pauses[n]
            strokes.append(Stroke(key: keys[n], flight: flight, dwell: dwells[n], tag: tags[n], pause: pauses[n],
                                  synthetic: synth[n]))
        }
        return (strokes, scale)
    }
}
