// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
//
// CatalogStore is the only place the UI talks to the catalog. With a core attached it calls
// AstralCoreService (search, searchCollections, browse) and maps results with the Contracts.swift
// initializers `TrackItem(song)` and `MediaCardItem(collection)`. With no core (SwiftUI previews and
// tests, or the debug-only offline provider) it answers from MockCatalog.

import Combine
import Foundation
import SwiftUI

enum CatalogStoreError: LocalizedError {
    case unknownCollection

    var errorDescription: String? {
        switch self {
        case .unknownCollection:
            return "This item is no longer available. Open it again from Search or Home."
        }
    }
}

/// Local protocol stub for Codex's upcoming Round 2 personalized Home feed API
/// (see `sol-a 25%/ROUND2-API-REQUESTS.md` §1). When attached, `CatalogStore` uses it
/// in preference to seeded catalog fallback shelves.
@MainActor
protocol HomeFeedServiceProtocol: AnyObject {
    func loadPersonalizedHome(filter: HomeFilter) async throws -> HomeFeedPayload
}

struct HomeFeedPayload: Equatable, Sendable {
    let shortcuts: [MediaCardItem]
    let shelves: [HomeShelf]
    let shelfAffinities: [String: HomeShelfAffinity]
    let categories: [BrowseCategoryItem]
    let supportsPodcastFilter: Bool

    init(
        shortcuts: [MediaCardItem] = [],
        shelves: [HomeShelf] = [],
        shelfAffinities: [String: HomeShelfAffinity] = [:],
        categories: [BrowseCategoryItem] = [],
        supportsPodcastFilter: Bool = false
    ) {
        self.shortcuts = shortcuts
        self.shelves = shelves
        self.shelfAffinities = shelfAffinities
        self.categories = categories
        self.supportsPodcastFilter = supportsPodcastFilter
    }
}

@MainActor
final class CatalogStore: ObservableObject {
    struct SearchOutcome: Equatable {
        var tracks: [TrackItem]
        var cards: [MediaCardItem]

        var isEmpty: Bool { tracks.isEmpty && cards.isEmpty }
    }

    @Published private(set) var homeShelves: [HomeShelf] = []
    @Published private(set) var providerHomeShortcuts: [MediaCardItem] = []
    @Published private(set) var providerHomeCategories: [BrowseCategoryItem] = []
    @Published private(set) var homeShelfAffinities: [String: HomeShelfAffinity] = [:]
    @Published private(set) var supportsLivePodcastHome: Bool = false
    @Published private(set) var isLoadingHome: Bool = false
    @Published private(set) var homeError: String?
    @Published private(set) var attachGeneration: Int = 0

    /// Optional Round 2 personalized Home feed provider (Codex hook).
    var homeFeedService: (any HomeFeedServiceProtocol)?
    /// Optional Round 2 typed/mixed search provider (Codex hook).
    var typedSearchService: (any TypedSearchServiceProtocol)?

    var hasTypedSearchProvider: Bool {
        typedSearchService != nil
    }

    private let registry: CatalogRegistry
    private var core: AstralCoreService?
    private var homeLoadID = 0

    // Fallback live catalog shelves used when Codex has not yet delivered `HomeFeedServiceProtocol`.
    private static let homeSeeds: [(id: String, title: String, term: String, kind: CatalogCollection.Kind)] = [
        ("live:playlists:top", "Playlists to Explore", "top hits", .playlist),
        ("live:albums:new", "New Releases", "new releases", .album),
        ("live:playlists:chill", "Focus & Chill", "chill mix", .playlist),
        ("live:albums:discover", "Albums to Discover", "album", .album)
    ]

    init(registry: CatalogRegistry? = nil) {
        self.registry = registry ?? CatalogRegistry()
    }

    /// Mock-backed store for SwiftUI previews and tests only.
    static func preview() -> CatalogStore {
        CatalogStore()
    }

    // MARK: - Mode

    /// True only in DEBUG builds with no core attached: previews, tests and the debug-only offline provider.
    /// Release builds never expose sample catalog entries.
    var isMock: Bool {
        #if DEBUG
        return core == nil
        #else
        return false
        #endif
    }

    func attach(core newCore: AstralCoreService?) {
        if core === newCore { return }
        core = newCore
        attachGeneration &+= 1
        homeShelves = []
        providerHomeShortcuts = []
        providerHomeCategories = []
        homeShelfAffinities = [:]
        supportsLivePodcastHome = false
        homeError = nil
        isLoadingHome = false
    }

    // MARK: - CatalogService helpers

