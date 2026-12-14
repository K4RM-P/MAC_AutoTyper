import AppKit
import SwiftUI

/// The text area. An AppKit text view because SwiftUI's TextEditor can't keep pasted lists. It looks the same:
/// system body font, 20 pt side insets, transparent background.
struct RichEditor: NSViewRepresentable {
    @Environment(TypingSession.self) private var session

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeNSView(context: Context) -> NSScrollView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)

        let tv: PasteTextView = PasteTextView(frame: NSRect.zero, textContainer: container)
        tv.minSize = NSSize.zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.isRichText = true
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 15, height: 16)   // plus the 5 pt line fragment padding = 20 pt
        tv.font = RichPaste.baseFont
        tv.textColor = NSColor.labelColor
        tv.typingAttributes = RichPaste.plainAttributes
        tv.isAutomaticQuoteSubstitutionEnabled = false      // pasted text must reach the target exactly as written
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.delegate = context.coordinator
        context.coordinator.textView = tv

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.documentView = tv

        context.coordinator.apply(session.attributed, revision: session.editRevision)
        if !DemoMode.isActive { DispatchQueue.main.async { tv.window?.makeFirstResponder(tv) } }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let revision = session.editRevision   // read here so a replacement from outside (drop, demo) re-runs this
        if context.coordinator.appliedRevision != revision {
            context.coordinator.apply(session.attributed, revision: revision)
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        let session: TypingSession
        weak var textView: NSTextView?
        var appliedRevision = -1
        private var applying = false

        init(session: TypingSession) { self.session = session }

        func apply(_ text: NSAttributedString, revision: Int) {
            guard let tv = textView else { return }
            applying = true
            tv.textStorage?.setAttributedString(text)
            tv.typingAttributes = RichPaste.plainAttributes
            applying = false
            appliedRevision = revision
            relayout()
            DispatchQueue.main.async { [weak self] in self?.relayout() }   // again once the view has its real width
        }

        /// Text set before the view had a width can keep a stale layout (a list item losing its marker and indent).
        private func relayout() {
            guard let tv = textView, let lm = tv.layoutManager, let storage = tv.textStorage else { return }
            lm.invalidateLayout(forCharacterRange: NSRange(location: 0, length: storage.length), actualCharacterRange: nil)
            tv.needsDisplay = true
        }

        func textDidChange(_ notification: Notification) {
            guard !applying, let tv = notification.object as? NSTextView else { return }
            session.editorChanged(tv.attributedString())
        }
    }
}

/// Pasting keeps bold, italic, underline, size and lists, and drops colours and web fonts.
final class PasteTextView: NSTextView {
    override func paste(_ sender: Any?) {
        // Plain text goes through the normal path so it keeps the editor's own font; only HTML/RTF is formatted text.
        let types = NSPasteboard.general.types ?? []
        guard types.contains(.html) || types.contains(.rtf) || types.contains(.rtfd),
              let pasted = NSPasteboard.general.readObjects(forClasses: [NSAttributedString.self], options: nil) as? [NSAttributedString],
              let first = pasted.first, first.length > 0 else { super.paste(sender); return }
        let clean = RichPaste.sanitize(first)
        let range = selectedRange()
        guard shouldChangeText(in: range, replacementString: clean.string) else { return }
        textStorage?.replaceCharacters(in: range, with: clean)
        didChangeText()
        setSelectedRange(NSRange(location: range.location + clean.length, length: 0))
    }
}
