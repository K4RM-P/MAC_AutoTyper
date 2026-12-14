import Foundation
import Synchronization
import Testing
@testable import HumanTyperEngine

final class FakeClock: PlayerClock, @unchecked Sendable {
    private let t = Mutex(0.0)
    var onSleep: (@Sendable (FakeClock) -> Void)?
    func now() -> Double { t.withLock { $0 } }
    func sleep(_ seconds: Double) { t.withLock { $0 += seconds }; onSleep?(self) }
    func advance(_ s: Double) { t.withLock { $0 += s } }
}

final class Recorder: KeyboardBackend, @unchecked Sendable {
    struct Entry { var kind: String; var idx: Int; var shift: Bool; var command = false }
    private(set) var log: [Entry] = []
    private(set) var output: [Character] = []
    private(set) var held: Set<Int> = []
    private(set) var shiftHeld = false
    private(set) var commandHeld = false
    private(set) var downs = 0
    var abortAfter: Int?
    var onKeyDown: (@Sendable (Event) -> Void)?
    let strokes: [Stroke]
    init(_ strokes: [Stroke]) { self.strokes = strokes }

    func keyDown(_ e: Event, shift: Bool, command: Bool) {
        log.append(Entry(kind: "down", idx: e.idx, shift: shift, command: command)); held.insert(e.idx); downs += 1
        switch e.key! { case .backspace: _ = output.popLast(); case .char(let c): output.append(c); case .command: break }
        onKeyDown?(e)
    }
    func keyUp(_ e: Event, shift: Bool, command: Bool) { log.append(Entry(kind: "up", idx: e.idx, shift: shift, command: command)); held.remove(e.idx) }
    func shiftDown() { log.append(Entry(kind: "shift_down", idx: -1, shift: true)); shiftHeld = true }
    func shiftUp() { log.append(Entry(kind: "shift_up", idx: -1, shift: false)); shiftHeld = false }
    func commandDown() { log.append(Entry(kind: "command_down", idx: -1, shift: false, command: true)); commandHeld = true }
    func commandUp() { log.append(Entry(kind: "command_up", idx: -1, shift: false)); commandHeld = false }
    func abortReason() -> String? { if let a = abortAfter, downs >= a { return "Esc pressed" }; return nil }
    var ready: @Sendable () -> Bool = { true }
    func shortcutsReady() -> Bool { ready() }
}

private func make(_ text: String = "Hello World ABC def", _ prof: Profile? = nil, seed: UInt64 = 1)
    -> (Plan, Recorder, FakeClock, Player) {
    var prof = prof ?? Profile(); if prof.typos == 4 && text == "Hello World ABC def" { prof.typos = 0 }
    let plan = Planner.plan(text, profile: prof, seed: seed)
    let rec = Recorder(plan.strokes), clock = FakeClock()
    return (plan, rec, clock, Player(events: Timeline.build(plan, prof), backend: rec, clock: clock))
}

@Suite("Player") struct PlayerTests {
    @Test("T6 a full run types the exact text and releases everything")
    func fullRun() {
        var prof = Profile(); prof.typos = 8
        let (plan, rec, _, player) = make(String(Corpus.sample.prefix(400)), prof)
        #expect(player.run() == .done)
        #expect(rec.output == plan.text && rec.held.isEmpty && !rec.shiftHeld)
    }

    @Test("T6 stop in the middle of a Shift group releases Shift")
    func stopMidShift() {
        let (_, rec, _, player) = make("abc DEFGH ijk")
        rec.onKeyDown = { e in if e.idx == 5 { player.stop() } }
        #expect(player.run() == .stopped)
        #expect(rec.held.isEmpty && !rec.shiftHeld)
        #expect(rec.log.last?.kind == "shift_up")
    }

    @Test("T6 Esc abort releases everything")
    func escAbort() {
        let (_, rec, _, player) = make("ABCDEF ghij")
        rec.abortAfter = 3
        #expect(player.run() == .aborted("Esc pressed"))
        #expect(rec.held.isEmpty && !rec.shiftHeld)
    }

    @Test("T6 pause then resume re-presses Shift and finishes exactly")
    func pauseResume() {
        let (plan, rec, clock, player) = make("abc DEFGH ijk")
        let sleeps = Mutex(0)
        rec.onKeyDown = { e in
            guard e.idx == 5, !player.isPaused else { return }
            player.pause()
            clock.onSleep = { _ in if sleeps.withLock({ $0 += 1; return $0 }) == 40 { player.resume() } }
        }
        #expect(player.run() == .done)
        #expect(rec.output == plan.text && rec.held.isEmpty && !rec.shiftHeld)
        let kinds = rec.log.map(\.kind)
        #expect(kinds.filter { $0 == "shift_down" }.count == kinds.filter { $0 == "shift_up" }.count)
        for e in rec.log where e.kind == "down" && plan.strokes[e.idx].key.character?.isUppercase == true { #expect(e.shift) }
    }

    @Test("T6 late events are sent, not dropped")
    func lateEvents() {
        let (plan, rec, clock, player) = make(String(Corpus.sample.prefix(200)))
        let jumped = Mutex(false)
        clock.onSleep = { c in
            if rec.downs > 20, !jumped.withLock({ let was = $0; $0 = true; return was }) { c.advance(3600) }
        }
        #expect(player.run() == .done)
        #expect(rec.output == plan.text)
    }
}
