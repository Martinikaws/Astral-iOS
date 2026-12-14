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
        homeShelves = []
        homeError = nil
        isLoadingHome = false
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

        let songs = try await core.search(term)
        registry.register(songs)

        var cards: [MediaCardItem] = []
        for kind in [CatalogCollection.Kind.playlist, CatalogCollection.Kind.album] {
            do {
                let collections = try await core.searchCollections(term, kind: kind)
                registry.register(collections)
                cards.append(contentsOf: collections.map { MediaCardItem($0) })
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Partial results: the songs above are still shown.
            }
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
        let songs = try await core.browse(collection)
        registry.register(songs)
        return songs.map { TrackItem($0) }
    }

    /// Browse categories are static genre tiles; in live mode they run a song search for the genre name.
    func tracks(forCategoryTitle title: String, categoryID: String) async throws -> [TrackItem] {
        guard core != nil else {
            let matched = MockCatalog.tracks(forCollectionID: categoryID)
            return matched.isEmpty ? MockCatalog.tracks : matched
        }
        let outcome = try await search(title)
        return outcome.tracks
    }

    func tracks(forArtistName name: String) -> [TrackItem] {
        guard core == nil else { return [] }
        let matched = MockCatalog.tracks(forArtistName: name)
        return matched.isEmpty ? MockCatalog.tracks : matched
    }
}
