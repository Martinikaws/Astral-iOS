// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Round 4 User Profile and Friend Activity views backed by SocialStore (Agy1-owned protocol).
// Zero sample data in Release builds.

import Foundation
import SwiftUI

@MainActor
struct UserProfileRouteView: View {
    /// `nil` loads the signed-in account's own profile; non-nil loads a specific user profile.
    let userID: String?

    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var social: SocialStore
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.tabletPageBottomClearance) private var tabletPageBottomClearance

    @State private var isShareQRPresented: Bool = false

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var activeProfile: UserProfileSnapshot? {
        userID == nil ? social.currentUserProfile : social.viewedProfile
    }

    var body: some View {
        let effectiveBottomClearance = tabletMetrics.usesTabletPageAdaptations ? tabletPageBottomClearance : 0

        ZStack {
            AstralLookBackdrop()

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: tokens.spacingLarge) {
                    if social.isLoadingProfile && activeProfile == nil {
                        HStack(spacing: tokens.spacingSmall) {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .tint(tokens.accent)
                            Text("Loading profile…")
                                .font(.subheadline)
                                .foregroundColor(tokens.secondaryText)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 32)
                    } else if let profile = activeProfile {
                        profileHeader(profile)
                        if !profile.publicPlaylists.isEmpty {
                            publicPlaylistsSection(profile.publicPlaylists)
                        }
                    } else if let error = social.profileError, !error.isEmpty {
                        errorCard(error)
                    } else {
                        unavailableCard
                    }
                }
                .padding(.horizontal, tokens.spacingMedium)
                .padding(.top, tokens.spacingSmall)
                .padding(.bottom, tokens.spacingLarge + effectiveBottomClearance)
                .tabletCappedWidth(
                    TabletWindowMetrics.maxPageWidth,
                    enabled: tabletMetrics.usesTabletPageAdaptations
                )
            }
        }
        .navigationTitle(userID == nil ? "Profile" : (activeProfile?.displayName ?? "Profile"))
        .navigationBarTitleDisplayMode(.inline)
        .astralDarkNavigationBar()
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if let profile = activeProfile,
                   InboundLinkParser.canonicalShareURL(forSpotifyURI: "spotify:user:\(profile.id)") != nil {
                    Button {
                        isShareQRPresented = true
                    } label: {
                        Image(systemName: "qrcode")
                    }
                    .accessibilityLabel("Share profile QR code")
                }
            }
        }
        .sheet(isPresented: $isShareQRPresented) {
            if let profile = activeProfile,
               let url = InboundLinkParser.canonicalShareURL(forSpotifyURI: "spotify:user:\(profile.id)") {
                QRCodeShareSheetView(
                    title: profile.displayName,
                    subtitle: "Scan or share this Spotify profile link.",
                    shareURL: url
                )
            }
        }
        .task(id: userID ?? "self") {
            if let userID {
                await social.loadProfile(userID: userID)
            } else {
                await social.loadCurrentProfile()
            }
        }
    }

    private func profileHeader(_ profile: UserProfileSnapshot) -> some View {
        HStack(spacing: tokens.spacingMedium) {
            AstralArtworkView(
                url: profile.avatarURL,
                accentHex: 0x3B82F6,
                fallbackSystemImage: "person.crop.circle.fill",
                cornerRadius: 40,
                iconFontSize: 34,
                showsHairline: true
            )
            .frame(width: 80, height: 80)

            VStack(alignment: .leading, spacing: 4) {
                Text(profile.displayName)
                    .font(.title3.weight(.bold))
                    .foregroundColor(tokens.primaryText)
                    .lineLimit(2)

                if let plan = profile.planBadge, !plan.isEmpty {
                    Text(plan)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(tokens.onAccent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(tokens.accent))
                }

                let counts = [
                    profile.followersCount.map { "\($0) followers" },
                    profile.followingCount.map { "\($0) following" }
                ].compactMap { $0 }.joined(separator: " · ")

                if !counts.isEmpty {
                    Text(counts)
                        .font(.caption)
                        .foregroundColor(tokens.secondaryText)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(tokens.spacingMedium)
        .background(
            RoundedRectangle(cornerRadius: tokens.cardCornerRadius, style: .continuous)
                .fill(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
        )
    }

    private func publicPlaylistsSection(_ playlists: [MediaCardItem]) -> some View {
        VStack(alignment: .leading, spacing: tokens.spacingSmall) {
            Text("Public Playlists")
                .font(.headline)
                .foregroundColor(tokens.primaryText)

            ForEach(playlists) { card in
                Button {
                    router.push(
                        .collection(
                            id: card.id,
                            title: card.title,
                            subtitle: card.subtitle,
                            kind: card.kind,
                            accentHex: card.accentHex,
                            artworkURL: card.artworkURL
                        )
                    )
                } label: {
                    HStack(spacing: tokens.spacingMedium) {
                        AstralArtworkView(
                            url: card.artworkURL,
                            accentHex: card.accentHex,
                            fallbackSystemImage: "music.note.list",
                            cornerRadius: 8,
                            iconFontSize: 18,
                            showsHairline: false
                        )
                        .frame(width: 48, height: 48)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(card.title)
                                .font(.body.weight(.semibold))
                                .foregroundColor(tokens.primaryText)
                                .lineLimit(1)
                            if !card.subtitle.isEmpty {
                                Text(card.subtitle)
                                    .font(.caption)
                                    .foregroundColor(tokens.secondaryText)
                                    .lineLimit(1)
                            }
                        }

                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(tokens.secondaryText)
                    }
                    .padding(.horizontal, tokens.spacingMedium)
                    .padding(.vertical, tokens.spacingSmall)
                    .astralCardChrome(tokens: tokens)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func errorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message)
                .font(.subheadline)
                .foregroundColor(tokens.primaryText)
            Button("Try Again") {
                Task { @MainActor in
                    if let userID {
                        await social.loadProfile(userID: userID)
                    } else {
                        await social.loadCurrentProfile()
                    }
                }
            }
            .foregroundColor(tokens.accent)
        }
        .padding(tokens.spacingMedium)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: tokens.cardCornerRadius, style: .continuous)
                .fill(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
        )
    }

    private var unavailableCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(session.currentAccount?.displayName ?? session.selectedProvider.displayName, systemImage: "person.crop.circle")
                .font(.headline)
                .foregroundColor(tokens.primaryText)
            Text("Detailed provider profiles are not yet connected for this session.")
                .font(.subheadline)
                .foregroundColor(tokens.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(tokens.spacingMedium)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: tokens.cardCornerRadius, style: .continuous)
                .fill(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
        )
    }
}

@MainActor
struct FriendActivityRouteView: View {
    @EnvironmentObject private var social: SocialStore
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.tabletPageBottomClearance) private var tabletPageBottomClearance

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        ZStack {
            AstralLookBackdrop()

            List {
                if social.isLoadingActivity && social.friendActivity.isEmpty {
                    HStack(spacing: tokens.spacingSmall) {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(tokens.accent)
                        Text("Loading friend activity…")
                            .font(.subheadline)
                            .foregroundColor(tokens.secondaryText)
                    }
                    .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                } else if let error = social.activityError, !error.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(error)
                            .font(.subheadline)
                            .foregroundColor(tokens.primaryText)
                        Button("Try Again") {
                            Task { @MainActor in await social.loadFriendActivity() }
                        }
                        .foregroundColor(tokens.accent)
                    }
                    .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                } else if !social.isServiceAttached {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Friend Activity Unavailable", systemImage: "person.2")
                            .font(.headline)
                            .foregroundColor(tokens.primaryText)
                        Text("Friend Activity requires a connected Spotify social feed in Core.")
                            .font(.subheadline)
                            .foregroundColor(tokens.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                } else if social.friendActivity.isEmpty {
                    Text("No recent listening activity from friends right now.")
                        .font(.subheadline)
                        .foregroundColor(tokens.secondaryText)
                        .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                } else {
                    let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
                    ForEach(social.friendActivity) { entry in
                        friendActivityRow(entry, nowMs: nowMs)
                            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                            .listRowSeparatorTint(tokens.hairline)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .astralHideScrollContentBackground()
            .tabletCappedWidth(
                TabletWindowMetrics.maxPageWidth,
                enabled: tabletMetrics.usesTabletPageAdaptations
            )
        }
        .navigationTitle("Friend Activity")
        .navigationBarTitleDisplayMode(.inline)
        .astralDarkNavigationBar()
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if social.isServiceAttached {
                    Button {
                        Task { @MainActor in await social.loadFriendActivity() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(social.isLoadingActivity)
                    .accessibilityLabel("Refresh friend activity")
                }
            }
        }
        .task {
            await social.loadFriendActivity()
        }
    }

    private func friendActivityRow(_ entry: FriendActivityEntry, nowMs: Int64) -> some View {
        Button {
            router.push(.userProfile(userID: entry.userID))
        } label: {
            HStack(spacing: tokens.spacingMedium) {
                AstralArtworkView(
                    url: entry.avatarURL,
                    accentHex: 0x6366F1,
                    fallbackSystemImage: "person.fill",
                    cornerRadius: 22,
                    iconFontSize: 18,
                    showsHairline: false
                )
                .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(entry.displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(tokens.primaryText)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(FriendActivityUILogic.formatRelativeTime(timestampMs: entry.timestampMs, nowMs: nowMs))
                            .font(.caption2)
                            .foregroundColor(tokens.secondaryText)
                    }

                    Text(entry.trackTitle)
                        .font(.caption.weight(.medium))
                        .foregroundColor(tokens.primaryText)
                        .lineLimit(1)

                    let detail = [entry.artistName, entry.contextName ?? ""]
                        .filter { !$0.isEmpty }
                        .joined(separator: " · ")
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.caption2)
                            .foregroundColor(tokens.secondaryText)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
