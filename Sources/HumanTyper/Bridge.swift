import AppKit

enum NSWorkspaceBridge {
    @MainActor static func open(_ url: URL) { NSWorkspace.shared.open(url) }
}
