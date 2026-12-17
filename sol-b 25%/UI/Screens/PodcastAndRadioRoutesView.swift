// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Round 3 Radio and Podcast Show routes.
// - RadioRouteView is backed by Codex's live `AstralCoreService.radioTracks(seedURI:)`.
// - PodcastShowRouteView provides a clean route for podcast shows without sample data in Release.

import Foundation
import SwiftUI

@MainActor
struct RadioRouteView: View {
    let seedURI: String
    let seedTitle: String
    let accentHex: UInt32
    let artworkURL: URL?

    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.tabletPageBottomClearance) private var tabletPageBottomClearance

    @State private var tracks: [TrackItem] = []
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        let effectiveBottomClearance = tabletMetrics.usesTabletPageAdaptations ? tabletPageBottomClearance : 0

        ZStack {
            AstralLookBackdrop()

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: tokens.spacingLarge) {
                    radioHeader

                    if isLoading {
                        HStack(spacing: tokens.spacingSmall) {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .tint(tokens.accent)
                            Text("Building radio station…")
                                .font(.subheadline)
                                .foregroundColor(tokens.secondaryText)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 28)
                    } else if let errorMessage {
                        VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                            Text(errorMessage)
                                .font(.subheadline)
                                .foregroundColor(tokens.primaryText)
                                .fixedSize(horizontal: false, vertical: true)

                            Button {
                                Task { @MainActor in await loadRadio() }
                            } label: {
                                Label("Try Again", systemImage: "arrow.clockwise")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(tokens.onAccent)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 8)
                                    .background(Capsule().fill(tokens.accent))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(tokens.spacingMedium)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: tokens.cardCornerRadius, style: .continuous)
                                .fill(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                        )
                    } else if tracks.isEmpty {
                        Text("No radio tracks were returned for this selection.")
                            .font(.subheadline)
                            .foregroundColor(tokens.secondaryText)
                            .padding(.vertical, 16)
                    } else {
                        VStack(spacing: tokens.spacingSmall) {
                            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                                TrackRowView(
                                    track: track,
                                    queueContext: tracks,
                                    queueIndex: index
                                )
                            }
                        }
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
        .navigationTitle("Radio")
        .navigationBarTitleDisplayMode(.inline)
        .astralDarkNavigationBar()
        .task(id: seedURI) {
            await loadRadio()
        }
    }

    private var radioHeader: some View {
        HStack(spacing: tokens.spacingMedium) {
            AstralArtworkView(
                url: artworkURL,
                accentHex: accentHex,
                fallbackSystemImage: "dot.radiowaves.left.and.right",
                cornerRadius: tokens.cardCornerRadius,
                iconFontSize: 32,
                showsHairline: true
            )
            .frame(width: 80, height: 80)

            VStack(alignment: .leading, spacing: 6) {
                Text("\(seedTitle) Radio")
                    .font(.title3.weight(.semibold))
                    .foregroundColor(tokens.primaryText)
                    .lineLimit(2)

                Text("Similar tracks based on \(seedTitle)")
                    .font(.caption)
                    .foregroundColor(tokens.secondaryText)
                    .lineLimit(2)

                if !tracks.isEmpty {
                    Button {
                        if let first = tracks.first {
                            playback.play(first, queue: tracks)
                        }
                    } label: {
                        Label("Play Radio", systemImage: "play.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(tokens.onAccent)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(tokens.accent))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Play \(seedTitle) Radio")
                }
            }

            Spacer(minLength: 0)
        }
    }

    private func loadRadio() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let loaded = try await playback.loadRadioTracks(seedURI: seedURI)
            guard !Task.isCancelled else { return }
            tracks = loaded
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }
}

