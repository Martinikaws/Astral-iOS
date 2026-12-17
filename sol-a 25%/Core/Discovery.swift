// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public enum HomeFeedFilterKind: String, Sendable { case all, music, podcasts }
public enum HomeFeedItemKind: String, Sendable { case track, album, playlist, artist, show, episode, category, profile }

public struct HomeFeedItem: Equatable, Sendable {
    public let uri: String
    public let kind: HomeFeedItemKind
    public let title: String
    public let subtitle: String
    public let artworkURL: URL?
    public let song: CatalogSong?

    public var collection: CatalogCollection? {
        guard let kind = CatalogCollection.Kind(rawValue: self.kind.rawValue),
              uri != "spotify:collection:tracks" else { return nil }
        return CatalogCollection(kind: kind, uri: uri, title: title, artworkURL: artworkURL)
    }
}

public struct HomeFeedShelf: Equatable, Sendable {
    public let id: String
    public let title: String
    public let filterKind: HomeFeedFilterKind
    public let items: [HomeFeedItem]
}

public struct HomeCategoryItem: Equatable, Sendable {
    public let id: String
    public let title: String
    public let artworkURL: URL?
    public let accentHex: UInt32?
}

public struct HomeFeedSnapshot: Equatable, Sendable {
    public let greeting: String
    public let shortcuts: [HomeFeedItem]
    public let shelves: [HomeFeedShelf]
    public let categories: [HomeCategoryItem]
    public let supportsPodcastFilter: Bool
    public let categoryFailure: CoreProviderFailure?
}

public struct CatalogArtist: Equatable, Sendable {
    public let uri: String
    public let name: String
    public let artworkURL: URL?
    public var source: CoreMediaSource { uri.hasPrefix("ytmusic:") ? .youtubeMusic : .spotify }
}

public struct CatalogArtistPage: Equatable, Sendable {
    public let artist: CatalogArtist
    public let biography: String?
    public let topTracks: [CatalogSong]
    public let releases: [CatalogCollection]
    public let related: [CatalogArtist]
}

// Persisted operation identifiers and response contracts from the v1.1.13 registry.
// Only read operations go through authenticatedRead's single renewal.
enum SpotifyQuery: String {
    case queryShowMetadataV2, queryPodcastEpisodes, getEpisodeOrChapter
    case home, browseAll, browsePage, queryWhatsNewFeed, searchArtists, searchPodcasts, searchFullEpisodes, searchUsers
    case queryArtistOverview, queryArtistDiscographyAll, fetchPlaylist, profileAttributes, libraryV3, accountAttributes

    var hash: String {
        switch self {
        case .queryShowMetadataV2: return "b475447846f37cc426add800b995a7859c169c53c72b62de6338c0c40a5dacea"
        case .queryPodcastEpisodes: return "3539d746cf882f3909660de40b4ef472b3f5893a0761d617c282541de5d412c5"
        case .getEpisodeOrChapter: return "5f77db47e5a2ce6680330bb61317aa09e17ddd1d189513cb218e7cd3e43288be"
        case .home: return "5fb7da7a03ee2776c0670856609cb85a189a3cecc36cc160b91cde79063b9cf1"
        case .browseAll: return "dbd8b55e09a58afc52eab438bc228ba28fd72ac2f2148c6c26354980e4579001"
        case .browsePage: return "f5c4e6d668f5716464a231c1cc8b22c1cbf6ad68b09929fd7de813a30581298b"
        case .queryWhatsNewFeed: return "d889c8c936ab192af8ced595427f5ba2acdf63478fdc0a181c8d477f8322630e"
        case .searchArtists: return "7bf95d754fdbe32c8b161fbbe54d1ae50974900df4dce4c8f1afcbcad153224d"
        case .searchPodcasts: return "0195d9f61b43606d490bca64c3456e3593528cea6cc05c7e822c7c42beed0f4e"
        case .searchFullEpisodes: return "397a4e93a21d140d088cfd26641133c5146a2f5f08e420654868153e720f5571"
        case .searchUsers: return "8f358dd82e62f61dd4ceaa9f8cd0889e644c9b707f1b724fbfb356a757cb7e5a"
        case .queryArtistOverview: return "9f8134ef565e78621f1e1793555bd6633c5ac144ae0f89604ed3ae3f80b3c8e6"
        case .queryArtistDiscographyAll: return "5e07d323febb57b4a56a42abbf781490e58764aa45feb6e3dc0591564fc56599"
        case .fetchPlaylist: return "21ea11a6ac75a5f3e01fd365d29c18e0a4a8b7dc09f89bbb5d73910190c6acaf"
        case .profileAttributes: return "08ffb4730af3746e04a8301396f20875dbbce10c75243803091a9274eacc8ac0"
        case .libraryV3: return "390c78e5b951029bad359785e69b07b536a509c581cbcd0aded5e5067f187455"
        // Android api-spotify/src/main/resources/spotify/gql-ops.json:26.
        case .accountAttributes: return "d48062d0df0a256ff78ed9e232b83d238dcd710b371efd304b0e178b62595582"
        }
    }
}

