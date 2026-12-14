import SwiftUI
import HumanTyperEngine

struct HumanTyperApp: App {
    private let session = TypingSession()
    @AppStorage(AppDefaults.keepInMenuBar) private var keepInMenuBar = false

    var body: some Scene {
        Window("Human Typer", id: "main") {
            ContentView()
                .environment(session)
                .preferredColorScheme(DemoMode.colorScheme)
        }
        .defaultSize(width: 900, height: 620)
        .commands { TypingCommands(session: session) }

        Settings {
            SettingsView()
                .environment(session)
                .preferredColorScheme(DemoMode.colorScheme)
        }

        MenuBarExtra(isInserted: Binding(get: { session.isRunActive || keepInMenuBar }, set: { _ in })) {
            MenuBarContent().environment(session)
        } label: {
            Image(systemName: "keyboard")
                .symbolEffect(.variableColor.iterative, isActive: session.isTyping)
        }
        .menuBarExtraStyle(.menu)
    }
}
