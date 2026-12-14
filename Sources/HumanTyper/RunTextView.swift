import SwiftUI

/// The editor while a run is in progress: read-only, typed text fades to secondary, and the next
/// character carries the accent marker. Scrolls to keep the current line in view.
struct RunTextView: View {
    @Environment(TypingSession.self) private var session

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(session.displayLines) { line in
                        LineView(line: line, typed: session.typedLength)
                    }
                }
                .padding(.horizontal, 20)   // same text origin as the editor, so nothing jumps
                .padding(.top, 11)
                .padding(.bottom, 120)
            }
            .onChange(of: session.currentLineID) { _, id in
                withAnimation(.smooth(duration: 0.35)) { proxy.scrollTo(id, anchor: .center) }
            }
        }
        .accessibilityLabel("Text being typed")
    }
}

private struct LineView: View {
    let line: DisplayLine
    let typed: Int

    var body: some View {
        Text(styled)
            .font(.body)
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(line.id)
    }

    private var styled: AttributedString {
        var a = AttributedString(line.text.isEmpty ? " " : line.text)
        a.foregroundColor = .primary
        for r in line.bold where r.upperBound <= line.length {
            a[a.index(a.startIndex, offsetByCharacters: r.lowerBound)..<a.index(a.startIndex, offsetByCharacters: r.upperBound)].font = .body.bold()
        }
        let local = min(max(typed - line.start, 0), line.length)
        let split = a.index(a.startIndex, offsetByCharacters: local)
        a[a.startIndex..<split].foregroundColor = .secondary
        // Mark the next character, but only on the line being typed.
        if typed >= line.start, typed <= line.start + line.length, local < line.length {
            let next = a.index(split, offsetByCharacters: 1)
            a[split..<next].backgroundColor = Color.accentColor.opacity(0.35)
        }
        if let marker = line.marker {   // list markers are shown for orientation; the app types its own
            var m = AttributedString(marker + " ")
            m.foregroundColor = .secondary
            return m + a
        }
        return a
    }
}
