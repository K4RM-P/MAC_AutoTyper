import Foundation

public enum ListKind: Equatable, Sendable { case bullet, numbered }

/// One line of a list. `number` is the item's number for numbered lists (1-based unless the list starts higher).
public struct ListItem: Equatable, Sendable {
    public var lineStart: Int       // character offset of the start of the item's line
    public var kind: ListKind
    public var number: Int
    public var startsList: Bool
    public var endsList: Bool

    public init(lineStart: Int, kind: ListKind, number: Int, startsList: Bool, endsList: Bool) {
        self.lineStart = lineStart; self.kind = kind; self.number = number
        self.startsList = startsList; self.endsList = endsList
    }
}

/// Text plus the formatting that should be typed with it. Offsets are in Characters. List markers are not part of
/// `text`; they are described by `items`.
public struct RichDocument: Equatable, Sendable {
    public var text: [Character]
    public var bold: [Range<Int>]
    public var items: [ListItem]

    public init(text: [Character], bold: [Range<Int>] = [], items: [ListItem] = []) {
        self.text = text; self.bold = bold; self.items = items
    }

    public init(_ string: String) { self.init(text: Array(string)) }

    public var isPlain: Bool { bold.isEmpty && items.isEmpty }
    public var string: String { String(text) }

    /// Removes leading spaces and tabs from every line, keeping bold ranges and list lines attached to their text.
    public func strippingIndent() -> RichDocument {
        var kept: [Character] = []
        var map = [Int](repeating: 0, count: text.count + 1)
        var atLineStart = true
        for (i, c) in text.enumerated() {
            map[i] = kept.count
            if atLineStart, c == " " || c == "\t" { continue }
            kept.append(c)
            atLineStart = c == "\n"
        }
        map[text.count] = kept.count
        let newBold = bold.compactMap { r -> Range<Int>? in
            let lo = map[min(r.lowerBound, text.count)], hi = map[min(r.upperBound, text.count)]
            return lo < hi ? lo..<hi : nil
        }
        var newItems = items
        for k in newItems.indices { newItems[k].lineStart = map[min(newItems[k].lineStart, text.count)] }
        return RichDocument(text: kept, bold: newBold, items: newItems)
    }

    /// The bold ranges the planner will toggle: clamped, trimmed to non-whitespace and merged.
    public func normalizedBoldForDisplay() -> [Range<Int>] { normalizedBold() }

    /// Bold ranges clamped, trimmed to non-whitespace and merged, so a toggle never wraps a space.
    func normalizedBold() -> [Range<Int>] {
        var out: [Range<Int>] = []
        for r in bold.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            var lo = max(0, r.lowerBound), hi = min(text.count, r.upperBound)
            while lo < hi, text[lo].isWhitespace { lo += 1 }
            while hi > lo, text[hi - 1].isWhitespace { hi -= 1 }
            guard lo < hi else { continue }
            if let last = out.last, lo <= last.upperBound { out[out.count - 1] = last.lowerBound..<max(last.upperBound, hi) }
            else { out.append(lo..<hi) }
        }
        return out
    }
}

public enum ListMode: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Type the first marker only; the target app continues the list on Return and ends it on a second Return.
    case appContinues
    /// Type every marker as text, for plain-text targets.
    case typeEveryMarker
    public var id: String { rawValue }
}

public struct FormatOptions: Equatable, Sendable {
    public var listMode: ListMode = .appContinues
    public var bold = true
    public init() {}
    public init(listMode: ListMode, bold: Bool) { self.listMode = listMode; self.bold = bold }
}

/// Extra keystrokes the planner emits at a text position, before the character at that position.
enum FormatEvent: Equatable {
    case boldOff, exitList, marker(String), boldOn

    var order: Int {
        switch self { case .boldOff: 0; case .exitList: 1; case .marker: 2; case .boldOn: 3 }
    }
}

enum FormatEvents {
    static func build(_ doc: RichDocument, _ options: FormatOptions) -> [Int: [FormatEvent]] {
        var out: [Int: [FormatEvent]] = [:]
        if options.bold {
            for r in doc.normalizedBold() {
                out[r.lowerBound, default: []].append(.boldOn)
                out[r.upperBound, default: []].append(.boldOff)
            }
        }
        for item in doc.items where item.lineStart <= doc.text.count {
            if options.listMode == .typeEveryMarker || item.startsList {
                let marker = item.kind == .bullet ? "- " : "\(item.number). "
                out[item.lineStart, default: []].append(.marker(marker))
            }
            if options.listMode == .appContinues, item.endsList,
               let nl = doc.text[min(item.lineStart, doc.text.count)...].firstIndex(of: "\n") {
                out[nl + 1, default: []].append(.exitList)   // the extra Return that leaves the list
            }
        }
        return out.mapValues { $0.sorted { $0.order < $1.order } }
    }

    /// What the keystrokes produce in a plain field: the text with markers and exit Returns inserted.
    static func expectedOutput(_ doc: RichDocument, _ events: [Int: [FormatEvent]]) -> [Character] {
        var out: [Character] = []
        for i in 0...doc.text.count {
            for e in events[i] ?? [] {
                switch e {
                case .marker(let m): out.append(contentsOf: m)
                case .exitList: out.append("\n")
                case .boldOn, .boldOff: break
                }
            }
            if i < doc.text.count { out.append(doc.text[i]) }
        }
        return out
    }
}
