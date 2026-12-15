// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI

@MainActor
struct TrackRowView: View {
    let track: TrackItem
    let queueContext: [TrackItem]
    let queueIndex: Int?

    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(track: TrackItem, queueContext: [TrackItem], queueIndex: Int? = nil) {
        self.track = track
        self.queueContext = queueContext
        self.queueIndex = queueIndex
    }

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var isCurrentTrack: Bool {
        playback.currentTrack?.id == track.id
    }

    var body: some View {
        let isPodcast = track.isPodcastEpisode
        let isLiked = playback.isLiked(track)
        let isLikeInProgress = playback.isLikeInProgress(track)
        let isLikeUnconfirmed = playback.isLikeUnconfirmed(track)
        let isSaved = playback.isEpisodeSaved(track)

        HStack(spacing: tokens.spacingMedium) {
            Button {
                playback.play(track, queue: queueContext, startingAt: queueIndex)
            } label: {
                HStack(spacing: tokens.spacingMedium) {
                    AstralArtworkView(
                        url: track.artworkURL,
                        accentHex: track.accentHex,
                        fallbackSystemImage: isCurrentTrack && playback.isPlaying
                            ? "waveform"
                            : (isPodcast ? "mic.fill" : "music.note"),
                        cornerRadius: tokens.controlCornerRadius,
                        iconFontSize: 18,
                        showsHairline: tokens.showsCardHairline
                    )
                    .frame(width: 48, height: 48)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title)
                            .font(.body.weight(isCurrentTrack ? .semibold : .medium))
                            .foregroundColor(isCurrentTrack ? tokens.accent : tokens.primaryText)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            .multilineTextAlignment(.leading)

                        HStack(spacing: 6) {
                            if track.isExplicit {
                                Text("E")
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(tokens.onAccent)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(
                                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                                            .fill(tokens.secondaryText)
                                    )
                                    .accessibilityHidden(true)
                            }

                            Text(track.artistName)
                                .font(.subheadline)
                                .foregroundColor(tokens.secondaryText)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                .multilineTextAlignment(.leading)
                        }

                        if dynamicTypeSize.isAccessibilitySize {
                            Text(track.formattedDuration)
                                .font(.caption.monospacedDigit())
                                .foregroundColor(tokens.secondaryText)
                        }
                    }

                    Spacer(minLength: tokens.spacingSmall)

                    if !dynamicTypeSize.isAccessibilitySize {
                        Text(track.formattedDuration)
                            .font(.caption.monospacedDigit())
                            .foregroundColor(tokens.secondaryText)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(rowAccessibilityLabel)
            .accessibilityHint("Plays \(track.title)")
            .accessibilityAddTraits(isCurrentTrack ? .isSelected : [])
            .accessibilityAction(named: Text("Play Next")) {
                playback.playNext(track)
            }
            .accessibilityAction(named: Text("Add to Queue")) {
                playback.addToQueue(track)
            }

            if isPodcast {
                Button {
                    playback.toggleSaveEpisode(track)
                } label: {
                    Image(systemName: isSaved ? "star.fill" : "star")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundColor(isSaved ? tokens.accent : tokens.secondaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    isSaved
                        ? "Remove \(track.title) from Saved Episodes"
                        : "Save \(track.title)"
                )
                .accessibilityHint("Toggles saved status for \(track.title)")
                .accessibilityAddTraits(isSaved ? .isSelected : [])
            } else if playback.canToggleTrackLikes {
                Button {
                    playback.toggleLike(track)
                } label: {
                    Group {
                        if isLikeInProgress {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .controlSize(.small)
                                .tint(tokens.accent)
                        } else if isLikeUnconfirmed {
                            Image(systemName: "arrow.clockwise.circle")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundColor(tokens.accent)
                        } else {
                            Image(systemName: isLiked ? "heart.fill" : "heart")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundColor(isLiked ? tokens.accent : tokens.secondaryText)
                        }
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .disabled(isLikeInProgress)
                .accessibilityLabel(
                    isLikeInProgress
                        ? "Updating Liked Songs for \(track.title)"
                        : (isLikeUnconfirmed
                            ? "Refresh liked status for \(track.title)"
                            : (isLiked
                                ? "Remove \(track.title) from Liked Songs"
                                : "Add \(track.title) to Liked Songs"))
                )
                .accessibilityHint(
                    isLikeUnconfirmed
                        ? "Checks your library to confirm whether \(track.title) is liked"
                        : "Toggles like status for \(track.title)"
                )
                .accessibilityAddTraits(isLiked ? .isSelected : [])
            }
        }
        .padding(.horizontal, tokens.spacingMedium)
        .padding(.vertical, tokens.spacingSmall)
        .astralCardChrome(tokens: tokens)
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: tokens.cardCornerRadius, style: .continuous))
        .contextMenu {
            Button {
                playback.playNext(track)
            } label: {
                Label("Play Next", systemImage: "text.insert")
            }

            Button {
                playback.addToQueue(track)
            } label: {
                Label("Add to Queue", systemImage: "text.append")
            }

            if isPodcast {
                Button {
                    playback.toggleSaveEpisode(track)
                } label: {
                    Label(
                        isSaved ? "Remove from Saved Episodes" : "Save Episode",
                        systemImage: isSaved ? "star.slash" : "star"
                    )
                }
            } else if playback.canToggleTrackLikes {
                Button {
                    playback.toggleLike(track)
                } label: {
                    Label(
                        isLikeUnconfirmed
                            ? "Refresh Liked Status"
                            : (isLiked ? "Remove from Liked Songs" : "Add to Liked Songs"),
                        systemImage: isLikeUnconfirmed
                            ? "arrow.clockwise.circle"
                            : (isLiked ? "heart.slash" : "heart")
                    )
                }
                .disabled(isLikeInProgress)
            }
        }
    }

    private var rowAccessibilityLabel: String {
        var parts: [String] = [
            "\(track.title) by \(track.artistName)",
            track.formattedDuration
        ]
        if track.isExplicit {
            parts.append("Explicit")
        }
        if isCurrentTrack {
            parts.append(playback.isPlaying ? "Playing" : "Paused")
        }
        return parts.joined(separator: ", ")
    }
}

@MainActor
struct CollectionDetailView: View {
    let collectionID: String
    let title: String
    let subtitle: String
    let kind: MediaKind
    let accentHex: UInt32
    let artworkURL: URL?

    @EnvironmentObject private var catalog: CatalogStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.tabletPageBottomClearance) private var tabletPageBottomClearance
    @Environment(\.tabletVerticalScrollHandler) private var tabletVerticalScrollHandler

    @State private var loadedTracks: [TrackItem] = []
    @State private var isLoading: Bool = false
    @State private var loadError: String?
    @State private var reloadNonce: Int = 0
    @State private var measuredContentWidth: CGFloat = 0

    init(
        collectionID: String,
        title: String,
        subtitle: String,
        kind: MediaKind,
        accentHex: UInt32,
        artworkURL: URL? = nil
    ) {
        self.collectionID = collectionID
        self.title = title
        self.subtitle = subtitle
        self.kind = kind
        self.accentHex = accentHex
        self.artworkURL = artworkURL
    }

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var isPodcastShow: Bool {
        collectionID.hasPrefix("astral:show:")
    }

    private var collectionBadge: String {
        isPodcastShow ? "Podcast" : badgeLabel(for: kind)
    }

    private var collectionIcon: String {
        isPodcastShow ? "mic.fill" : systemImage(for: kind)
    }

    private var itemCountUnit: String {
        isPodcastShow ? "episode" : "track"
    }

    private var trackCountLabel: String {
        tracks.count == 1 ? "1 \(itemCountUnit)" : "\(tracks.count) \(itemCountUnit)s"
    }

    private var usesLargeTabletHeader: Bool {
        tabletMetrics.isPadIdiom && tabletMetrics.isLarge && !dynamicTypeSize.isAccessibilitySize
    }

    private var effectiveContentWidth: CGFloat {
        if measuredContentWidth > 0 {
            return measuredContentWidth
        }
        let fallback = min(
            tabletMetrics.pageContentWidth(for: lookStore.activeLook),
            TabletWindowMetrics.maxPageWidth
        ) - (tokens.spacingMedium * 2)
        return max(0, fallback)
    }

    private var placesActionsInsideBasicHeader: Bool {
        usesLargeTabletHeader
            && lookStore.activeLook == .basic
            && tabletMetrics.basicCollectionActionsAlongsideMetadata(contentWidth: effectiveContentWidth)
    }

    private var tracks: [TrackItem] {
        if isPodcastShow {
            return catalog.isMock ? MockPodcastCatalog.episodes(forShowID: collectionID) : []
        }
        return loadedTracks
    }

    private func loadTracks() async {
        guard !isPodcastShow else { return }
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            let result = try await catalog.tracks(forCollectionID: collectionID)
            guard !Task.isCancelled else { return }
            loadedTracks = result
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            loadError = catalog.message(for: error)
        }
    }

