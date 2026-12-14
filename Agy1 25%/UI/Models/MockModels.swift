// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Local mock UI types pending shared interface confirmation from orchestrator.

import Foundation

enum AccountProvider: String, CaseIterable, Identifiable, Hashable, Sendable {
    case spotify
    case ytMusic
    case none

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .spotify:
            return "Spotify"
        case .ytMusic:
            return "YouTube Music"
        case .none:
            return "Offline / No Account"
        }
    }

    var subtitle: String {
        switch self {
        case .spotify:
            return "Connect playlists, albums, and liked tracks"
        case .ytMusic:
            return "Sync mixes, uploads, and saved libraries"
        case .none:
            return "Preview the interface with sample data (debug builds only)"
        }
    }

    var systemImage: String {
        switch self {
        case .spotify:
            return "music.note"
        case .ytMusic:
            return "play.rectangle.fill"
        case .none:
            return "person.crop.circle"
        }
    }

    var signInURL: URL? {
        switch self {
        case .spotify:
            return URL(string: "https://open.spotify.com/")
        case .ytMusic:
            return URL(string: "https://music.youtube.com/")
        case .none:
            return nil
        }
    }
}

struct AccountSummary: Identifiable, Hashable, Sendable {
    let id: String
    let displayName: String
    let handle: String
    let provider: AccountProvider
    let planLabel: String
}

enum MediaKind: String, Hashable, Sendable {
    case track
    case album
    case artist
    case playlist
    case category
}

struct TrackItem: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let artistName: String
    let albumTitle: String
    let durationSeconds: Int
    let isExplicit: Bool
    let accentHex: UInt32
    let artworkURL: URL?

    init(
        id: String,
        title: String,
        artistName: String,
        albumTitle: String,
        durationSeconds: Int,
        isExplicit: Bool,
        accentHex: UInt32,
        artworkURL: URL? = nil
    ) {
        self.id = id
        self.title = title
        self.artistName = artistName
        self.albumTitle = albumTitle
        self.durationSeconds = durationSeconds
        self.isExplicit = isExplicit
        self.accentHex = accentHex
        self.artworkURL = artworkURL
    }

    var formattedDuration: String {
        MockCatalog.formatTime(Double(durationSeconds))
    }
}

struct MediaCardItem: Identifiable, Hashable, Sendable {
    let id: String
    let kind: MediaKind
    let title: String
    let subtitle: String
    let systemImage: String
    let accentHex: UInt32
    let artworkURL: URL?

    init(
        id: String,
        kind: MediaKind,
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

enum HomeFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case music
    case podcasts

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all:
            return "All"
        case .music:
            return "Music"
        case .podcasts:
            return "Podcasts"
        }
    }
}

struct HomeShelf: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let items: [MediaCardItem]
}

struct BrowseCategoryItem: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let accentHex: UInt32
    let systemImage: String
}

enum LibraryFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case playlists
    case artists
    case albums

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all:
            return "All"
        case .playlists:
            return "Playlists"
        case .artists:
            return "Artists"
        case .albums:
            return "Albums"
        }
    }
}

struct LibraryEntryItem: Identifiable, Hashable, Sendable {
    let id: String
    let kind: MediaKind
    let title: String
    let subtitle: String
    let isPinned: Bool
    let accentHex: UInt32
    let artworkURL: URL?

    init(
        id: String,
        kind: MediaKind,
        title: String,
        subtitle: String,
        isPinned: Bool,
        accentHex: UInt32,
        artworkURL: URL? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.isPinned = isPinned
        self.accentHex = accentHex
        self.artworkURL = artworkURL
    }
}

enum RepeatMode: String, CaseIterable, Hashable, Sendable {
    case off
    case context
    case track

    var accessibilityLabel: String {
        switch self {
        case .off:
            return "Repeat Off"
        case .context:
            return "Repeat All"
        case .track:
            return "Repeat One"
        }
    }

