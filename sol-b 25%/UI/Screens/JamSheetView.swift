// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Round 4 Jam sheet: start/availability check, join by link or QR scan, invite QR display/copy/share,
// live participant roster, host controls (guest controls toggle, remove participant, end Jam), leave Jam.

import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

@MainActor
struct JamSheetView: View {
    @EnvironmentObject private var jamStore: JamStore
    @EnvironmentObject private var nearbyJam: NearbyJamStore
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var inviteInput: String = ""
    @State private var isQRScannerPresented: Bool = false
    @State private var isInviteQRPresented: Bool = false
    @State private var shareURLItem: URL?
    @State private var copiedFeedback: Bool = false

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        NavigationView {
            ZStack {
                AstralLookBackdrop()

                List {
                    if let error = jamStore.errorMessage, !error.isEmpty {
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

                    if let active = jamStore.session {
                        activeJamSections(active)
                    } else {
                        idleJamSections
                    }
                }
                .listStyle(.insetGrouped)
                .astralHideScrollContentBackground()
            }
            .navigationTitle("Jam")
            .navigationBarTitleDisplayMode(.inline)
            .astralDarkNavigationBar()
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if jamStore.isServiceAttached {
                        Button {
                            Task { @MainActor in await jamStore.refresh() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .disabled(jamStore.isBusy)
                        .accessibilityLabel("Refresh Jam status")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                await jamStore.refresh()
                nearbyJam.syncJamSession(jamStore.session)
            }
            .onChange(of: jamStore.session) { updated in
                nearbyJam.syncJamSession(updated)
            }
            .onDisappear {
                if nearbyJam.manager.isScanning {
                    nearbyJam.manager.stopScanning()
                }
            }
            .sheet(isPresented: $isQRScannerPresented) {
                QRScannerSheetView(title: "Scan Jam QR Code") { scannedText in
                    inviteInput = scannedText
                    Task { @MainActor in
                        await jamStore.joinJam(inviteInput: scannedText)
                    }
                }
            }
            .sheet(isPresented: $isInviteQRPresented) {
                if let url = jamStore.session?.inviteURL {
                    QRCodeShareSheetView(
                        title: "Invite to Jam",
                        subtitle: "Scan with a phone camera or paste the link to join.",
                        shareURL: url
                    )
                }
            }
            .sheet(isPresented: Binding(
                get: { shareURLItem != nil },
                set: { if !$0 { shareURLItem = nil } }
            )) {
                #if canImport(UIKit)
                if let url = shareURLItem {
                    URLShareActivitySheet(url: url)
                }
                #endif
            }
        }
        .navigationViewStyle(.stack)
    }

    @ViewBuilder
    private var idleJamSections: some View {
        Section {
            if !jamStore.isServiceAttached {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Jam Unavailable", systemImage: "person.2.slash")
                        .font(.headline)
                        .foregroundColor(tokens.primaryText)
                    Text("Live Jam sessions require a signed-in Spotify account with Jam support enabled in Core.")
                        .font(.subheadline)
                        .foregroundColor(tokens.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            } else if JamUILogic.canStartJam(availability: jamStore.availability) {
                Button {
                    Task { @MainActor in await jamStore.startJam() }
                } label: {
                    HStack(spacing: tokens.spacingSmall) {
                        if jamStore.isBusy {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .tint(tokens.onAccent)
                        } else {
                            Image(systemName: "person.2.wave.2.fill")
                        }
                        Text("Start a Jam")
                            .font(.body.weight(.semibold))
                    }
                    .foregroundColor(tokens.onAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tokens.accent))
                }
                .buttonStyle(.plain)
                .disabled(jamStore.isBusy)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Cannot Start a Jam", systemImage: "lock.fill")
                        .font(.headline)
                        .foregroundColor(tokens.primaryText)
                    Text(jamStore.unavailableCopy(for: jamStore.availability))
                        .font(.subheadline)
                        .foregroundColor(tokens.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            }
        } header: {
            Text("Host")
                .foregroundColor(tokens.secondaryText)
        }

        if jamStore.isServiceAttached {
            Section {
                TextField("Paste Jam invite link or code", text: $inviteInput)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                    .foregroundColor(tokens.primaryText)
                    .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                    .listRowSeparatorTint(tokens.hairline)

                HStack(spacing: tokens.spacingSmall) {
                    Button {
                        Task { @MainActor in
                            await jamStore.joinJam(inviteInput: inviteInput)
                        }
                    } label: {
                        Label("Join Jam", systemImage: "arrow.right.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(tokens.accent)
                    }
                    .buttonStyle(.plain)
                    .disabled(jamStore.isBusy || inviteInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Spacer(minLength: 8)

                    if QRScannerCapabilities.isCameraScannerAvailable {
                        Button {
                            isQRScannerPresented = true
                        } label: {
                            Label("Scan QR", systemImage: "qrcode.viewfinder")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(tokens.accent)
                        }
                        .buttonStyle(.plain)
                        .disabled(jamStore.isBusy)
                    }
                }
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            } header: {
                Text("Join a Friend's Jam")
                    .foregroundColor(tokens.secondaryText)
            }

            nearbyGuestDiscoverySection
        }
    }

    private var nearbyGuestDiscoverySection: some View {
        let manager = nearbyJam.manager
        return Section {
            Toggle(
                "Discover Nearby Jams (Bluetooth)",
                isOn: Binding(
                    get: { manager.isScanning },
                    set: { enabled in
                        if enabled {
                            manager.startScanning()
                        } else {
                            manager.stopScanning()
                        }
                    }
                )
            )
            .tint(tokens.accent)
            .foregroundColor(tokens.primaryText)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            if let scanError = manager.scanError, !scanError.isEmpty {
                Label(scanError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundColor(.orange)
                    .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                    .listRowSeparatorTint(tokens.hairline)
            }

            if manager.isScanning {
                if manager.foundHosts.isEmpty {
                    HStack(spacing: tokens.spacingSmall) {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .controlSize(.small)
                            .tint(tokens.accent)
                        Text("Listening for nearby iOS & Android Jam hosts…")
                            .font(.caption)
                            .foregroundColor(tokens.secondaryText)
                    }
                    .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                } else {
                    ForEach(manager.foundHosts, id: \.token) { host in
                        Button {
                            Task { @MainActor in
                                await jamStore.joinJam(inviteInput: host.token)
                            }
                        } label: {
                            HStack(spacing: tokens.spacingSmall) {
                                Image(systemName: "dot.radiowaves.left.and.right")
                                    .foregroundColor(tokens.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text((host.name?.isEmpty == false ? host.name! : "Nearby Host"))
                                        .font(.body.weight(.semibold))
                                        .foregroundColor(tokens.primaryText)
                                    Text("Tap to join Jam")
                                        .font(.caption)
                                        .foregroundColor(tokens.secondaryText)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.right.circle")
                                    .foregroundColor(tokens.accent)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(jamStore.isBusy)
                        .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                        .listRowSeparatorTint(tokens.hairline)
                    }
                }
            }
        } header: {
            Text("Nearby Jam (Bluetooth)")
                .foregroundColor(tokens.secondaryText)
        } footer: {
            Text("Bluetooth scanning is opt-in and only runs while enabled here.")
                .foregroundColor(tokens.secondaryText)
        }
    }

    @ViewBuilder
    private func activeJamSections(_ active: JamSessionSnapshot) -> some View {
        Section {
            HStack(spacing: tokens.spacingMedium) {
                Image(systemName: "person.2.wave.2.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(tokens.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(active.hostDisplayName)'s Jam")
                        .font(.headline)
                        .foregroundColor(tokens.primaryText)
                    Text(active.sharedQueueCount > 0 ? "\(active.participants.count) listening · \(active.sharedQueueCount) in shared queue" : "\(active.participants.count) listening")
                        .font(.caption)
                        .foregroundColor(tokens.secondaryText)
                }
                Spacer(minLength: 0)
            }
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            if let inviteURL = active.inviteURL {
                HStack(spacing: tokens.spacingMedium) {
                    Button {
                        #if canImport(UIKit)
                        UIPasteboard.general.string = inviteURL.absoluteString
                        copiedFeedback = true
                        #endif
                    } label: {
                        Label(copiedFeedback ? "Copied" : "Copy Link", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(tokens.accent)
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 0)

                    Button {
                        shareURLItem = inviteURL
                    } label: {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(tokens.accent)
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 0)

                    Button {
                        isInviteQRPresented = true
                    } label: {
                        Label("QR Code", systemImage: "qrcode")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(tokens.accent)
                    }
                    .buttonStyle(.plain)
                }
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            }
        } header: {
            Text("Active Session")
                .foregroundColor(tokens.secondaryText)
        }

        if active.isCurrentUserHost {
            Section {
                Toggle(
                    "Let Guests Control Playback",
                    isOn: Binding(
                        get: { active.allowGuestControls },
                        set: { allowed in
                            Task { @MainActor in
                                await jamStore.setGuestControlsAllowed(allowed)
                            }
                        }
                    )
                )
                .tint(tokens.accent)
                .foregroundColor(tokens.primaryText)
                .disabled(jamStore.isBusy)
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                .listRowSeparatorTint(tokens.hairline)

                if let inviteURL = active.inviteURL {
                    Toggle(
                        "Advertise Nearby (Bluetooth)",
                        isOn: Binding(
                            get: { nearbyJam.manager.isAdvertising },
                            set: { enabled in
                                if enabled {
                                    nearbyJam.manager.startAdvertising(
                                        inviteLinkOrToken: inviteURL.absoluteString,
                                        hostName: active.hostDisplayName,
                                        sessionId: active.sessionID,
                                        sessionJoinToken: nil
                                    )
                                } else {
                                    nearbyJam.manager.stopAdvertising()
                                }
                            }
                        )
                    )
                    .tint(tokens.accent)
                    .foregroundColor(tokens.primaryText)
                    .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                    .listRowSeparatorTint(tokens.hairline)

                    if let advError = nearbyJam.manager.advertiseError, !advError.isEmpty {
                        Label(advError, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundColor(.orange)
                            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                            .listRowSeparatorTint(tokens.hairline)
                    }
                }
            } header: {
                Text("Host Controls")
                    .foregroundColor(tokens.secondaryText)
            } footer: {
                Text(NearbyJamInteroperability.hostLimitationNote)
                    .foregroundColor(tokens.secondaryText)
            }
        }

        Section {
            ForEach(jamStore.sortedParticipants) { member in
                HStack(spacing: tokens.spacingSmall) {
                    Image(systemName: member.isHost ? "crown.fill" : "person.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(member.isHost ? tokens.accent : tokens.secondaryText)
                        .frame(width: 24)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(member.displayName)
                            .font(.body.weight(member.isHost ? .semibold : .regular))
                            .foregroundColor(tokens.primaryText)
                        if member.isHost {
                            Text("Host")
                                .font(.caption)
                                .foregroundColor(tokens.accent)
                        } else if member.isCurrentUser {
                            Text("You")
                                .font(.caption)
                                .foregroundColor(tokens.secondaryText)
                        }
                    }

                    Spacer(minLength: 0)

                    if JamUILogic.canRemoveParticipant(actorIsHost: active.isCurrentUserHost, target: member) {
                        Button(role: .destructive) {
                            Task { @MainActor in
                                await jamStore.removeParticipant(member)
                            }
                        } label: {
                            Image(systemName: "person.badge.minus")
                                .foregroundColor(.red)
                        }
                        .buttonStyle(.plain)
                        .disabled(jamStore.isBusy)
                        .accessibilityLabel("Remove \(member.displayName) from Jam")
                    }
                }
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                .listRowSeparatorTint(tokens.hairline)
            }
        } header: {
            Text("Listeners")
                .foregroundColor(tokens.secondaryText)
        }

        Section {
            if active.isCurrentUserHost {
                Button(role: .destructive) {
                    Task { @MainActor in await jamStore.endJam() }
                } label: {
                    Label("End Jam", systemImage: "xmark.circle.fill")
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                .disabled(jamStore.isBusy)
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            } else {
                Button(role: .destructive) {
                    Task { @MainActor in await jamStore.leaveJam() }
                } label: {
                    Label("Leave Jam", systemImage: "rectangle.portrait.and.arrow.right")
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                .disabled(jamStore.isBusy)
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            }
        }
    }
}
