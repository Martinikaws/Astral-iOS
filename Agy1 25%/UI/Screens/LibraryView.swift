// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI

@MainActor
struct LibraryView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var catalog: CatalogStore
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

    // The core cannot read the provider library yet, so live mode has no library entries.
    // TODO: bind to a library read once Core exposes one.
    private var libraryEntries: [LibraryEntryItem] {
        catalog.isMock ? MockCatalog.libraryEntries : []
    }

    private var filteredEntries: [LibraryEntryItem] {
        switch selectedFilter {
        case .all:
            return libraryEntries
        case .playlists:
            return libraryEntries.filter { $0.kind == .playlist }
        case .artists:
            return libraryEntries.filter { $0.kind == .artist }
        case .albums:
            return libraryEntries.filter { $0.kind == .album }
        }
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
                                    enabled: tabletMetrics.usesTabletPageAdaptations && !(usesLibraryGrid && !filteredEntries.isEmpty)
                                )

                            mockDataFooter
                        }
                        .padding(.horizontal, tokens.spacingMedium)
                        .padding(.top, tokens.spacingSmall)
                        .padding(.bottom, tokens.spacingLarge + effectiveBottomClearance)
                    }
                }
                .coordinateSpace(name: "libraryTabletScroll")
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
                    subtitle: "Tracks you have hearted",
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
            if showsGridToggle {
                HStack(spacing: tokens.spacingSmall) {
                    Text("Your Collection")
                        .font(.title3)
                        .astralTitleStyle(tokens: tokens)
                        .foregroundColor(tokens.primaryText)
                        .accessibilityAddTraits(.isHeader)

                    Spacer(minLength: tokens.spacingSmall)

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
            } else {
                Text("Your Collection")
                    .font(.title3)
                    .astralTitleStyle(tokens: tokens)
                    .foregroundColor(tokens.primaryText)
                    .accessibilityAddTraits(.isHeader)
            }

            if filteredEntries.isEmpty {
                Text(catalog.isMock
                    ? "No sample library items match this filter."
                    : "Your provider library is not connected yet. Liked Songs and Recently Played above work for songs you play in Astral.")
                    .font(.subheadline)
                    .foregroundColor(tokens.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(tokens.spacingMedium)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .astralCardChrome(tokens: tokens)
            } else if usesLibraryGrid {
                LazyVGrid(columns: libraryGridColumns, spacing: tokens.spacingMedium) {
                    ForEach(filteredEntries, id: \.id) { entry in
                        libraryEntryGridCard(entry)
                    }
                }
            } else {
                LazyVStack(spacing: tokens.spacingSmall) {
                    ForEach(filteredEntries, id: \.id) { entry in
                        libraryEntryRow(entry)
                    }
                }
            }
        }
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

    @ViewBuilder
    private var mockDataFooter: some View {
        if catalog.isMock {
            let capsFooterWidth = tabletMetrics.usesTabletPageAdaptations
                && !(usesLibraryGrid && !filteredEntries.isEmpty)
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
}