    var systemImage: String {
        switch self {
        case .off, .context:
            return "repeat"
        case .track:
            return "repeat.1"
        }
    }

    func next() -> RepeatMode {
        switch self {
        case .off:
            return .context
        case .context:
            return .track
        case .track:
            return .off
        }
    }
}

enum MockCatalog {
    static let greeting: String = "Good evening"

    static let tracks: [TrackItem] = [
        TrackItem(
            id: "astral:track:1",
            title: "Starlight Drift",
            artistName: "Lyra & The Orbitals",
            albumTitle: "Celestial Echoes",
            durationSeconds: 224,
            isExplicit: false,
            accentHex: 0x3B5998
        ),
        TrackItem(
            id: "astral:track:2",
            title: "Nebula Pulse",
            artistName: "Kaelen Voss",
            albumTitle: "Deep Space Sessions",
            durationSeconds: 198,
            isExplicit: false,
            accentHex: 0x5B3A70
        ),
        TrackItem(
            id: "astral:track:3",
            title: "Event Horizon",
            artistName: "Solstice Drive",
            albumTitle: "Zero Gravity",
            durationSeconds: 246,
            isExplicit: true,
            accentHex: 0x2A6F97
        ),
        TrackItem(
            id: "astral:track:4",
            title: "Lunar Tide",
            artistName: "Lyra & The Orbitals",
            albumTitle: "Celestial Echoes",
            durationSeconds: 211,
            isExplicit: false,
            accentHex: 0x3A5A40
        ),
        TrackItem(
            id: "astral:track:5",
            title: "Solar Wind",
            artistName: "Vespera",
            albumTitle: "Heliosphere",
            durationSeconds: 185,
            isExplicit: false,
            accentHex: 0xB5651D
        ),
        TrackItem(
            id: "astral:track:6",
            title: "Midnight Observatory",
            artistName: "Kaelen Voss",
            albumTitle: "Deep Space Sessions",
            durationSeconds: 263,
            isExplicit: false,
            accentHex: 0x264653
        )
    ]

    static let homeShortcuts: [MediaCardItem] = [
        MediaCardItem(
            id: "astral:collection:liked",
            kind: .playlist,
            title: "Liked Songs",
            subtitle: "Playlist",
            systemImage: "heart.fill",
            accentHex: 0x4A6FA5
        ),
        MediaCardItem(
            id: "astral:playlist:night-orbit",
            kind: .playlist,
            title: "Night Orbit",
            subtitle: "Playlist • Astral",
            systemImage: "moon.stars.fill",
            accentHex: 0x2B4570
        ),
        MediaCardItem(
            id: "astral:album:celestial-echoes",
            kind: .album,
            title: "Celestial Echoes",
            subtitle: "Lyra & The Orbitals",
            systemImage: "sparkles",
            accentHex: 0x3B5998
        ),
        MediaCardItem(
            id: "astral:playlist:cosmic-focus",
            kind: .playlist,
            title: "Cosmic Focus",
            subtitle: "Ambient Mix",
            systemImage: "waveform",
            accentHex: 0x2A6F97
        ),
        MediaCardItem(
            id: "astral:artist:kaelen-voss",
            kind: .artist,
            title: "Kaelen Voss",
            subtitle: "Artist",
            systemImage: "music.mic",
            accentHex: 0x5B3A70
        ),
        MediaCardItem(
            id: "astral:album:heliosphere",
            kind: .album,
            title: "Heliosphere",
            subtitle: "Vespera",
            systemImage: "sun.max.fill",
            accentHex: 0xB5651D
        )
    ]

