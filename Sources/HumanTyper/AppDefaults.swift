import Foundation
import HumanTyperEngine

enum AppDefaults {
    static let startDelay = "startDelay"
    static let playSound = "playSound"
    static let notify = "notify"
    static let keepInMenuBar = "keepInMenuBar"
    static let keepTyping = "keepTypingInTarget"
    static let stopWithEsc = "stopWithEsc"
    static let formatBold = "formatBold"
    static let listMode = "listMode"
    static let showInspector = "showInspector"
    static let advancedExpanded = "advancedExpanded"
    static let profile = "profile"
    static let migrated = "migratedFromPython"
    static let dismissedInputNote = "dismissedInputMonitoringNote"

    static func register() {
        UserDefaults.standard.register(defaults: [
            startDelay: 5, playSound: true, notify: true, keepInMenuBar: false, showInspector: true, keepTyping: true, stopWithEsc: true, formatBold: true, listMode: "appContinues",
        ])
        migrateFromPythonOnce()
    }

    static func loadProfile() -> Profile {
        guard let data = UserDefaults.standard.data(forKey: profile),
              let p = try? JSONDecoder().decode(Profile.self, from: data) else { return Profile() }
        return p.clamped()
    }

    static func saveProfile(_ p: Profile) {
        if let data = try? JSONEncoder().encode(p) { UserDefaults.standard.set(data, forKey: profile) }
    }

    /// Imports `~/.human_typer.json` from the Python version, once.
    private static func migrateFromPythonOnce() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: migrated) else { return }
        d.set(true, forKey: migrated)
        guard d.data(forKey: profile) == nil else { return }
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".human_typer.json")
        if let (p, delay) = Profile.migrateFromPython(at: url) {
            saveProfile(p)
            if let delay { d.set(delay, forKey: startDelay) }
        }
    }
}
