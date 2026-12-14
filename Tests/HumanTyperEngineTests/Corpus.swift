import Foundation
@testable import HumanTyperEngine

enum Corpus {
    static let sample: String = {
        let url = Bundle.module.url(forResource: "prose", withExtension: "txt", subdirectory: "Resources")!
        return try! String(contentsOf: url, encoding: .utf8)
    }()

    static let code = """
    def fibonacci(n: int) -> list[int]:
        \"\"\"Return the first n numbers.\"\"\"
        seq = [0, 1]
        while len(seq) < n:
            seq.append(seq[-1] + seq[-2])
        return seq[:n]

    if __name__ == "__main__":
    \tprint({"a": 1, 'b': [2, 3]})  # tab-indented line

    """
    static let mixed = "The Quick BROWN Fox JUMPS over McDonald's LAZY Dog. NASA, FBI and iPhone Are ALL Fine; OK?"
    static let symbols = "!@#$%^&*()_+{}|:\"<>?~`-=[]\\;',./ 0123456789 a@b.c #hash $5.00 50% (x+y)*z^2 {a|b}"
    static let unicode = "café — “quotes” 😀 naïve Привет 你好 日本語 résumé ñandú"
    static let small: [String] = [
        String(sample.prefix(600)), code, mixed, symbols, unicode, "a", "\n\n\n\n", "  leading and trailing spaces  \n\n",
        "Hello\r\nWorld\rEnd",
    ]

    static func essay(_ n: Int = 20_000) -> String {
        var rng = SeededGenerator(seed: 7)
        let words = sample.split(whereSeparator: \.isWhitespace).map(String.init)
        var out: [String] = [], size = 0
        while size < n { let w = rng.pick(words); out.append(w); size += w.count + 1 }
        return String(out.joined(separator: " ").prefix(n))
    }

    static func randomProfile(_ rng: inout SeededGenerator) -> Profile {
        var p = Profile()
        p.wpm = rng.pick([15, 40, 60, 100, 160])
        p.variation = rng.uniform(0, 100); p.typos = rng.uniform(0, 20)
        p.noticing = rng.uniform(0, 100); p.thinking = rng.uniform(0, 100)
        p.punctPauses = rng.unit() < 0.5; p.drift = rng.unit() < 0.5; p.stripIndent = rng.unit() < 0.3
        p.newlineKey = rng.pick([.enter, .shiftEnter])
        return p
    }
}