    static let homeShelves: [HomeShelf] = [
        HomeShelf(
            id: "astral:shelf:jump-back-in",
            title: "Jump Back In",
            items: [
                MediaCardItem(
                    id: "astral:track:1",
                    kind: .track,
                    title: "Starlight Drift",
                    subtitle: "Single • Lyra & The Orbitals",
                    systemImage: "music.note",
                    accentHex: 0x3B5998
                ),
                MediaCardItem(
                    id: "astral:album:celestial-echoes",
                    kind: .album,
                    title: "Celestial Echoes",
                    subtitle: "Album • Lyra & The Orbitals",
                    systemImage: "sparkles",
                    accentHex: 0x3B5998
                ),
                MediaCardItem(
                    id: "astral:playlist:night-orbit",
                    kind: .playlist,
                    title: "Night Orbit",
                    subtitle: "Playlist • Astral",
                    systemImage: "moon.stars.fill",
                    accentHex: 0x2B4570
                ),
                MediaCardItem(
                    id: "astral:artist:lyra",
                    kind: .artist,
                    title: "Lyra & The Orbitals",
                    subtitle: "Artist",
                    systemImage: "music.mic",
                    accentHex: 0x3A5A40
                )
            ]
        ),
        HomeShelf(
            id: "astral:shelf:made-for-you",
            title: "Made For You",
            items: [
                MediaCardItem(
                    id: "astral:playlist:astral-mix-1",
                    kind: .playlist,
                    title: "Astral Mix 1",
                    subtitle: "Lyra, Kaelen Voss & more",
                    systemImage: "star.fill",
                    accentHex: 0x264653
                ),
                MediaCardItem(
                    id: "astral:playlist:zero-g-chill",
                    kind: .playlist,
                    title: "Zero-G Chill",
                    subtitle: "Late-night ambient drift",
                    systemImage: "headphones",
                    accentHex: 0x2A6F97
                ),
                MediaCardItem(
                    id: "astral:album:deep-space-sessions",
                    kind: .album,
                    title: "Deep Space Sessions",
                    subtitle: "Album • Kaelen Voss",
                    systemImage: "waveform",
                    accentHex: 0x5B3A70
                )
            ]
        ),
        HomeShelf(
            id: "astral:shelf:artists-in-orbit",
            title: "Artists in Orbit",
            items: [
                MediaCardItem(
                    id: "astral:artist:kaelen-voss",
                    kind: .artist,
                    title: "Kaelen Voss",
                    subtitle: "Artist",
                    systemImage: "music.mic",
                    accentHex: 0x5B3A70
                ),
                MediaCardItem(
                    id: "astral:artist:solstice-drive",
                    kind: .artist,
                    title: "Solstice Drive",
                    subtitle: "Artist",
                    systemImage: "guitars.fill",
                    accentHex: 0x2A6F97
                ),
                MediaCardItem(
                    id: "astral:artist:vespera",
                    kind: .artist,
                    title: "Vespera",
                    subtitle: "Artist",
                    systemImage: "sun.max.fill",
                    accentHex: 0xB5651D
                )
            ]
        )
    ]

    static let browseCategories: [BrowseCategoryItem] = [
        BrowseCategoryItem(
            id: "astral:category:ambient",
            title: "Ambient & Space",
            accentHex: 0x2B4570,
            systemImage: "sparkles"
        ),
        BrowseCategoryItem(
            id: "astral:category:night",
            title: "Sleep & Night",
            accentHex: 0x1D3557,
            systemImage: "moon.stars.fill"
        ),
        BrowseCategoryItem(
            id: "astral:category:indie",
            title: "Indie & Dream",
            accentHex: 0x6D597A,
            systemImage: "guitars.fill"
        ),
        BrowseCategoryItem(
            id: "astral:category:electronic",
            title: "Electronic",
            accentHex: 0x2A6F97,
            systemImage: "waveform"
        ),
        BrowseCategoryItem(
            id: "astral:category:focus",
            title: "Deep Focus",
            accentHex: 0x3A5A40,
            systemImage: "headphones"
        ),
        BrowseCategoryItem(
            id: "astral:category:trending",
            title: "Trending Now",
            accentHex: 0xB5651D,
            systemImage: "flame.fill"
        )
    ]