@MainActor
struct LiveRadioView: View {
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.tabletPageBottomClearance) private var tabletPageBottomClearance

    @State private var searchQuery: String = ""
    @State private var stations: [CatalogRadioStation] = []
    @State private var favorites: [CatalogRadioStation] = []
    @State private var recents: [CatalogRadioStation] = []
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        ZStack {
            AstralLookBackdrop()

            radioList
                .tabletCappedWidth(
                    TabletWindowMetrics.maxPageWidth,
                    enabled: tabletMetrics.usesTabletPageAdaptations
                )
        }
        .navigationTitle("Live Radio")
        .navigationBarTitleDisplayMode(.inline)
        .astralDarkNavigationBar()
        .searchable(text: $searchQuery, prompt: "Search stations or genres")
        .onSubmit(of: .search) {
            Task { @MainActor in await loadStations() }
        }
        .task {
            refreshBookmarks()
            if stations.isEmpty {
                await loadStations()
            }
        }
    }

    @ViewBuilder
    private var radioList: some View {
        let baseList = List {
            if !favorites.isEmpty {
                Section {
                    ForEach(favorites) { station in
                        stationRow(station)
                            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                            .listRowSeparatorTint(tokens.hairline)
                    }
                } header: {
                    Text("Favorites")
                        .foregroundColor(tokens.secondaryText)
                }
            }

            if !recents.isEmpty {
                Section {
                    ForEach(recents) { station in
                        stationRow(station)
                            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                            .listRowSeparatorTint(tokens.hairline)
                    }
                } header: {
                    Text("Recently Played")
                        .foregroundColor(tokens.secondaryText)
                }
            }

            Section {
                if isLoading {
                    HStack(spacing: tokens.spacingSmall) {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(tokens.accent)
                        Text("Loading stations…")
                            .font(.subheadline)
                            .foregroundColor(tokens.secondaryText)
                    }
                    .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                    .listRowSeparatorTint(tokens.hairline)
                } else if let errorMessage {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundColor(tokens.primaryText)
                        Button("Try Again") {
                            Task { @MainActor in await loadStations() }
                        }
                        .foregroundColor(tokens.accent)
                    }
                    .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                    .listRowSeparatorTint(tokens.hairline)
                } else if stations.isEmpty {
                    Text("No playable stations found.")
                        .font(.subheadline)
                        .foregroundColor(tokens.secondaryText)
                        .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                        .listRowSeparatorTint(tokens.hairline)
                } else {
                    ForEach(stations) { station in
                        stationRow(station)
                            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                            .listRowSeparatorTint(tokens.hairline)
                    }
                }
            } header: {
                Text(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Stations" : "Search Results")
                    .foregroundColor(tokens.secondaryText)
            }
        }
        .listStyle(.insetGrouped)
        .astralHideScrollContentBackground()

        if tabletMetrics.usesTabletPageAdaptations {
            baseList.safeAreaInset(edge: .bottom, spacing: 0) {
                if tabletPageBottomClearance > 0 {
                    Color.clear
                        .frame(height: tabletPageBottomClearance)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        } else {
            baseList
        }
    }

    private func stationRow(_ station: CatalogRadioStation) -> some View {
        let isFav = favorites.contains(where: { $0.id == station.id })
        let subtitle = [
            station.country,
            station.codec.uppercased(),
            station.bitrateKbps > 0 ? "\(station.bitrateKbps) kbps" : "",
        ]
        .filter { !$0.isEmpty }
        .joined(separator: " · ")

        return HStack(spacing: tokens.spacingMedium) {
            Button {
                playStation(station)
            } label: {
                HStack(spacing: tokens.spacingMedium) {
                    AstralArtworkView(
                        url: station.artworkURL,
                        accentHex: 0xD97706,
                        fallbackSystemImage: "radio.fill",
                        cornerRadius: 8,
                        iconFontSize: 18,
                        showsHairline: false
                    )
                    .frame(width: 44, height: 44)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(station.name)
                            .font(.body.weight(.semibold))
                            .foregroundColor(tokens.primaryText)
                            .lineLimit(1)

                        if !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.caption)
                                .foregroundColor(tokens.secondaryText)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play radio station \(station.name)")

            Button {
                toggleFavorite(station, currentlyFavorite: isFav)
            } label: {
                Image(systemName: isFav ? "star.fill" : "star")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(isFav ? tokens.accent : tokens.secondaryText)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isFav ? "Remove \(station.name) from favorites" : "Add \(station.name) to favorites")
        }
        .padding(.vertical, 2)
    }

    private func refreshBookmarks() {
        guard let core = session.core else {
            favorites = []
            recents = []
            return
        }
        favorites = core.favoriteRadioStations
        recents = core.recentRadioStations
    }

    private func loadStations() async {
        guard let core = session.core else {
            errorMessage = "Sign in to browse live radio stations."
            return
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let result = try await core.radioStations(
                query: searchQuery.trimmingCharacters(in: .whitespacesAndNewlines),
                tag: "",
                limit: 40
            )
            guard !Task.isCancelled else { return }
            stations = result.stations
            refreshBookmarks()
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func playStation(_ station: CatalogRadioStation) {
        guard let core = session.core else { return }
        Task { @MainActor in
            do {
                try await core.playRadio(station)
                refreshBookmarks()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func toggleFavorite(_ station: CatalogRadioStation, currentlyFavorite: Bool) {
        guard let core = session.core else { return }
        do {
            try core.setRadioFavorite(!currentlyFavorite, station: station)
            refreshBookmarks()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

@MainActor
struct PodcastShowRouteView: View {
    let showID: String
    let title: String
    let publisher: String
    let accentHex: UInt32
    let artworkURL: URL?

    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var catalog: CatalogStore
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.tabletPageBottomClearance) private var tabletPageBottomClearance

    @State private var loadedShow: CatalogPodcastShow?
    @State private var isShowSaved: Bool = false
    @State private var isUpdatingShowSave: Bool = false
    @State private var liveEpisodes: [CatalogEpisode] = []
    @State private var nextEpisodeOffset: Int?
    @State private var isLoadingMoreEpisodes: Bool = false
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var mockEpisodes: [PodcastEpisodeDetails] {
        #if DEBUG
        if catalog.isMock {
            return MockPodcastCatalog.episodes.filter { $0.showID == showID }
        }
        #endif
        return []
    }

    var body: some View {
        let effectiveBottomClearance = tabletMetrics.usesTabletPageAdaptations ? tabletPageBottomClearance : 0
        let displayTitle = loadedShow?.title ?? title
        let displayPublisher = loadedShow?.publisher ?? publisher
        let displayArtwork = loadedShow?.artworkURL ?? artworkURL

        ZStack {
            AstralLookBackdrop()

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: tokens.spacingLarge) {
                    HStack(spacing: tokens.spacingMedium) {
                        AstralArtworkView(
                            url: displayArtwork,
                            accentHex: accentHex,
                            fallbackSystemImage: "mic.fill",
                            cornerRadius: tokens.cardCornerRadius,
                            iconFontSize: 32,
                            showsHairline: true
                        )
                        .frame(width: 84, height: 84)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(displayTitle)
                                .font(.title3.weight(.semibold))
                                .foregroundColor(tokens.primaryText)
                                .lineLimit(2)

                            if !displayPublisher.isEmpty {
                                Text(displayPublisher)
                                    .font(.subheadline)
                                    .foregroundColor(tokens.secondaryText)
                                    .lineLimit(1)
                            }

                            if session.core != nil, showID.hasPrefix("spotify:show:") {
                                Button {
                                    toggleFollowShow()
                                } label: {
                                    HStack(spacing: 6) {
                                        if isUpdatingShowSave {
                                            ProgressView()
                                                .progressViewStyle(.circular)
                                                .scaleEffect(0.75)
                                                .tint(isShowSaved ? tokens.primaryText : tokens.onAccent)
                                        } else {
                                            Image(systemName: isShowSaved ? "checkmark" : "plus")
                                                .font(.system(size: 12, weight: .bold))
                                        }
                                        Text(isShowSaved ? "Following" : "Follow")
                                            .font(.caption.weight(.semibold))
                                    }
                                    .foregroundColor(isShowSaved ? tokens.primaryText : tokens.onAccent)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(
                                        Capsule().fill(
                                            isShowSaved
                                                ? tokens.resolvedElevatedSurface(reduceTransparency: reduceTransparency)
                                                : tokens.accent
                                        )
                                    )
                                }
                                .buttonStyle(.plain)
                                .disabled(isUpdatingShowSave)
                                .padding(.top, 4)
                                .accessibilityLabel(isShowSaved ? "Unfollow \(displayTitle)" : "Follow \(displayTitle)")
                            }
                        }
                        Spacer(minLength: 0)
                    }

                    if let summary = loadedShow?.summary, !summary.isEmpty {
                        Text(summary)
                            .font(.subheadline)
                            .foregroundColor(tokens.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if isLoading {
                        HStack(spacing: tokens.spacingSmall) {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .tint(tokens.accent)
                            Text("Loading episodes…")
                                .font(.subheadline)
                                .foregroundColor(tokens.secondaryText)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 24)
                    } else if !liveEpisodes.isEmpty {
                        VStack(spacing: tokens.spacingSmall) {
                            ForEach(liveEpisodes) { ep in
                                liveEpisodeRow(ep)
                            }

                            if let nextOffset = nextEpisodeOffset {
                                Button {
                                    Task { @MainActor in await loadMoreEpisodes(offset: nextOffset) }
                                } label: {
                                    HStack(spacing: 8) {
                                        if isLoadingMoreEpisodes {
                                            ProgressView()
                                                .progressViewStyle(.circular)
                                                .tint(tokens.accent)
                                        }
                                        Text(isLoadingMoreEpisodes ? "Loading…" : "Load More Episodes")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundColor(tokens.accent)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .astralCardChrome(tokens: tokens)
                                }
                                .buttonStyle(.plain)
                                .disabled(isLoadingMoreEpisodes)
                            }
                        }
                    } else if !mockEpisodes.isEmpty {
                        let episodeTracks = mockEpisodes.map(\.track)
                        VStack(spacing: tokens.spacingSmall) {
                            ForEach(Array(mockEpisodes.enumerated()), id: \.element.id) { index, ep in
                                TrackRowView(
                                    track: ep.track,
                                    queueContext: episodeTracks,
                                    queueIndex: index
                                )
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(
                                errorMessage != nil ? "Could Not Load Show" : "No Episodes Available",
                                systemImage: "mic.slash"
                            )
                            .font(.headline)
                            .foregroundColor(tokens.primaryText)

                            Text(
                                errorMessage
                                    ?? "No episodes were returned for this podcast show."
                            )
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
                .padding(.horizontal, tokens.spacingMedium)
                .padding(.top, tokens.spacingSmall)
                .padding(.bottom, tokens.spacingLarge + effectiveBottomClearance)
                .tabletCappedWidth(
                    TabletWindowMetrics.maxPageWidth,
                    enabled: tabletMetrics.usesTabletPageAdaptations
                )
            }
        }
        .navigationTitle("Podcast")
        .navigationBarTitleDisplayMode(.inline)
        .astralDarkNavigationBar()
        .task(id: showID) {
            await loadShowIfLive()
        }
    }

    private func liveEpisodeRow(_ ep: CatalogEpisode) -> some View {
        let track = TrackItem(ep.song)
        let isSaved = playback.isEpisodeSaved(track)
        let isSaving = playback.isEpisodeSaveInProgress(ep.id)

        return HStack(spacing: tokens.spacingSmall) {
            Button {
                guard let core = session.core else { return }
                Task { @MainActor in
                    do {
                        try await core.playEpisode(ep, resume: true)
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            } label: {
                HStack(spacing: tokens.spacingMedium) {
                    AstralArtworkView(
                        url: ep.song.artworkURL,
                        accentHex: accentHex,
                        fallbackSystemImage: "mic.fill",
                        cornerRadius: 8,
                        iconFontSize: 18,
                        showsHairline: false
                    )
                    .frame(width: 48, height: 48)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(ep.song.title)
                            .font(.body.weight(.semibold))
                            .foregroundColor(tokens.primaryText)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        let durText = ep.song.milliseconds > 0
                            ? MockCatalog.formatTime(Double(ep.song.milliseconds) / 1000.0)
                            : ""
                        let progressText: String = {
                            if ep.completed { return "Played" }
                            if ep.playedPositionMs > 5_000, ep.song.milliseconds > ep.playedPositionMs {
                                let remaining = Double(ep.song.milliseconds - ep.playedPositionMs) / 1000.0
                                return "\(MockCatalog.formatTime(remaining)) left"
                            }
                            return ""
                        }()
                        let meta = [ep.releaseDate ?? "", durText, progressText]
                            .filter { !$0.isEmpty }
                            .joined(separator: " · ")
                        if !meta.isEmpty {
                            Text(meta)
                                .font(.caption)
                                .foregroundColor(tokens.secondaryText)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play episode \(ep.song.title)")

            if playback.canSaveEpisodes, ep.id.hasPrefix("spotify:episode:") {
                Button {
                    playback.toggleSaveEpisode(track)
                } label: {
                    Group {
                        if isSaving {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .scaleEffect(0.75)
                                .tint(tokens.accent)
                        } else {
                            Image(systemName: isSaved ? "checkmark.circle.fill" : "plus.circle")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(isSaved ? tokens.accent : tokens.secondaryText)
                        }
                    }
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isSaving)
                .accessibilityLabel(isSaved ? "Remove \(ep.song.title) from Your Episodes" : "Save \(ep.song.title) to Your Episodes")
            }
        }
        .padding(.horizontal, tokens.spacingMedium)
        .padding(.vertical, tokens.spacingSmall)
        .astralCardChrome(tokens: tokens)
    }

    private func toggleFollowShow() {
        guard let core = session.core, !isUpdatingShowSave else { return }
        let desired = !isShowSaved
        isUpdatingShowSave = true
        Task { @MainActor in
            defer { isUpdatingShowSave = false }
            do {
                try await core.setLibraryItemSaved(desired, uri: showID)
                isShowSaved = desired
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func loadShowIfLive() async {
        guard let core = session.core else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            async let showFetch = core.podcastShow(uri: showID)
            async let episodesFetch = core.podcastEpisodes(showURI: showID, offset: 0, limit: 30)
            let (show, page) = try await (showFetch, episodesFetch)
            guard !Task.isCancelled else { return }
            loadedShow = show
            if let saved = show.saved {
                isShowSaved = saved
            } else if let saved = try? await core.isLibraryItemSaved(uri: showID) {
                isShowSaved = saved
            }
            liveEpisodes = page.items
            nextEpisodeOffset = page.nextOffset
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func loadMoreEpisodes(offset: Int) async {
        guard let core = session.core, !isLoadingMoreEpisodes else { return }
        isLoadingMoreEpisodes = true
        defer { isLoadingMoreEpisodes = false }
        do {
            let page = try await core.podcastEpisodes(showURI: showID, offset: offset, limit: 30)
            guard !Task.isCancelled else { return }
            let existingIDs = Set(liveEpisodes.map(\.id))
            let newItems = page.items.filter { !existingIDs.contains($0.id) }
            liveEpisodes.append(contentsOf: newItems)
            nextEpisodeOffset = page.nextOffset
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }
}
