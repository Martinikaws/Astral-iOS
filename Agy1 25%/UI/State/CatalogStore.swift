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
    private var homeLoadID = 0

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

    /// Sample genre discovery tiles are shown only in DEBUG preview/offline mode.
    /// Live and Release builds show no hardcoded sample categories.
    var browseCategories: [BrowseCategoryItem] {
        isMock ? MockCatalog.browseCategories : []
    }

    func loadHome(force: Bool = false) async {
        guard let core else { return }
        if !force, !homeShelves.isEmpty { return }

        homeLoadID &+= 1
        let loadID = homeLoadID
        isLoadingHome = true
        homeError = nil
        defer {
            if self.core === core, homeLoadID == loadID { isLoadingHome = false }
        }

        var loaded: [HomeShelf] = []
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
                }
            } catch is CancellationError {
                return
            } catch {
                guard self.core === core, homeLoadID == loadID, !Task.isCancelled else { return }
                failure = error
            }
        }
        homeShelves = loaded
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

    /// Maps the request's own error to a credential-free message.
    func message(for error: Error) -> String {
        switch error {
        case let known as CatalogStoreError: return known.errorDescription ?? "Something went wrong."
        case let known as CatalogFailure: return known.errorDescription ?? "Could not reach the music service."
        case let known as PageChannel.Failure: return known.errorDescription ?? "Could not reach the music service."
        case let known as URLError where known.code == .notConnectedToInternet:
            return "You are offline. Check your connection and try again."
        case let known as URLError where known.code == .timedOut:
            return "The connection timed out. Try again."
        default: return "Could not reach the music service. Try again."
        }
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
}
