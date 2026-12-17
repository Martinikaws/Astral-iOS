// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
//
// Pure, Foundation-only playlist editing & find-in-playlist logic shared by
// `PlaylistEditingStore` / `CollectionDetailView` and unit-tested via `sol-b 25%/Package.swift`.

import Foundation

/// Pure descriptor of a track inside a playlist for filtering and reordering tests.
struct PlaylistTrackSummary: Equatable, Hashable, Sendable {
    let key: String
    let id: String
    let title: String
    let artistName: String
    let albumTitle: String

    init(
        key: String,
        id: String,
        title: String,
        artistName: String,
        albumTitle: String = ""
    ) {
        self.key = key
        self.id = id
        self.title = title
        self.artistName = artistName
        self.albumTitle = albumTitle
    }
}

enum PlaylistEditingLogic {
    static let maxPlaylistNameLength = 120
    static let localPlaylistPrefix = "local:playlist:"

    /// Validates and normalizes a playlist name, returning `nil` if empty/whitespace.
    static func normalizedPlaylistName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.count > maxPlaylistNameLength {
            return String(trimmed.prefix(maxPlaylistNameLength))
        }
        return trimmed
    }

    static func localCollectionID(forPlaylistID id: String) -> String {
        if id.hasPrefix(localPlaylistPrefix) {
            return id
        }
        return localPlaylistPrefix + id
    }

    static func rawLocalPlaylistID(fromCollectionID collectionID: String) -> String? {
        guard collectionID.hasPrefix(localPlaylistPrefix) else { return nil }
        let raw = String(collectionID.dropFirst(localPlaylistPrefix.count))
        return raw.isEmpty ? nil : raw
    }

    /// Case-insensitive Find-in-Playlist filter matching title, artist, or album.
    static func filterTracks(
        _ tracks: [PlaylistTrackSummary],
        matching rawQuery: String
    ) -> [PlaylistTrackSummary] {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return tracks }
        return tracks.filter { track in
            track.title.localizedCaseInsensitiveContains(trimmed)
                || track.artistName.localizedCaseInsensitiveContains(trimmed)
                || track.albumTitle.localizedCaseInsensitiveContains(trimmed)
        }
    }

    /// Reorders an element from `fromIndex` to `toIndex`, returning the original array if out of bounds.
    static func reordered<T>(_ items: [T], fromIndex: Int, toIndex: Int) -> [T] {
        guard items.indices.contains(fromIndex) else { return items }
        var copy = items
        let item = copy.remove(at: fromIndex)
        let clamped = max(0, min(toIndex, copy.count))
        copy.insert(item, at: clamped)
        return copy
    }
}
