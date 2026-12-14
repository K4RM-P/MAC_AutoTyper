import SwiftUI
import HumanTyperEngine

struct SettingsView: View {
    @AppStorage(AppDefaults.startDelay) private var startDelay = 5
    @AppStorage(AppDefaults.playSound) private var playSound = true
    @AppStorage(AppDefaults.notify) private var notify = true
    @AppStorage(AppDefaults.keepInMenuBar) private var keepInMenuBar = false
    @AppStorage(AppDefaults.keepTyping) private var keepTyping = true
    @AppStorage(AppDefaults.stopWithEsc) private var stopWithEsc = true
    @AppStorage(AppDefaults.formatBold) private var formatBold = true
    @AppStorage(AppDefaults.listMode) private var listMode = ListMode.appContinues.rawValue
    @AppStorage(AppDefaults.dismissedInputNote) private var dismissedNote = false

    var body: some View {
        Form {
            Section {
                Stepper(value: $startDelay, in: 1...30) {
                    LabeledContent("Start Delay") { Text("\(startDelay) s").monospacedDigit() }
                }
            } footer: {
                Text("Time to click into the target app after pressing Type.")
            }
            Section {
                Toggle("Keep Typing in the Target App", isOn: $keepTyping)
                Toggle("Stop with Esc", isOn: $stopWithEsc)
            } header: { Text("While Typing") } footer: {
                Text("Typing stays in the app you clicked into, even if you switch to another app. Turn off Stop with Esc if you press Esc elsewhere while it types. The pointer corner, ⌘. and Stop always work.")
            }
            Section {
                Toggle("Bold with ⌘B", isOn: $formatBold)
                Picker("Lists", selection: $listMode) {
                    Text("App Continues the List").tag(ListMode.appContinues.rawValue)
                    Text("Type Every Marker").tag(ListMode.typeEveryMarker.rawValue)
                }
            } header: { Text("Formatting") } footer: {
                Text("Bold is toggled with ⌘B around each bold run, and apps only accept shortcuts while they are in front: typing waits at each bold run until the target app is. Lists type the first marker and let the app number the rest; choose Type Every Marker for plain-text fields.")
            }
            Section("When Finished") {
                Toggle("Play Sound When Finished", isOn: $playSound)
                Toggle("Show Notification When Finished", isOn: $notify)
            }
            Section("Menu Bar") {
                Toggle("Keep in Menu Bar", isOn: $keepInMenuBar)
            }
            Section("Emergency Stop") {
                LabeledContent("Esc", value: stopWithEsc ? "Stops typing" : "Off")
                LabeledContent("Pointer in top-left corner", value: "Stops typing")
                LabeledContent("⌘.", value: "Stops typing")
            }
            if !dismissedNote && !Permissions.inputMonitoringGranted {
                Section {
                    Text("Esc needs Input Monitoring. Without it, Esc may not stop a run. The pointer corner, ⌘. and the Stop button always work.")
                    HStack {
                        Button("Open System Settings") { Permissions.openInputMonitoringSettings() }
                        Button("Dismiss") { dismissedNote = true }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}