    static let libraryEntries: [LibraryEntryItem] = [
        LibraryEntryItem(
            id: "astral:collection:liked",
            kind: .playlist,
            title: "Liked Songs",
            subtitle: "Playlist • 2 songs",
            isPinned: true,
            accentHex: 0x4A6FA5
        ),
        LibraryEntryItem(
            id: "astral:playlist:night-orbit",
            kind: .playlist,
            title: "Night Orbit",
            subtitle: "Playlist • Astral",
            isPinned: true,
            accentHex: 0x2B4570
        ),
        LibraryEntryItem(
            id: "astral:artist:lyra",
            kind: .artist,
            title: "Lyra & The Orbitals",
            subtitle: "Artist",
            isPinned: false,
            accentHex: 0x3A5A40
        ),
        LibraryEntryItem(
            id: "astral:artist:kaelen-voss",
            kind: .artist,
            title: "Kaelen Voss",
            subtitle: "Artist",
            isPinned: false,
            accentHex: 0x5B3A70
        ),
        LibraryEntryItem(
            id: "astral:album:celestial-echoes",
            kind: .album,
            title: "Celestial Echoes",
            subtitle: "Album • Lyra & The Orbitals",
            isPinned: false,
            accentHex: 0x3B5998
        ),
        LibraryEntryItem(
            id: "astral:album:deep-space-sessions",
            kind: .album,
            title: "Deep Space Sessions",
            subtitle: "Album • Kaelen Voss",
            isPinned: false,
            accentHex: 0x264653
        )
    ]

    static func tracks(forCollectionID id: String) -> [TrackItem] {
        switch id {
        case "astral:album:celestial-echoes":
            return tracks.filter { $0.albumTitle == "Celestial Echoes" }
        case "astral:album:deep-space-sessions":
            return tracks.filter { $0.albumTitle == "Deep Space Sessions" }
        case "astral:album:heliosphere":
            return tracks.filter { $0.albumTitle == "Heliosphere" }
        case "astral:playlist:night-orbit":
            return [tracks[0], tracks[1], tracks[3], tracks[5]]
        case "astral:playlist:cosmic-focus", "astral:playlist:zero-g-chill":
            return [tracks[1], tracks[3], tracks[4], tracks[5]]
        default:
            return tracks
        }
    }

    static func tracks(forArtistName name: String) -> [TrackItem] {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return tracks
        }
        let matches = tracks.filter {
            $0.artistName.localizedCaseInsensitiveContains(trimmed)
        }
        return matches.isEmpty ? tracks : matches
    }

    static func searchTracks(matching query: String) -> [TrackItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return []
        }
        return tracks.filter { track in
            track.title.localizedCaseInsensitiveContains(trimmed)
                || track.artistName.localizedCaseInsensitiveContains(trimmed)
                || track.albumTitle.localizedCaseInsensitiveContains(trimmed)
        }
    }

    static func searchCards(matching query: String) -> [MediaCardItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return []
        }
        var seenIDs = Set<String>()
        var uniqueCards: [MediaCardItem] = []
        let allCards = homeShortcuts + homeShelves.flatMap { $0.items }
        for card in allCards where card.kind != .track && seenIDs.insert(card.id).inserted {
            uniqueCards.append(card)
        }
        return uniqueCards.filter { card in
            card.title.localizedCaseInsensitiveContains(trimmed)
                || card.subtitle.localizedCaseInsensitiveContains(trimmed)
        }
    }

    static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else {
            return "0:00"
        }
        let clamped = min(seconds, Double(Int.max / 2))
        let totalSeconds = Int(clamped.rounded(.down))
        let minutes = totalSeconds / 60
        let remainingSeconds = totalSeconds % 60
        return String(format: "%d:%02d", minutes, remainingSeconds)
    }
}
