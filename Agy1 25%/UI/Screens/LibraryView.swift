// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
//
// Library tab wired to `LibraryStore` (`AstralCoreService.libraryCollections(kind:offset:limit:)` and
// `likedTracks(offset:limit:)`). Supports phone and iPad list/grid views, paging, pull-to-refresh,
// and distinct loading, empty, unsupported, sign-in, and retry states. No sample entries in Release builds.

import Foundation
import SwiftUI

private struct LibraryCollectionLoadKey: Equatable {
    let filter: LibraryFilter
    let generation: Int
    let signInState: AstralCoreService.SignInState
}

@MainActor
struct LibraryView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.tabletPageBottomClearance) private var tabletPageBottomClearance
    @Environment(\.tabletVerticalScrollHandler) private var tabletVerticalScrollHandler

    @State private var selectedFilter: LibraryFilter = .all
    @State private var isGridViewEnabled: Bool = false

    init() {}

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var showsGridToggle: Bool {
        tabletMetrics.usesTabletPageAdaptations
            && lookStore.activeLook != .squared
            && !dynamicTypeSize.isAccessibilitySize
    }

    private var usesLibraryGrid: Bool {
        showsGridToggle && isGridViewEnabled
    }

    private var libraryGridColumns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: tokens.spacingMedium),
            count: tabletMetrics.libraryGridColumns()
        )
    }

    private var activeFeed: LibraryStore.CollectionFeedState {
        library.collectionFeed(for: selectedFilter)
    }

    private var displayedEntries: [LibraryEntryItem] {
        #if DEBUG
        if library.isMock {
            switch selectedFilter {
            case .all:
                return MockCatalog.libraryEntries
            case .playlists:
                return MockCatalog.libraryEntries.filter { $0.kind == .playlist }
            case .artists:
                return MockCatalog.libraryEntries.filter { $0.kind == .artist }
            case .albums:
                return MockCatalog.libraryEntries.filter { $0.kind == .album }
            }
        }
        #endif
        return activeFeed.items
    }

    private var collectionLoadKey: LibraryCollectionLoadKey {
        LibraryCollectionLoadKey(
            filter: selectedFilter,
            generation: library.attachGeneration,
            signInState: library.signInState
        )
    }

    private var likedSongsSubtitle: String {
        #if DEBUG
        if library.isMock {
            return "Sample tracks you have hearted"
        }
        #endif
        if !library.canReadLibrary {
            return "Not supported for \(library.providerName) yet"
        }
        if let count = library.likedSongsFeed.totalCount {
            return count == 1 ? "1 saved song" : "\(count) saved songs"
        }
        return "Saved tracks on \(library.providerName)"
    }

    var body: some View {
        let effectiveBottomClearance = tabletMetrics.usesTabletPageAdaptations ? tabletPageBottomClearance : 0
        ZStack {
            AstralLookBackdrop()

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        if tabletVerticalScrollHandler != nil {
                            TabletVerticalScrollProbe(coordinateSpace: "libraryTabletScroll")
                        }

                        Color.clear
                            .frame(height: 1)
                            .accessibilityHidden(true)
                            .id("top")

                        LazyVStack(alignment: .leading, spacing: tokens.spacingLarge) {
                            filterChipsRow
                                .tabletCappedWidth(
                                    TabletWindowMetrics.maxPageWidth,
                                    enabled: tabletMetrics.usesTabletPageAdaptations
                                )

                            quickLinksCard
                                .tabletCappedWidth(
                                    TabletWindowMetrics.maxPageWidth,
                                    enabled: tabletMetrics.usesTabletPageAdaptations
                                )

                            libraryEntriesSection
                                .tabletCappedWidth(
                                    TabletWindowMetrics.maxPageWidth,
                                    enabled: tabletMetrics.usesTabletPageAdaptations && !(usesLibraryGrid && !displayedEntries.isEmpty)
                                )

                            #if DEBUG
                            mockDataFooter
                            #endif
                        }
                        .padding(.horizontal, tokens.spacingMedium)
                        .padding(.top, tokens.spacingSmall)
                        .padding(.bottom, tokens.spacingLarge + effectiveBottomClearance)
                    }
                }
                .coordinateSpace(name: "libraryTabletScroll")
                .refreshable {
                    await library.refreshCollections(filter: selectedFilter)
                }
                .onChange(of: router.libraryScrollToTopToken) { token in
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
        .navigationTitle("Library")
        .navigationBarTitleDisplayMode(.large)
        .astralDarkNavigationBar()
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
        .task(id: collectionLoadKey) {
            library.loadCollectionsIfNeeded(filter: selectedFilter)
        }
    }

    private var filterChipsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: tokens.spacingSmall) {
                ForEach(LibraryFilter.allCases, id: \.id) { filter in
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
                    .accessibilityLabel("Filter library by \(filter.title)")
                    .accessibilityHint("Shows \(filter.title.lowercased()) in your library")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }

    private var quickLinksCard: some View {
        VStack(alignment: .leading, spacing: tokens.spacingSmall) {
            Text("Quick Access")
                .font(.title3)
                .astralTitleStyle(tokens: tokens)
                .foregroundColor(tokens.primaryText)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                quickLinkRow(
                    title: "Liked Songs",
                    subtitle: likedSongsSubtitle,
                    systemImage: "heart.fill",
                    accentColor: Color(hex: 0x4A6FA5)
                ) {
                    router.push(.likedSongs)
                }

                Rectangle()
                    .fill(tokens.hairline)
                    .frame(height: 1)
                    .padding(.leading, 68)
                    .accessibilityHidden(true)

                quickLinkRow(
                    title: "Downloads",
                    subtitle: "Offline playback is not available yet",
                    systemImage: "arrow.down.circle.fill",
                    accentColor: Color(hex: 0x2F855A)
                ) {
                    router.push(.downloads)
                }

                Rectangle()
                    .fill(tokens.hairline)
                    .frame(height: 1)
                    .padding(.leading, 68)
                    .accessibilityHidden(true)

                quickLinkRow(
                    title: "Recently Played",
                    subtitle: "Jump back into recent listening",
                    systemImage: "clock.arrow.circlepath",
                    accentColor: Color(hex: 0x3B82F6)
                ) {
                    router.push(.recentlyPlayed)
                }
            }
            .astralCardChrome(tokens: tokens)
        }
    }

    private func quickLinkRow(
        title: String,
        subtitle: String,
        systemImage: String,
        accentColor: Color,
        action: @escaping @MainActor () -> Void
    ) -> some View {
        Button {
            action()
        } label: {
            HStack(alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center, spacing: tokens.spacingMedium) {
                ZStack {
                    RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                        .fill(accentColor)
                        .frame(width: 40, height: 40)

                    Image(systemName: systemImage)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.white)
                }
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.semibold))
                        .foregroundColor(tokens.primaryText)
                        .multilineTextAlignment(.leading)

                    Text(subtitle)
                        .font(.caption)
                        .foregroundColor(tokens.secondaryText)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: tokens.spacingSmall)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(tokens.secondaryText)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, tokens.spacingMedium)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(subtitle)")
        .accessibilityHint("Opens \(title)")
    }

    private var libraryEntriesSection: some View {
        VStack(alignment: .leading, spacing: tokens.spacingSmall) {
            sectionHeader

            #if DEBUG
            if library.isMock {
                mockEntriesContent
            } else {
                liveEntriesContent
            }
            #else
            liveEntriesContent
            #endif
        }
    }

    private var sectionHeader: some View {
        HStack(spacing: tokens.spacingSmall) {
            Text("Your Collection")
                .font(.title3)
                .astralTitleStyle(tokens: tokens)
                .foregroundColor(tokens.primaryText)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: tokens.spacingSmall)

            if !library.isMock && library.isFilterSupported(selectedFilter) {
                Button {
                    library.loadCollections(filter: selectedFilter, reset: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(tokens.primaryText)
                        .frame(width: 44, height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                                .fill(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                                .stroke(tokens.showsCardHairline ? tokens.hairline : .clear, lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous))
                        .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .disabled(activeFeed.isLoadingInitial)
                .opacity(activeFeed.isLoadingInitial ? 0.5 : 1.0)
                .accessibilityLabel("Refresh collection")
                .accessibilityHint("Reloads saved items from \(library.providerName)")
            }

            if showsGridToggle {
                Button {
                    isGridViewEnabled.toggle()
                } label: {
                    Image(systemName: isGridViewEnabled ? "list.bullet" : "square.grid.2x2")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(tokens.primaryText)
                        .frame(width: 44, height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                                .fill(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                                .stroke(tokens.showsCardHairline ? tokens.hairline : .clear, lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous))
                        .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isGridViewEnabled ? "Switch to list view" : "Switch to grid view")
                .accessibilityHint("Changes how your collection is laid out")
            }
        }
    }

    #if DEBUG
    @ViewBuilder
    private var mockEntriesContent: some View {
        if displayedEntries.isEmpty {
            stateCard(
                systemImage: "tray",
                title: "No Matching Sample Items",
                message: "No sample library items match this filter.",
                actionTitle: "Show All"
            ) {
                selectedFilter = .all
            }
        } else {
            entriesCollectionLayout(entries: displayedEntries)
        }
    }
    #endif

    @ViewBuilder
    private var liveEntriesContent: some View {
        let feed = activeFeed

        if !library.canReadLibrary {
            stateCard(
                systemImage: "books.vertical",
                title: "Library Not Supported for \(library.providerName)",
                message: "Saved albums, playlists, and Liked Songs are not supported for \(library.providerName) in this version yet. You can still use Search and Recently Played.",
                actionTitle: nil,
                action: nil
            )
        } else if !library.isFilterSupported(selectedFilter) {
            stateCard(
                systemImage: "person.2.slash",
                title: "Followed Artists Not Supported Yet",
                message: "Saved playlists, albums, and Liked Songs are connected for \(library.providerName). Followed artists will be added in a future update.",
                actionTitle: "Show All"
            ) {
                selectedFilter = .all
            }
        } else if feed.items.isEmpty,
                  (library.signInState == .needsSignIn || feed.error?.uiAction == .signIn) {
            stateCard(
                systemImage: "person.crop.circle.badge.exclamationmark",
                title: "Sign In Required",
                message: feed.error?.uiDisplayMessage ?? "Sign in to \(library.providerName) again to view your saved library.",
                actionTitle: "Sign In"
            ) {
                session.returnToSignIn()
            }
        } else if feed.items.isEmpty,
                  let failure = feed.error,
                  failure.uiAction == .unsupported {
            stateCard(
                systemImage: "books.vertical",
                title: "Library Unavailable",
                message: failure.uiDisplayMessage,
                actionTitle: nil,
                action: nil
            )
        } else if feed.items.isEmpty,
                  (feed.isLoadingInitial || (!feed.hasLoadedInitial && feed.error == nil)) {
            loadingCard(message: "Loading \(selectedFilter.title.lowercased()) from \(library.providerName)…")
        } else if feed.items.isEmpty, let failure = feed.error {
            stateCard(
                systemImage: "exclamationmark.triangle.fill",
                title: "Could Not Load Library",
                message: failure.uiDisplayMessage,
                actionTitle: "Try Again"
            ) {
                library.loadCollections(filter: selectedFilter, reset: true)
            }
        } else if feed.items.isEmpty, feed.nextOffset != nil {
            stateCard(
                systemImage: "square.stack",
                title: "More Library Items Available",
                message: "The latest page only contained unsupported item types. Load the next page to look for saved albums and playlists.",
                actionTitle: "Load More"
            ) {
                library.loadMoreCollections(filter: selectedFilter)
            }
        } else if feed.items.isEmpty {
            stateCard(
                systemImage: "tray",
                title: emptyTitle(for: selectedFilter),
                message: emptyMessage(for: selectedFilter),
                actionTitle: "Refresh"
            ) {
                library.loadCollections(filter: selectedFilter, reset: true)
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

                        Text("Refreshing library…")
                            .font(.caption)
                            .foregroundColor(tokens.secondaryText)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Refreshing library")
                } else if let refreshError = feed.refreshError {
                    stateCard(
                        systemImage: refreshError.uiAction == .signIn
                            ? "person.crop.circle.badge.exclamationmark"
                            : "exclamationmark.triangle.fill",
                        title: refreshError.uiAction == .signIn ? "Sign In Required" : "Could Not Refresh Library",
                        message: refreshError.uiDisplayMessage,
                        actionTitle: refreshError.uiAction == .signIn ? "Sign In" : "Try Again"
                    ) {
                        if refreshError.uiAction == .signIn {
                            session.returnToSignIn()
                        } else {
                            library.loadCollections(filter: selectedFilter, reset: true)
                        }
                    }
                }

                entriesCollectionLayout(entries: feed.items)

                collectionPagingFooter(feed: feed)
            }
        }
    }

    @ViewBuilder
    private func entriesCollectionLayout(entries: [LibraryEntryItem]) -> some View {
        if usesLibraryGrid {
            LazyVGrid(columns: libraryGridColumns, spacing: tokens.spacingMedium) {
                ForEach(entries, id: \.id) { entry in
                    libraryEntryGridCard(entry)
                }
            }
        } else {
            LazyVStack(spacing: tokens.spacingSmall) {
                ForEach(entries, id: \.id) { entry in
                    libraryEntryRow(entry)
                }
            }
        }
    }

    @ViewBuilder
    private func collectionPagingFooter(feed: LibraryStore.CollectionFeedState) -> some View {
        if feed.isLoadingMore {
            HStack(spacing: tokens.spacingSmall) {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(tokens.accent)
                    .accessibilityHidden(true)

                Text("Loading more items…")
                    .font(.subheadline)
                    .foregroundColor(tokens.secondaryText)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, tokens.spacingMedium)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Loading more items")
        } else if let moreError = feed.loadMoreError {
            stateCard(
                systemImage: moreError.uiAction == .signIn
                    ? "person.crop.circle.badge.exclamationmark"
                    : "exclamationmark.triangle.fill",
                title: moreError.uiAction == .signIn ? "Sign In Required" : "Could Not Load More Items",
                message: moreError.uiDisplayMessage,
                actionTitle: moreError.uiAction == .signIn ? "Sign In" : "Try Again"
            ) {
                if moreError.uiAction == .signIn {
                    session.returnToSignIn()
                } else {
                    library.loadMoreCollections(filter: selectedFilter)
                }
            }
        } else if feed.nextOffset != nil {
            Button {
                library.loadMoreCollections(filter: selectedFilter)
            } label: {
                Text("Load More")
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
                library.loadMoreCollections(filter: selectedFilter)
            }
            .accessibilityLabel("Load more library items")
            .accessibilityHint("Fetches the next page of saved items from \(library.providerName)")
        }
    }

    private func emptyTitle(for filter: LibraryFilter) -> String {
        switch filter {
        case .all:
            return "Your Library Is Empty"
        case .playlists:
            return "No Saved Playlists"
        case .albums:
            return "No Saved Albums"
        case .artists:
            return "No Followed Artists"
        }
    }

    private func emptyMessage(for filter: LibraryFilter) -> String {
        switch filter {
        case .all:
            return "Albums and playlists saved in your \(library.providerName) library will appear here."
        case .playlists:
            return "Playlists you create or follow on \(library.providerName) will appear here."
        case .albums:
            return "Albums you save on \(library.providerName) will appear here."
        case .artists:
            return "Followed artists are not available in this version."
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

    private func libraryEntryGridCard(_ entry: LibraryEntryItem) -> some View {
        Button {
            openEntry(entry)
        } label: {
            VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                AstralArtworkView(
                    url: entry.artworkURL,
                    accentHex: entry.accentHex,
                    fallbackSystemImage: systemImage(for: entry.kind),
                    isCircular: entry.kind == .artist,
                    cornerRadius: tokens.cardCornerRadius,
                    iconFontSize: 28,
                    showsHairline: tokens.showsCardHairline
                )
                .aspectRatio(1, contentMode: .fit)

                Text(entry.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(tokens.primaryText)
                    .lineLimit(1)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 4) {
                    if entry.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundColor(tokens.accent)
                            .accessibilityHidden(true)
                    }

                    Text(entry.subtitle)
                        .font(.caption)
                        .foregroundColor(tokens.secondaryText)
                        .lineLimit(1)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(entry.title), \(entry.subtitle)\(entry.isPinned ? ", Pinned" : "")"
        )
        .accessibilityHint("Opens \(entry.title)")
    }

    private func libraryEntryRow(_ entry: LibraryEntryItem) -> some View {
        Button {
            openEntry(entry)
        } label: {
            HStack(spacing: tokens.spacingMedium) {
                entryArtwork(for: entry)

                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.title)
                        .font(.body.weight(.semibold))
                        .foregroundColor(tokens.primaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 6) {
                        if entry.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.caption2)
                                .foregroundColor(tokens.accent)
                                .accessibilityHidden(true)
                        }

                        Text(entry.subtitle)
                            .font(.subheadline)
                            .foregroundColor(tokens.secondaryText)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            .multilineTextAlignment(.leading)
                    }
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
        .accessibilityLabel(
            "\(entry.title), \(entry.subtitle)\(entry.isPinned ? ", Pinned" : "")"
        )
        .accessibilityHint("Opens \(entry.title)")
    }

    private func entryArtwork(for entry: LibraryEntryItem) -> some View {
        AstralArtworkView(
            url: entry.artworkURL,
            accentHex: entry.accentHex,
            fallbackSystemImage: systemImage(for: entry.kind),
            isCircular: entry.kind == .artist,
            cornerRadius: tokens.controlCornerRadius,
            iconFontSize: 18,
            showsHairline: tokens.showsCardHairline
        )
        .frame(width: 52, height: 52)
    }

    private func systemImage(for kind: MediaKind) -> String {
        switch kind {
        case .track:
            return "music.note"
        case .album:
            return "opticaldisc"
        case .artist:
            return "person.fill"
        case .playlist:
            return "music.note.list"
        case .category:
            return "square.grid.2x2"
        }
    }

    private func openEntry(_ entry: LibraryEntryItem) {
        if entry.id == "astral:collection:liked" {
            router.push(.likedSongs)
            return
        }
        if entry.kind == .artist {
            router.push(
                .artist(
                    id: entry.id,
                    name: entry.title,
                    accentHex: entry.accentHex,
                    artworkURL: entry.artworkURL
                )
            )
        } else {
            router.push(
                .collection(
                    id: entry.id,
                    title: entry.title,
                    subtitle: entry.subtitle,
                    kind: entry.kind,
                    accentHex: entry.accentHex,
                    artworkURL: entry.artworkURL
                )
            )
        }
    }

    #if DEBUG
    @ViewBuilder
    private var mockDataFooter: some View {
        if library.isMock {
            let capsFooterWidth = tabletMetrics.usesTabletPageAdaptations
                && !(usesLibraryGrid && !displayedEntries.isEmpty)
            HStack(spacing: tokens.spacingSmall) {
                Image(systemName: "tray.full")
                    .font(.caption)
                    .foregroundColor(tokens.secondaryText)
                    .accessibilityHidden(true)

                Text("Sample library entries: preview mode without a signed-in provider.")
                    .font(.caption)
                    .foregroundColor(tokens.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, tokens.spacingSmall)
            .frame(
                maxWidth: capsFooterWidth ? .infinity : nil,
                alignment: .leading
            )
            .tabletCappedWidth(
                TabletWindowMetrics.maxPageWidth,
                enabled: capsFooterWidth
            )
            .accessibilityElement(children: .combine)
        }
    }
    #endif
}
