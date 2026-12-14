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

@MainActor
final class CatalogStore: ObservableObject {
    struct SearchOutcome: Equatable {
        var tracks: [TrackItem]
        var cards: [MediaCardItem]

        var isEmpty: Bool { tracks.isEmpty && cards.isEmpty }
    }

    @Published private(set) var homeShelves: [HomeShelf] = []
    @Published private(set) var isLoadingHome: Bool = false
    @Published private(set) var homeError: String?
    @Published private(set) var attachGeneration: Int = 0

    private let registry: CatalogRegistry
    private var core: AstralCoreService?

    // The core has no personalised home feed yet. Until it exposes one, Home shows two search-backed shelves.
    // TODO: replace with a real home feed (Spotify Pathfinder home / YouTube Music browse) in Core.
    private static let homeSeeds: [(id: String, title: String, term: String, kind: CatalogCollection.Kind)] = [
        ("live:playlists:top", "Playlists to Explore", "top hits", .playlist),
        ("live:albums:new", "Albums to Explore", "new releases", .album)
    ]

    init(registry: CatalogRegistry? = nil) {
        self.registry = registry ?? CatalogRegistry()
    }

    /// Mock-backed store for SwiftUI previews and tests only.
    static func preview() -> CatalogStore {
        CatalogStore()
    }

    // MARK: - Mode

    /// True only with no core attached: previews, tests and the debug-only offline provider.
    var isMock: Bool { core == nil }

    func attach(core newCore: AstralCoreService?) {
        if core === newCore { return }
        core = newCore
        attachGeneration &+= 1
        homeShelves = []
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
        isMock ? MockCatalog.homeShortcuts : []
    }

    /// Static genre discovery tiles shown before the user types a search query.
    /// In live mode, tapping a category runs a real `CatalogService.search(_:)` for that genre.
    var browseCategories: [BrowseCategoryItem] {
        MockCatalog.browseCategories
    }

    func loadHome(force: Bool = false) async {
        guard let core else { return }
        if isLoadingHome { return }
        if !force, !homeShelves.isEmpty { return }

        isLoadingHome = true
        homeError = nil
        defer { isLoadingHome = false }

        var loaded: [HomeShelf] = []
        var failed = false
        for seed in Self.homeSeeds {
            do {
                let collections = try await core.searchCollections(seed.term, kind: seed.kind)
                registry.register(collections)
                let cards = collections.map { MediaCardItem($0) }
                if !cards.isEmpty {
                    loaded.append(HomeShelf(id: seed.id, title: seed.title, items: cards))
                }
            } catch is CancellationError {
                return
            } catch {
                failed = true
            }
        }
        homeShelves = loaded
        if loaded.isEmpty, failed {
            homeError = core.lastError ?? "Could not load Home. Check your connection and try again."
        }
    }

    // MARK: - Search

    func search(_ term: String) async throws -> SearchOutcome {
        guard let core else {
            return SearchOutcome(
                tracks: MockCatalog.searchTracks(matching: term),
                cards: MockCatalog.searchCards(matching: term)
            )
        }

        let songs = try await catalogSearch(term, using: core)
        registry.register(songs)

        var cards: [MediaCardItem] = []
        do {
            let collections = try await core.searchCollections(term)
            registry.register(collections)
            var seenIDs = Set<String>()
            for collection in collections where seenIDs.insert(collection.uri).inserted {
                cards.append(MediaCardItem(collection))
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Partial results: the songs above are still shown.
        }
        return SearchOutcome(tracks: songs.map { TrackItem($0) }, cards: cards)
    }

    /// Message for a failed search or browse. The core already stores a credential-free message.
    func message(for error: Error) -> String {
        if let known = error as? CatalogStoreError {
            return known.errorDescription ?? "Something went wrong."
        }
        return core?.lastError ?? "Could not reach the music service. Try again."
    }

    // MARK: - Collections

    func tracks(forCollectionID id: String) async throws -> [TrackItem] {
        guard let core else {
            return MockCatalog.tracks(forCollectionID: id)
        }
        guard let collection = registry.collection(for: id) else {
            throw CatalogStoreError.unknownCollection
        }
        let songs = try await catalogBrowse(collection, using: core)
        registry.register(songs)
        return songs.map { TrackItem($0) }
    }

    /// Browse categories are static genre tiles; in live mode they run a song search for the genre name.
    func tracks(forCategoryTitle title: String, categoryID: String) async throws -> [TrackItem] {
        guard let core else {
            let matched = MockCatalog.tracks(forCollectionID: categoryID)
            return matched.isEmpty ? MockCatalog.tracks : matched
        }
        let songs = try await catalogSearch(title, using: core)
        registry.register(songs)
        return songs.map { TrackItem($0) }
    }

    func tracks(forArtistName name: String) async throws -> [TrackItem] {
        guard let core else {
            let matched = MockCatalog.tracks(forArtistName: name)
            return matched.isEmpty ? MockCatalog.tracks : matched
        }
        let songs = try await catalogSearch(name, using: core)
        registry.register(songs)
        return songs.map { TrackItem($0) }
    }
}
