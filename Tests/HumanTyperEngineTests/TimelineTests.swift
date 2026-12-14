import Foundation
import Testing
@testable import HumanTyperEngine

@Suite("Timeline") struct TimelineTests {
    @Test("T2 timeline sanity across settings")
    func sanity() {
        var rng = SeededGenerator(seed: 3)
        for seed in 0..<120 {
            var prof = Profile()
            prof.wpm = rng.pick([30, 80, 160]); prof.rollover = rng.unit() < 0.6
            prof.newlineKey = rng.pick([.enter, .shiftEnter]); prof.typos = rng.uniform(0, 20)
            let p = Planner.plan(Corpus.small[seed % Corpus.small.count], profile: prof, seed: UInt64(seed))
            let ev = Timeline.build(p, prof)
            #expect(ev.map(\.t) == ev.map(\.t).sorted())

            var held: [Int: Event] = [:], heldPhys: Set<PhysKey> = [], shift = false
            var downs = 0, ups = 0
            for e in ev {
                switch e.kind {
                case .shiftDown: #expect(!shift); shift = true
                case .shiftUp: #expect(shift); shift = false
                case .commandDown, .commandUp: break
                case .down:
                    let sp = keySpec(e.key!, newlineShift: prof.newlineShift)
                    #expect(held[e.idx] == nil && !heldPhys.contains(sp.phys), "same physical key down while held")
                    #expect(sp.shift == shift, "unshifted key under Shift (or the reverse)")
                    held[e.idx] = e; heldPhys.insert(sp.phys); downs += 1
                case .up:
                    let d = held.removeValue(forKey: e.idx)
                    #expect(d != nil, "up before down")
                    if let d { #expect(e.t >= d.t + 0.012 - 1e-9) }
                    heldPhys.remove(keySpec(e.key!, newlineShift: prof.newlineShift).phys); ups += 1
                }
            }
            #expect(held.isEmpty && !shift && downs == ups && downs == p.strokes.count)
        }
    }

    @Test("Same key is released at least 8 ms before it is pressed again")
    func releaseGaps() {
        var prof = Profile(); prof.wpm = 160
        let ev = Timeline.build(Planner.plan("aaaa bbbb AAAA ", profile: prof, seed: 1), prof)
        var lastUp: [PhysKey: Double] = [:]
        for e in ev {
            let phys = keySpec(e.key ?? .backspace).phys
            if e.kind == .up { lastUp[phys] = e.t }
            if e.kind == .down, let u = lastUp[phys] { #expect(e.t - u >= 0.008 - 1e-9) }
        }
    }

    @Test("Rollover off means zero overlap")
    func rolloverOff() {
        var prof = Profile(); prof.wpm = 120; prof.rollover = false
        #expect(Timeline.overlapFraction(Timeline.build(Planner.plan(Corpus.sample, profile: prof, seed: 1), prof)) == 0)
    }

    @Test("Rollover on overlaps 5-25% of keys at 90 WPM")
    func rolloverOn() {
        var prof = Profile(); prof.wpm = 90
        let f = Timeline.overlapFraction(Timeline.build(Planner.plan(Corpus.sample, profile: prof, seed: 1), prof))
        #expect((0.05...0.25).contains(f), "\(f)")
    }

    @Test("Shift-Return holds Shift around new lines; Return does not")
    func shiftEnter() {
        var prof = Profile(); prof.newlineKey = .shiftEnter
        #expect(Timeline.build(Planner.plan("a\nb", profile: prof, seed: 1), prof).contains { $0.kind == .shiftDown })
        let plain = Profile()
        #expect(!Timeline.build(Planner.plan("a\nb", profile: plain, seed: 1), plain).contains { $0.kind == .shiftDown })
    }

    @Test("Realism checks from the PRD all pass at default settings")
    func realism() {
        for c in Stats.realism(text: Corpus.sample, profile: Profile(), seed: 1) { #expect(c.ok, "\(c.name) \(c.value)") }
    }
}
