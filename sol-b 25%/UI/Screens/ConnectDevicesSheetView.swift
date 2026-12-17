// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Round 4 Devices / Spotify Connect + System AirPlay route picker sheet.
// Uses AVKit's AVRoutePickerView (iOS 11+) for native AirPlay/Bluetooth output selection
// and ConnectStore for Spotify Connect device enumeration, transfer, and remote volume.

import AVFoundation
import AVKit
import Foundation
import SwiftUI

#if canImport(UIKit)
import UIKit

struct SystemAudioRoutePickerButton: UIViewRepresentable {
    let tintColor: UIColor

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.tintColor = tintColor
        picker.activeTintColor = tintColor
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tintColor
        uiView.activeTintColor = tintColor
    }
}
#endif

@MainActor
struct ConnectDevicesSheetView: View {
    @EnvironmentObject private var connectStore: ConnectStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var currentOutputSummary: String = "This Device"
    @State private var volumeDrafts: [String: Double] = [:]

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        NavigationView {
            ZStack {
                AstralLookBackdrop()

                List {
                    if let error = connectStore.errorMessage, !error.isEmpty {
                        Section {
                            HStack(spacing: tokens.spacingSmall) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundColor(.orange)
                                Text(error)
                                    .font(.subheadline)
                                    .foregroundColor(tokens.primaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                        }
                    }

                    Section {
                        HStack(spacing: tokens.spacingMedium) {
                            Image(systemName: "airplayaudio")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(tokens.accent)
                                .frame(width: 28)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("AirPlay & Bluetooth")
                                    .font(.body.weight(.semibold))
                                    .foregroundColor(tokens.primaryText)
                                Text("Output: \(currentOutputSummary)")
                                    .font(.caption)
                                    .foregroundColor(tokens.secondaryText)
                            }

                            Spacer(minLength: 0)

                            #if canImport(UIKit)
                            SystemAudioRoutePickerButton(tintColor: UIColor(tokens.accent))
                                .frame(width: 36, height: 36)
                                .accessibilityLabel("Choose AirPlay or Bluetooth output")
                            #endif
                        }
                        .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                    } header: {
                        Text("System Audio Output")
                            .foregroundColor(tokens.secondaryText)
                    }

                    if connectStore.isServiceAttached {
                        connectDevicesSection
                    }
                }
                .listStyle(.insetGrouped)
                .astralHideScrollContentBackground()
            }
            .navigationTitle("Devices")
            .navigationBarTitleDisplayMode(.inline)
            .astralDarkNavigationBar()
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if connectStore.isServiceAttached {
                        Button {
                            Task { @MainActor in await connectStore.refreshDevices() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .disabled(connectStore.isRefreshing)
                        .accessibilityLabel("Refresh Connect devices")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                updateCurrentAudioRoute()
                await connectStore.refreshDevices()
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in
                updateCurrentAudioRoute()
            }
        }
        .navigationViewStyle(.stack)
    }

    @ViewBuilder
    private var connectDevicesSection: some View {
        Section {
            if connectStore.isRefreshing && connectStore.devices.isEmpty {
                HStack(spacing: tokens.spacingSmall) {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(tokens.accent)
                    Text("Looking for Spotify Connect devices…")
                        .font(.subheadline)
                        .foregroundColor(tokens.secondaryText)
                }
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            } else if connectStore.devices.isEmpty {
                Text("No Spotify Connect devices were found on your account right now.")
                    .font(.subheadline)
                    .foregroundColor(tokens.secondaryText)
                    .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            } else {
                ForEach(connectStore.devices) { device in
                    connectDeviceRow(device)
                        .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                        .listRowSeparatorTint(tokens.hairline)
                }
            }
        } header: {
            Text("Spotify Connect")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private func connectDeviceRow(_ device: ConnectDeviceDescriptor) -> some View {
        let isTransferring = connectStore.transferringDeviceID == device.id

        return VStack(alignment: .leading, spacing: 8) {
            Button {
                guard !device.isActive, connectStore.transferringDeviceID == nil else { return }
                Task { @MainActor in
                    await connectStore.transferPlayback(to: device)
                }
            } label: {
                HStack(spacing: tokens.spacingMedium) {
                    Image(systemName: ConnectUILogic.sfSymbolName(for: device.category))
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(device.isActive ? tokens.accent : tokens.secondaryText)
                        .frame(width: 28)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(device.name)
                            .font(.body.weight(device.isActive ? .semibold : .regular))
                            .foregroundColor(device.isActive ? tokens.accent : tokens.primaryText)
                            .lineLimit(1)

                        Text(device.isActive ? "Active device" : (device.isLocalDevice ? "This device" : "Tap to transfer playback"))
                            .font(.caption)
                            .foregroundColor(tokens.secondaryText)
                    }

                    Spacer(minLength: 0)

                    if isTransferring {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(tokens.accent)
                    } else if device.isActive {
                        Image(systemName: "waveform")
                            .foregroundColor(tokens.accent)
                            .accessibilityLabel("Currently playing")
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if device.isActive && !device.isLocalDevice && device.supportsVolume {
                let currentVal = volumeDrafts[device.id] ?? Double(device.volumePercent ?? 50)
                HStack(spacing: 8) {
                    Image(systemName: "speaker.fill")
                        .font(.caption)
                        .foregroundColor(tokens.secondaryText)
                    Slider(
                        value: Binding(
                            get: { currentVal },
                            set: { volumeDrafts[device.id] = $0 }
                        ),
                        in: 0...100,
                        step: 5,
                        onEditingChanged: { editing in
                            if !editing {
                                let target = Int((volumeDrafts[device.id] ?? currentVal).rounded())
                                Task { @MainActor in
                                    await connectStore.setVolume(target, for: device)
                                }
                            }
                        }
                    )
                    .tint(tokens.accent)
                    Image(systemName: "speaker.wave.3.fill")
                        .font(.caption)
                        .foregroundColor(tokens.secondaryText)
                }
                .accessibilityLabel("Remote volume for \(device.name)")
            }
        }
        .padding(.vertical, 2)
    }

    private func updateCurrentAudioRoute() {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        if let first = outputs.first {
            currentOutputSummary = first.portName.isEmpty ? first.portType.rawValue : first.portName
        } else {
            currentOutputSummary = "This Device"
        }
    }
}
