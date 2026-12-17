// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Round 5 Pass transfer UI: Receive QR flow (Onboarding + Settings) and Send QR/link confirmation flow.

import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Pass Receive Sheet (Show QR on Receiving Device)

@MainActor
struct PassReceiveSheetView: View {
    @EnvironmentObject private var passStore: PassTransferStore
    @EnvironmentObject private var storage: AppStorageStore
    @EnvironmentObject private var lookStore: LookStore
    @EnvironmentObject private var session: SessionStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var copiedLink: Bool = false

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var deviceDisplayName: String {
        #if canImport(UIKit)
        return UIDevice.current.name
        #else
        return "iOS Device"
        #endif
    }

    var body: some View {
        NavigationView {
            ZStack {
                AstralLookBackdrop()

                ScrollView {
                    VStack(spacing: tokens.spacingLarge) {
                        switch passStore.state {
                        case .idle:
                            VStack(spacing: tokens.spacingMedium) {
                                ProgressView()
                                    .progressViewStyle(.circular)
                                    .tint(tokens.accent)
                                Text("Starting local receiver…")
                                    .font(.subheadline)
                                    .foregroundColor(tokens.secondaryText)
                            }
                            .padding(.top, 40)

                        case .receiving(let invite, let expiresAt):
                            receivingContent(invite: invite, expiresAt: expiresAt)

                        case .sending(let targetName):
                            VStack(spacing: tokens.spacingMedium) {
                                ProgressView()
                                    .progressViewStyle(.circular)
                                    .tint(tokens.accent)
                                Text("Sending to \(targetName)…")
                                    .font(.headline)
                                    .foregroundColor(tokens.primaryText)
                            }
                            .padding(.top, 40)

                        case .completed(let summary):
                            completedCard(summary: summary)

                        case .failed(let message):
                            failedCard(message: message)
                        }
                    }
                    .padding(tokens.spacingLarge)
                }
            }
            .navigationTitle("Receive with Pass")
            .navigationBarTitleDisplayMode(.inline)
            .astralDarkNavigationBar()
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") {
                        passStore.dismissReceiveSheet()
                        dismiss()
                    }
                }
            }
            .task {
                await startReceiving()
            }
            .onDisappear {
                passStore.coordinator.stopReceiving()
            }
        }
        .navigationViewStyle(.stack)
    }

    private func startReceiving() async {
        let storageRef = storage
        let lookRef = lookStore
        let sessionRef = session
        await passStore.coordinator.startReceiving(
            deviceName: deviceDisplayName,
            preferenceStore: storageRef.coordinator.preferences,
            extensionsDirectory: storageRef.coordinator.directories.extensionsRoot,
            applyCookies: { cookies in
                await PassWebKitCookieBridge.applySpotifyCookies(cookies)
            },
            onApplied: { summary in
                lookRef.reloadFromSettings()
                if summary.hasSessionCookies {
                    sessionRef.restoreAfterPassTransfer(provider: .spotify)
                }
            }
        )
    }

    private func receivingContent(invite: PassInvite, expiresAt: Date) -> some View {
        VStack(spacing: tokens.spacingMedium) {
            Text("Scan from your other Astral device")
                .font(.headline)
                .foregroundColor(tokens.primaryText)
                .multilineTextAlignment(.center)

            Text("Both devices must be on the same Wi-Fi network. Transfers are end-to-end encrypted on your local network.")
                .font(.subheadline)
                .foregroundColor(tokens.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            #if canImport(UIKit)
            if let cgImage = PassQRImageRenderer.render(invite: invite, scale: 10.0) {
                Image(uiImage: UIImage(cgImage: cgImage))
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 220, height: 220)
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.white)
                    )
                    .accessibilityLabel("Pass transfer QR code for \(invite.name)")
            }
            #endif

            VStack(spacing: 4) {
                Text("\(invite.name) · \(invite.host):\(invite.port)")
                    .font(.caption.monospaced())
                    .foregroundColor(tokens.secondaryText)
                Text("Expires at \(expiresAt.formatted(date: .omitted, time: .shortened))")
                    .font(.caption)
                    .foregroundColor(tokens.secondaryText)
            }

            Button {
                #if canImport(UIKit)
                UIPasteboard.general.string = invite.toText()
                copiedLink = true
                #endif
            } label: {
                Label(copiedLink ? "Invite Link Copied" : "Copy Pass Link", systemImage: copiedLink ? "checkmark" : "doc.on.doc")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(tokens.onAccent)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 44)
                    .background(
                        RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                            .fill(tokens.accent)
                    )
            }
            .buttonStyle(.plain)
        }
    }

    private func completedCard(summary: PassTransferSummary) -> some View {
        VStack(spacing: tokens.spacingMedium) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 44))
                .foregroundColor(tokens.accent)

            Text("Transfer Applied")
                .font(.title3.weight(.semibold))
                .foregroundColor(tokens.primaryText)

            Text(
                "Received from \(summary.peerName.isEmpty ? "another device" : summary.peerName): " +
                "\(summary.preferenceSuiteCount) preference group(s)" +
                (summary.hasSessionCookies ? " and Spotify session cookies." : ".")
            )
            .font(.subheadline)
            .foregroundColor(tokens.secondaryText)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)

            Button("Continue") {
                passStore.dismissReceiveSheet()
                dismiss()
            }
            .font(.body.weight(.semibold))
            .foregroundColor(tokens.onAccent)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                    .fill(tokens.accent)
            )
            .buttonStyle(.plain)
        }
        .padding(tokens.spacingMedium)
        .astralCardChrome(tokens: tokens)
    }

    private func failedCard(message: String) -> some View {
        VStack(spacing: tokens.spacingMedium) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 38))
                .foregroundColor(.orange)

            Text("Transfer Failed")
                .font(.headline)
                .foregroundColor(tokens.primaryText)

            Text(message)
                .font(.subheadline)
                .foregroundColor(tokens.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button("Try Again") {
                Task { @MainActor in
                    await startReceiving()
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundColor(tokens.onAccent)
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                    .fill(tokens.accent)
            )
            .buttonStyle(.plain)
        }
        .padding(tokens.spacingMedium)
        .astralCardChrome(tokens: tokens)
    }
}

