import SwiftUI
import UniformTypeIdentifiers
import HumanTyperEngine

struct ContentView: View {
    @Environment(TypingSession.self) private var session
    @AppStorage(AppDefaults.showInspector) private var showInspector = true
    @FocusState private var editorFocused: Bool

    var body: some View {
        @Bindable var session = session
        editorArea
            .overlay(alignment: .bottom) { RunCapsule() }
            .overlay { CountdownHUD() }
            .navigationTitle("Human Typer")
            .navigationSubtitle(subtitle)
            .toolbar { toolbar }
            .inspector(isPresented: $showInspector) {
                InspectorView().inspectorColumnWidth(min: 280, ideal: 300, max: 400)
            }
            .sheet(isPresented: $session.showPermissionSheet) { PermissionSheet() }
            .frame(minWidth: 720, minHeight: 520)
            .animation(.smooth(duration: 0.3), value: session.phase)
            .onChange(of: session.text) { session.textChanged() }
            .onChange(of: session.profile) { session.profileChanged() }
            .onAppear {
                session.textChanged()
                editorFocused = !DemoMode.isActive
                if DemoMode.state == "settings" { NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) }
            }
    }

    private var subtitle: String {
        session.characterCount == 0 ? "No text"
            : "\(session.characterCount.formatted()) characters · \(session.wordCount.formatted()) words"
    }

    @ViewBuilder private var editorArea: some View {
        @Bindable var session = session
        ZStack {
            if session.isRunActive || session.showsCapsule {
                RunTextView().transition(.opacity)
            } else {
                TextEditor(text: $session.text)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 15)   // plus TextEditor's own 5 pt text inset = 20 pt
                    .padding(.top, 11)
                    .focused($editorFocused)
                    .overlay {
                        if session.text.isEmpty {
                            ContentUnavailableView {
                                Label("Paste Text to Type", systemImage: "text.cursor")
                            } description: {
                                Text("Press ⌘V, or drag a text file here.")
                            }
                            .allowsHitTesting(false)
                        }
                    }
                    .transition(.opacity)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !session.isRunActive, let url = urls.first else { return false }
            session.load(fileAt: url)
            return true
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if session.isRunActive {
                Button(session.isPaused ? "Resume" : "Pause", systemImage: session.isPaused ? "play.fill" : "pause.fill") {
                    session.togglePause()
                }
                .disabled(!session.canPause)
                Button("Stop", systemImage: "stop.fill", role: .destructive) { session.stop() }
            } else {
                Button("Type", systemImage: "play.fill") { session.start() }
                    .labelStyle(.titleAndIcon)
                    .buttonStyle(.glassProminent)
                    .disabled(!session.canStart)
            }
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            Button("Inspector", systemImage: "sidebar.right") { showInspector.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .help("Show or hide the typing style")
        }
    }
}
