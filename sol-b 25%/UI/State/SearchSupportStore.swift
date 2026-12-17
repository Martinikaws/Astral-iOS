// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
//
// Search support layer:
// - `TypedSearchServiceProtocol`: local protocol stub for Codex's Round 2 typed/mixed search API
//   (see `sol-a 25%/ROUND2-API-REQUESTS.md` §2).
// - `SearchHistoryStore`: persistent recent searches backed by Agy2's `AppSettings.recentSearchItems`
//   behind `SearchHistoryStorageProtocol`.

import Combine
import Foundation
import SwiftUI

/// Local protocol stub for Codex's upcoming Round 2 typed/mixed search API.
@MainActor
protocol TypedSearchServiceProtocol: AnyObject {
    var supportsMixedSources: Bool { get }
    func searchTyped(
        _ term: String,
        filter: SearchResultTypeFilter,
        includeMixedSources: Bool
    ) async throws -> TypedSearchOutcome
}

struct TypedSearchOutcome: Equatable {
    var tracks: [TrackItem]
    var cards: [MediaCardItem]
    var trackSources: [String: SearchMediaSource]
    var cardSources: [String: SearchMediaSource]
    var isMixedSource: Bool

    init(
        tracks: [TrackItem] = [],
        cards: [MediaCardItem] = [],
        trackSources: [String: SearchMediaSource] = [:],
        cardSources: [String: SearchMediaSource] = [:],
        isMixedSource: Bool = false
    ) {
        self.tracks = tracks
        self.cards = cards
        self.trackSources = trackSources
        self.cardSources = cardSources
        self.isMixedSource = isMixedSource
    }

    var isEmpty: Bool { tracks.isEmpty && cards.isEmpty }
}

/// Persistence boundary for recent searches so `SearchHistoryStore` stays decoupled from storage internals.
protocol SearchHistoryStorageProtocol: AnyObject {
    func loadEntries() -> [SearchHistoryEntry]
    func saveEntry(_ entry: SearchHistoryEntry)
    func removeEntry(type: String, key: String)
    func clearAll()
}

/// Concrete storage adapter backed by Agy2's `AppSettings.recentSearchItems` (`RecentItems.items`).
final class AppSettingsSearchHistoryStorage: SearchHistoryStorageProtocol {
    private let settings: AppSettings

    init(settings: AppSettings = AppSettings()) {
        self.settings = settings
    }

    func loadEntries() -> [SearchHistoryEntry] {
        settings.recentSearchItems.map { item in
            SearchHistoryEntry(
                type: item.type.isEmpty ? "query" : item.type,
                key: item.key,
                title: item.name.isEmpty ? item.key : item.name,
                subtitle: item.singer,
                artworkURLString: item.image
            )
        }
    }

    func saveEntry(_ entry: SearchHistoryEntry) {
        let item = RecentSearchItem(
            type: entry.type,
            key: entry.key,
            name: entry.title,
            singer: entry.subtitle,
            image: entry.artworkURLString
        )
        settings.addRecentSearchItem(item)
    }

    func removeEntry(type: String, key: String) {
        settings.removeRecentSearchItem(type: type, key: key)
    }

    func clearAll() {
        settings.clearRecentSearchItems()
    }
}

/// Main-actor observable store managing recent search history across the Search screen.
@MainActor
final class SearchHistoryStore: ObservableObject {
    @Published private(set) var entries: [SearchHistoryEntry] = []

    private let storage: any SearchHistoryStorageProtocol

    init(storage: any SearchHistoryStorageProtocol = AppSettingsSearchHistoryStorage()) {
        self.storage = storage
        self.entries = storage.loadEntries()
    }

    func reload() {
        entries = storage.loadEntries()
    }

    func recordQuery(_ rawQuery: String) {
        guard let normalized = SearchHistoryLogic.normalizedQuery(rawQuery) else { return }
        let entry = SearchHistoryEntry(
            type: "query",
            key: normalized.lowercased(),
            title: normalized,
            subtitle: "Search"
        )
        storage.saveEntry(entry)
        entries = SearchHistoryLogic.adding(entry, to: entries)
    }

    func recordTrack(_ track: TrackItem) {
        let entry = SearchHistoryEntry(
            type: "song",
            key: track.id,
            title: track.title,
            subtitle: track.artistName,
            artworkURLString: track.artworkURL?.absoluteString ?? ""
        )
        storage.saveEntry(entry)
        entries = SearchHistoryLogic.adding(entry, to: entries)
    }

    func recordCard(_ card: MediaCardItem) {
        let type: String
        switch card.kind {
        case .album:
            type = "album"
        case .playlist:
            type = "playlist"
        case .artist:
            type = "artist"
        case .track:
            type = "song"
        case .category:
            type = "query"
        }
        let entry = SearchHistoryEntry(
            type: type,
            key: card.id,
            title: card.title,
            subtitle: card.subtitle,
            artworkURLString: card.artworkURL?.absoluteString ?? ""
        )
        storage.saveEntry(entry)
        entries = SearchHistoryLogic.adding(entry, to: entries)
    }

    func remove(_ entry: SearchHistoryEntry) {
        storage.removeEntry(type: entry.type, key: entry.key)
        entries = SearchHistoryLogic.removing(type: entry.type, key: entry.key, from: entries)
    }

    func clearAll() {
        storage.clearAll()
        entries = []
    }
}
