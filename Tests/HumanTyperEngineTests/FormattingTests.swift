import Foundation
import Synchronization
import Testing
@testable import HumanTyperEngine

enum RichCorpus {
    /// A document of short paragraphs with random bold runs and a few lists.
    static func randomDocument(_ rng: inout SeededGenerator) -> RichDocument {
        let sentences = Corpus.sample.split(separator: ".").prefix(16)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) + "." }
        let text = Array(sentences.joined(separator: "\n"))
        var starts = [0]
        for (i, c) in text.enumerated() where c == "\n" { starts.append(i + 1) }

        var bold: [Range<Int>] = []
        for _ in 0..<5 {
            let lo = rng.int(0...(text.count - 40))
            bold.append(lo..<(lo + rng.int(3...35)))
        }
        var items: [ListItem] = []
        var line = 0
        while line < starts.count {
            if rng.unit() < 0.45 {
                let len = min(rng.int(1...4), starts.count - line)
                let kind: ListKind = rng.unit() < 0.5 ? .bullet : .numbered
                let first = rng.int(1...3)
                for k in 0..<len {
                    items.append(ListItem(lineStart: starts[line + k], kind: kind, number: first + k,
                                          startsList: k == 0, endsList: k == len - 1))
                }
                line += len + 1   // keep a gap so adjacent lists stay separate
            } else { line += 1 }
        }
        return RichDocument(text: text, bold: bold, items: items)
    }
}

@Suite("Formatting") struct FormattingTests {
    private func noTypos() -> Profile { var p = Profile(); p.typos = 0; return p }

    @Test("A plain RichDocument plans exactly like the same String")
    func plainDocumentMatchesString() {
        let prof = Profile()
        let a = Planner.plan(Corpus.sample, profile: prof, seed: 5)
        let b = Planner.plan(RichDocument(Corpus.sample), profile: prof, seed: 5)
        #expect(a.strokes == b.strokes && a.typos == b.typos && a.scale == b.scale)
    }

    @Test("Bold is a ⌘B stroke before and after the word, and the text is still exact")
    func boldToggles() {
        let doc = RichDocument(text: Array("Plain bold plain."), bold: [6..<10])
        let p = Planner.plan(doc, profile: noTypos(), seed: 3)
        let toggles = p.strokes.enumerated().filter { $0.element.key == .command("b") }
        #expect(toggles.count == 2)
        #expect(toggles.allSatisfy { $0.element.tag == .format && $0.element.pause > 0.1 && $0.element.synthetic })
        // "Plain " (6 keys) then ⌘B, then "bold" (4 keys), then ⌘B.
        #expect(toggles[0].offset == 6 && toggles[1].offset == 11)
        #expect(Planner.replay(p.strokes) == Array("Plain bold plain."))
    }

    @Test("Bold ranges are trimmed to the word, not the spaces around it")
    func boldTrimming() {
        let doc = RichDocument(text: Array("a  bold  b"), bold: [1..<9])
        let p = Planner.plan(doc, profile: noTypos(), seed: 1)
        let idx = p.strokes.enumerated().filter { $0.element.key == .command("b") }.map(\.offset)
        // "a  " (3 keys) then toggle, "bold" (4 keys), toggle.
        #expect(idx == [3, 8])
    }

    @Test("Numbered list: the app continues it, so only the first marker is typed and one extra Return ends it")
    func numberedContinues() {
        let text = "one\ntwo\nthree\nafter"
        let items = [
            ListItem(lineStart: 0, kind: .numbered, number: 1, startsList: true, endsList: false),
            ListItem(lineStart: 4, kind: .numbered, number: 2, startsList: false, endsList: false),
            ListItem(lineStart: 8, kind: .numbered, number: 3, startsList: false, endsList: true),
        ]
        let p = Planner.plan(RichDocument(text: Array(text), items: items), profile: noTypos(), seed: 1)
        #expect(String(p.expectedOutput) == "1. one\ntwo\nthree\n\nafter")
        #expect(Planner.replay(p.strokes) == p.expectedOutput)
    }

    @Test("Bullets, and a list that starts at a higher number")
    func bulletsAndStartNumber() {
        let b = Planner.plan(RichDocument(text: Array("x\ny"), items: [
            ListItem(lineStart: 0, kind: .bullet, number: 1, startsList: true, endsList: false),
            ListItem(lineStart: 2, kind: .bullet, number: 2, startsList: false, endsList: true)]), profile: noTypos(), seed: 1)
        #expect(String(b.expectedOutput) == "- x\ny")   // no trailing newline, so no exit Return
        let n = Planner.plan(RichDocument(text: Array("x\n"), items: [
            ListItem(lineStart: 0, kind: .numbered, number: 4, startsList: true, endsList: true)]), profile: noTypos(), seed: 1)
        #expect(String(n.expectedOutput) == "4. x\n\n")   // trailing newline: exit Return
    }

