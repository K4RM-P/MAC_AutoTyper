import SwiftUI

struct SettingsView: View {
    @AppStorage(AppDefaults.startDelay) private var startDelay = 5
    @AppStorage(AppDefaults.playSound) private var playSound = true
    @AppStorage(AppDefaults.notify) private var notify = true
    @AppStorage(AppDefaults.keepInMenuBar) private var keepInMenuBar = false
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
            Section("When Finished") {
                Toggle("Play Sound When Finished", isOn: $playSound)
                Toggle("Show Notification When Finished", isOn: $notify)
            }
            Section("Menu Bar") {
                Toggle("Keep in Menu Bar", isOn: $keepInMenuBar)
            }
            Section("Emergency Stop") {
                LabeledContent("Esc", value: "Stops typing")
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
