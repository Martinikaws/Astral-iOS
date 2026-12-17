// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
//
// Pure, Foundation-only Home shelf & shortcut composition logic shared by `CatalogStore` / `HomeView`
// and unit-tested via `sol-b 25%/Package.swift` (`AstralUILogic`).

import Foundation

/// Filter category for a Home shelf, independent of UI models so pure logic stays testable.
enum HomeShelfAffinity: String, Equatable, Hashable, Sendable {
    case all
    case music
    case podcasts
}

/// Lightweight value descriptor used by `HomeShelfComposer` to build deduplicated Home shortcuts
/// and shelves from live library items, recently played tracks, and provider shelves.
struct HomeShelfCardDescriptor: Equatable, Hashable, Sendable {
    enum Kind: String, Equatable, Hashable, Sendable {
        case track
        case album
        case artist
        case playlist
        case category
    }

    let id: String
    let kind: Kind
    let title: String
    let subtitle: String
    let systemImage: String
    let accentHex: UInt32
    let artworkURL: URL?

    init(
        id: String,
        kind: Kind,
        title: String,
        subtitle: String,
        systemImage: String,
        accentHex: UInt32,
        artworkURL: URL? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.accentHex = accentHex
        self.artworkURL = artworkURL
    }
}

struct HomeShelfDescriptor: Equatable, Hashable, Sendable {
    let id: String
    let title: String
    let affinity: HomeShelfAffinity
    let items: [HomeShelfCardDescriptor]

    init(
        id: String,
        title: String,
        affinity: HomeShelfAffinity = .music,
        items: [HomeShelfCardDescriptor]
    ) {
        self.id = id
        self.title = title
        self.affinity = affinity
        self.items = items
    }
}

/// Pure composer that merges provider-supplied Home feeds, live library collections, recently played
/// tracks, and fallback catalog shelves without duplicating cards or leaking empty shelves.
enum HomeShelfComposer {
    static let maxShortcuts = 6
    static let maxJumpBackInTracks = 12
    static let maxLibraryShelfItems = 12

    /// Builds up to `maxShortcuts` Home shortcuts. Prefers provider-supplied shortcuts when non-empty;
    /// otherwise composes real shortcuts from Liked Songs + live library collections.
    static func composeShortcuts(
        providerShortcuts: [HomeShelfCardDescriptor],
        libraryCollections: [HomeShelfCardDescriptor],
        includeLikedSongsShortcut: Bool,
        likedSongsSubtitle: String = "Playlist",
        limit: Int = maxShortcuts
    ) -> [HomeShelfCardDescriptor] {
        let safeLimit = max(0, limit)
        guard safeLimit > 0 else { return [] }

        if !providerShortcuts.isEmpty {
            return deduplicated(providerShortcuts, limit: safeLimit)
        }

        var result: [HomeShelfCardDescriptor] = []
        var seen = Set<String>()

        if includeLikedSongsShortcut {
            let liked = HomeShelfCardDescriptor(
                id: "astral:collection:liked",
                kind: .playlist,
                title: "Liked Songs",
                subtitle: likedSongsSubtitle,
                systemImage: "heart.fill",
                accentHex: 0x4A6FA5
            )
            seen.insert(liked.id)
            result.append(liked)
        }

        for item in libraryCollections {
            guard result.count < safeLimit else { break }
            guard seen.insert(item.id).inserted else { continue }
            result.append(item)
        }

        return result
    }

    /// Builds ordered Home shelves for the given filter. Prefers provider-supplied shelves when available,
    /// prepending "Jump Back In" (recently played) and "From Your Library" when real user items exist.
    static func composeShelves(
        providerShelves: [HomeShelfDescriptor],
        catalogFallbackShelves: [HomeShelfDescriptor],
        recentlyPlayedTracks: [HomeShelfCardDescriptor],
        libraryCollections: [HomeShelfCardDescriptor],
        shortcutIDs: Set<String>
    ) -> [HomeShelfDescriptor] {
        var shelves: [HomeShelfDescriptor] = []
        var usedShelfIDs = Set<String>()

        let uniqueRecents = deduplicated(recentlyPlayedTracks, limit: maxJumpBackInTracks)
        if !uniqueRecents.isEmpty {
            let jumpBackIn = HomeShelfDescriptor(
                id: "live:shelf:jump-back-in",
                title: "Jump Back In",
                affinity: .music,
                items: uniqueRecents
            )
            usedShelfIDs.insert(jumpBackIn.id)
            shelves.append(jumpBackIn)
        }

        let remainingLibrary = deduplicated(
            libraryCollections.filter { !shortcutIDs.contains($0.id) },
            limit: maxLibraryShelfItems
        )
        if !remainingLibrary.isEmpty {
            let libraryShelf = HomeShelfDescriptor(
                id: "live:shelf:from-your-library",
                title: "From Your Library",
                affinity: .music,
                items: remainingLibrary
            )
            usedShelfIDs.insert(libraryShelf.id)
            shelves.append(libraryShelf)
        }

        let remoteShelves = !providerShelves.isEmpty ? providerShelves : catalogFallbackShelves
        for shelf in remoteShelves {
            let uniqueItems = deduplicated(shelf.items, limit: 24)
            guard !uniqueItems.isEmpty else { continue }
            guard usedShelfIDs.insert(shelf.id).inserted else { continue }
            shelves.append(
                HomeShelfDescriptor(
                    id: shelf.id,
                    title: shelf.title,
                    affinity: shelf.affinity,
                    items: uniqueItems
                )
            )
        }

        return shelves
    }

    /// Filters composed shelves according to the selected Home filter chip.
    static func filterShelves(
        _ shelves: [HomeShelfDescriptor],
        for filter: HomeShelfAffinity
    ) -> [HomeShelfDescriptor] {
        switch filter {
        case .all:
            return shelves
        case .music:
            return shelves.filter { $0.affinity == .music || $0.affinity == .all }
        case .podcasts:
            return shelves.filter { $0.affinity == .podcasts }
        }
    }

    private static func deduplicated(
        _ items: [HomeShelfCardDescriptor],
        limit: Int
    ) -> [HomeShelfCardDescriptor] {
        var seen = Set<String>()
        var output: [HomeShelfCardDescriptor] = []
        for item in items {
            guard output.count < limit else { break }
            guard !item.id.isEmpty, seen.insert(item.id).inserted else { continue }
            output.append(item)
        }
        return output
    }
}