    private func catalogSearch(_ term: String, using service: any CatalogService) async throws -> [CatalogSong] {
        try await service.search(term)
    }

    private func catalogBrowse(_ collection: CatalogCollection, using service: any CatalogService) async throws -> [CatalogSong] {
        try await service.browse(collection)
    }

    // MARK: - Home

    var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12:
            return "Good morning"
        case 12..<18:
            return "Good afternoon"
        default:
            return "Good evening"
        }
    }

    var shelves: [HomeShelf] {
        isMock ? MockCatalog.homeShelves : homeShelves
    }

    var shortcuts: [MediaCardItem] {
        isMock ? MockCatalog.homeShortcuts : providerHomeShortcuts
    }

    /// Sample genre discovery tiles are shown only in DEBUG preview/offline mode.
    /// Live and Release builds show provider categories when supplied, never hardcoded sample categories.
    var browseCategories: [BrowseCategoryItem] {
        if isMock {
            return MockCatalog.browseCategories
        }
        return providerHomeCategories
    }

    /// Composes Home shortcuts from provider feed (if available) or live library collections + Liked Songs.
    /// Never returns sample entries in Release builds.
    func composedShortcuts(
        libraryEntries: [LibraryEntryItem],
        canReadLibrary: Bool,
        likedCount: Int?
    ) -> [MediaCardItem] {
        if isMock {
            return MockCatalog.homeShortcuts
        }
        let likedSubtitle: String
        if let likedCount {
            likedSubtitle = likedCount == 1 ? "Playlist • 1 song" : "Playlist • \(likedCount) songs"
        } else {
            likedSubtitle = "Playlist"
        }
        let descriptors = HomeShelfComposer.composeShortcuts(
            providerShortcuts: providerHomeShortcuts.map(Self.descriptor(for:)),
            libraryCollections: libraryEntries.map(Self.descriptor(for:)),
            includeLikedSongsShortcut: canReadLibrary,
            likedSongsSubtitle: likedSubtitle
        )
        return descriptors.map(Self.card(from:))
    }

    /// Composes real Home shelves merging recently played tracks, saved library collections, and
    /// provider/catalog shelves, filtered by the selected `HomeFilter`.
    func composedShelves(
        for filter: HomeFilter,
        libraryEntries: [LibraryEntryItem],
        recentlyPlayed: [TrackItem],
        shortcutIDs: Set<String>
    ) -> [HomeShelf] {
        if isMock {
            switch filter {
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

        let recentDescriptors = recentlyPlayed.map(Self.descriptor(for:))
        let libraryDescriptors = libraryEntries.map(Self.descriptor(for:))
        let remoteDescriptors = homeShelves.map { shelf in
            HomeShelfDescriptor(
                id: shelf.id,
                title: shelf.title,
                affinity: homeShelfAffinities[shelf.id] ?? .music,
                items: shelf.items.map(Self.descriptor(for:))
            )
        }

        let hasPersonalizedFeed = homeFeedService != nil && !providerHomeShortcuts.isEmpty
        let composed = HomeShelfComposer.composeShelves(
            providerShelves: hasPersonalizedFeed ? remoteDescriptors : [],
            catalogFallbackShelves: hasPersonalizedFeed ? [] : remoteDescriptors,
            recentlyPlayedTracks: recentDescriptors,
            libraryCollections: libraryDescriptors,
            shortcutIDs: shortcutIDs
        )
        let affinity: HomeShelfAffinity
        switch filter {
        case .all:
            affinity = .all
        case .music:
            affinity = .music
        case .podcasts:
            affinity = .podcasts
        }
        return HomeShelfComposer.filterShelves(composed, for: affinity).map { descriptor in
            HomeShelf(
                id: descriptor.id,
                title: descriptor.title,
                items: descriptor.items.map(Self.card(from:))
            )
        }
    }

    func loadHome(force: Bool = false, filter: HomeFilter = .all) async {
        guard let core else { return }
        if !force, !homeShelves.isEmpty { return }

        homeLoadID &+= 1
        let loadID = homeLoadID
        isLoadingHome = true
        homeError = nil
        defer {
            if self.core === core, homeLoadID == loadID { isLoadingHome = false }
        }

        if let homeFeedService {
            do {
                let payload = try await homeFeedService.loadPersonalizedHome(filter: filter)
                try requireCurrent(core)
                guard homeLoadID == loadID else { return }
                providerHomeShortcuts = payload.shortcuts
                providerHomeCategories = payload.categories
                homeShelfAffinities = payload.shelfAffinities
                supportsLivePodcastHome = payload.supportsPodcastFilter
                homeShelves = payload.shelves
                return
            } catch is CancellationError {
                return
            } catch {
                guard self.core === core, homeLoadID == loadID, !Task.isCancelled else { return }
                // Fall through to live catalog fallback shelves if personalized feed fails or is unavailable.
            }
        }

        var loaded: [HomeShelf] = []
        var affinities: [String: HomeShelfAffinity] = [:]
        var failure: Error?
        for seed in Self.homeSeeds {
            do {
                let collections = try await core.searchCollections(seed.term, kind: seed.kind)
                try requireCurrent(core)
                guard homeLoadID == loadID else { return }
                registry.register(collections)
                var seen = Set<String>()
                let cards = collections.filter { seen.insert($0.uri).inserted }.map { MediaCardItem($0) }
                if !cards.isEmpty {
                    loaded.append(HomeShelf(id: seed.id, title: seed.title, items: cards))
                    affinities[seed.id] = .music
                }
            } catch is CancellationError {
                return
            } catch {
                guard self.core === core, homeLoadID == loadID, !Task.isCancelled else { return }
                failure = error
            }
        }
        homeShelves = loaded
        homeShelfAffinities = affinities
        if loaded.isEmpty, let failure {
            homeError = message(for: failure)
        }
    }

    // MARK: - Search

    func search(_ term: String) async throws -> SearchOutcome {
        guard let core else {
            #if DEBUG
            return SearchOutcome(
                tracks: MockCatalog.searchTracks(matching: term),
                cards: MockCatalog.searchCards(matching: term)
            )
            #else
            throw CatalogFailure.signedOut
            #endif
        }

        let (songs, collections) = try await core.searchCatalog(term)
        try requireCurrent(core)
        registry.register(songs)
        registry.register(collections)

        var seenIDs = Set<String>()
        let cards = collections.filter { seenIDs.insert($0.uri).inserted }.map { MediaCardItem($0) }
        return SearchOutcome(tracks: songs.map { TrackItem($0) }, cards: cards)
    }

    /// Typed/mixed search entry point. Uses Codex's `TypedSearchServiceProtocol` when attached,
    /// otherwise wraps Round 1 `search(_:)` with inferred `SearchMediaSource` badges and type filtering.
    func searchTyped(
        _ term: String,
        filter: SearchResultTypeFilter,
        includeMixedSources: Bool = false
    ) async throws -> TypedSearchOutcome {
        if let typedSearchService, !isMock {
            return try await typedSearchService.searchTyped(
                term,
                filter: filter,
                includeMixedSources: includeMixedSources
            )
        }

        let base = try await search(term)
        var tracks = base.tracks
        var cards = base.cards

        #if DEBUG
        if isMock {
            let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
            if filter == .podcasts || filter == .episodes || filter == .all {
                let matchingEpisodes = MockPodcastCatalog.episodes.map(\.track).filter {
                    $0.title.localizedCaseInsensitiveContains(trimmed)
                        || $0.artistName.localizedCaseInsensitiveContains(trimmed)
                }
                if filter == .episodes {
                    tracks = matchingEpisodes
                    cards = []
                } else if filter == .podcasts {
                    tracks = []
                    cards = MockPodcastCatalog.podcastShelves
                        .flatMap(\.items)
                        .filter { $0.title.localizedCaseInsensitiveContains(trimmed) || $0.subtitle.localizedCaseInsensitiveContains(trimmed) }
                }
            }
        }
        #endif

        switch filter {
        case .all:
            break
        case .songs:
            cards = []
        case .albums:
            tracks = []
            cards = cards.filter { $0.kind == .album }
        case .playlists:
            tracks = []
            cards = cards.filter { $0.kind == .playlist }
        case .artists:
            tracks = []
            cards = cards.filter { $0.kind == .artist }
        case .podcasts:
            if !isMock {
                tracks = []
                cards = []
            }
        case .episodes:
            if !isMock {
                tracks = []
                cards = []
            }
        }

        var trackSources: [String: SearchMediaSource] = [:]
        for track in tracks {
            trackSources[track.id] = SearchMediaSource.infer(fromURI: track.id)
        }
        var cardSources: [String: SearchMediaSource] = [:]
        for card in cards {
            cardSources[card.id] = SearchMediaSource.infer(fromURI: card.id)
        }

        return TypedSearchOutcome(
            tracks: tracks,
            cards: cards,
            trackSources: trackSources,
            cardSources: cardSources,
            isMixedSource: false
        )
    }

    /// Maps the request's own error to a credential-free message.
    func message(for error: Error) -> String {
        if let known = error as? CatalogStoreError {
            return known.errorDescription ?? "Something went wrong."
        }
        if let failure = CoreProviderFailure.from(error),
           let description = failure.errorDescription,
           !description.isEmpty {
            return description
        }
        return "Could not reach the music service. Try again."
    }

    // MARK: - Collections

    func tracks(forCollectionID id: String) async throws -> [TrackItem] {
        guard let core else {
            #if DEBUG
            return MockCatalog.tracks(forCollectionID: id)
            #else
            throw CatalogFailure.signedOut
            #endif
        }
        guard let collection = registry.collection(for: id) else {
            throw CatalogStoreError.unknownCollection
        }
        let songs = try await catalogBrowse(collection, using: core)
        try requireCurrent(core)
        registry.register(songs)
        return songs.map { TrackItem($0) }
    }

    /// Runs a live song search for a category title (or falls back to sample data in DEBUG preview mode only).
    func tracks(forCategoryTitle title: String, categoryID: String) async throws -> [TrackItem] {
        guard let core else {
            #if DEBUG
            let matched = MockCatalog.tracks(forCollectionID: categoryID)
            return matched.isEmpty ? MockCatalog.tracks : matched
            #else
            throw CatalogFailure.signedOut
            #endif
        }
        let songs = try await catalogSearch(title, using: core)
        try requireCurrent(core)
        registry.register(songs)
        return songs.map { TrackItem($0) }
    }

    func tracks(forArtistName name: String) async throws -> [TrackItem] {
        guard let core else {
            #if DEBUG
            let matched = MockCatalog.tracks(forArtistName: name)
            return matched.isEmpty ? MockCatalog.tracks : matched
            #else
            throw CatalogFailure.signedOut
            #endif
        }
        let songs = try await catalogSearch(name, using: core)
        try requireCurrent(core)
        registry.register(songs)
        return songs.map { TrackItem($0) }
    }

    private func requireCurrent(_ service: AstralCoreService) throws {
        try Task.checkCancellation()
        guard core === service else { throw CancellationError() }
    }

    // MARK: - Home Shelf Mapping

    private static func descriptor(for card: MediaCardItem) -> HomeShelfCardDescriptor {
        HomeShelfCardDescriptor(
            id: card.id,
            kind: descriptorKind(for: card.kind),
            title: card.title,
            subtitle: card.subtitle,
            systemImage: card.systemImage,
            accentHex: card.accentHex,
            artworkURL: card.artworkURL
        )
    }

    private static func descriptor(for entry: LibraryEntryItem) -> HomeShelfCardDescriptor {
        let icon: String
        switch entry.kind {
        case .album:
            icon = "square.stack"
        case .artist:
            icon = "music.mic"
        case .playlist:
            icon = "music.note.list"
        case .track:
            icon = "music.note"
        case .category:
            icon = "sparkles"
        }
        return HomeShelfCardDescriptor(
            id: entry.id,
            kind: descriptorKind(for: entry.kind),
            title: entry.title,
            subtitle: entry.subtitle,
            systemImage: icon,
            accentHex: entry.accentHex,
            artworkURL: entry.artworkURL
        )
    }

    private static func descriptor(for track: TrackItem) -> HomeShelfCardDescriptor {
        HomeShelfCardDescriptor(
            id: track.id,
            kind: .track,
            title: track.title,
            subtitle: track.artistName,
            systemImage: track.isPodcastEpisode ? "mic.fill" : "music.note",
            accentHex: track.accentHex,
            artworkURL: track.artworkURL
        )
    }

    private static func descriptorKind(for kind: MediaKind) -> HomeShelfCardDescriptor.Kind {
        switch kind {
        case .track: return .track
        case .album: return .album
        case .artist: return .artist
        case .playlist: return .playlist
        case .category: return .category
        }
    }

    private static func card(from descriptor: HomeShelfCardDescriptor) -> MediaCardItem {
        let mediaKind: MediaKind
        switch descriptor.kind {
        case .track: mediaKind = .track
        case .album: mediaKind = .album
        case .artist: mediaKind = .artist
        case .playlist: mediaKind = .playlist
        case .category: mediaKind = .category
        }
        return MediaCardItem(
            id: descriptor.id,
            kind: mediaKind,
            title: descriptor.title,
            subtitle: descriptor.subtitle,
            systemImage: descriptor.systemImage,
            accentHex: descriptor.accentHex,
            artworkURL: descriptor.artworkURL
        )
    }
}
