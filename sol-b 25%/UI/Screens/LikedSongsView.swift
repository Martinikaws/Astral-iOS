// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
//
// Paged Liked Songs screen wired to `LibraryStore` (`AstralCoreService.likedTracks(offset:limit:)`).
// Supports phone and iPad adaptive layouts, pull-to-refresh, explicit loading/empty/unsupported/retry
// states, and never displays sample entries in Release builds.

import Foundation
import SwiftUI

private struct LikedSongsLoadKey: Equatable {
    let generation: Int
    let signInState: AstralCoreService.SignInState
}

@MainActor
struct LikedSongsView: View {
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.tabletPageBottomClearance) private var tabletPageBottomClearance
    @Environment(\.tabletVerticalScrollHandler) private var tabletVerticalScrollHandler

    init() {}

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var displayedTracks: [TrackItem] {
        #if DEBUG
        if library.isMock {
            return playback.likedTracks
        }
        #endif
        return library.likedSongsFeed.tracks
    }

    private var displayedTrackCount: Int {
        #if DEBUG
        if library.isMock {
            return playback.likedTracks.count
        }
        #endif
        return library.likedSongsFeed.totalCount ?? library.likedSongsFeed.tracks.count
    }

    private var heroSubtitle: String {
        #if DEBUG
        if library.isMock {
            return "Sample songs hearted in preview mode"
        }
        #endif
        if !library.canReadLibrary {
            return "Not available for \(library.providerName) yet"
        }
        return "Saved tracks in your \(library.providerName) library"
    }

    private var loadKey: LikedSongsLoadKey {
        LikedSongsLoadKey(generation: library.attachGeneration, signInState: library.signInState)
    }

    var body: some View {
        let effectiveBottomClearance = tabletMetrics.usesTabletPageAdaptations ? tabletPageBottomClearance : 0
        ZStack {
            AstralLookBackdrop()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    if tabletVerticalScrollHandler != nil {
                        TabletVerticalScrollProbe(coordinateSpace: "likedSongsTabletScroll")
                    }

                    LazyVStack(alignment: .leading, spacing: tokens.spacingLarge) {
                        heroBanner

                        if !displayedTracks.isEmpty {
                            playbackActionBar
                        }

                        contentSection

                        #if DEBUG
                        if library.isMock {
                            mockFooter
                        }
                        #endif
                    }
                    .padding(.horizontal, tokens.spacingMedium)
                    .padding(.top, tokens.spacingMedium)
                    .padding(.bottom, tokens.spacingLarge + effectiveBottomClearance)
                }
                .tabletCappedWidth(
                    TabletWindowMetrics.maxPageWidth,
                    enabled: tabletMetrics.usesTabletPageAdaptations
                )
            }
            .coordinateSpace(name: "likedSongsTabletScroll")
            .refreshable {
                await library.refreshLikedSongs()
            }
        }
        .navigationTitle("Liked Songs")
        .navigationBarTitleDisplayMode(.inline)
        .astralDarkNavigationBar()
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if !library.isMock && library.canReadLibrary {
                    Button {
                        library.loadLikedSongs(reset: true)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .foregroundColor(tokens.primaryText)
                            .accessibilityHidden(true)
                    }
                    .disabled(library.likedSongsFeed.isLoadingInitial)
                    .accessibilityLabel("Refresh Liked Songs")
                    .accessibilityHint("Reloads your Liked Songs from \(library.providerName)")
                }
            }
        }
        .task(id: loadKey) {
            library.loadLikedSongsIfNeeded()
        }
    }

    // MARK: - Hero & Actions

    private var heroBanner: some View {
        VStack(alignment: .leading, spacing: tokens.spacingMedium) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: tokens.spacingMedium) {
                    heroIcon
                    heroText
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: tokens.spacingMedium) {
                    heroIcon
                    heroText
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(tokens.spacingLarge)
        .background(
            RoundedRectangle(cornerRadius: tokens.cardCornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(hex: 0x3B5998),
                            reduceTransparency
                                ? tokens.resolvedSurface(reduceTransparency: true)
                                : Color(hex: 0x3B5998, alpha: 0.45)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: tokens.cardCornerRadius, style: .continuous)
                .stroke(tokens.showsCardHairline ? tokens.hairline : .clear, lineWidth: 1)
        )
    }

    private var heroIcon: some View {
        AstralArtworkView(
            url: nil,
            accentHex: 0x4A6FA5,
            fallbackSystemImage: "heart.fill",
            isCircular: false,
            cornerRadius: tokens.cardCornerRadius,
            iconFontSize: 30,
            showsHairline: true
        )
        .frame(width: 84, height: 84)
    }

    private var heroText: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("LIBRARY")
                .font(.caption2.weight(.bold))
                .foregroundColor(.white.opacity(reduceTransparency ? 1.0 : 0.85))

            Text("Liked Songs")
                .font(.title2)
                .astralTitleStyle(tokens: tokens)
                .foregroundColor(.white)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)

            Text(heroSubtitle)
                .font(.subheadline)
                .foregroundColor(.white.opacity(reduceTransparency ? 0.95 : 0.85))
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)

            if library.isMock || library.canReadLibrary {
                Text(displayedTrackCount == 1 ? "1 track" : "\(displayedTrackCount) tracks")
                    .font(.caption)
                    .foregroundColor(.white.opacity(reduceTransparency ? 0.90 : 0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var playbackActionBar: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: tokens.spacingSmall) {
                    playButton
                    shuffleButton
                }
            } else {
                HStack(spacing: tokens.spacingSmall) {
                    playButton
                    shuffleButton
                }
            }
        }
    }

    private var playButton: some View {
        Button {
            playback.playCollection(displayedTracks)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "play.fill")
                    .accessibilityHidden(true)
                Text("Play")
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
            }
            .foregroundColor(tokens.onAccent)
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                    .fill(tokens.accent)
            )
            .contentShape(RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play Liked Songs")
        .accessibilityHint("Starts playing from the first available liked song")
    }

    private var shuffleButton: some View {
        Button {
            playback.playCollection(displayedTracks.shuffled())
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "shuffle")
                    .accessibilityHidden(true)
                Text("Shuffle")
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
            }
            .foregroundColor(tokens.primaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                    .fill(tokens.resolvedElevatedSurface(reduceTransparency: reduceTransparency))
            )
            .overlay(
                RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                    .stroke(tokens.showsCardHairline ? tokens.hairline : .clear, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Shuffle Liked Songs")
        .accessibilityHint("Plays loaded liked songs in shuffled order")
    }

    // MARK: - States & Paged Track List

    @ViewBuilder
    private var contentSection: some View {
        let feed = library.likedSongsFeed

        #if DEBUG
        if library.isMock {
            if displayedTracks.isEmpty {
                stateCard(
                    systemImage: "heart",
                    title: "No Liked Songs Yet",
                    message: "Tap the heart button on any sample track to save it here.",
                    actionTitle: nil,
                    action: nil
                )
            } else {
                trackList(tracks: displayedTracks)
            }
        } else {
            liveContentSection(feed: feed)
        }
        #else
        liveContentSection(feed: feed)
        #endif
    }

    @ViewBuilder
    private func liveContentSection(feed: LibraryStore.LikedSongsFeedState) -> some View {
        if !library.canReadLibrary {
            stateCard(
                systemImage: "heart.slash",
                title: "Liked Songs Not Supported Yet",
                message: "Reading and saving Liked Songs is not supported for \(library.providerName) in this version yet.",
                actionTitle: nil,
                action: nil
            )
        } else if feed.tracks.isEmpty,
                  (library.signInState == .needsSignIn || feed.error?.uiAction == .signIn) {
            stateCard(
                systemImage: "person.crop.circle.badge.exclamationmark",
                title: "Sign In Required",
                message: feed.error?.uiDisplayMessage ?? "Sign in to \(library.providerName) again to view your Liked Songs.",
                actionTitle: "Sign In"
            ) {
                session.returnToSignIn()
            }
        } else if feed.tracks.isEmpty,
                  let failure = feed.error,
                  failure.uiAction == .unsupported {
            stateCard(
                systemImage: "heart.slash",
                title: "Liked Songs Unavailable",
                message: failure.uiDisplayMessage,
                actionTitle: nil,
                action: nil
            )
        } else if feed.tracks.isEmpty,
                  (feed.isLoadingInitial || (!feed.hasLoadedInitial && feed.error == nil)) {
            loadingCard(message: "Loading Liked Songs from \(library.providerName)…")
        } else if feed.tracks.isEmpty, let failure = feed.error {
            stateCard(
                systemImage: "exclamationmark.triangle.fill",
                title: "Could Not Load Liked Songs",
                message: failure.uiDisplayMessage,
                actionTitle: "Try Again"
            ) {
                library.loadLikedSongs(reset: true)
            }
        } else if feed.tracks.isEmpty, feed.nextOffset != nil {
            stateCard(
                systemImage: "music.note.list",
                title: "More Tracks Available",
                message: "This page did not include playable tracks. Load the next page to continue.",
                actionTitle: "Load More"
            ) {
                library.loadMoreLikedTracks()
            }
        } else if feed.tracks.isEmpty {
            stateCard(
                systemImage: "heart",
                title: "No Liked Songs Yet",
                message: "Songs you like on \(library.providerName) will appear here.",
                actionTitle: "Refresh"
            ) {
                library.loadLikedSongs(reset: true)
            }
        } else {
            VStack(alignment: .leading, spacing: tokens.spacingMedium) {
                if feed.isLoadingInitial {
                    HStack(spacing: tokens.spacingSmall) {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .controlSize(.small)
                            .tint(tokens.accent)
                            .accessibilityHidden(true)

                        Text("Refreshing Liked Songs…")
                            .font(.caption)
                            .foregroundColor(tokens.secondaryText)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Refreshing Liked Songs")
                } else if let refreshError = feed.refreshError {
                    stateCard(
                        systemImage: refreshError.uiAction == .signIn
                            ? "person.crop.circle.badge.exclamationmark"
                            : "exclamationmark.triangle.fill",
                        title: refreshError.uiAction == .signIn ? "Sign In Required" : "Could Not Refresh Liked Songs",
                        message: refreshError.uiDisplayMessage,
                        actionTitle: refreshError.uiAction == .signIn ? "Sign In" : "Try Again"
                    ) {
                        if refreshError.uiAction == .signIn {
                            session.returnToSignIn()
                        } else {
                            library.loadLikedSongs(reset: true)
                        }
                    }
                }

                trackList(tracks: feed.tracks)

                pagingFooter(feed: feed)
            }
        }
    }

    private func trackList(tracks: [TrackItem]) -> some View {
        VStack(alignment: .leading, spacing: tokens.spacingSmall) {
            Text("Tracks")
                .font(.headline)
                .astralTitleStyle(tokens: tokens)
                .foregroundColor(tokens.primaryText)
                .accessibilityAddTraits(.isHeader)

            LazyVStack(spacing: tokens.spacingSmall) {
                ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                    TrackRowView(track: track, queueContext: tracks, queueIndex: index)
                }
            }
        }
    }

    @ViewBuilder
    private func pagingFooter(feed: LibraryStore.LikedSongsFeedState) -> some View {
        if feed.isLoadingMore {
            HStack(spacing: tokens.spacingSmall) {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(tokens.accent)
                    .accessibilityHidden(true)

                Text("Loading more songs…")
                    .font(.subheadline)
                    .foregroundColor(tokens.secondaryText)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, tokens.spacingMedium)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Loading more songs")
        } else if let moreError = feed.loadMoreError {
            stateCard(
                systemImage: moreError.uiAction == .signIn
                    ? "person.crop.circle.badge.exclamationmark"
                    : "exclamationmark.triangle.fill",
                title: moreError.uiAction == .signIn ? "Sign In Required" : "Could Not Load More Songs",
                message: moreError.uiDisplayMessage,
                actionTitle: moreError.uiAction == .signIn ? "Sign In" : "Try Again"
            ) {
                if moreError.uiAction == .signIn {
                    session.returnToSignIn()
                } else {
                    library.loadMoreLikedTracks()
                }
            }
        } else if feed.nextOffset != nil {
            Button {
                library.loadMoreLikedTracks()
            } label: {
                Text("Load More Songs")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(tokens.primaryText)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .astralCardChrome(tokens: tokens)
                    .contentShape(RoundedRectangle(cornerRadius: tokens.cardCornerRadius, style: .continuous))
            }
            .buttonStyle(.plain)
            .onAppear {
                library.loadMoreLikedTracks()
            }
            .accessibilityLabel("Load more liked songs")
            .accessibilityHint("Fetches the next page of Liked Songs")
        }
    }

    private func loadingCard(message: String) -> some View {
        HStack(spacing: tokens.spacingMedium) {
            ProgressView()
                .progressViewStyle(.circular)
                .tint(tokens.accent)
                .accessibilityHidden(true)

            Text(message)
                .font(.subheadline)
                .foregroundColor(tokens.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(tokens.spacingMedium)
        .frame(maxWidth: .infinity, alignment: .leading)
        .astralCardChrome(tokens: tokens)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(message)
    }

    private func stateCard(
        systemImage: String,
        title: String,
        message: String,
        actionTitle: String?,
        action: (@MainActor () -> Void)?
    ) -> some View {
        VStack(alignment: .leading, spacing: tokens.spacingSmall) {
            HStack(spacing: tokens.spacingSmall) {
                Image(systemName: systemImage)
                    .font(.headline)
                    .foregroundColor(tokens.accent)
                    .accessibilityHidden(true)

                Text(title)
                    .font(.headline)
                    .astralTitleStyle(tokens: tokens)
                    .foregroundColor(tokens.primaryText)
                    .accessibilityAddTraits(.isHeader)
            }

            Text(message)
                .font(.subheadline)
                .foregroundColor(tokens.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            if let actionTitle, let action {
                Button {
                    action()
                } label: {
                    Text(actionTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(tokens.onAccent)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .frame(minWidth: 44, minHeight: 44)
                        .background(
                            RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                                .fill(tokens.accent)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
                .accessibilityLabel(actionTitle)
            }
        }
        .padding(tokens.spacingMedium)
        .frame(maxWidth: .infinity, alignment: .leading)
        .astralCardChrome(tokens: tokens)
    }

    #if DEBUG
    private var mockFooter: some View {
        HStack(spacing: tokens.spacingSmall) {
            Image(systemName: "info.circle")
                .font(.caption)
                .foregroundColor(tokens.secondaryText)
                .accessibilityHidden(true)

            Text("Sample data: preview mode without a signed-in provider.")
                .font(.caption)
                .foregroundColor(tokens.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, tokens.spacingSmall)
        .accessibilityElement(children: .combine)
    }
    #endif
}
