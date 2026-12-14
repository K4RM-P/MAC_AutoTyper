import Foundation
import Testing
@testable import HumanTyperEngine

/// Guards the human-typing model. For plain text (no formatting), the stroke and event streams must stay
/// bit-for-bit identical to the ones recorded from the plain-text-only engine. If this test fails after a
/// change, the change altered the rhythm, the typos or the pauses.
@Suite("Plain-text golden") struct PlainTextGoldenTests {
    struct Hasher {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        mutating func int(_ v: UInt64) {
            for shift in stride(from: 0, to: 64, by: 8) { h = (h ^ ((v >> UInt64(shift)) & 0xff)) &* 0x100_0000_01b3 }
        }
        mutating func dbl(_ d: Double) { int(d.bitPattern) }
        mutating func str(_ s: String) { for u in s.unicodeScalars { int(UInt64(u.value)) }; int(0xFF) }
    }

    static func fingerprint(_ text: String, _ prof: Profile, seed: UInt64) -> UInt64 {
        var h = Hasher()
        let plan = Planner.plan(text, profile: prof, seed: seed)
        for s in plan.strokes {
            if let c = s.key.character { h.str(String(c)) } else { h.int(0xFFFF) }
            h.dbl(s.flight); h.dbl(s.dwell); h.str(s.tag.rawValue); h.dbl(s.pause)
        }
        for t in plan.typos { h.str(t.kind.rawValue); h.int(UInt64(t.k)); h.int(UInt64(t.pos)) }
        h.dbl(plan.scale)
        for e in Timeline.build(plan, prof) {
            h.dbl(e.t); h.int(UInt64(e.kind.rawValue)); h.int(UInt64(bitPattern: Int64(e.idx)))
            h.int(UInt64(e.code)); h.str(e.uni ?? "~"); h.str(e.tag?.rawValue ?? "~")
        }
        return h.h
    }

    static var profiles: [Profile] {
        var casual = Profile(preset: .casual); casual.stripIndent = true; casual.newlineKey = .shiftEnter
        var fast = Profile(preset: .fast); fast.rollover = false; fast.typos = 15; fast.drift = false
        return [Profile(), casual, fast]
    }

    static func computed() -> [UInt64] {
        var out: [UInt64] = []
        for text in Corpus.small {
            for prof in profiles { for seed: UInt64 in [1, 2] { out.append(fingerprint(text, prof, seed: seed)) } }
        }
        return out
    }

    @Test("Plain text produces the recorded stroke and event streams")
    func matchesRecordedStreams() {
        let now = Self.computed()
        #expect(now.count == Self.golden.count, "GOLDEN=\(now)")
        #expect(now == Self.golden, "GOLDEN=\(now)")
    }

    /// Recorded from the plain-text-only engine (commit 1f278c4).
    static let golden: [UInt64] = [3493591882140839559, 17512119597229392662, 10625298822088726262, 5106977321551868041, 3626260038306685228, 2837466722164704889, 967017261483396945, 11961371534804114437, 12275862815550731770, 3828688335085961659, 14999969517959732211, 2929911350586376600, 9355427019165353272, 3932002931155973732, 1751729969435111202, 12516009263115927114, 2056998736500606693, 16789143151157947994, 5906620161127000982, 5416648341911347341, 6549256398716846544, 3600964609087316931, 5987761425569797881, 1147999229379450796, 9042139415040303377, 2581402532320583430, 6659709585094470167, 12296435828346240700, 7958345681856247312, 7919597790051579612, 4535206448492053896, 6913723488594948414, 13660727687558253759, 15661193734488602720, 16367595350519802751, 11164834654146129431, 3152220224612391324, 6822882974121273191, 14089005653131984946, 10254292518963412702, 13868509957968626155, 4434876148307422900, 3187068116554456943, 5441869000453372786, 12190534399934729372, 18010942867108138116, 14738867987515686669, 14010184865432095793, 417102829713521299, 6814546479764443620, 18077398800829516939, 7319593913676824783, 13854260571522868874, 15778089918602226493]
}