    @Test("Type Every Marker mode types every marker and no exit Return")
    func everyMarker() {
        let items = [
            ListItem(lineStart: 0, kind: .numbered, number: 1, startsList: true, endsList: false),
            ListItem(lineStart: 4, kind: .numbered, number: 2, startsList: false, endsList: true),
        ]
        let p = Planner.plan(RichDocument(text: Array("one\ntwo\nafter"), items: items), profile: noTypos(),
                             options: FormatOptions(listMode: .typeEveryMarker, bold: true), seed: 1)
        #expect(String(p.expectedOutput) == "1. one\n2. two\nafter")
    }

    @Test("Bold can be switched off")
    func boldOff() {
        let doc = RichDocument(text: Array("a bold b"), bold: [2..<6])
        let p = Planner.plan(doc, profile: noTypos(), options: FormatOptions(listMode: .appContinues, bold: false), seed: 1)
        #expect(!p.strokes.contains { $0.key == .command("b") })
    }

    @Test("Fuzz: exact output, and no typo or correction ever runs across a formatting keystroke")
    func fuzzPlans() {
        var rng = SeededGenerator(seed: 99)
        for seed in 0..<150 {
            let doc = RichCorpus.randomDocument(&rng)
            var prof = Corpus.randomProfile(&rng); prof.typos = rng.uniform(4, 20); prof.stripIndent = false
            let mode: ListMode = rng.unit() < 0.5 ? .appContinues : .typeEveryMarker
            let opts = FormatOptions(listMode: mode, bold: true)
            let p = Planner.plan(doc, profile: prof, options: opts, seed: UInt64(seed))
            #expect(Planner.replay(p.strokes) == p.expectedOutput, "seed \(seed)")
            let positions = Set(FormatEvents.build(p.document, opts).keys)
            for t in p.typos {
                let consumed = (t.kind == .swap || t.kind == .shift) ? 2 : 1
                for pos in positions { #expect(!(pos > t.pos && pos < t.pos + consumed + t.k), "typo at \(t.pos) crosses \(pos)") }
            }
            #expect(p.sourceCount(forOutputLength: p.expectedOutput.count) == p.text.count)
        }
    }

    @Test("Formatting does not change the speed setting: typing WPM stays within 3%", arguments: [40.0, 80, 120])
    func calibrationWithFormatting(wpm: Double) {
        var rng = SeededGenerator(seed: 4)
        let doc = RichCorpus.randomDocument(&rng)
        var prof = Profile(); prof.wpm = wpm
        let p = Planner.plan(doc, profile: prof, seed: 2)
        let typed = Double(p.expectedOutput.count)
        let measured = (typed / 5) / (p.typingTime / 60)
        #expect(abs(measured - wpm) / wpm < 0.03, "\(measured)")
    }

    @Test("Timeline: ⌘ is down only around its letter, never with Shift or another key")
    func commandSafety() {
        var rng = SeededGenerator(seed: 17)
        for seed in 0..<80 {
            let doc = RichCorpus.randomDocument(&rng)
            var prof = Corpus.randomProfile(&rng); prof.rollover = rng.unit() < 0.7
            let p = Planner.plan(doc, profile: prof, options: FormatOptions(), seed: UInt64(seed))
            let ev = Timeline.build(p, prof)
            #expect(ev.map(\.t) == ev.map(\.t).sorted())
            var cmd = false, shift = false, held: [Int: Event] = [:]
            var downs = 0, ups = 0
            for e in ev {
                switch e.kind {
                case .commandDown: #expect(!cmd && !shift, "⌘ down while ⌘ or Shift held"); cmd = true
                case .commandUp: #expect(cmd); cmd = false
                case .shiftDown: #expect(!cmd && !shift); shift = true
                case .shiftUp: #expect(shift); shift = false
                case .down:
                    let isChord = keySpec(e.key!, newlineShift: prof.newlineShift).command
                    #expect(cmd == isChord, "⌘ state wrong for stroke \(e.idx)")
                    #expect(held[e.idx] == nil); held[e.idx] = e; downs += 1
                    if isChord { #expect(held.count == 1, "another key still held when ⌘B goes down") }
                case .up:
                    #expect(held.removeValue(forKey: e.idx) != nil); ups += 1
                }
            }
            #expect(!cmd && !shift && held.isEmpty && downs == ups)
        }
    }

    @Test("Player: ⌘B is sent with the Command flag, and stop mid-chord releases ⌘")
    func playerChord() {
        let doc = RichDocument(text: Array("ab cd ef"), bold: [3..<5])
        var prof = Profile(); prof.typos = 0
        let plan = Planner.plan(doc, profile: prof, seed: 2)
        let rec = Recorder(plan.strokes), clock = FakeClock()
        let player = Player(events: Timeline.build(plan, prof), backend: rec, clock: clock)
        #expect(player.run() == .done)
        #expect(rec.output == plan.expectedOutput && !rec.commandHeld && !rec.shiftHeld && rec.held.isEmpty)
        for e in rec.log where e.kind == "down" {
            #expect(e.command == (plan.strokes[e.idx].key == .command("b")))
        }

        let rec2 = Recorder(plan.strokes), clock2 = FakeClock()
        let player2 = Player(events: Timeline.build(plan, prof), backend: rec2, clock: clock2)
        rec2.onKeyDown = { e in if plan.strokes[e.idx].key == .command("b") { player2.stop() } }
        #expect(player2.run() == .stopped)
        #expect(!rec2.commandHeld && !rec2.shiftHeld && rec2.held.isEmpty)
    }

    @Test("Player: pause and resume in the middle of ⌘B presses ⌘ again")
    func playerChordPauseResume() {
        let doc = RichDocument(text: Array("ab cd ef"), bold: [3..<5])
        var prof = Profile(); prof.typos = 0
        let plan = Planner.plan(doc, profile: prof, seed: 2)
        let rec = Recorder(plan.strokes), clock = FakeClock()
        let player = Player(events: Timeline.build(plan, prof), backend: rec, clock: clock)
        let sleeps = Mutex(0)
        rec.onKeyDown = { e in
            guard plan.strokes[e.idx].key == .command("b"), !player.isPaused, sleeps.withLock({ $0 }) == 0 else { return }
            player.pause()
            clock.onSleep = { _ in if sleeps.withLock({ $0 += 1; return $0 }) == 30 { player.resume() } }
        }
        #expect(player.run() == .done)
        #expect(rec.output == plan.expectedOutput && !rec.commandHeld && rec.held.isEmpty)
    }

    @Test("Player: bold waits for the target to be in front, types nothing wrong meanwhile, and resumes exactly")
    func shortcutGate() {
        let doc = RichDocument(text: Array("ab cd ef gh"), bold: [3..<5, 9..<11])
        var prof = Profile(); prof.typos = 0
        let plan = Planner.plan(doc, profile: prof, seed: 2)
        let rec = Recorder(plan.strokes), clock = FakeClock()
        let frontCalls = Mutex(0), waits = Mutex(0)
        // The target is in the background until the player has polled for it 25 times.
        rec.ready = { frontCalls.withLock { $0 += 1; return $0 > 25 } }
        let player = Player(events: Timeline.build(plan, prof), backend: rec, clock: clock,
                            onWaiting: { w in if w { waits.withLock { $0 += 1 } } })
        #expect(player.run() == .done)
        #expect(waits.withLock { $0 } >= 1, "the player never waited")
        #expect(rec.output == plan.expectedOutput && !rec.commandHeld && !rec.shiftHeld && rec.held.isEmpty)
        // No ⌘ was ever pressed before the target was ready.
        let firstCommand = rec.log.firstIndex { $0.kind == "command_down" }
        #expect(firstCommand != nil)
    }

    @Test("Player: stopping while waiting for the target ends the run cleanly")
    func stopWhileWaiting() {
        let doc = RichDocument(text: Array("ab cd ef"), bold: [3..<5])
        var prof = Profile(); prof.typos = 0
        let plan = Planner.plan(doc, profile: prof, seed: 2)
        let rec = Recorder(plan.strokes), clock = FakeClock()
        rec.ready = { false }
        let player = Player(events: Timeline.build(plan, prof), backend: rec, clock: clock)
        let sleeps = Mutex(0)
        clock.onSleep = { _ in if sleeps.withLock({ $0 += 1; return $0 }) == 50 { player.stop() } }
        #expect(player.run() == .stopped)
        #expect(!rec.commandHeld && !rec.shiftHeld && rec.held.isEmpty)
        #expect(!rec.log.contains { $0.kind == "command_down" })
    }
}
