// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import SwiftUI

@MainActor
struct SearchView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var query: String = ""

    init() {}

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var categoryColumns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            return [GridItem(.flexible())]
        }
        return [
            GridItem(.flexible(), spacing: tokens.spacingSmall),
            GridItem(.flexible(), spacing: tokens.spacingSmall)
        ]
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
                            if trimmedQuery.isEmpty {
                                browseCategoriesSection
                            } else {
                                searchResultsSection
                            }
                        }
                        .padding(.horizontal, tokens.spacingMedium)
                        .padding(.top, tokens.spacingSmall)
                        .padding(.bottom, tokens.spacingLarge)
                    }
                }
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
        }
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.large)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .searchable(text: $query, prompt: "Songs, artists, albums")
    }

    private var browseCategoriesSection: some View {
        VStack(alignment: .leading, spacing: tokens.spacingMedium) {
            Text("Browse All")
                .font(.title3)
                .astralTitleStyle(tokens: tokens)
                .foregroundColor(tokens.primaryText)
                .accessibilityAddTraits(.isHeader)

            LazyVGrid(columns: categoryColumns, spacing: tokens.spacingSmall) {
                ForEach(MockCatalog.browseCategories, id: \.id) { category in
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

                Text("Mock catalog search — remote provider search arrives with Core wiring.")
                    .font(.caption)
                    .foregroundColor(tokens.secondaryText)
            }
            .padding(.top, tokens.spacingSmall)
        }
    }

    @ViewBuilder
    private var searchResultsSection: some View {
        let matchedTracks = MockCatalog.searchTracks(matching: trimmedQuery)
        let matchedCards = MockCatalog.searchCards(matching: trimmedQuery)

        if matchedTracks.isEmpty && matchedCards.isEmpty {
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
                        ForEach(matchedTracks, id: \.id) { track in
                            TrackRowView(track: track, queueContext: matchedTracks)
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
                .accessibilityAddTraits(.isHeader)

            Text("Try searching for another track, artist, album, or playlist in the mock catalog.")
                .font(.subheadline)
                .foregroundColor(tokens.secondaryText)
                .multilineTextAlignment(.center)

            Button {
                query = ""
            } label: {
                Text("Clear Search")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(tokens.onAccent)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(minHeight: 44)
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
