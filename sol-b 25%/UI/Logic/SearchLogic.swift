// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
//
// Pure, Foundation-only search filter, source badge, and recent-search history logic shared by
// `SearchView` / `SearchHistoryStore` and unit-tested via `sol-b 25%/Package.swift` (`AstralUILogic`).

import Foundation

/// Result type filters exposed in the Search screen's filter bar.
enum SearchResultTypeFilter: String, CaseIterable, Identifiable, Hashable, Sendable {
    case all
    case songs
    case albums
    case playlists
    case artists
    case podcasts
    case episodes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all:
            return "All"
        case .songs:
            return "Songs"
        case .albums:
            return "Albums"
        case .playlists:
            return "Playlists"
        case .artists:
            return "Artists"
        case .podcasts:
            return "Podcasts"
        case .episodes:
            return "Episodes"
        }
    }

    /// Returns whether this filter can return results from the current Round 1 Core catalog
    /// when Codex's Round 2 `TypedSearchServiceProtocol` is not yet attached.
    func isSupported(hasTypedSearchProvider: Bool, isMock: Bool) -> Bool {
        if hasTypedSearchProvider {
            return true
        }
        switch self {
        case .all, .songs, .albums, .playlists:
            return true
        case .artists:
            return isMock
        case .podcasts, .episodes:
            return isMock
        }
    }
}

/// Source attribution badge for search results (ready for Codex's mixed Spotify/YouTube search).
enum SearchMediaSource: String, Equatable, Hashable, Sendable {
    case spotify
    case youtubeMusic
    case local
    case unknown

    var displayLabel: String {
        switch self {
        case .spotify:
            return "Spotify"
        case .youtubeMusic:
            return "YouTube Music"
        case .local:
            return "Local"
        case .unknown:
            return ""
        }
    }

    var shortBadge: String {
        switch self {
        case .spotify:
            return "Spotify"
        case .youtubeMusic:
            return "YT Music"
        case .local:
            return "Local"
        case .unknown:
            return ""
        }
    }

    var systemImage: String {
        switch self {
        case .spotify:
            return "music.note"
        case .youtubeMusic:
            return "play.rectangle.fill"
        case .local:
            return "folder.fill"
        case .unknown:
            return "waveform"
        }
    }

    /// Infers the media source from a canonical provider URI (e.g. `spotify:track:...`, `ytmusic:track:...`).
    static func infer(fromURI uri: String) -> SearchMediaSource {
        let lower = uri.lowercased()
        if lower.hasPrefix("spotify:") {
            return .spotify
        }
        if lower.hasPrefix("ytmusic:") || lower.hasPrefix("youtube:") {
            return .youtubeMusic
        }
        if lower.hasPrefix("local:") || lower.hasPrefix("file:") {
            return .local
        }
        return .unknown
    }
}

/// Pure representation of a recent search history entry.
struct SearchHistoryEntry: Identifiable, Equatable, Hashable, Codable, Sendable {
    let type: String // "query", "song", "album", "playlist", "artist", "show"
    let key: String
    let title: String
    let subtitle: String
    let artworkURLString: String

    var id: String { "\(type)::\(key)" }

    init(
        type: String,
        key: String,
        title: String,
        subtitle: String = "",
        artworkURLString: String = ""
    ) {
        self.type = type
        self.key = key
        self.title = title
        self.subtitle = subtitle
        self.artworkURLString = artworkURLString
    }

    var systemImage: String {
        switch type {
        case "song":
            return "music.note"
        case "album":
            return "square.stack"
        case "playlist":
            return "music.note.list"
        case "artist":
            return "music.mic"
        case "show":
            return "mic.fill"
        default:
            return "clock.arrow.circlepath"
        }
    }
}

/// Pure, bounded recent-search list operations matching `AppSettings.maxRecentSearchItems`.
enum SearchHistoryLogic {
    static let maxEntries = 20

    static func normalizedQuery(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func adding(
        _ entry: SearchHistoryEntry,
        to existing: [SearchHistoryEntry],
        maxItems: Int = maxEntries
    ) -> [SearchHistoryEntry] {
        let trimmedKey = entry.key.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty, !trimmedTitle.isEmpty else { return existing }

        let normalized = SearchHistoryEntry(
            type: entry.type,
            key: trimmedKey,
            title: trimmedTitle,
            subtitle: entry.subtitle,
            artworkURLString: entry.artworkURLString
        )
        var list = existing.filter { !($0.type == normalized.type && $0.key.caseInsensitiveCompare(normalized.key) == .orderedSame) }
        list.insert(normalized, at: 0)
        let cap = max(1, maxItems)
        if list.count > cap {
            list = Array(list.prefix(cap))
        }
        return list
    }

    static func removing(
        type: String,
        key: String,
        from existing: [SearchHistoryEntry]
    ) -> [SearchHistoryEntry] {
        existing.filter { !($0.type == type && $0.key == key) }
    }
}
