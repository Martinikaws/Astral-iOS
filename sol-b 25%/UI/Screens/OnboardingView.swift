// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI

@MainActor
struct OnboardingView: View {
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @EnvironmentObject private var passStore: PassTransferStore
    @EnvironmentObject private var storage: AppStorageStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.tabletMetrics) private var tabletMetrics

    @State private var signInSheetProvider: AccountProvider?

    var body: some View {
        ZStack {
            AstralLookBackdrop()

            ScrollView {
                VStack(alignment: .leading, spacing: lookStore.tokens.spacingLarge) {
                    brandHeader
                        .padding(.top, lookStore.tokens.spacingLarge)

                    if let notice = session.restoreNotice {
                        restoreNoticeCard(notice)
                    }

                    VStack(alignment: .leading, spacing: lookStore.tokens.spacingMedium) {
                        Text("Connect a Music Service")
                            .font(.headline)
                            .astralTitleStyle(tokens: lookStore.tokens)
                            .foregroundColor(lookStore.tokens.primaryText)
                            .accessibilityAddTraits(.isHeader)

                        ForEach(AccountProvider.selectable, id: \.self) { provider in
                            providerButton(for: provider)
                        }

                        passTransferButton
                    }

                    footnoteNotice
                        .padding(.top, lookStore.tokens.spacingSmall)
                }
                .padding(.horizontal, lookStore.tokens.spacingLarge)
                .padding(.bottom, lookStore.tokens.spacingLarge)
                .tabletCappedWidth(
                    TabletWindowMetrics.welcomeColumnWidth,
                    enabled: tabletMetrics.isPadIdiom && tabletMetrics.isLarge
                )
            }
        }
        .sheet(item: $signInSheetProvider, onDismiss: {
            session.isSignInSheetPresented = false
            if session.authStage != .signedIn {
                session.cancelSignIn()
            }
        }) { provider in
            ProviderSignInSheetView(provider: provider)
                .environmentObject(session)
                .environmentObject(playback)
                .environmentObject(lookStore)
        }
        .sheet(isPresented: $passStore.isReceiveSheetPresented) {
            PassReceiveSheetView()
                .environmentObject(passStore)
                .environmentObject(storage)
                .environmentObject(lookStore)
                .environmentObject(session)
        }
    }

    private var brandHeader: some View {
        VStack(alignment: .leading, spacing: lookStore.tokens.spacingMedium) {
            ZStack {
                RoundedRectangle(cornerRadius: lookStore.tokens.cardCornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                lookStore.tokens.resolvedElevatedSurface(reduceTransparency: reduceTransparency),
                                lookStore.tokens.resolvedSurface(reduceTransparency: reduceTransparency)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 64, height: 64)
                    .overlay(
                        RoundedRectangle(cornerRadius: lookStore.tokens.cardCornerRadius, style: .continuous)
                            .stroke(lookStore.tokens.accent.opacity(0.4), lineWidth: 1)
                    )

                Image(systemName: "sparkles")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundColor(lookStore.tokens.accent)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: lookStore.tokens.spacingSmall) {
                Text("Astral")
                    .font(.largeTitle)
                    .astralTitleStyle(tokens: lookStore.tokens)
                    .foregroundColor(lookStore.tokens.primaryText)
                    .accessibilityAddTraits(.isHeader)

                Text("Your music library, playback, and discovery unified in one place.")
                    .font(.body)
                    .foregroundColor(lookStore.tokens.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func restoreNoticeCard(_ notice: SessionStore.RestoreNotice) -> some View {
        VStack(alignment: .leading, spacing: lookStore.tokens.spacingSmall) {
            HStack(alignment: .top, spacing: lookStore.tokens.spacingSmall) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(lookStore.tokens.accent)
                    .padding(.top, 2)
                    .accessibilityHidden(true)

                Text(notice.message)
                    .font(.subheadline)
                    .foregroundColor(lookStore.tokens.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    session.dismissRestoreNotice()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(lookStore.tokens.secondaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss notice")
            }

            if notice.canRetryRestore {
                Button {
                    session.retryRestoreSession()
                } label: {
                    Text("Retry Restore")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(lookStore.tokens.onAccent)
                        .padding(.horizontal, lookStore.tokens.spacingMedium)
                        .frame(minHeight: 44)
                        .background(
                            RoundedRectangle(cornerRadius: lookStore.tokens.controlCornerRadius, style: .continuous)
                                .fill(lookStore.tokens.accent)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: lookStore.tokens.controlCornerRadius, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Retry restoring \(notice.provider.displayName) session")
                .accessibilityHint("Attempts to reconnect your saved session without signing in again")
            }
        }
        .padding(lookStore.tokens.spacingMedium)
        .frame(maxWidth: .infinity, alignment: .leading)
        .astralCardChrome(tokens: lookStore.tokens)
    }

    private func providerButton(for provider: AccountProvider) -> some View {
        Button {
            if provider.coreSite != nil {
                // Unmount the background WKWebView host before the sheet presents the same view.
                session.isSignInSheetPresented = true
                // Creates the core service for this provider and starts its interactive sign-in;
                // the sheet then hosts that service's own web view.
                if session.beginSignIn(provider: provider) != nil {
                    signInSheetProvider = provider
                } else {
                    session.isSignInSheetPresented = false
                }
            } else {
                session.signInOffline()
            }
        } label: {
            HStack(
                alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center,
                spacing: lookStore.tokens.spacingMedium
            ) {
                ZStack {
                    RoundedRectangle(cornerRadius: lookStore.tokens.controlCornerRadius, style: .continuous)
                        .fill(lookStore.tokens.resolvedElevatedSurface(reduceTransparency: reduceTransparency))
                        .frame(width: 44, height: 44)

                    Image(systemName: provider.systemImage)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(lookStore.tokens.accent)
                }
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.displayName)
                        .font(.headline)
                        .foregroundColor(lookStore.tokens.primaryText)
                        .multilineTextAlignment(.leading)

                    Text(provider.subtitle)
                        .font(.subheadline)
                        .foregroundColor(lookStore.tokens.secondaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(lookStore.tokens.secondaryText)
                    .accessibilityHidden(true)
            }
            .padding(lookStore.tokens.spacingMedium)
            .astralCardChrome(tokens: lookStore.tokens)
            .contentShape(RoundedRectangle(cornerRadius: lookStore.tokens.cardCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(session.isSigningOut)
        .opacity(session.isSigningOut ? 0.5 : 1.0)
        .accessibilityLabel("Continue with \(provider.displayName)")
        .accessibilityHint(
            session.isSigningOut
                ? "Signing out of the previous account, please wait"
                : (
                    provider.coreSite != nil
                        ? "Opens the \(provider.displayName) sign-in page. \(provider.subtitle)"
                        : "Continues with \(provider.displayName). \(provider.subtitle)"
                )
        )
    }

    private var passTransferButton: some View {
        Button {
            passStore.isReceiveSheetPresented = true
        } label: {
            HStack(spacing: lookStore.tokens.spacingMedium) {
                ZStack {
                    RoundedRectangle(cornerRadius: lookStore.tokens.controlCornerRadius, style: .continuous)
                        .fill(lookStore.tokens.resolvedElevatedSurface(reduceTransparency: reduceTransparency))
                        .frame(width: 44, height: 44)

                    Image(systemName: "qrcode")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(lookStore.tokens.accent)
                }
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Use Another Device (Pass)")
                        .font(.headline)
                        .foregroundColor(lookStore.tokens.primaryText)
                    Text("Transfer settings and sign-in from another Astral device on your Wi-Fi.")
                        .font(.subheadline)
                        .foregroundColor(lookStore.tokens.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(lookStore.tokens.secondaryText)
                    .accessibilityHidden(true)
            }
            .padding(lookStore.tokens.spacingMedium)
            .astralCardChrome(tokens: lookStore.tokens)
            .contentShape(RoundedRectangle(cornerRadius: lookStore.tokens.cardCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(session.isSigningOut)
        .accessibilityLabel("Use another device with Pass")
    }

    private var footnoteNotice: some View {
        HStack(alignment: .top, spacing: lookStore.tokens.spacingSmall) {
            Image(systemName: "info.circle")
                .font(.footnote)
                .foregroundColor(lookStore.tokens.secondaryText)
                .padding(.top, 2)
                .accessibilityHidden(true)

            Text("You sign in on the provider's own page. Astral never sees your password and keeps the session in this app's web storage. Provider playback runs in that page's player, so it may pause when the app is in the background.")
                .font(.footnote)
                .foregroundColor(lookStore.tokens.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
