import SwiftUI
import HumanTyperEngine

struct InspectorView: View {
    @Environment(TypingSession.self) private var session
    @AppStorage(AppDefaults.advancedExpanded) private var advancedExpanded = false

    var body: some View {
        Form {
            summary
            Section("Style") {
                Picker("Preset", selection: presetBinding) {
                    ForEach(Preset.named) { Text($0.rawValue).tag($0) }
                    Divider()
                    Text(Preset.custom.rawValue).tag(Preset.custom)
                }
                .pickerStyle(.menu)
            }
            Section {
                SliderRow(title: "Speed", valueText: "\(Int(session.profile.wpm)) WPM", value: custom(\.wpm),
                          range: Profile.wpmRange, step: 1, spoken: "\(Int(session.profile.wpm)) words per minute")
                SliderRow(title: "Rhythm Variation", value: custom(\.variation), range: Profile.percentRange, step: 1,
                          low: "Steady", high: "Uneven", spoken: describe(session.profile.variation, ["steady", "slightly uneven", "uneven", "very uneven"]))
            } header: { Text("Pace") } footer: {
                Text("Speed while typing, including corrections. Pauses add time.")
            }
            Section("Mistakes") {
                SliderRow(title: "Typos", valueText: typoText, value: custom(\.typos), range: Profile.typoRange, step: 0.5,
                          spoken: session.profile.typos == 0 ? "Off" : "\(typoNumber) typos per 100 words")
                SliderRow(title: "Catches Typos", value: custom(\.noticing), range: Profile.percentRange, step: 1,
                          low: "Later", high: "Right Away", spoken: describe(session.profile.noticing, ["much later", "a little later", "soon", "right away"]))
                    .disabled(session.profile.typos == 0)
            }
            Section("Pauses") {
                SliderRow(title: "Thinking", value: custom(\.thinking), range: Profile.percentRange, step: 1,
                          low: "None", high: "Often", spoken: describe(session.profile.thinking, ["none", "rare", "occasional", "often"]))
                Toggle("Pause after punctuation and new lines", isOn: custom(\.punctPauses))
            }
            Section {
                DisclosureGroup("Advanced", isExpanded: $advancedExpanded) {
                    Toggle("Speed Drift", isOn: custom(\.drift))
                    Toggle("Key Rollover", isOn: custom(\.rollover))
                    Picker("New Line Key", selection: custom(\.newlineKey)) {
                        ForEach(NewlineKey.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Text("Use Shift-Return for chat apps that send on Return.")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("Remove leading indentation", isOn: custom(\.stripIndent))
                }
            }
        }
        .formStyle(.grouped)
        .disabled(session.isRunActive)
    }

    // MARK: summary
    private var summary: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let e = session.estimate {
                Text(Stats.clock(e.duration))
                    .font(.system(.title2, design: .rounded, weight: .semibold)).monospacedDigit()
                    .contentTransition(.numericText())
                Text("\(e.typos) \(e.typos == 1 ? "typo" : "typos") · \(Int(e.effectiveWPM.rounded())) WPM with pauses")
                    .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    .contentTransition(.numericText())
            } else {
                Text("—").font(.system(.title2, design: .rounded, weight: .semibold)).foregroundStyle(.tertiary)
                Text("Paste text to see an estimate").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .animation(.smooth, value: session.estimate)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Estimate")
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 0, trailing: 4))
    }

    // MARK: bindings
    /// Moving any style control switches the preset to Custom.
    private func custom<V>(_ keyPath: WritableKeyPath<Profile, V>) -> Binding<V> {
        Binding(
            get: { session.profile[keyPath: keyPath] },
            set: { session.profile[keyPath: keyPath] = $0; session.profile.preset = .custom }
        )
    }

    private var presetBinding: Binding<Preset> {
        Binding(
            get: { session.profile.preset },
            set: { if $0 == .custom { session.profile.preset = .custom } else { session.profile.apply($0) } }
        )
    }

    private var typoNumber: String {
        let t = session.profile.typos
        return t == t.rounded() ? String(Int(t)) : String(format: "%.1f", t)
    }
    private var typoText: String { session.profile.typos == 0 ? "Off" : "\(typoNumber) per 100 words" }

    private func describe(_ v: Double, _ words: [String]) -> String { words[min(3, Int(v / 25.01))] }
}

/// Label and value on one line, slider beneath, end labels under the track. One alignment edge for every row.
private struct SliderRow: View {
    let title: LocalizedStringKey
    var valueText: String?
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    var low: String?
    var high: String?
    let spoken: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let valueText {
                LabeledContent(title) {
                    Text(valueText).monospacedDigit().contentTransition(.numericText())
                }
            } else {
                Text(title)
            }
            // No `step:` here: it would draw a tick for every value. Snap in the binding instead.
            Slider(value: Binding(get: { value }, set: { value = ($0 / step).rounded() * step }), in: range) { Text(title) }
                .labelsHidden()
                .accessibilityValue(spoken)
            if low != nil || high != nil {
                HStack {
                    Text(low ?? ""); Spacer(); Text(high ?? "")
                }
                .font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
    }
}
