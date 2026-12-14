import SwiftUI
import HumanTyperEngine

/// Centred glass circle for the countdown and the focus guard.
struct CountdownHUD: View {
    @Environment(TypingSession.self) private var session

    var body: some View {
        if let hud {
            VStack(spacing: 16) {
                ZStack {
                    switch session.phase {
                    case .countdown(let n):
                        Text("\(n)")
                            .font(.system(size: 72, weight: .semibold, design: .rounded)).monospacedDigit()
                            .contentTransition(.numericText(countsDown: true))
                    default:
                        Image(systemName: "cursorarrow.click.2").font(.system(size: 52, weight: .regular))
                            .symbolRenderingMode(.hierarchical)
                    }
                }
                .frame(width: 160, height: 160)
                .glassEffect(.regular, in: .circle)
                Text(hud).font(.callout).foregroundStyle(.secondary)
            }
            .overlay { Button("Cancel") { session.stop() }.keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false) }
            .transition(.opacity.combined(with: .scale(0.96)))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
        }
    }

    private var hud: String? {
        switch session.phase {
        case .countdown: "Click where you want to type"
        case .waitingForFocus: "Waiting — click into another app"
        default: nil
        }
    }
}

/// Floating run controls and the finish message.
struct RunCapsule: View {
    @Environment(TypingSession.self) private var session
    @Namespace private var glass

    var body: some View {
        if session.showsCapsule {
            GlassEffectContainer(spacing: 12) {
                content
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .glassEffectID("run", in: glass)
            }
            .padding(.bottom, 24)
            .transition(.opacity.combined(with: .scale(0.96)))
        }
    }

    @ViewBuilder private var content: some View {
        switch session.phase {
        case .finished:
            Label(session.resultMessage, systemImage: "checkmark")
                .font(.callout).symbolEffect(.bounce, value: session.resultMessage)
        case .stopped:
            Label(session.resultMessage, systemImage: "stop.circle").font(.callout)
        default:
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: session.progressFraction).progressViewStyle(.linear).frame(width: 240)
                    Group {
                        if session.waitingForTarget {
                            Text("Bring \(session.targetName ?? "the app") to the front for bold")
                        } else if case .paused(auto: true) = session.phase {
                            Text("Click into another app to resume")
                        } else {
                            Text("\(session.keysDone.formatted()) of \(session.keysTotal.formatted()) keys · \(Stats.clock(session.secondsRemaining)) left")
                        }
                    }
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                    .contentTransition(.numericText())
                }
                Button(action: session.togglePause) {
                    Image(systemName: session.isPaused ? "play.fill" : "pause.fill")
                }
                .accessibilityLabel(session.isPaused ? "Resume" : "Pause")
                Button(role: .destructive, action: session.stop) { Image(systemName: "stop.fill") }
                    .accessibilityLabel("Stop")
            }
            .buttonStyle(.borderless)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.updatesFrequently)
        }
    }
}
