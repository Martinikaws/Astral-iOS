// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import SwiftUI

@MainActor
struct SettingsView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.tabletPageBottomClearance) private var tabletPageBottomClearance

    init() {}

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        ZStack {
            AstralLookBackdrop()

            settingsList
                .tabletCappedWidth(
                    TabletWindowMetrics.maxPageWidth,
                    enabled: tabletMetrics.usesTabletPageAdaptations
                )
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .astralDarkNavigationBar()
    }

    @ViewBuilder
    private var settingsList: some View {
        let baseList = List {
            accountSection
            appearanceSection
            playbackSection
            if AstralDiagnosticsConfig.isEnabled {
                diagnosticsSection
            }
            aboutSection
        }
        .listStyle(.insetGrouped)
        .astralHideScrollContentBackground()

        if tabletMetrics.usesTabletPageAdaptations {
            baseList
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if tabletPageBottomClearance > 0 {
                        Color.clear
                            .frame(height: tabletPageBottomClearance)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
        } else {
            baseList
        }
    }

    private var accountSection: some View {
        Section {
            if let account = session.currentAccount {
                accountHeaderRow(for: account)

                settingsInfoRow(title: "Provider", value: account.provider.displayName)
                settingsInfoRow(title: "Plan", value: account.planLabel)
            } else {
                settingsInfoRow(
                    title: "Account Status",
                    value: session.selectedProvider.displayName
                )
            }

            Button(role: .destructive) {
                playback.stopAndClear()
                library.clearAll()
                router.reset()
                session.signOut()
            } label: {
                Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
            }
            .accessibilityLabel("Sign Out")
            .accessibilityHint("Stops playback, clears the saved provider session and returns to sign-in")
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)
        } header: {
            Text("Account")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private func accountHeaderRow(for account: AccountSummary) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                    accountAvatar(for: account)
                    accountIdentity(for: account)
                }
            } else {
                HStack(spacing: tokens.spacingMedium) {
                    accountAvatar(for: account)
                    accountIdentity(for: account)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(account.handle.isEmpty ? account.displayName : "\(account.displayName), \(account.handle)")
        .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
        .listRowSeparatorTint(tokens.hairline)
    }

    private func accountAvatar(for account: AccountSummary) -> some View {
        ZStack {
            Circle()
                .fill(tokens.accent)
                .frame(width: 44, height: 44)

            Image(systemName: account.provider.systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(tokens.onAccent)
        }
        .accessibilityHidden(true)
    }

    private func accountIdentity(for account: AccountSummary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(account.displayName)
                .font(.headline)
                .foregroundColor(tokens.primaryText)

            Text(account.handle)
                .font(.subheadline)
                .foregroundColor(tokens.secondaryText)
        }
    }

    private var appearanceSection: some View {
        Section {
            ForEach(AstralLookID.allCases, id: \.self) { look in
                let isActive = lookStore.activeLook == look

                Button {
                    if look.isImplemented {
                        lookStore.selectLook(look)
                    }
                } label: {
                    Group {
                        if dynamicTypeSize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                                lookDescription(for: look)
                                lookStatusIndicator(for: look, isActive: isActive)
                            }
                        } else {
                            HStack(spacing: tokens.spacingMedium) {
                                lookDescription(for: look)
                                Spacer(minLength: tokens.spacingSmall)
                                lookStatusIndicator(for: look, isActive: isActive)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!look.isImplemented)
                .accessibilityLabel(lookAccessibilityLabel(for: look, isActive: isActive))
                .accessibilityHint(
                    look.isImplemented
                        ? "Applies the \(look.displayName) Look"
                        : "Planned for a future session and not yet selectable"
                )
                .accessibilityAddTraits(isActive ? .isSelected : [])
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                .listRowSeparatorTint(tokens.hairline)
            }
        } header: {
            Text("Appearance & Look")
                .foregroundColor(tokens.secondaryText)
        } footer: {
            Text("Astral Basic, Starry Night, and Squared are all available to switch live.")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private func lookDescription(for look: AstralLookID) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(look.displayName)
                .font(.body.weight(.semibold))
                .foregroundColor(
                    look.isImplemented ? tokens.primaryText : tokens.secondaryText
                )
                .multilineTextAlignment(.leading)

            Text(look.summary)
                .font(.caption)
                .foregroundColor(tokens.secondaryText)
                .multilineTextAlignment(.leading)
        }
    }

    @ViewBuilder
    private func lookStatusIndicator(for look: AstralLookID, isActive: Bool) -> some View {
        if look.isImplemented {
            if isActive {
                HStack(spacing: 6) {
                    Text("Active")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(tokens.accent)

                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(tokens.accent)
                        .accessibilityHidden(true)
                }
            } else {
                Text("Available")
                    .font(.caption)
                    .foregroundColor(tokens.secondaryText)
            }
        } else {
            Text("Coming next")
                .font(.caption2.weight(.semibold))
                .foregroundColor(tokens.secondaryText)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(tokens.resolvedElevatedSurface(reduceTransparency: reduceTransparency))
                )
        }
    }

    private var playbackSection: some View {
        Section {
            settingsInfoRow(title: "Audio Quality", value: "Auto (Coming soon)")
            settingsInfoRow(title: "Transitions & AutoMix", value: "Coming soon")
            settingsInfoRow(title: "Equalizer", value: "Coming soon")
        } header: {
            Text("Playback")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private var diagnosticsSection: some View {
        Section {
            SendLogsButton(source: "settings", style: .settingsRow)
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                .listRowSeparatorTint(tokens.hairline)
        } header: {
            Text("Diagnostics")
                .foregroundColor(tokens.secondaryText)
        } footer: {
            Text("Creates a redacted zip with recent app events, app and device info, current status, and any system crash diagnostics. Cookies, tokens, passwords, and e-mail addresses are never included.")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private var aboutSection: some View {
        let shortVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        let buildNumber = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        let versionLabel: String
        if let shortVersion, !shortVersion.isEmpty {
            if let buildNumber, !buildNumber.isEmpty {
                versionLabel = "Astral for iOS \(shortVersion) (\(buildNumber))"
            } else {
                versionLabel = "Astral for iOS \(shortVersion)"
            }
        } else {
            versionLabel = "Astral for iOS"
        }

        return Section {
            Text(versionLabel)
                .font(.body)
                .foregroundColor(tokens.primaryText)
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                .listRowSeparatorTint(tokens.hairline)

            Text("License: GPL-3.0")
                .font(.subheadline)
                .foregroundColor(tokens.secondaryText)
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                .listRowSeparatorTint(tokens.hairline)

            Text(connectionStatusDescription)
                .font(.subheadline)
                .foregroundColor(tokens.secondaryText)
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                .listRowSeparatorTint(tokens.hairline)
        } header: {
            Text("About")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private var connectionStatusDescription: String {
        if session.core != nil {
            return "Connected through the provider web player. Playback may pause in the background."
        }
        #if DEBUG
        return "Sample data mode (debug preview, no provider connected)"
        #else
        return "Not connected to a music provider."
        #endif
    }

    private func settingsInfoRow(title: String, value: String) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .foregroundColor(tokens.primaryText)

                    Text(value)
                        .font(.subheadline)
                        .foregroundColor(tokens.secondaryText)
                        .multilineTextAlignment(.leading)
                }
            } else {
                HStack {
                    Text(title)
                        .foregroundColor(tokens.primaryText)

                    Spacer(minLength: tokens.spacingSmall)

                    Text(value)
                        .font(.subheadline)
                        .foregroundColor(tokens.secondaryText)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
        .listRowSeparatorTint(tokens.hairline)
    }

    private func lookAccessibilityLabel(for look: AstralLookID, isActive: Bool) -> String {
        if look.isImplemented {
            return isActive
                ? "\(look.displayName) Look, Active"
                : "\(look.displayName) Look, Available"
        } else {
            return "\(look.displayName) Look, Coming next"
        }
    }
}
