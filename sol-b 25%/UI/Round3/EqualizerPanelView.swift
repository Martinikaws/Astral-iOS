// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Round 3 equalizer panel bound to EqualizerPref (sol-c 25%/Storage/EqualizerAndAudioEffects.swift).

import SwiftUI

@MainActor
struct EqualizerPanelView: View {
    @ObservedObject var pref: EqualizerPref
    @State private var presetName = ""
    @State private var showSaveAlert = false

    private static func presetTitle(_ p: EqPreset) -> String {
        p.rawValue.replacingOccurrences(of: "_", with: " ").capitalized
    }

    private static func freqLabel(_ hz: Float) -> String {
        hz >= 1000 ? "\(Int(hz / 1000)) kHz" : "\(Int(hz)) Hz"
    }

    private static func dbLabel(_ db: Float) -> String {
        String(format: "%+.1f dB", Double(db))
    }

    private var enabledBinding: Binding<Bool> {
        Binding(get: { pref.enabled }, set: { pref.setEnabled($0) })
    }

    private var presetBinding: Binding<EqPreset> {
        Binding(get: { pref.preset }, set: { pref.setPreset($0) })
    }

    var body: some View {
        Form {
            Section {
                Toggle("Equalizer", isOn: enabledBinding)
                    .accessibilityHint("Turns the equalizer on or off for this output")
            }
            Section(header: Text("Preset")) {
                Picker("Preset", selection: presetBinding) {
                    ForEach(EqPreset.allCases, id: \.self) { p in
                        Text(Self.presetTitle(p)).tag(p)
                    }
                }
                ForEach(pref.userPresets) { up in
                    Button(up.name) { pref.applyCurve(gains: up.gains, preamp: up.preamp) }
                        .accessibilityLabel("Apply saved preset \(up.name)")
                }
                .onDelete { idx in
                    idx.map { pref.userPresets[$0].id }.forEach { pref.deleteUserPreset(id: $0) }
                }
                Button("Save current as preset") { presetName = ""; showSaveAlert = true }
                Button("Reset to flat") { pref.reset() }
            }
            Section(header: Text("Preamp")) {
                gainRow(
                    label: "Preamp", value: pref.preamp,
                    range: EqBands.preampMinDB...EqBands.preampMaxDB
                ) { pref.setPreamp($0, save: false) }
            }
            Section(header: Text("Bands")) {
                ForEach(0..<EqBands.count, id: \.self) { i in
                    gainRow(
                        label: Self.freqLabel(EqBands.frequencies[i]), value: pref.gains[i],
                        range: EqBands.minDB...EqBands.maxDB
                    ) { pref.setGain(band: i, db: $0, save: false) }
                }
            }
        }
        .navigationTitle("Equalizer")
        .alert(isPresented: $showSaveAlert) {
            // iOS 15 has no text-field alert in SwiftUI; save with an auto name instead.
            Alert(
                title: Text("Save preset"),
                message: Text("Saves the current curve as \"My preset \(pref.userPresets.count + 1)\"."),
                primaryButton: .default(Text("Save")) {
                    _ = pref.saveUserPreset(
                        name: "My preset \(pref.userPresets.count + 1)",
                        gains: pref.gains, preamp: pref.preamp)
                },
                secondaryButton: .cancel())
        }
    }

    private func gainRow(
        label: String, value: Float, range: ClosedRange<Float>,
        set: @escaping (Float) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                Spacer()
                Text(Self.dbLabel(value)).foregroundColor(.secondary).monospacedDigit()
            }
            Slider(
                value: Binding(get: { value }, set: set), in: range, step: 0.5,
                onEditingChanged: { editing in if !editing { pref.saveOverrides() } }
            )
            .accessibilityLabel(label)
            .accessibilityValue(Self.dbLabel(value))
        }
        .opacity(pref.enabled ? 1 : 0.5)
    }
}

#if DEBUG
struct EqualizerPanelView_Previews: PreviewProvider {
    static var previews: some View {
        NavigationView {
            EqualizerPanelView(pref: EqualizerPref(store: InMemoryPreferenceStore()))
        }
        .navigationViewStyle(.stack)
    }
}
#endif
