import SwiftUI
import HumanTyperEngine

struct MenuBarContent: View {
    @Environment(TypingSession.self) private var session
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if session.isRunActive {
            if session.waitingForTarget, let name = session.targetName { Text("Waiting for \(name) to be in front for bold") }
            else if let name = session.targetName { Text("Typing in \(name)") }
            Text("\(session.keysDone.formatted()) of \(session.keysTotal.formatted()) keys · \(Stats.clock(session.secondsRemaining)) left")
            Divider()
            Button(session.isPaused ? "Resume" : "Pause") { session.togglePause() }.disabled(!session.canPause)
            Button("Stop") { session.stop() }.keyboardShortcut(".", modifiers: .command)
        } else {
            Text("Ready")
        }
        Divider()
        Button("Show Human Typer") {
            openWindow(id: "main")
            NSApp.activate()
        }
    }
}
