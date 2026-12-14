import AppKit
import HumanTyperEngine

/// Turns rich text (as pasted or loaded) into the engine's document: plain characters, bold runs and list items.
/// List markers that rich text stores as characters ("\t•\t", "\t1.\t") are removed; the engine types its own.
enum RichImport {
    static func document(from attr: NSAttributedString) -> RichDocument {
        let ns = attr.string as NSString
        var text: [Character] = []
        var bold: [Range<Int>] = []
        var items: [ListItem] = []
        var currentList: NSTextList?
        var indexInList = 0
        var previousWasItem = false
        var pos = 0

        while pos < ns.length {
            var start = 0, end = 0, contentsEnd = 0
            ns.getParagraphStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: pos, length: 0))
            pos = max(end, pos + 1)

            let style = attr.attribute(.paragraphStyle, at: start, effectiveRange: nil) as? NSParagraphStyle
            var list = style?.textLists.last
            var contentStart = start
            if list != nil {
                let para = ns.substring(with: NSRange(location: start, length: contentsEnd - start))
                if let skip = markerLength(in: para) { contentStart = start + skip } else { list = nil }
            }

            if let list {
                let continues = previousWasItem && currentList === list
                if continues { indexInList += 1 } else { currentList = list; indexInList = 0 }
                if !continues, previousWasItem { items[items.count - 1].endsList = true }
                items.append(ListItem(lineStart: text.count, kind: kind(of: list), number: list.startingItemNumber + indexInList,
                                      startsList: !continues, endsList: false))
                previousWasItem = true
            } else {
                if previousWasItem { items[items.count - 1].endsList = true }
                previousWasItem = false
                currentList = nil
            }

            let content = NSRange(location: contentStart, length: max(0, contentsEnd - contentStart))
            if content.length > 0 {
                attr.enumerateAttribute(.font, in: content) { value, range, _ in
                    let run = clean(ns.substring(with: range))
                    guard !run.isEmpty else { return }
                    if isBold(value as? NSFont) { bold.append(text.count..<(text.count + run.count)) }
                    text.append(contentsOf: run)
                }
            }
            if end > contentsEnd { text.append("\n") }
        }
        if previousWasItem { items[items.count - 1].endsList = true }
        return RichDocument(text: text, bold: bold, items: items)
    }

    /// Length of a leading "\t<marker>\t" (or "<marker>\t"), or nil if there isn't one.
    private static func markerLength(in paragraph: String) -> Int? {
        let u = Array(paragraph.utf16)
        guard let first = u.firstIndex(of: 9) else { return nil }
        if first == 0 { return u[1...].firstIndex(of: 9).map { $0 + 1 } }
        return first + 1
    }

    private static func kind(of list: NSTextList) -> ListKind {
        let f = list.markerFormat.rawValue.lowercased()
        let bullets = ["disc", "circle", "square", "hyphen", "diamond", "check", "box"]
        return bullets.contains { f.contains($0) } ? .bullet : .numbered
    }

    /// Line endings become "\n"; non-breaking spaces become spaces; attachment placeholders are dropped.
    private static func clean(_ s: String) -> [Character] {
        var out: [Character] = []
        for c in s {
            switch c {
            case "\r\n", "\r", "\u{2028}", "\u{2029}": out.append("\n")
            case "\u{00A0}": out.append(" ")
            case "\u{FFFC}": break
            default: out.append(c)
            }
        }
        return out
    }

    static func isBold(_ font: NSFont?) -> Bool {
        guard let font else { return false }
        let d = font.fontDescriptor
        if d.symbolicTraits.contains(.bold) { return true }
        let traits = d.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
        return ((traits?[.weight] as? NSNumber)?.doubleValue ?? 0) >= 0.3
    }
}

/// Keeps what matters (bold, italic, underline, size, lists) from pasted text and drops what would fight the editor
/// (colours, web fonts), so pasted text stays readable in light and dark mode.
enum RichPaste {
    static var baseFont: NSFont { NSFont.preferredFont(forTextStyle: .body) }

    static var plainAttributes: [NSAttributedString.Key: Any] {
        [.font: baseFont, .foregroundColor: NSColor.labelColor]
    }

    /// `richSource`: the text came from HTML or RTF, whose conversion adds a trailing paragraph break the author never typed.
    static func sanitize(_ input: NSAttributedString, richSource: Bool = true) -> NSAttributedString {
        let m = NSMutableAttributedString(attributedString: input)
        if richSource, m.length > 0, m.string.hasSuffix("\n") { m.deleteCharacters(in: NSRange(location: m.length - 1, length: 1)) }
        let full = NSRange(location: 0, length: m.length)
        for key in [NSAttributedString.Key.foregroundColor, .backgroundColor, .shadow, .strokeColor, .strokeWidth] {
            m.removeAttribute(key, range: full)
        }
        m.enumerateAttribute(.font, in: full) { value, range, _ in
            let source = (value as? NSFont) ?? baseFont
            var traits = source.fontDescriptor.symbolicTraits.intersection([.italic])
            if RichImport.isBold(source) { traits.insert(.bold) }
            let descriptor = baseFont.fontDescriptor.withSymbolicTraits(traits)
            m.addAttribute(.font, value: NSFont(descriptor: descriptor, size: source.pointSize) ?? baseFont, range: range)
        }
        m.addAttribute(.foregroundColor, value: NSColor.labelColor, range: full)
        return m
    }

    static func plain(_ string: String) -> NSAttributedString {
        NSAttributedString(string: string, attributes: plainAttributes)
    }
}