extension SpotifyWebSession {
    func query(_ operation: SpotifyQuery, _ variables: CatalogRead.Object = [:]) async throws -> CatalogRead.Object {
        try await catalog(operation.rawValue, hash: operation.hash, variables: variables)
    }
}

extension CatalogRead {
    static func spotifyID(_ uri: String, kind: String) -> Bool {
        let prefix = "spotify:" + kind + ":"
        return uri.hasPrefix(prefix) && SpotifySession.validID(String(uri.dropFirst(prefix.count)))
    }

    static func artist(_ wrapper: Object) -> CatalogArtist? {
        let item = wrapper["data"] as? Object ?? wrapper
        guard let uri = item["uri"] as? String ?? wrapper["_uri"] as? String,
              spotifyID(uri, kind: "artist"),
              let name = item.path("profile.name") as? String ?? item["name"] as? String else { return nil }
        return CatalogArtist(uri: uri, name: name,
            artworkURL: spotifyArtwork(item.path("visuals.avatarImage.sources") as? [Object] ?? []))
    }

    static func artistPage(_ result: Object, uri: String) throws -> CatalogArtistPage {
        guard let node = result.path("data.artistUnion") as? Object,
              let artist = artist(node), artist.uri == uri else { throw CatalogFailure.malformed }
        let top = node.path("discography.topTracks.items") as? [Object] ?? []
        let albums = node.path("discography.popularReleasesAlbums.items") as? [Object] ?? []
        let similar = node.path("relatedContent.relatedArtists.items") as? [Object] ?? []
        return CatalogArtistPage(artist: artist, biography: node.path("profile.biography.text") as? String,
            topTracks: top.compactMap { spotifySong($0["track"]) },
            releases: albums.compactMap(spotifyCollection), related: similar.compactMap(Self.artist))
    }

    static func spotifyCard(_ wrapper: Object) -> HomeFeedItem? {
        let item = wrapper["data"] as? Object ?? wrapper
        guard let uri = item["uri"] as? String ?? wrapper["_uri"] as? String ?? wrapper["uri"] as? String else { return nil }
        if let entity = spotifyCollection(wrapper) {
            return HomeFeedItem(uri: entity.uri, kind: entity.kind == .album ? .album : .playlist,
                title: entity.title, subtitle: item.path("ownerV2.data.name") as? String ?? "",
                artworkURL: entity.artworkURL, song: nil)
        }
        if let song = spotifySong(item, fallbackURI: uri) {
            return HomeFeedItem(uri: uri, kind: .track, title: song.title,
                subtitle: song.artists.joined(separator: ", "), artworkURL: song.artworkURL, song: song)
        }
        if let artist = artist(wrapper) {
            return HomeFeedItem(uri: uri, kind: .artist, title: artist.name,
                                subtitle: "", artworkURL: artist.artworkURL, song: nil)
        }
        let kind: HomeFeedItemKind
        if let episode = spotifyEpisode(item, fallbackURI: uri) {
            return HomeFeedItem(uri: uri, kind: .episode, title: episode.song.title,
                subtitle: episode.showName, artworkURL: episode.song.artworkURL, song: episode.song)
        }
        if spotifyID(uri, kind: "show") { kind = .show }
        else if spotifyID(uri, kind: "episode") { kind = .episode }
        else if uri.hasPrefix("spotify:user:") { kind = .profile }
        else { return nil }
        guard let title = item["name"] as? String ?? item["displayName"] as? String ??
            item.path("title.transformedLabel") as? String ?? item["title"] as? String else { return nil }
        let art = item.path("coverArt.sources") ?? item.path("avatar.sources")
        return HomeFeedItem(uri: uri, kind: kind, title: title,
            subtitle: item.path("podcastV2.data.name") as? String ?? item.path("publisher.name") as? String ?? "",
            artworkURL: spotifyArtwork(art as? [Object] ?? []), song: nil)
    }

