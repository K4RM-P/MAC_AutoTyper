import Foundation

public enum NewlineKey: String, Codable, CaseIterable, Sendable, Identifiable {
    case enter = "Return"
    case shiftEnter = "Shift-Return"
    public var id: String { rawValue }
}

public enum Preset: String, Codable, CaseIterable, Sendable, Identifiable {
    case huntAndPeck = "Hunt and Peck"
    case casual = "Casual"
    case average = "Average"
    case proficient = "Proficient"
    case fast = "Fast"
    case pro = "Pro"
    case custom = "Custom"

    public var id: String { rawValue }

    /// WPM, variation, typos per 100 words, noticing, thinking.
    public var values: (wpm: Double, variation: Double, typos: Double, noticing: Double, thinking: Double)? {
        switch self {
        case .huntAndPeck: (28, 75, 7, 70, 70)
        case .casual: (45, 60, 5, 50, 50)
        case .average: (60, 50, 4, 55, 40)
        case .proficient: (80, 40, 3, 60, 30)
        case .fast: (105, 35, 2.5, 70, 20)
        case .pro: (135, 30, 1.5, 80, 10)
        case .custom: nil
        }
    }

    public static var named: [Preset] { allCases.filter { $0 != .custom } }
}

/// Every typing-style setting. Start delay and app behaviour live in app settings, not here.
public struct Profile: Codable, Equatable, Sendable {
    public var preset: Preset = .average
    public var wpm: Double = 60
    public var variation: Double = 50
    public var typos: Double = 4            // per 100 words
    public var noticing: Double = 55
    public var thinking: Double = 40
    public var punctPauses = true
    public var drift = true
    public var rollover = true
    public var newlineKey: NewlineKey = .enter
    public var stripIndent = false

    public static let wpmRange: ClosedRange<Double> = 15...160
    public static let typoRange: ClosedRange<Double> = 0...20
    public static let percentRange: ClosedRange<Double> = 0...100

    public init() {}

    public var newlineShift: Bool { newlineKey == .shiftEnter }

    public mutating func apply(_ preset: Preset) {
        guard let v = preset.values else { self.preset = .custom; return }
        self.preset = preset
        wpm = v.wpm; variation = v.variation; typos = v.typos; noticing = v.noticing; thinking = v.thinking
    }

    public init(preset: Preset) { self.init(); apply(preset) }

    public func clamped() -> Profile {
        var p = self
        p.wpm = min(max(wpm, Self.wpmRange.lowerBound), Self.wpmRange.upperBound)
        p.variation = min(max(variation, 0), 100)
        p.typos = min(max(typos, 0), 20)
        p.noticing = min(max(noticing, 0), 100)
        p.thinking = min(max(thinking, 0), 100)
        return p
    }

    /// Reads settings written by the Python version (`~/.human_typer.json`). Returns the profile and start delay.
    public static func migrateFromPython(at url: URL) -> (profile: Profile, startDelay: Int?)? {
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var p = Profile()
        func num(_ k: String) -> Double? { (obj[k] as? NSNumber).map(\.doubleValue) }
        func flag(_ k: String) -> Bool? { obj[k] as? Bool }
        if let v = num("wpm") { p.wpm = v }
        if let v = num("variation") { p.variation = v }
        if let v = num("typos") { p.typos = v }
        if let v = num("noticing") { p.noticing = v }
        if let v = num("thinking") { p.thinking = v }
        if let v = flag("punct_pauses") { p.punctPauses = v }
        if let v = flag("drift") { p.drift = v }
        if let v = flag("rollover") { p.rollover = v }
        if let v = flag("strip_indent") { p.stripIndent = v }
        if (obj["newline_key"] as? String) == "Shift+Enter" { p.newlineKey = .shiftEnter }
        if let name = obj["preset"] as? String,
           let preset = Preset.allCases.first(where: { $0.rawValue.lowercased() == name.lowercased() }) {
            p.preset = preset
        } else {
            p.preset = .custom
        }
        return (p.clamped(), num("start_delay").map { min(max(Int($0), 1), 30) })
    }
}
