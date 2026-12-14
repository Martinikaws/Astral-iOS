// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI

// Restarts the search task when the text changes or when Try Again is tapped.
private struct SearchTaskKey: Equatable {
    let nonce: Int
    let term: String
    let catalogGeneration: Int
}

@MainActor
struct SearchView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var catalog: CatalogStore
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
    @State private var outcome: CatalogStore.SearchOutcome?
    @State private var isSearching: Bool = false
    @State private var searchError: String?
    @State private var searchNonce: Int = 0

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
                        browseCategoriesSection
                    } else {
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
        SearchTaskKey(nonce: searchNonce, term: trimmedQuery, catalogGeneration: catalog.attachGeneration)
    }

    private func runSearch(key: SearchTaskKey) async {
        guard !Task.isCancelled, key == searchTaskKey else { return }
        let term = key.term
        outcome = nil
        searchError = nil
        isSearching = !term.isEmpty
        guard !term.isEmpty else {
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
            let result = try await catalog.search(term)
            guard !Task.isCancelled, key == searchTaskKey else { return }
            outcome = result
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, key == searchTaskKey else { return }
            outcome = nil
            searchError = catalog.message(for: error)
        }
    }

    @ViewBuilder
    private var searchResultsSection: some View {
        let matchedTracks = outcome?.tracks ?? []
        let matchedCards = outcome?.cards ?? []

        if let searchError {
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
                    Text("Songs")
                        .font(.title3)
                        .astralTitleStyle(tokens: tokens)
                        .foregroundColor(tokens.primaryText)
                        .accessibilityAddTraits(.isHeader)

                    LazyVStack(spacing: tokens.spacingSmall) {
                        ForEach(Array(matchedTracks.enumerated()), id: \.offset) { index, track in
                            TrackRowView(track: track, queueContext: matchedTracks, queueIndex: index)
                        }
                    }
                }
            }

            if !matchedCards.isEmpty {
                VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                    Text("Catalog")
                        .font(.title3)
                        .astralTitleStyle(tokens: tokens)
                        .foregroundColor(tokens.primaryText)
                        .accessibilityAddTraits(.isHeader)

                    LazyVStack(spacing: tokens.spacingSmall) {
                        ForEach(matchedCards, id: \.id) { card in
                            catalogResultRow(card)
                        }
                    }
                }
            }
        }
    }

    private func catalogResultRow(_ card: MediaCardItem) -> some View {
        Button {
            router.handleRoute(for: card)
        } label: {
            HStack(spacing: tokens.spacingMedium) {
                catalogArtwork(for: card)

                VStack(alignment: .leading, spacing: 3) {
                    Text(card.title)
                        .font(.body.weight(.medium))
                        .foregroundColor(tokens.primaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .multilineTextAlignment(.leading)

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
        .accessibilityLabel("\(card.title), \(card.subtitle)")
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