    static func shelfItems(_ section: Object) -> [HomeFeedItem] {
        let rows = section.path("sectionItems.items") as? [Any] ?? []
        return rows.compactMap { ($0 as? Object)?["content"] as? Object }.compactMap(spotifyCard)
    }

    static func spotifyHome(_ root: Object, filter: HomeFeedFilterKind,
                            categories: [HomeCategoryItem], categoryFailure: CoreProviderFailure? = nil) throws -> HomeFeedSnapshot {
        guard let home = root.path("data.home") as? Object,
              let sections = home.path("sectionContainer.sections.items") as? [Any] else { throw CatalogFailure.malformed }
        var shelves: [HomeFeedShelf] = []
        var shortcuts: [HomeFeedItem] = []
        for (index, raw) in sections.enumerated() {
            guard let section = raw as? Object else { continue }
            let items = shelfItems(section)
            guard !items.isEmpty else { continue }
            let title = (section.path("data.title.transformedLabel") ?? section.path("data.title.text")) as? String ?? ""
            if title.isEmpty, shortcuts.isEmpty, shelves.isEmpty, filter != .podcasts {
                shortcuts = items
                continue
            }
            let kind: HomeFeedFilterKind = items.allSatisfy { $0.kind == .show || $0.kind == .episode } ? .podcasts : .music
            shelves.append(HomeFeedShelf(id: section["uri"] as? String ?? "section-\(index)",
                                         title: title, filterKind: kind, items: items))
        }
        if filter != .podcasts && (!shortcuts.isEmpty || !shelves.isEmpty) {
            shortcuts.insert(HomeFeedItem(uri: "spotify:collection:tracks", kind: .playlist,
                title: "Liked Songs", subtitle: "", artworkURL: nil, song: nil), at: 0)
        }
        let chips = home["homeChips"] as? [Object] ?? []
        return HomeFeedSnapshot(greeting: home.path("greeting.transformedLabel") as? String ?? "",
            shortcuts: Array(shortcuts.prefix(8)), shelves: shelves, categories: categories,
            supportsPodcastFilter: chips.contains { $0["id"] as? String == "podcasts-chip" },
            categoryFailure: categoryFailure)
    }

    static func spotifyCategories(_ root: Object) throws -> [HomeCategoryItem] {
        guard let sections = root.path("data.browseStart.sections.items") as? [Any] else { throw CatalogFailure.malformed }
        var result: [HomeCategoryItem] = []
        var seen = Set<String>()
        for section in sections.compactMap({ $0 as? Object }) {
            for row in section.path("sectionItems.items") as? [Object] ?? [] {
                let value = row.path("content.data.data.cardRepresentation") ?? row.path("content.data.cardRepresentation")
                guard let card = value as? Object, let id = row["uri"] as? String, id.hasPrefix("spotify:"),
                      let title = card.path("title.transformedLabel") as? String, seen.insert(id).inserted else { continue }
                let hex = (card.path("backgroundColor.hex") as? String ?? "").replacingOccurrences(of: "#", with: "")
                result.append(HomeCategoryItem(id: id, title: title,
                    artworkURL: spotifyArtwork(card.path("artwork.sources") as? [Object] ?? []),
                    accentHex: UInt32(hex, radix: 16)))
            }
        }
        return result
    }
}

extension AstralCoreService {
    public func homeFeed(filter: HomeFeedFilterKind = .all) async throws -> HomeFeedSnapshot {
        try await catalog("homeFeed") { scope in
            switch session {
            case .spotify(let account):
                let answer = try await account.query(.home, [
                    "facet": filter == .all ? "" : filter.rawValue + "-chip",
                    "timeZone": TimeZone.current.identifier, "sp_t": "", "sectionItemsLimit": 20,
                    "homeEndUserIntegration": "INTEGRATION_WEB_PLAYER",
                    "includeEpisodeContentRatingsV2": true, "includeHomeChapterVideoCards": false
                ])
                try session.page.checkRequestScope(scope)
                var categories: [HomeCategoryItem] = []
                var failure: CoreProviderFailure?
                do {
                    let result = try await account.query(.browseAll, [
                        "pagePagination": ["offset": 0, "limit": 10], "sectionPagination": ["offset": 0, "limit": 99],
                        "browseEndUserIntegration": "INTEGRATION_WEB_PLAYER"
                    ])
                    categories = try CatalogRead.spotifyCategories(result)
                } catch {
                    guard let reason = CoreProviderFailure.from(error), reason != .signInRequired else { throw error }
                    failure = reason
                }
                return try CatalogRead.spotifyHome(answer, filter: filter, categories: categories, categoryFailure: failure)
            case .youtubeMusic(let account):
                guard filter != .podcasts else { throw CoreProviderFailure.invalidRequest }
                return try CatalogRead.youtubeHome(try await account.browseResponse("FEmusic_home"))
            }
        }
    }

