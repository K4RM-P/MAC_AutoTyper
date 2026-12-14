import Foundation

/// US QWERTY model: geometry, neighbours, fingers, bigrams, common words, keycodes.
public enum Keyboard {
    // MARK: geometry
    private static let rows: [(keys: String, offset: Double)] = [
        ("`1234567890-=", 0.0), ("qwertyuiop[]\\", 0.5), ("asdfghjkl;'", 0.75), ("zxcvbnm,./", 1.25),
    ]
    static let neighbourDistance = 1.3

    static let position: [Character: (x: Double, y: Double)] = {
        var out: [Character: (Double, Double)] = [:]
        for (r, row) in rows.enumerated() {
            for (c, k) in row.keys.enumerated() { out[k] = (row.offset + Double(c), Double(r)) }
        }
        return out
    }()

    /// Letter neighbours only, sorted so a seeded pick is deterministic.
    static let letterNeighbours: [Character: [Character]] = {
        var out: [Character: [Character]] = [:]
        for (a, pa) in position where a.isLetter {
            out[a] = position.filter { b, pb in
                b != a && b.isLetter && hypot(pa.x - pb.x, pa.y - pb.y) <= neighbourDistance
            }.keys.sorted()
        }
        return out
    }()

    // MARK: fingers
    public struct Finger: Hashable, Sendable { public let right: Bool; public let index: Int }

    private static let fingerKeys: [(Finger, String)] = [
        (Finger(right: false, index: 0), "`1qaz"), (Finger(right: false, index: 1), "2wsx"),
        (Finger(right: false, index: 2), "3edc"), (Finger(right: false, index: 3), "45rtfgvb"),
        (Finger(right: true, index: 3), "67yuhjnm"), (Finger(right: true, index: 2), "8ik,"),
        (Finger(right: true, index: 1), "9ol."), (Finger(right: true, index: 0), "0-=p[];'/\\"),
    ]
    static let finger: [Character: Finger] = {
        var out: [Character: Finger] = [:]
        for (f, keys) in fingerKeys { for k in keys { out[k] = f } }
        return out
    }()

    static let shifted: [Character: Character] = [
        "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0",
        "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/", "~": "`",
    ]

    static func baseKey(_ ch: Character) -> Character? {
        if let s = shifted[ch] { return s }
        guard ch.isASCII else { return nil }
        let lower = Character(ch.lowercased())
        return position[lower] != nil ? lower : nil
    }

    static func finger(of ch: Character) -> Finger? { baseKey(ch).flatMap { finger[$0] } }

    // MARK: bigrams and words
    static let bigrams: Set<String> = Set(
        ("th he in er an re on at en nd ti es or te of ed is it al ar st to nt ng se ha as ou "
            + "io le ve co me de hi ri ro ic ne ea ra ce li ch ll be ma si om ur").split(separator: " ").map(String.init))

    static let commonWords: Set<String> = Set(
        """
        the be to of and a in that have i it for not on with he as you do at this but his by
        from they we say her she or an will my one all would there their what so up out if about
        who get which go me when make can like time no just him know take people into year your good
        some could them see other than then now look only come its over think also back after use two
        how our work first well way even new want because any these give day most us is are was were
        been has had did said am more very much many where here should still such those through
        while down both each own same too does off before great little right must may
        """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))

    // MARK: keycodes (US layout)
    static let keycodes: [Character: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19,
        "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28,
        "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38,
        "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50,
    ]
    public static let returnCode: UInt16 = 36, tabCode: UInt16 = 48, spaceCode: UInt16 = 49
    public static let deleteCode: UInt16 = 51, escapeCode: UInt16 = 53, shiftCode: UInt16 = 56, commandCode: UInt16 = 55
}

/// A plan stroke's key: one character, Backspace, or a Command shortcut such as ⌘B.
public enum StrokeKey: Hashable, Sendable {
    case char(Character)
    case backspace
    case command(Character)

    public var character: Character? { if case .char(let c) = self { c } else { nil } }
}

public enum PhysKey: Hashable, Sendable {
    case code(UInt16)
    case unicode(Character)
}

public struct KeySpec: Sendable {
    public let code: UInt16
    public let shift: Bool
    public let uni: String?
    public let phys: PhysKey
    public var command = false
}

public func keySpec(_ key: StrokeKey, newlineShift: Bool = false) -> KeySpec {
    if case .command(let c) = key, let code = Keyboard.keycodes[c] {
        return KeySpec(code: code, shift: false, uni: nil, phys: .code(code), command: true)
    }
    guard case .char(let ch) = key else {
        return KeySpec(code: Keyboard.deleteCode, shift: false, uni: nil, phys: .code(Keyboard.deleteCode))
    }
    switch ch {
    case "\n": return KeySpec(code: Keyboard.returnCode, shift: newlineShift, uni: nil, phys: .code(Keyboard.returnCode))
    case "\t": return KeySpec(code: Keyboard.tabCode, shift: false, uni: nil, phys: .code(Keyboard.tabCode))
    case " ": return KeySpec(code: Keyboard.spaceCode, shift: false, uni: " ", phys: .code(Keyboard.spaceCode))
    default: break
    }
    if ch.isASCII {
        if let base = Keyboard.shifted[ch], let c = Keyboard.keycodes[base] {
            return KeySpec(code: c, shift: true, uni: String(ch), phys: .code(c))
        }
        if ch.isLetter, ch.isUppercase, let c = Keyboard.keycodes[Character(ch.lowercased())] {
            return KeySpec(code: c, shift: true, uni: String(ch), phys: .code(c))
        }
        if let c = Keyboard.keycodes[ch] {
            return KeySpec(code: c, shift: false, uni: String(ch), phys: .code(c))
        }
    }
    // No US keycode (é, —, emoji): keycode 0 plus the unicode string.
    return KeySpec(code: 0, shift: false, uni: String(ch), phys: .unicode(ch))
}

public func needsShift(_ key: StrokeKey, newlineShift: Bool = false) -> Bool {
    keySpec(key, newlineShift: newlineShift).shift
}