// MARK: - Pass Send Sheet (Scan QR / Paste Link + Explicit Confirmation)

@MainActor
struct PassSendSheetView: View {
    @EnvironmentObject private var passStore: PassTransferStore
    @EnvironmentObject private var storage: AppStorageStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var linkInput: String = ""
    @State private var parsedInvite: PassInvite?
    @State private var parseError: String?
    @State private var isQRScannerPresented: Bool = false

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var deviceDisplayName: String {
        #if canImport(UIKit)
        return UIDevice.current.name
        #else
        return "iOS Device"
        #endif
    }

    var body: some View {
        NavigationView {
            ZStack {
                AstralLookBackdrop()

                List {
                    if let error = parseError, !error.isEmpty {
                        Section {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .font(.subheadline)
                                .foregroundColor(.orange)
                                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                        }
                    }

                    switch passStore.state {
                    case .sending(let targetName):
                        Section {
                            HStack(spacing: tokens.spacingMedium) {
                                ProgressView()
                                    .progressViewStyle(.circular)
                                    .tint(tokens.accent)
                                Text("Encrypting and sending to \(targetName)…")
                                    .font(.subheadline)
                                    .foregroundColor(tokens.primaryText)
                            }
                            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                        }

                    case .completed(let summary):
                        Section {
                            VStack(alignment: .leading, spacing: 6) {
                                Label("Sent to \(summary.peerName.isEmpty ? "Device" : summary.peerName)", systemImage: "checkmark.circle.fill")
                                    .font(.headline)
                                    .foregroundColor(tokens.accent)
                                Text("Preferences, custom themes, extensions, and active Spotify session cookies were transferred securely over your local network.")
                                    .font(.caption)
                                    .foregroundColor(tokens.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.vertical, 4)
                            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                        }

                    case .failed(let message):
                        Section {
                            VStack(alignment: .leading, spacing: 6) {
                                Label("Send Failed", systemImage: "exclamationmark.triangle.fill")
                                    .font(.headline)
                                    .foregroundColor(.orange)
                                Text(message)
                                    .font(.caption)
                                    .foregroundColor(tokens.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.vertical, 4)
                            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                        }

                    case .idle, .receiving:
                        if let invite = parsedInvite {
                            confirmationSection(for: invite)
                        } else {
                            inputSection
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .astralHideScrollContentBackground()
            }
            .navigationTitle("Send with Pass")
            .navigationBarTitleDisplayMode(.inline)
            .astralDarkNavigationBar()
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") {
                        passStore.dismissSendSheet()
                        dismiss()
                    }
                }
            }
            .onAppear {
                if let inbound = passStore.pendingInboundInvite {
                    parsedInvite = inbound
                }
            }
            .sheet(isPresented: $isQRScannerPresented) {
                QRScannerSheetView(title: "Scan Pass QR Code") { scanned in
                    handleScannedOrPasted(scanned)
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var inputSection: some View {
        Section {
            TextField("Paste orpheon://pass?… link", text: $linkInput)
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
                .foregroundColor(tokens.primaryText)
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                .listRowSeparatorTint(tokens.hairline)

            HStack(spacing: tokens.spacingMedium) {
                Button {
                    handleScannedOrPasted(linkInput)
                } label: {
                    Label("Continue", systemImage: "arrow.right.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(tokens.accent)
                }
                .buttonStyle(.plain)
                .disabled(linkInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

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
                }
            }
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
        } header: {
            Text("Target Device")
                .foregroundColor(tokens.secondaryText)
        } footer: {
            Text("Only private local-network Pass links are accepted. You will confirm the receiving device name before anything is sent.")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private func confirmationSection(for invite: PassInvite) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("Confirm Device")
                    .font(.headline)
                    .foregroundColor(tokens.primaryText)
                Text("Device name: \(invite.name.isEmpty ? "Unknown Device" : invite.name)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(tokens.accent)
                Text("Local address: \(invite.host):\(invite.port)")
                    .font(.caption.monospaced())
                    .foregroundColor(tokens.secondaryText)
                Text("Sending will transfer your Astral settings, extensions, and active Spotify web session cookies over an encrypted local connection.")
                    .font(.caption)
                    .foregroundColor(tokens.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            Button {
                Task { @MainActor in
                    await performSend(invite: invite)
                }
            } label: {
                Text("Confirm & Send")
                    .font(.body.weight(.semibold))
                    .foregroundColor(tokens.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(
                        RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                            .fill(tokens.accent)
                    )
            }
            .buttonStyle(.plain)
            .listRowBackground(Color.clear)

            Button("Choose a Different Device") {
                parsedInvite = nil
                passStore.pendingInboundInvite = nil
            }
            .foregroundColor(tokens.secondaryText)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
        } header: {
            Text("Review Before Sending")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private func handleScannedOrPasted(_ raw: String) {
        parseError = nil
        if let invite = PassInvite.parse(raw) {
            parsedInvite = invite
        } else {
            parseError = "Invalid Pass link or QR code. Only local-network v1 Pass invitations are accepted."
        }
    }

    private func performSend(invite: PassInvite) async {
        let cookies = await PassWebKitCookieBridge.collectSpotifyCookies()
        let payload = PassTransferCoordinator.collectPayload(
            deviceName: deviceDisplayName,
            preferenceStore: storage.coordinator.preferences,
            extensionsDirectory: storage.coordinator.directories.extensionsRoot,
            cookies: cookies
        )
        await passStore.coordinator.send(invite: invite, payload: payload)
    }
}