    /// The cursor and total count refer to sections. One section can contain many collections.
    public func categoryFeed(id: String, offset: Int = 0, limit: Int = 30) async throws -> LibraryPage<LibraryCollection> {
        let page = try await categoryShelves(id: id, offset: offset, limit: limit)
        let items = page.items.flatMap(\.items).compactMap(\.collection)
        return LibraryPage(items: items.map { LibraryCollection(collection: $0, artworkURL: $0.artworkURL) },
                           totalCount: page.totalCount, nextOffset: page.nextOffset)
    }

    public func categoryShelves(id: String, offset: Int = 0, limit: Int = 30) async throws -> LibraryPage<HomeFeedShelf> {
        try SpotifyWebSession.validateLibraryPage(offset: offset, limit: limit)
        guard id.hasPrefix("spotify:"), id.utf8.count <= 512 else { throw CoreProviderFailure.invalidRequest }
        let account = try session.spotifyLibrary()
        return try await catalog("category") { _ in
            let answer = try await account.query(.browsePage, [
                "uri": id, "pagePagination": ["offset": offset, "limit": limit],
                "sectionPagination": ["offset": 0, "limit": 50],
                "browseEndUserIntegration": "INTEGRATION_WEB_PLAYER", "includeEpisodeContentRatingsV2": true
            ])
            var ordinal = offset
            return try CatalogRead.spotifyPage(answer, path: "data.browse.sections", offset: offset, limit: limit) { section in
                defer { ordinal += 1 }
                let items = CatalogRead.shelfItems(section)
                guard !items.isEmpty else { return nil }
                let title = (section.path("data.title.transformedLabel") ?? section.path("data.title.text")) as? String ?? ""
                return HomeFeedShelf(id: section["uri"] as? String ?? "\(id)-\(ordinal)",
                                     title: title, filterKind: .all, items: items)
            }
        }
    }

    public func artistPage(uri: String) async throws -> CatalogArtistPage {
        try await catalog("artistPage") { _ in
            switch session {
            case .spotify(let account):
                guard CatalogRead.spotifyID(uri, kind: "artist") else { throw CoreProviderFailure.invalidRequest }
                let result = try await account.query(.queryArtistOverview, ["uri": uri, "locale": "", "preReleaseV2": false])
                return try CatalogRead.artistPage(result, uri: uri)
            case .youtubeMusic(let account):
                let id = try CatalogRead.youtubeKey(uri, kind: "artist")
                return try CatalogRead.youtubeArtistPage(try await account.browseResponse(id), uri: uri)
            }
        }
    }

    public func discography(artistURI: String, offset: Int = 0, limit: Int = 30) async throws -> LibraryPage<CatalogCollection> {
        try SpotifyWebSession.validateLibraryPage(offset: offset, limit: limit)
        guard CatalogRead.spotifyID(artistURI, kind: "artist") else { throw CoreProviderFailure.invalidRequest }
        let account = try session.spotifyLibrary()
        return try await catalog("discography") { _ in
            let result = try await account.query(.queryArtistDiscographyAll,
                ["uri": artistURI, "offset": offset, "limit": limit, "order": "DATE_DESC"])
            return try CatalogRead.spotifyPage(result, path: "data.artistUnion.discography.all",
                                               offset: offset, limit: limit) { row in
                let releases = row.path("releases.items") as? [CatalogRead.Object]
                return CatalogRead.spotifyCollection(releases?.first ?? row)
            }
        }
    }

    public func newReleases(offset: Int = 0, limit: Int = 30) async throws -> LibraryPage<CatalogCollection> {
        try SpotifyWebSession.validateLibraryPage(offset: offset, limit: limit)
        let account = try session.spotifyLibrary()
        return try await catalog("newReleases") { _ in
            let result = try await account.query(.queryWhatsNewFeed,
                ["offset": offset, "limit": limit, "onlyUnPlayedItems": false])
            return try CatalogRead.spotifyPage(result, path: "data.whatsNewFeedItems", offset: offset, limit: limit) { row in
                (row["content"] as? CatalogRead.Object).flatMap(CatalogRead.spotifyCollection)
            }
        }
    }
}
