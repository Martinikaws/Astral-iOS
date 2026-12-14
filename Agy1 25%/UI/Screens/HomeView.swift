// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import SwiftUI

@MainActor
struct HomeView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var playback: PlaybackStore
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
            return MockCatalog.homeShelves
        case .music:
            return MockCatalog.homeShelves.filter { shelf in
                shelf.items.contains { $0.kind != .category }
            }
        case .podcasts:
            return MockPodcastCatalog.podcastShelves
        }
    }

    var body: some View {
        ZStack {
            AstralLookBackdrop()

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        Color.clear
                            .frame(height: 0)
                            .accessibilityHidden(true)
                            .id("top")

                        LazyVStack(alignment: .leading, spacing: tokens.spacingLarge) {
                            filterChipsRow

                            if selectedFilter != .podcasts {
                                shortcutsGrid
                            }

                            if visibleShelves.isEmpty {
                                podcastsPlaceholderCard
                            } else {
                                ForEach(visibleShelves, id: \.id) { shelf in
                                    shelfSection(shelf)
                                }
                            }

                            mockDataFooter
                        }
                        .padding(.horizontal, tokens.spacingMedium)
                        .padding(.top, tokens.spacingSmall)
                        .padding(.bottom, tokens.spacingLarge)
                    }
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
        .navigationTitle(MockCatalog.greeting)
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
            ForEach(MockCatalog.homeShortcuts, id: \.id) { card in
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

    private var podcastsPlaceholderCard: some View {
        VStack(alignment: .leading, spacing: tokens.spacingSmall) {
            HStack(spacing: tokens.spacingSmall) {
                Image(systemName: "mic.fill")
                    .font(.headline)
                    .foregroundColor(tokens.accent)
                    .accessibilityHidden(true)

                Text("Podcasts Coming Later")
                    .font(.headline)
                    .astralTitleStyle(tokens: tokens)
                    .foregroundColor(tokens.primaryText)
                    .accessibilityAddTraits(.isHeader)
            }

            Text("Podcast shelves will arrive once Core catalog protocols are wired. Switch back to All or Music to browse mock music shelves.")
                .font(.subheadline)
                .foregroundColor(tokens.secondaryText)

            Button {
                selectedFilter = .all
            } label: {
                Text("Show All Shelves")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(tokens.onAccent)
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
            .accessibilityLabel("Show All Shelves")
            .accessibilityHint("Resets the home filter to All")
        }
        .padding(tokens.spacingMedium)
        .frame(maxWidth: .infinity, alignment: .leading)
        .astralCardChrome(tokens: tokens)
    }

    private var mockDataFooter: some View {
        HStack(spacing: tokens.spacingSmall) {
            Image(systemName: "sparkles")
                .font(.caption)
                .foregroundColor(tokens.secondaryText)
                .accessibilityHidden(true)

            Text("Mock data — UI skeleton preview before Astral Core wiring.")
                .font(.caption)
                .foregroundColor(tokens.secondaryText)
        }
        .padding(.top, tokens.spacingSmall)
    }

    private func handleShelfCardTap(_ card: MediaCardItem) {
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
        } else {
            router.handleRoute(for: card)
        }
    }
}
