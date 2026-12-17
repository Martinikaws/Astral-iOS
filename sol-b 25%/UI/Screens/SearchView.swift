// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI

// Restarts the search task when the text, filter, or Try Again nonce changes.
private struct SearchTaskKey: Equatable {
    let nonce: Int
    let term: String
    let filter: SearchResultTypeFilter
    let catalogGeneration: Int
}

@MainActor
struct SearchView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var catalog: CatalogStore
    @EnvironmentObject private var searchHistory: SearchHistoryStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.tabletPageBottomClearance) private var tabletPageBottomClearance
    @Environment(\.tabletSearchFocusToken) private var tabletSearchFocusToken
    @Environment(\.tabletVerticalScrollHandler) private var tabletVerticalScrollHandler

    @FocusState private var isTabletSearchFocused: Bool
    @State private var measuredContentWidth: CGFloat = 0
    @State private var query: String = ""
    @State private var selectedTypeFilter: SearchResultTypeFilter = .all
    @State private var outcome: TypedSearchOutcome?
    @State private var isSearching: Bool = false
    @State private var searchError: String?
    @State private var searchNonce: Int = 0
    @State private var isVoiceSearchPresented: Bool = false

    init() {}

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var categoryColumns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            return [GridItem(.flexible())]
        }
        if tabletMetrics.usesTabletPageAdaptations {
            let fallbackWidth = min(
                tabletMetrics.pageContentWidth(for: lookStore.activeLook),
                TabletWindowMetrics.maxPageWidth
            )
            let effectiveWidth = measuredContentWidth > 0 ? measuredContentWidth : fallbackWidth
            return Array(
                repeating: GridItem(.flexible(), spacing: tokens.spacingSmall),
                count: tabletMetrics.searchCategoryColumns(for: effectiveWidth)
            )
        }
        return [
            GridItem(.flexible(), spacing: tokens.spacingSmall),
            GridItem(.flexible(), spacing: tokens.spacingSmall)
        ]
    }

    var body: some View {
        let key = searchTaskKey
        ZStack {
            AstralLookBackdrop()

            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    if tabletMetrics.usesTabletPageAdaptations {
                        TabletSearchFieldBar(
                            query: $query,
                            isFocused: $isTabletSearchFocused,
                            prompt: "Songs, albums, playlists"
                        )
                        .padding(.horizontal, tokens.spacingMedium)
                        .padding(.vertical, tokens.spacingSmall)
                        .tabletCappedWidth(TabletWindowMetrics.maxPageWidth, enabled: true)
                    }

                    searchScrollView(proxy: proxy)
                }
                .onChange(of: tabletSearchFocusToken) { token in
                    guard token != 0, tabletMetrics.usesTabletPageAdaptations else { return }
                    if reduceMotion {
                        proxy.scrollTo("top", anchor: .top)
                    } else {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo("top", anchor: .top)
                        }
                    }
                    isTabletSearchFocused = true
                }
            }
        }
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.large)
        .astralDarkNavigationBar()
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    isVoiceSearchPresented = true
                } label: {
                    Image(systemName: "mic")
                        .foregroundColor(tokens.primaryText)
                        .accessibilityHidden(true)
                }
                .accessibilityLabel("Voice Search")
                .accessibilityHint("Search for music using your voice")
            }
        }
        .sheet(isPresented: $isVoiceSearchPresented) {
            VoiceSearchSheetView { spokenQuery in
                query = spokenQuery
                searchHistory.recordQuery(spokenQuery)
            }
            .environmentObject(playback)
            .environmentObject(lookStore)
        }
        .tabletConditionalSearchable(
            enabled: !tabletMetrics.usesTabletPageAdaptations,
            text: $query,
            prompt: "Songs, albums, playlists"
        )
        .task(id: key) {
            await runSearch(key: key)
        }
    }

    private func searchScrollView(proxy: ScrollViewProxy) -> some View {
        let effectiveBottomClearance = tabletMetrics.usesTabletPageAdaptations ? tabletPageBottomClearance : 0
        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                if tabletVerticalScrollHandler != nil {
                    TabletVerticalScrollProbe(coordinateSpace: "searchTabletScroll")
                }

                Color.clear
                    .frame(height: 1)
                    .accessibilityHidden(true)
                    .id("top")

                LazyVStack(alignment: .leading, spacing: tokens.spacingLarge) {
                    if trimmedQuery.isEmpty {
                        if !searchHistory.entries.isEmpty {
                            recentSearchesSection
                        }
                        browseCategoriesSection
                    } else {
                        resultTypeFilterRow
                        searchResultsSection
                    }
                }
                .padding(.horizontal, tokens.spacingMedium)
                .padding(.top, tokens.spacingSmall)
                .padding(.bottom, tokens.spacingLarge + effectiveBottomClearance)
            }
            .tabletMeasureWidth { measuredContentWidth = $0 }
            .tabletCappedWidth(
                TabletWindowMetrics.maxPageWidth,
                enabled: tabletMetrics.usesTabletPageAdaptations
            )
        }
        .coordinateSpace(name: "searchTabletScroll")
        .astralScrollDismissesKeyboardInteractively()
        .onChange(of: router.searchScrollToTopToken) { token in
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

    @ViewBuilder
    private var browseCategoriesSection: some View {
        if catalog.browseCategories.isEmpty {
            VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                HStack(spacing: tokens.spacingSmall) {
                    Image(systemName: "magnifyingglass")
                        .font(.headline)
                        .foregroundColor(tokens.accent)
                        .accessibilityHidden(true)

                    Text("Search Your Music Service")
                        .font(.headline)
                        .astralTitleStyle(tokens: tokens)
                        .foregroundColor(tokens.primaryText)
                        .accessibilityAddTraits(.isHeader)
                }

                Text("Type above to search for songs, albums, and playlists on your connected music service.")
                    .font(.subheadline)
                    .foregroundColor(tokens.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(tokens.spacingMedium)
            .frame(maxWidth: .infinity, alignment: .leading)
            .astralCardChrome(tokens: tokens)
        } else {
            VStack(alignment: .leading, spacing: tokens.spacingMedium) {
                Text("Browse All")
                    .font(.title3)
                    .astralTitleStyle(tokens: tokens)
                    .foregroundColor(tokens.primaryText)
                    .accessibilityAddTraits(.isHeader)

                LazyVGrid(columns: categoryColumns, spacing: tokens.spacingSmall) {
                    ForEach(catalog.browseCategories, id: \.id) { category in
                        Button {
                            router.push(
                                .category(
                                    id: category.id,
                                    title: category.title,
                                    accentHex: category.accentHex,
                                    artworkURL: nil
                                )
                            )
                        } label: {
                            ZStack(alignment: .bottomTrailing) {
                                Image(systemName: category.systemImage)
                                    .font(.system(size: 32, weight: .semibold))
                                    .foregroundColor(.white.opacity(0.28))
                                    .padding(12)
                                    .accessibilityHidden(true)

                                Text(category.title)
                                    .font(.headline.weight(.bold))
                                    .foregroundColor(.white)
                                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                                    .multilineTextAlignment(.leading)
                                    .padding(tokens.spacingMedium)
                                    .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
                            }
                            .background(
                                RoundedRectangle(cornerRadius: tokens.cardCornerRadius, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [
                                                Color(hex: category.accentHex),
                                                reduceTransparency
                                                    ? Color(hex: category.accentHex)
                                                    : Color(hex: category.accentHex, alpha: 0.65)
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
                            .contentShape(RoundedRectangle(cornerRadius: tokens.cardCornerRadius, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Browse \(category.title)")
                        .accessibilityHint("Opens \(category.title) category")
                    }
                }

                HStack(spacing: tokens.spacingSmall) {
                    Image(systemName: "magnifyingglass")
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
        }
    }

    private var searchTaskKey: SearchTaskKey {
        SearchTaskKey(
            nonce: searchNonce,
            term: trimmedQuery,
            filter: selectedTypeFilter,
            catalogGeneration: catalog.attachGeneration
        )
    }

    private func runSearch(key: SearchTaskKey) async {
        guard !Task.isCancelled, key == searchTaskKey else { return }
        let term = key.term
        outcome = nil
        searchError = nil
        let supported = key.filter.isSupported(
            hasTypedSearchProvider: catalog.hasTypedSearchProvider,
            isMock: catalog.isMock
        )
        isSearching = !term.isEmpty && supported
        guard !term.isEmpty, supported else {
            return
        }
        defer {
            if key == searchTaskKey, !Task.isCancelled { isSearching = false }
        }

        // Debounce: typing restarts this task, and cancellation also cancels the in-flight core request.
        do {
            try await Task.sleep(nanoseconds: 350_000_000)
        } catch {
            return
        }

        do {
            guard !Task.isCancelled, key == searchTaskKey else { return }
            let result = try await catalog.searchTyped(term, filter: key.filter)
            guard !Task.isCancelled, key == searchTaskKey else { return }
            outcome = result
            if !result.isEmpty {
                searchHistory.recordQuery(term)
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, key == searchTaskKey else { return }
            outcome = nil
            searchError = catalog.message(for: error)
        }
    }

    private var recentSearchesSection: some View {
        VStack(alignment: .leading, spacing: tokens.spacingSmall) {
            HStack(spacing: tokens.spacingSmall) {
                Text("Recent Searches")
                    .font(.title3)
                    .astralTitleStyle(tokens: tokens)
                    .foregroundColor(tokens.primaryText)
                    .accessibilityAddTraits(.isHeader)

                Spacer(minLength: tokens.spacingSmall)

                Button {
                    searchHistory.clearAll()
                } label: {
                    Text("Clear")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(tokens.accent)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear recent searches")
            }

            LazyVStack(spacing: tokens.spacingSmall) {
                ForEach(searchHistory.entries, id: \.id) { entry in
                    HStack(spacing: tokens.spacingSmall) {
                        Button {
                            query = entry.title
                        } label: {
                            HStack(spacing: tokens.spacingMedium) {
                                Image(systemName: entry.systemImage)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(tokens.accent)
                                    .frame(width: 36, height: 36)
                                    .background(
                                        RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                                            .fill(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                                    )
                                    .accessibilityHidden(true)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.title)
                                        .font(.body.weight(.medium))
                                        .foregroundColor(tokens.primaryText)
                                        .lineLimit(1)

                                    if !entry.subtitle.isEmpty {
                                        Text(entry.subtitle)
                                            .font(.caption)
                                            .foregroundColor(tokens.secondaryText)
                                            .lineLimit(1)
                                    }
                                }

                                Spacer(minLength: 4)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Search \(entry.title)")
                        .accessibilityHint("Fills the search field with \(entry.title)")

                        Button {
                            searchHistory.remove(entry)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(tokens.secondaryText)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                                .accessibilityHidden(true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(entry.title) from recent searches")
                    }
                    .padding(.leading, tokens.spacingMedium)
                    .padding(.trailing, tokens.spacingSmall)
                    .padding(.vertical, 6)
                    .astralCardChrome(tokens: tokens)
                }
            }
        }
    }

    private var resultTypeFilterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: tokens.spacingSmall) {
                ForEach(SearchResultTypeFilter.allCases, id: \.id) { filter in
                    let isSelected = selectedTypeFilter == filter
                    Button {
                        selectedTypeFilter = filter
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
                    .accessibilityLabel("Filter search by \(filter.title)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }

    @ViewBuilder
    private var searchResultsSection: some View {
        let matchedTracks = outcome?.tracks ?? []
        let matchedCards = outcome?.cards ?? []
        let isFilterSupported = selectedTypeFilter.isSupported(
            hasTypedSearchProvider: catalog.hasTypedSearchProvider,
            isMock: catalog.isMock
        )

        if !isFilterSupported {
            unsupportedSearchTypeView
        } else if let searchError {
            searchErrorView(message: searchError)
        } else if isSearching && outcome == nil {
            HStack(spacing: tokens.spacingSmall) {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(tokens.accent)
                    .accessibilityHidden(true)

                Text("Searching…")
                    .font(.subheadline)
                    .foregroundColor(tokens.secondaryText)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 48)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Searching")
        } else if outcome == nil {
            Color.clear
                .frame(height: 1)
                .accessibilityHidden(true)
        } else if matchedTracks.isEmpty && matchedCards.isEmpty {
            emptyResultsView
        } else {
            if !matchedTracks.isEmpty {
                VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                    Text(selectedTypeFilter == .episodes ? "Episodes" : "Songs")
                        .font(.title3)
                        .astralTitleStyle(tokens: tokens)
                        .foregroundColor(tokens.primaryText)
                        .accessibilityAddTraits(.isHeader)

                    LazyVStack(spacing: tokens.spacingSmall) {
                        ForEach(Array(matchedTracks.enumerated()), id: \.offset) { index, track in
                            let source = outcome?.trackSources[track.id] ?? SearchMediaSource.infer(fromURI: track.id)
                            TrackRowView(
                                track: track,
                                queueContext: matchedTracks,
                                queueIndex: index,
                                sourceBadge: source == .unknown ? nil : source.shortBadge
                            )
                        }
                    }
                }
            }

            if !matchedCards.isEmpty {
                VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                    Text(catalogSectionTitle)
                        .font(.title3)
                        .astralTitleStyle(tokens: tokens)
                        .foregroundColor(tokens.primaryText)
                        .accessibilityAddTraits(.isHeader)

                    LazyVStack(spacing: tokens.spacingSmall) {
                        ForEach(matchedCards, id: \.id) { card in
                            let source = outcome?.cardSources[card.id] ?? SearchMediaSource.infer(fromURI: card.id)
                            catalogResultRow(card, source: source)
                        }
                    }
                }
            }
        }
    }

    private var catalogSectionTitle: String {
        switch selectedTypeFilter {
        case .albums:
            return "Albums"
        case .playlists:
            return "Playlists"
        case .artists:
            return "Artists"
        case .podcasts:
            return "Podcasts"
        case .all, .songs, .episodes:
            return "Catalog"
        }
    }

    private var unsupportedSearchTypeView: some View {
        VStack(spacing: tokens.spacingMedium) {
            Image(systemName: "sparkle.magnifyingglass")
                .font(.system(size: 32, weight: .regular))
                .foregroundColor(tokens.accent)
                .accessibilityHidden(true)

            Text("\(selectedTypeFilter.title) Search Coming Soon")
                .font(.headline)
                .astralTitleStyle(tokens: tokens)
                .foregroundColor(tokens.primaryText)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)

            Text("The connected music service currently searches songs, albums, and playlists. Switch to All, Songs, Albums, or Playlists.")
                .font(.subheadline)
                .foregroundColor(tokens.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                selectedTypeFilter = .all
            } label: {
                Text("Show All Results")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(tokens.onAccent)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(minWidth: 44, minHeight: 44)
                    .background(
                        RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                            .fill(tokens.accent)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show all search results")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .padding(.horizontal, tokens.spacingMedium)
        .astralCardChrome(tokens: tokens)
    }

    private func catalogResultRow(_ card: MediaCardItem, source: SearchMediaSource) -> some View {
        Button {
            searchHistory.recordCard(card)
            router.handleRoute(for: card)
        } label: {
            HStack(spacing: tokens.spacingMedium) {
                catalogArtwork(for: card)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(card.title)
                            .font(.body.weight(.medium))
                            .foregroundColor(tokens.primaryText)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            .multilineTextAlignment(.leading)

                        if source != .unknown {
                            Text(source.shortBadge)
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(tokens.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule()
                                        .fill(tokens.accent.opacity(0.16))
                                )
                        }
                    }

                    Text(card.subtitle)
                        .font(.subheadline)
                        .foregroundColor(tokens.secondaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: tokens.spacingSmall)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(tokens.secondaryText)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, tokens.spacingMedium)
            .padding(.vertical, tokens.spacingSmall)
            .astralCardChrome(tokens: tokens)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(card.title), \(card.subtitle)\(source == .unknown ? "" : ", \(source.displayLabel)")")
        .accessibilityHint("Opens \(card.title)")
    }

    private func catalogArtwork(for card: MediaCardItem) -> some View {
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
    }

    private func searchErrorView(message: String) -> some View {
        VStack(spacing: tokens.spacingMedium) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 32, weight: .regular))
                .foregroundColor(tokens.accent)
                .accessibilityHidden(true)

            Text("Search Failed")
                .font(.headline)
                .astralTitleStyle(tokens: tokens)
                .foregroundColor(tokens.primaryText)
                .accessibilityAddTraits(.isHeader)

            Text(message)
                .font(.subheadline)
                .foregroundColor(tokens.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                searchNonce += 1
            } label: {
                Text("Try Again")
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
            .accessibilityLabel("Try search again")
            .accessibilityHint("Repeats the search")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .padding(.horizontal, tokens.spacingMedium)
        .astralCardChrome(tokens: tokens)
    }

    private var emptyResultsView: some View {
        VStack(spacing: tokens.spacingMedium) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 36, weight: .regular))
                .foregroundColor(tokens.secondaryText)
                .accessibilityHidden(true)

            Text("No Results for \"\(trimmedQuery)\"")
                .font(.headline)
                .astralTitleStyle(tokens: tokens)
                .foregroundColor(tokens.primaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            Text("Try searching for another song, album, or playlist.")
                .font(.subheadline)
                .foregroundColor(tokens.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                query = ""
            } label: {
                Text("Clear Search")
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
            .accessibilityLabel("Clear Search")
            .accessibilityHint("Clears the current search query")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .padding(.horizontal, tokens.spacingMedium)
        .astralCardChrome(tokens: tokens)
    }
}
