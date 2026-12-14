// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI

@MainActor
struct HomeView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var catalog: CatalogStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var selectedFilter: HomeFilter = .all

    init() {}

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var shortcutColumns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            return [GridItem(.flexible())]
        }
        return [
            GridItem(.flexible(), spacing: tokens.spacingSmall),
            GridItem(.flexible(), spacing: tokens.spacingSmall)
        ]
    }

    private var visibleShelves: [HomeShelf] {
        switch selectedFilter {
        case .all:
            return catalog.shelves
        case .music:
            return catalog.shelves.filter { shelf in
                shelf.items.contains { $0.kind != .category }
            }
        case .podcasts:
            // The core has no podcast catalog yet; podcast shelves exist only in mock mode.
            return catalog.isMock ? MockPodcastCatalog.podcastShelves : []
        }
    }

    var body: some View {
        ZStack {
            AstralLookBackdrop()

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        Color.clear
                            .frame(height: 1)
                            .accessibilityHidden(true)
                            .id("top")

                        LazyVStack(alignment: .leading, spacing: tokens.spacingLarge) {
                            filterChipsRow

                            if selectedFilter != .podcasts, !catalog.shortcuts.isEmpty {
                                shortcutsGrid
                            }

                            if visibleShelves.isEmpty {
                                emptyShelvesCard
                            } else {
                                ForEach(visibleShelves, id: \.id) { shelf in
                                    shelfSection(shelf)
                                }
                            }

                            statusFooter
                        }
                        .padding(.horizontal, tokens.spacingMedium)
                        .padding(.top, tokens.spacingSmall)
                        .padding(.bottom, tokens.spacingLarge)
                    }
                }
                .task(id: catalog.attachGeneration) {
                    await catalog.loadHome()
                }
                .refreshable {
                    await catalog.loadHome(force: true)
                }
                .onChange(of: router.homeScrollToTopToken) { token in
                    guard token != 0 else { return }
                    if reduceMotion {
                        proxy.scrollTo("top", anchor: .top)
                    } else {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo("top", anchor: .top)
                        }
                    }
                }
            }
        }
        .navigationTitle(catalog.greeting)
        .navigationBarTitleDisplayMode(.large)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    router.push(.settings)
                } label: {
                    Image(systemName: "gearshape")
                        .foregroundColor(tokens.primaryText)
                        .accessibilityHidden(true)
                }
                .accessibilityLabel("Settings")
                .accessibilityHint("Opens Astral settings")
            }
        }
    }

    private var filterChipsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: tokens.spacingSmall) {
                ForEach(HomeFilter.allCases, id: \.id) { filter in
                    let isSelected = selectedFilter == filter

                    Button {
                        selectedFilter = filter
                    } label: {
                        Text(filter.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(isSelected ? tokens.onAccent : tokens.primaryText)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .frame(minWidth: 44, minHeight: 44)
                            .background(
                                Capsule()
                                    .fill(
                                        isSelected
                                            ? tokens.accent
                                            : tokens.resolvedSurface(reduceTransparency: reduceTransparency)
                                    )
                            )
                            .overlay(
                                Capsule()
                                    .stroke(
                                        !isSelected && tokens.showsCardHairline ? tokens.hairline : .clear,
                                        lineWidth: 1
                                    )
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Filter by \(filter.title)")
                    .accessibilityHint("Shows \(filter.title.lowercased()) recommendations")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }

    private var shortcutsGrid: some View {
        LazyVGrid(columns: shortcutColumns, spacing: tokens.spacingSmall) {
            ForEach(catalog.shortcuts, id: \.id) { card in
                Button {
                    router.handleRoute(for: card)
                } label: {
                    HStack(spacing: tokens.spacingSmall) {
                        AstralArtworkView(
                            url: card.artworkURL,
                            accentHex: card.accentHex,
                            fallbackSystemImage: card.systemImage,
                            isCircular: card.kind == .artist,
                            cornerRadius: tokens.controlCornerRadius,
                            iconFontSize: 18,
                            showsHairline: tokens.showsCardHairline
                        )
                        .frame(width: 48, height: 48)

                        Text(card.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(tokens.primaryText)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 4)
                    }
                    .padding(6)
                    .astralCardChrome(tokens: tokens)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(card.title), \(card.subtitle)")
                .accessibilityHint("Opens \(card.title)")
            }
        }
    }

    private func shelfSection(_ shelf: HomeShelf) -> some View {
        let cardWidth: CGFloat = dynamicTypeSize.isAccessibilitySize ? 240 : 148

        return VStack(alignment: .leading, spacing: tokens.spacingSmall) {
            Text(shelf.title)
                .font(.title3)
                .astralTitleStyle(tokens: tokens)
                .foregroundColor(tokens.primaryText)
                .accessibilityAddTraits(.isHeader)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: tokens.spacingMedium) {
                    ForEach(shelf.items, id: \.id) { card in
                        Button {
                            handleShelfCardTap(card)
                        } label: {
                            VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                                shelfArtwork(for: card, size: cardWidth)

                                Text(card.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(tokens.primaryText)
                                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                                    .multilineTextAlignment(.leading)

                                Text(card.subtitle)
                                    .font(.caption)
                                    .foregroundColor(tokens.secondaryText)
                                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(width: cardWidth, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(card.title), \(card.subtitle)")
                        .accessibilityHint(
                            card.kind == .track
                                ? "Plays \(card.title)"
                                : "Opens \(card.title)"
                        )
                    }
                }
            }
        }
    }

    private func shelfArtwork(for card: MediaCardItem, size: CGFloat) -> some View {
        AstralArtworkView(
            url: card.artworkURL,
            accentHex: card.accentHex,
            fallbackSystemImage: card.systemImage,
            isCircular: card.kind == .artist,
            cornerRadius: tokens.cardCornerRadius,
            iconFontSize: 32,
            showsHairline: tokens.showsCardHairline
        )
        .frame(width: size, height: size)
    }

    private var emptyShelvesCard: some View {
        let isPodcasts = selectedFilter == .podcasts
        let title: String
        let message: String
        let icon: String
        if catalog.isLoadingHome {
            title = "Loading…"
            message = "Fetching shelves from your music service."
            icon = "arrow.triangle.2.circlepath"
        } else if let error = catalog.homeError {
            title = "Home Could Not Load"
            message = error
            icon = "exclamationmark.triangle.fill"
        } else if isPodcasts {
            title = "Podcasts Are Not Available Yet"
            message = "The music core does not provide podcasts yet. Switch back to All or Music."
            icon = "mic.fill"
        } else {
            title = "Nothing to Show Yet"
            message = "Use Search to find songs, albums, and playlists."
            icon = "sparkles"
        }

        return VStack(alignment: .leading, spacing: tokens.spacingSmall) {
            HStack(spacing: tokens.spacingSmall) {
                Image(systemName: icon)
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

            Button {
                if catalog.homeError != nil {
                    Task { await catalog.loadHome(force: true) }
                } else {
                    selectedFilter = .all
                }
            } label: {
                Text(catalog.homeError != nil ? "Try Again" : "Show All Shelves")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(tokens.onAccent)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .frame(minWidth: 44, minHeight: 44)
                    .background(
                        RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                            .fill(tokens.accent)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
            .accessibilityLabel(catalog.homeError != nil ? "Try again" : "Show All Shelves")
            .accessibilityHint(catalog.homeError != nil ? "Reloads Home" : "Resets the home filter to All")
        }
        .padding(tokens.spacingMedium)
        .frame(maxWidth: .infinity, alignment: .leading)
        .astralCardChrome(tokens: tokens)
    }

    @ViewBuilder
    private var statusFooter: some View {
        if catalog.isMock {
            HStack(spacing: tokens.spacingSmall) {
                Image(systemName: "sparkles")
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
        } else if catalog.isLoadingHome && !catalog.shelves.isEmpty {
            ProgressView()
                .progressViewStyle(.circular)
                .tint(tokens.accent)
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Refreshing Home")
        }
    }

    private func handleShelfCardTap(_ card: MediaCardItem) {
        // Podcast and single-track shelf cards exist only in mock mode; live shelves hold albums and playlists.
        if catalog.isMock {
            if card.id.hasPrefix("astral:episode:"),
               let details = MockPodcastCatalog.episode(forTrackID: card.id) {
                let showQueue = MockPodcastCatalog.episodes(forShowID: details.showID)
                playback.play(details.track, queue: showQueue)
                return
            }

            if card.kind == .track {
                let matchedTrack = MockCatalog.tracks.first { track in
                    track.id == card.id || track.title.localizedCaseInsensitiveCompare(card.title) == .orderedSame
                } ?? MockCatalog.tracks.first

                if let track = matchedTrack {
                    playback.play(track, queue: MockCatalog.tracks)
                }
                return
            }
        }
        router.handleRoute(for: card)
    }
}
