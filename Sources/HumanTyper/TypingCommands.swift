import SwiftUI
import HumanTyperEngine

struct TypingCommands: Commands {
    let session: TypingSession

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Button("Paste and Match Style") {
                NSApp.sendAction(#selector(NSTextView.pasteAsPlainText(_:)), to: nil, from: nil)
            }
            .keyboardShortcut("v", modifiers: [.command, .option, .shift])
        }
        CommandMenu("Typing") {
            Button("Type") { session.start() }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!session.canStart)
            Button(session.isPaused ? "Resume" : "Pause") { session.togglePause() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(!session.canPause)
            Button("Stop") { session.stop() }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(!session.isRunActive)
            Divider()
            Menu("Presets") {
                ForEach(Array(Preset.named.enumerated()), id: \.element) { index, preset in
                    Button(preset.rawValue) { session.applyPreset(preset) }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [.control, .command])
                }
            }
            .disabled(session.isRunActive)
        }
    }
}
