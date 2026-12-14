// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import SwiftUI

@MainActor
struct OnboardingView: View {
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var signInSheetProvider: AccountProvider?

    var body: some View {
        ZStack {
            AstralLookBackdrop()

            ScrollView {
                VStack(alignment: .leading, spacing: lookStore.tokens.spacingLarge) {
                    brandHeader
                        .padding(.top, lookStore.tokens.spacingLarge)

                    VStack(alignment: .leading, spacing: lookStore.tokens.spacingMedium) {
                        Text("Connect a Music Service")
                            .font(.headline)
                            .astralTitleStyle(tokens: lookStore.tokens)
                            .foregroundColor(lookStore.tokens.primaryText)
                            .accessibilityAddTraits(.isHeader)

                        ForEach(AccountProvider.allCases, id: \.self) { provider in
                            providerButton(for: provider)
                        }
                    }

                    footnoteNotice
                        .padding(.top, lookStore.tokens.spacingSmall)
                }
                .padding(.horizontal, lookStore.tokens.spacingLarge)
                .padding(.bottom, lookStore.tokens.spacingLarge)
            }
        }
        .sheet(item: $signInSheetProvider) { provider in
            ProviderSignInSheetView(provider: provider)
                .environmentObject(session)
                .environmentObject(playback)
                .environmentObject(lookStore)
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

    private func providerButton(for provider: AccountProvider) -> some View {
        Button {
            if provider.signInURL != nil {
                signInSheetProvider = provider
            } else {
                session.signIn(provider: provider)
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
        .accessibilityLabel("Continue with \(provider.displayName)")
        .accessibilityHint(
            provider.signInURL != nil
                ? "Opens a live WebKit sign-in sheet for \(provider.displayName). \(provider.subtitle)"
                : "Continues with \(provider.displayName). \(provider.subtitle)"
        )
    }

    private var footnoteNotice: some View {
        HStack(alignment: .top, spacing: lookStore.tokens.spacingSmall) {
            Image(systemName: "info.circle")
                .font(.footnote)
                .foregroundColor(lookStore.tokens.secondaryText)
                .padding(.top, 2)
                .accessibilityHidden(true)

            Text("Spotify and YouTube Music open a live WebKit sign-in sheet. Catalog browsing and playback remain in V1 mock mode until Astral Core wiring is connected.")
                .font(.footnote)
                .foregroundColor(lookStore.tokens.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
