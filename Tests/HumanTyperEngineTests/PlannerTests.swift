import Foundation
import Testing
@testable import HumanTyperEngine

@Suite("Planner") struct PlannerTests {
    @Test("T1 correctness fuzz: replay equals the prepared text")
    func correctnessFuzz() {
        var rng = SeededGenerator(seed: 1)
        for seed in 0..<500 {
            let text = Corpus.small[seed % Corpus.small.count]
            let prof = Corpus.randomProfile(&rng)
            let p = Planner.plan(text, profile: prof, seed: UInt64(seed))
            #expect(Planner.replay(p.strokes) == Planner.prepareText(text, prof), "seed \(seed)")
        }
        let big = Corpus.essay()
        for seed in 0..<6 {
            let p = Planner.plan(big, profile: Corpus.randomProfile(&rng), seed: UInt64(seed))
            #expect(Planner.replay(p.strokes) == p.text)
        }
    }

    @Test("T1 empty text gives an empty plan")
    func empty() { #expect(Planner.plan("", profile: Profile(), seed: 1).strokes.isEmpty) }

    @Test("T3 determinism")
    func determinism() {
        let prof = Profile(preset: .casual)
        let a = Planner.plan(Corpus.sample, profile: prof, seed: 42)
        let b = Planner.plan(Corpus.sample, profile: prof, seed: 42)
        #expect(a.strokes == b.strokes && a.typos == b.typos)
        #expect(Planner.plan(Corpus.sample, profile: prof, seed: 43).strokes != a.strokes)
    }

    @Test("T4 calibration lands within 3% of target", arguments: [30.0, 60, 100, 140])
    func calibration(wpm: Double) {
        var prof = Profile(); prof.wpm = wpm
        for seed in 1...3 {
            let p = Planner.plan(String(Corpus.sample.prefix(2000)), profile: prof, seed: UInt64(seed))
            #expect(abs(p.typingWPM - wpm) / wpm < 0.03, "seed \(seed): \(p.typingWPM)")
        }
    }

    @Test("T5 realised typo rate within 25% of the setting", arguments: [2.0, 4, 8, 15])
    func typoRate(rate: Double) {
        let text = Corpus.essay()
        var prof = Profile(); prof.typos = rate
        let p = Planner.plan(text, profile: prof, seed: 11)
        let realised = Double(p.typos.count) / Double(text.split(whereSeparator: \.isWhitespace).count) * 100
        #expect(abs(realised - rate) / rate <= 0.25, "realised \(realised)")
    }

    @Test("T5 zero typos means no error or backspace strokes")
    func zeroTypos() {
        var prof = Profile(); prof.typos = 0
        let p = Planner.plan(Corpus.sample, profile: prof, seed: 1)
        #expect(!p.strokes.contains { $0.tag == .error || $0.tag == .backspace } && p.typos.isEmpty)
    }

    @Test("Every typo type occurs and stays exact")
    func allTypoKinds() {
        var prof = Profile(); prof.typos = 15
        let kinds = Set(Planner.plan(Corpus.essay(), profile: prof, seed: 5).typos.map(\.kind))
        #expect(Set<TypoKind>([.sub, .swap, .ins, .omit, .dbl]).isSubset(of: kinds))
        prof.typos = 20
        let p2 = Planner.plan(String(repeating: "The Cat. The Dog. The Fox. ", count: 400), profile: prof, seed: 5)
        #expect(p2.typos.contains { $0.kind == .shift })
    }

    @Test("Unicode is never typo'd")
    func noUnicodeTypos() {
        var prof = Profile(); prof.typos = 20
        let p = Planner.plan("café — “quotes” 😀 你好", profile: prof, seed: 1)
        #expect(!p.strokes.contains { $0.tag == .error && $0.key.character?.isASCII == false })
    }

    @Test("Noticing extremes")
    func noticing() {
        let text = Corpus.essay()
        var hi = Profile(); hi.typos = 8; hi.noticing = 100
        var lo = hi; lo.noticing = 0
        let h = Planner.plan(text, profile: hi, seed: 2).typos, l = Planner.plan(text, profile: lo, seed: 2).typos
        #expect(Double(h.filter { $0.k <= 1 }.count) / Double(h.count) >= 0.6)
        #expect(Double(l.filter { $0.k >= 2 }.count) / Double(l.count) >= 0.3)
    }

    @Test("T7 a 100k-character plan and timeline build in under 2 s")
    func performance() {
        let text = Corpus.essay(100_000)
        let prof = Profile()
        let t0 = ContinuousClock.now
        let p = Planner.plan(text, profile: prof, seed: 1)
        _ = Timeline.build(p, prof)
        let elapsed = ContinuousClock.now - t0
        #expect(elapsed < .seconds(2), "took \(elapsed)")
    }

    @Test("Strip indentation and newline normalisation")
    func prepare() {
        var prof = Profile(); prof.stripIndent = true
        #expect(String(Planner.prepareText("  a\r\n\tb\r  c", prof)) == "a\nb\nc")
        #expect(String(Planner.prepareText("  a", Profile())) == "  a")
    }

    @Test("Presets set the documented values")
    func presets() {
        let p = Profile(preset: .huntAndPeck)
        #expect(p.wpm == 28 && p.variation == 75 && p.typos == 7 && p.noticing == 70 && p.thinking == 70)
        #expect(Preset.named.count == 6)
    }
}
