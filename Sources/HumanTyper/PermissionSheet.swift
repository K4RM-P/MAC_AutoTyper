import SwiftUI

struct PermissionSheet: View {
    @Environment(TypingSession.self) private var session
    private var granted: Bool { session.accessGranted }

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: granted ? "checkmark.circle" : "hand.raised")
                .font(.system(size: 44)).symbolRenderingMode(.hierarchical)
                .contentTransition(.symbolEffect(.replace))
            Text(granted ? "Access Allowed" : "Allow Human Typer to Type for You").font(.title2.weight(.semibold))
            Text("macOS needs Accessibility access to send keystrokes to other apps. Nothing leaves your Mac.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            if !granted {
                HStack {
                    Button("Not Now") { session.showPermissionSheet = false }
                        .buttonStyle(.glass).keyboardShortcut(.cancelAction)
                    Button("Open System Settings") { Permissions.openAccessibilitySettings() }
                        .buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                }
                .controlSize(.large).padding(.top, 6)
            }
        }
        .padding(32).frame(width: 420)
        .animation(.smooth, value: granted)
        .task {
            while !Task.isCancelled, !DemoMode.isActive {
                if Permissions.accessibilityTrusted {
                    session.accessGranted = true
                    try? await Task.sleep(for: .seconds(1))
                    session.showPermissionSheet = false
                    return
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}
