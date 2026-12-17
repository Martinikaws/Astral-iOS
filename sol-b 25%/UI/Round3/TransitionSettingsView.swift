// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Round 3 crossfade / AutoMix controls bound to AppSettings (sol-c 25%/Storage/SettingsStore.swift).

import SwiftUI

struct TransitionSettingsView: View {
    @ObservedObject var settings: AppSettings

    private var modeBinding: Binding<TransitionMode> {
        Binding(get: { settings.transitionMode }, set: { settings.transitionMode = $0 })
    }

    private var secondsBinding: Binding<Double> {
        Binding(
            get: { Double(settings.crossfadeSeconds) },
            set: { settings.crossfadeSeconds = Int($0.rounded()) })
    }

    private static let nextStyles = ["Cut", "Quick mix", "Full beat-matched mix"]

    private static func title(_ m: TransitionMode) -> String {
        switch m {
        case .off: return "Off"
        case .crossfade: return "Crossfade"
        case .automix: return "AutoMix"
        }
    }

    var body: some View {
        Form {
            Section(header: Text("Transition")) {
                Picker("Mode", selection: modeBinding) {
                    ForEach(TransitionMode.allCases, id: \.self) { Text(Self.title($0)).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("Transition mode")
            }
            if settings.transitionMode == .crossfade {
                Section(header: Text("Crossfade length")) {
                    HStack {
                        Text("Length")
                        Spacer()
                        Text("\(settings.crossfadeSeconds) s").foregroundColor(.secondary).monospacedDigit()
                    }
                    Slider(value: secondsBinding, in: 1...Double(AppSettings.maxCrossfadeSeconds), step: 1)
                        .accessibilityLabel("Crossfade length")
                        .accessibilityValue("\(settings.crossfadeSeconds) seconds")
                }
            }
            if settings.transitionMode == .automix {
                Section(header: Text("AutoMix")) {
                    Picker("When skipping to next", selection: Binding(
                        get: { settings.automixNextStyle },
                        set: { settings.automixNextStyle = $0 })
                    ) {
                        ForEach(0..<Self.nextStyles.count, id: \.self) { Text(Self.nextStyles[$0]).tag($0) }
                    }
                    Toggle("Keep album order", isOn: Binding(
                        get: { settings.automixAlbumOrder }, set: { settings.automixAlbumOrder = $0 }))
                    Toggle("Show AutoMix in player", isOn: Binding(
                        get: { settings.automixShowInPlayer }, set: { settings.automixShowInPlayer = $0 }))
                }
            }
        }
        .navigationTitle("Transitions")
    }
}

#if DEBUG
struct TransitionSettingsView_Previews: PreviewProvider {
    static var previews: some View {
        NavigationView {
            TransitionSettingsView(settings: AppSettings(store: InMemoryPreferenceStore()))
        }
        .navigationViewStyle(.stack)
    }
}
#endif