    var body: some View {
        let effectiveBottomClearance = tabletMetrics.usesTabletPageAdaptations ? tabletPageBottomClearance : 0
        ZStack {
            AstralLookBackdrop()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    if tabletVerticalScrollHandler != nil {
                        TabletVerticalScrollProbe(coordinateSpace: "collectionDetailTabletScroll")
                    }

                    LazyVStack(alignment: .leading, spacing: tokens.spacingLarge) {
                        if usesLargeTabletHeader && lookStore.activeLook == .basic {
                            basicLargeCollectionHeader(
                                contentWidth: effectiveContentWidth,
                                includesActions: placesActionsInsideBasicHeader
                            )
                        } else if usesLargeTabletHeader && lookStore.activeLook == .starryNight {
                            starryLargeCollectionHeader(contentWidth: effectiveContentWidth)
                        } else {
                            DetailHeroBanner(
                                title: title,
                                subtitle: subtitle,
                                badge: collectionBadge,
                                systemImage: collectionIcon,
                                accentHex: accentHex,
                                trackCount: tracks.count,
                                itemCountUnit: itemCountUnit,
                                isCircularArtwork: false,
                                artworkURL: artworkURL
                            )
                        }

                        if !tracks.isEmpty && !placesActionsInsideBasicHeader {
                            DetailPlaybackActionBar(
                                subjectName: title,
                                tracks: tracks
                            )
                        }

                        DetailLoadStatus(isLoading: isLoading, errorMessage: loadError) {
                            reloadNonce += 1
                        }

                        if !tracks.isEmpty || (!isLoading && loadError == nil) {
                            DetailTrackListSection(
                                headerTitle: isPodcastShow ? "Episodes" : "Tracks",
                                tracks: tracks,
                                emptyMessage: isPodcastShow
                                    ? "No episodes are available for this show."
                                    : "No tracks were found in this collection."
                            )
                        }

                        DetailMockFooter()
                    }
                    .tabletMeasureWidth { measuredContentWidth = $0 }
                    .padding(.horizontal, tokens.spacingMedium)
                    .padding(.top, tokens.spacingMedium)
                    .padding(.bottom, tokens.spacingLarge + effectiveBottomClearance)
                }
                .tabletCappedWidth(
                    TabletWindowMetrics.maxPageWidth,
                    enabled: tabletMetrics.usesTabletPageAdaptations
                )
            }
            .coordinateSpace(name: "collectionDetailTabletScroll")
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .astralDarkNavigationBar()
        .task(id: reloadNonce) {
            await loadTracks()
        }
    }

    private func basicLargeCollectionHeader(
        contentWidth: CGFloat,
        includesActions: Bool
    ) -> some View {
        let coverSide = tabletMetrics.basicCollectionCoverSide(contentWidth: contentWidth)
        return HStack(alignment: .bottom, spacing: 24) {
            AstralArtworkView(
                url: artworkURL,
                accentHex: accentHex,
                fallbackSystemImage: collectionIcon,
                isCircular: false,
                cornerRadius: tokens.cardCornerRadius,
                iconFontSize: min(max(coverSide * 0.22, 32), 64),
                showsHairline: true
            )
            .frame(width: coverSide, height: coverSide)
            .shadow(color: Color.black.opacity(0.30), radius: 16, x: 0, y: 8)

            VStack(alignment: .leading, spacing: tokens.spacingMedium) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(collectionBadge.uppercased())
                        .font(.caption2.weight(.bold))
                        .foregroundColor(tokens.accent)

                    Text(title)
                        .font(.largeTitle)
                        .astralTitleStyle(tokens: tokens)
                        .foregroundColor(tokens.primaryText)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundColor(tokens.secondaryText)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(trackCountLabel)
                        .font(.caption)
                        .foregroundColor(tokens.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)

                if includesActions && !tracks.isEmpty {
                    DetailPlaybackActionBar(
                        subjectName: title,
                        tracks: tracks
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func starryLargeCollectionHeader(contentWidth: CGFloat) -> some View {
        let coverSide = tabletMetrics.immersiveCollectionCoverSide(
            pageWidth: contentWidth,
            pageHeight: tabletMetrics.windowHeight
        )
        return VStack(spacing: tokens.spacingMedium) {
            AstralArtworkView(
                url: artworkURL,
                accentHex: accentHex,
                fallbackSystemImage: collectionIcon,
                isCircular: false,
                cornerRadius: tokens.cardCornerRadius,
                iconFontSize: min(max(coverSide * 0.22, 36), 68),
                showsHairline: true
            )
            .frame(width: coverSide, height: coverSide)
            .shadow(color: Color.black.opacity(0.35), radius: 20, x: 0, y: 10)

            VStack(spacing: 6) {
                Text(collectionBadge.uppercased())
                    .font(.caption2.weight(.bold))
                    .foregroundColor(tokens.accent)

                Text(title)
                    .font(.title)
                    .astralTitleStyle(tokens: tokens)
                    .foregroundColor(tokens.primaryText)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)

                Text(subtitle)
                    .font(.subheadline)
                    .foregroundColor(tokens.secondaryText)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)

                Text(trackCountLabel)
                    .font(.caption)
                    .foregroundColor(tokens.secondaryText)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, tokens.spacingSmall)
    }

    private func badgeLabel(for kind: MediaKind) -> String {
        switch kind {
        case .track:
            return "Single"
        case .album:
            return "Album"
        case .artist:
            return "Artist"
        case .playlist:
            return "Playlist"
        case .category:
            return "Category"
        }
    }

    private func systemImage(for kind: MediaKind) -> String {
        switch kind {
        case .track:
            return "music.note"
        case .album:
            return "opticaldisc"
        case .artist:
            return "person.wave.2"
        case .playlist:
            return "music.note.list"
        case .category:
            return "square.grid.2x2"
        }
    }
}

@MainActor
struct ArtistDetailView: View {
    let artistID: String
    let name: String
    let accentHex: UInt32
    let artworkURL: URL?

    @EnvironmentObject private var catalog: CatalogStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.tabletPageBottomClearance) private var tabletPageBottomClearance
    @Environment(\.tabletVerticalScrollHandler) private var tabletVerticalScrollHandler

    @State private var tracks: [TrackItem] = []
    @State private var isLoading: Bool = false
    @State private var loadError: String?
    @State private var reloadNonce: Int = 0

    init(
        artistID: String,
        name: String,
        accentHex: UInt32,
        artworkURL: URL? = nil
    ) {
        self.artistID = artistID
        self.name = name
        self.accentHex = accentHex
        self.artworkURL = artworkURL
    }

    private var tokens: AstralLookTokens { lookStore.tokens }

    private func loadTracks() async {
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            let result = try await catalog.tracks(forArtistName: name)
            guard !Task.isCancelled else { return }
            tracks = result
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            loadError = catalog.message(for: error)
        }
    }

    var body: some View {
        let effectiveBottomClearance = tabletMetrics.usesTabletPageAdaptations ? tabletPageBottomClearance : 0
        ZStack {
            AstralLookBackdrop()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    if tabletVerticalScrollHandler != nil {
                        TabletVerticalScrollProbe(coordinateSpace: "artistDetailTabletScroll")
                    }

                    LazyVStack(alignment: .leading, spacing: tokens.spacingLarge) {
                        artistHeroSection

                        if !tracks.isEmpty {
                            DetailPlaybackActionBar(
                                subjectName: name,
                                tracks: tracks
                            )
                        }

                        DetailLoadStatus(isLoading: isLoading, errorMessage: loadError) {
                            reloadNonce += 1
                        }

                        if !tracks.isEmpty || (!isLoading && loadError == nil) {
                            DetailTrackListSection(
                                headerTitle: "Popular",
                                tracks: tracks,
                                emptyMessage: "No songs found for \(name)."
                            )
                        }

                        DetailMockFooter()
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
            .coordinateSpace(name: "artistDetailTabletScroll")
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .astralDarkNavigationBar()
        .task(id: reloadNonce) {
            await loadTracks()
        }
    }

    @ViewBuilder
    private var artistHeroSection: some View {
        let banner = DetailHeroBanner(
            title: name,
            subtitle: catalog.isMock ? "Sample artist tracks" : "Songs matching \(name)",
            badge: "Artist",
            systemImage: "person.fill",
            accentHex: accentHex,
            trackCount: tracks.count,
            isCircularArtwork: true,
            artworkURL: artworkURL
        )

        if tabletMetrics.usesTabletPageAdaptations
            && lookStore.activeLook == .starryNight
            && !dynamicTypeSize.isAccessibilitySize {
            banner
                .frame(
                    maxHeight: tabletMetrics.immersiveArtistHeroMaxHeight(
                        measuredHeight: tabletMetrics.windowHeight
                    )
                )
                .clipped()
        } else {
            banner
        }
    }
}

@MainActor
struct CategoryDetailView: View {
    let categoryID: String
    let title: String
    let accentHex: UInt32
    let artworkURL: URL?

    @EnvironmentObject private var catalog: CatalogStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.tabletPageBottomClearance) private var tabletPageBottomClearance
    @Environment(\.tabletVerticalScrollHandler) private var tabletVerticalScrollHandler

    @State private var tracks: [TrackItem] = []
    @State private var isLoading: Bool = false
    @State private var loadError: String?
    @State private var reloadNonce: Int = 0

    init(
        categoryID: String,
        title: String,
        accentHex: UInt32,
        artworkURL: URL? = nil
    ) {
        self.categoryID = categoryID
        self.title = title
        self.accentHex = accentHex
        self.artworkURL = artworkURL
    }

    private var tokens: AstralLookTokens { lookStore.tokens }

    private func loadTracks() async {
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            let result = try await catalog.tracks(forCategoryTitle: title, categoryID: categoryID)
            guard !Task.isCancelled else { return }
            tracks = result
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            loadError = catalog.message(for: error)
        }
    }

    var body: some View {
        let effectiveBottomClearance = tabletMetrics.usesTabletPageAdaptations ? tabletPageBottomClearance : 0
        ZStack {
            AstralLookBackdrop()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    if tabletVerticalScrollHandler != nil {
                        TabletVerticalScrollProbe(coordinateSpace: "categoryDetailTabletScroll")
                    }

                    LazyVStack(alignment: .leading, spacing: tokens.spacingLarge) {
                        DetailHeroBanner(
                            title: title,
                            subtitle: catalog.isMock ? "Curated sample picks for \(title)" : "Songs matching \(title)",
                            badge: "Category",
                            systemImage: "sparkles",
                            accentHex: accentHex,
                            trackCount: tracks.count,
                            isCircularArtwork: false,
                            artworkURL: artworkURL
                        )

                        if !tracks.isEmpty {
                            DetailPlaybackActionBar(
                                subjectName: title,
                                tracks: tracks
                            )
                        }

                        DetailLoadStatus(isLoading: isLoading, errorMessage: loadError) {
                            reloadNonce += 1
                        }

                        if !tracks.isEmpty || (!isLoading && loadError == nil) {
                            DetailTrackListSection(
                                headerTitle: "Featured Tracks",
                                tracks: tracks,
                                emptyMessage: "No songs found for this category."
                            )
                        }

                        DetailMockFooter()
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
            .coordinateSpace(name: "categoryDetailTabletScroll")
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .astralDarkNavigationBar()
        .task(id: reloadNonce) {
            await loadTracks()
        }
    }
}

@MainActor
struct SimpleDestinationView: View {
    let title: String
    let subtitle: String
    let tracks: [TrackItem]
    let accentHex: UInt32

    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.tabletPageBottomClearance) private var tabletPageBottomClearance
    @Environment(\.tabletVerticalScrollHandler) private var tabletVerticalScrollHandler

    init(title: String, subtitle: String, tracks: [TrackItem], accentHex: UInt32) {
        self.title = title
        self.subtitle = subtitle
        self.tracks = tracks
        self.accentHex = accentHex
    }

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        let effectiveBottomClearance = tabletMetrics.usesTabletPageAdaptations ? tabletPageBottomClearance : 0
        ZStack {
            AstralLookBackdrop()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    if tabletVerticalScrollHandler != nil {
                        TabletVerticalScrollProbe(coordinateSpace: "simpleDestinationTabletScroll")
                    }

                    LazyVStack(alignment: .leading, spacing: tokens.spacingLarge) {
                        DetailHeroBanner(
                            title: title,
                            subtitle: subtitle,
                            badge: "Library",
                            systemImage: "music.note.list",
                            accentHex: accentHex,
                            trackCount: tracks.count,
                            isCircularArtwork: false
                        )

                        if !tracks.isEmpty {
                            DetailPlaybackActionBar(
                                subjectName: title,
                                tracks: tracks
                            )
                        }

                        DetailTrackListSection(
                            headerTitle: "Tracks",
                            tracks: tracks,
                            emptyMessage: "Nothing here yet."
                        )

                        DetailMockFooter()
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
            .coordinateSpace(name: "simpleDestinationTabletScroll")
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .astralDarkNavigationBar()
    }
}

@MainActor
private struct DetailHeroBanner: View {
    let title: String
    let subtitle: String
    let badge: String
    let systemImage: String
    let accentHex: UInt32
    let trackCount: Int
    let itemCountUnit: String
    let isCircularArtwork: Bool
    let artworkURL: URL?

    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(
        title: String,
        subtitle: String,
        badge: String,
        systemImage: String,
        accentHex: UInt32,
        trackCount: Int,
        itemCountUnit: String = "track",
        isCircularArtwork: Bool,
        artworkURL: URL? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.badge = badge
        self.systemImage = systemImage
        self.accentHex = accentHex
        self.trackCount = trackCount
        self.itemCountUnit = itemCountUnit
        self.isCircularArtwork = isCircularArtwork
        self.artworkURL = artworkURL
    }

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        VStack(alignment: .leading, spacing: tokens.spacingMedium) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: tokens.spacingMedium) {
                    heroArtwork
                    heroTextContent
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: tokens.spacingMedium) {
                    heroArtwork
                    heroTextContent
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
                            Color(hex: accentHex),
                            reduceTransparency
                                ? tokens.resolvedSurface(reduceTransparency: true)
                                : Color(hex: accentHex, alpha: 0.45)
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

    private var heroArtwork: some View {
        AstralArtworkView(
            url: artworkURL,
            accentHex: accentHex,
            fallbackSystemImage: systemImage,
            isCircular: isCircularArtwork,
            cornerRadius: tokens.cardCornerRadius,
            iconFontSize: 30,
            showsHairline: true
        )
        .frame(width: 84, height: 84)
    }

    private var heroTextContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(badge.uppercased())
                .font(.caption2.weight(.bold))
                .foregroundColor(.white.opacity(reduceTransparency ? 1.0 : 0.85))

            Text(title)
                .font(.title2)
                .astralTitleStyle(tokens: tokens)
                .foregroundColor(.white)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)

            Text(subtitle)
                .font(.subheadline)
                .foregroundColor(.white.opacity(reduceTransparency ? 0.95 : 0.85))
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)

            Text(trackCount == 1 ? "1 \(itemCountUnit)" : "\(trackCount) \(itemCountUnit)s")
                .font(.caption)
                .foregroundColor(.white.opacity(reduceTransparency ? 0.90 : 0.75))
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

@MainActor
private struct DetailPlaybackActionBar: View {
    let subjectName: String
    let tracks: [TrackItem]

    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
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

    private var playButton: some View {
        Button {
            playback.playCollection(tracks)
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
        .accessibilityLabel("Play \(subjectName)")
        .accessibilityHint("Starts playing from the first available track")
    }

    private var shuffleButton: some View {
        Button {
            playback.playCollection(tracks.shuffled())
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
        .accessibilityLabel("Shuffle \(subjectName)")
        .accessibilityHint("Plays tracks in shuffled order")
    }
}

@MainActor
private struct DetailTrackListSection: View {
    let headerTitle: String
    let tracks: [TrackItem]
    let emptyMessage: String

    @EnvironmentObject private var lookStore: LookStore

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        VStack(alignment: .leading, spacing: tokens.spacingSmall) {
            Text(headerTitle)
                .font(.headline)
                .astralTitleStyle(tokens: tokens)
                .foregroundColor(tokens.primaryText)
                .accessibilityAddTraits(.isHeader)

            if tracks.isEmpty {
                Text(emptyMessage)
                    .font(.subheadline)
                    .foregroundColor(tokens.secondaryText)
                    .padding(tokens.spacingMedium)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .astralCardChrome(tokens: tokens)
            } else {
                LazyVStack(spacing: tokens.spacingSmall) {
                    ForEach(Array(tracks.enumerated()), id: \.offset) { index, track in
                        TrackRowView(track: track, queueContext: tracks, queueIndex: index)
                    }
                }
            }
        }
    }
}

@MainActor
private struct DetailMockFooter: View {
    @EnvironmentObject private var catalog: CatalogStore
    @EnvironmentObject private var lookStore: LookStore

    private var tokens: AstralLookTokens { lookStore.tokens }

    @ViewBuilder
    var body: some View {
        if catalog.isMock {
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
    }
}

/// Spinner while a collection loads from the core, or the failure message with a retry button.
@MainActor
private struct DetailLoadStatus: View {
    let isLoading: Bool
    let errorMessage: String?
    let retry: @MainActor () -> Void

    @EnvironmentObject private var lookStore: LookStore

    private var tokens: AstralLookTokens { lookStore.tokens }

    @ViewBuilder
    var body: some View {
        if let errorMessage {
            VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                Text(errorMessage)
                    .font(.subheadline)
                    .foregroundColor(tokens.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    retry()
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
                .accessibilityLabel("Try again")
                .accessibilityHint("Reloads this list")
            }
            .padding(tokens.spacingMedium)
            .frame(maxWidth: .infinity, alignment: .leading)
            .astralCardChrome(tokens: tokens)
        } else if isLoading {
            HStack(spacing: tokens.spacingSmall) {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(tokens.accent)
                    .accessibilityHidden(true)

                Text("Loading…")
                    .font(.subheadline)
                    .foregroundColor(tokens.secondaryText)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Loading")
        }
    }
}
