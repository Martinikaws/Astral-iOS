// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Opaque. Only pass a cursor back to the collection and service that issued it.
public struct CollectionCursor: Equatable, Sendable {
    let uri: String
    let offset: Int
    let token: String?
    let visited: Set<String>
    let owner: UUID
}

public struct CollectionPage: Equatable, Sendable {
    public let items: [CatalogSong]
    public let totalCount: Int?
    public let next: CollectionCursor?
}

extension AstralCoreService {
    public func collectionPage(_ collection: CatalogCollection, cursor: CollectionCursor? = nil,
                               limit: Int = 30) async throws -> CollectionPage {
        let offset = cursor?.offset ?? 0
        try SpotifyWebSession.validateLibraryPage(offset: offset, limit: limit)
        if let cursor, cursor.uri != collection.uri || cursor.owner != session.page.instanceID {
            throw CoreProviderFailure.invalidRequest
        }
        return try await catalog("collectionPage") { _ in
            switch session {
            case .spotify(let account):
                guard CatalogRead.spotifyID(collection.uri, kind: collection.kind.rawValue) else {
                    throw CoreProviderFailure.invalidRequest
                }
                let page = try await account.browsePage(uri: collection.uri, offset: offset, limit: limit)
                let next = page.nextOffset.map {
                    CollectionCursor(uri: collection.uri, offset: $0, token: nil, visited: [], owner: account.page.instanceID)
                }
                return CollectionPage(items: page.items, totalCount: page.totalCount, next: next)
            case .youtubeMusic(let account):
                return try await account.collectionPage(collection, cursor: cursor)
            }
        }
    }
}

extension YouTubeMusicSession {
    func collectionPage(_ collection: CatalogCollection, cursor: CollectionCursor?) async throws -> CollectionPage {
        var id = try CatalogRead.youtubeKey(collection.uri, kind: collection.kind.rawValue)
        if collection.kind == .playlist && !id.hasPrefix("VL") { id = "VL" + id }
        let result = try await browseResponse(id, continuation: cursor?.token)
        return try CatalogRead.youtubePage(result, uri: collection.uri, cursor: cursor, owner: page.instanceID)
    }
}

extension CatalogRead {
    static func youtubeAdded(_ root: Object, video: String) -> Bool {
        guard root["status"] as? String == "STATUS_SUCCEEDED", let edits = root["playlistEditResults"] as? [Any] else {
            return false
        }
        return renderers(edits, named: ["playlistEditVideoAddedResultData"]).contains { $0["videoId"] as? String == video }
    }

    static func youtubeLibraryLists(_ root: Object, editableOnly: Bool) -> [CatalogCollection] {
        let cards = renderers(root, named: ["musicTwoRowItemRenderer"])
        return cards.compactMap { card -> CatalogCollection? in
            if editableOnly {
                guard let menu = card["menu"], renderers(menu, named: ["menuNavigationItemRenderer"])
                    .contains(where: { $0.path("icon.iconType") as? String == "EDIT" }) else { return nil }
            }
            return youtubeCollections(["musicTwoRowItemRenderer": card]).first { $0.kind == .playlist }
        }
    }

    static func youtubeKey(_ uri: String, kind: String) throws -> String {
        let prefix = "ytmusic:" + kind + ":"
        let key = String(uri.dropFirst(prefix.count))
        guard uri.hasPrefix(prefix), !key.isEmpty, key.utf8.count <= 512,
              key.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) ||
                                  (48...57).contains($0) || $0 == 45 || $0 == 95 }) else {
            throw CoreProviderFailure.invalidRequest
        }
        return key
    }

    /// Descend through the layout wrappers, preserving list order and stopping at the desired renderer.
    static func renderers(_ node: Any, named keys: Set<String>) -> [Object] {
        if let array = node as? [Any] { return array.flatMap { renderers($0, named: keys) } }
        guard let object = node as? Object else { return [] }
        var result: [Object] = []
        for key in object.keys.sorted() {
            guard let value = object[key] else { continue }
            if keys.contains(key), let match = value as? Object { result.append(match) }
            else { result += renderers(value, named: keys) }
        }
        return result
    }

    static func youtubeArtwork(_ node: Object) -> URL? {
        let thumbnail = node["thumbnailRenderer"] ?? node["thumbnail"] ?? node["foregroundThumbnail"]
        guard let thumbnail else { return nil }
        let sources = renderers(thumbnail, named: ["thumbnail"]).flatMap { $0["thumbnails"] as? [Object] ?? [] }
        return spotifyArtwork(sources + ((thumbnail as? Object)?["thumbnails"] as? [Object] ?? []))
    }

    static func youtubeText(_ node: Any?) -> String {
        guard let value = node as? Object else { return "" }
        if let text = value["simpleText"] as? String { return text }
        return (value["runs"] as? [Object] ?? []).compactMap { $0["text"] as? String }.joined()
    }

    static func youtubeArtists(_ response: Object) -> [CatalogArtist] {
        var artists: [CatalogArtist] = []
        var seen = Set<String>()
        visitYouTubeRenderers(response) { row, card in
            guard let id = row.path("navigationEndpoint.browseEndpoint.browseId") as? String,
                  id.hasPrefix("UC"), seen.insert(id).inserted else { return }
            let columns = row["flexColumns"] as? [Object]
            let name = youtubeText(card ? row["title"] : columns?.first?.path("musicResponsiveListItemFlexColumnRenderer.text"))
            guard !name.isEmpty else { return }
            artists.append(CatalogArtist(uri: "ytmusic:artist:" + id, name: name, artworkURL: youtubeArtwork(row)))
        }
        return artists
    }

    static func youtubeArtistPage(_ root: Object, uri: String) throws -> CatalogArtistPage {
        let header = renderers(root, named: ["musicImmersiveHeaderRenderer", "musicVisualHeaderRenderer",
                                             "musicResponsiveHeaderRenderer", "musicDetailHeaderRenderer"]).first
        guard let header, !youtubeText(header["title"]).isEmpty else { throw CatalogFailure.malformed }
        let artist = CatalogArtist(uri: uri, name: youtubeText(header["title"]), artworkURL: youtubeArtwork(header))
        let top = renderers(root, named: ["musicShelfRenderer"]).first.map { youtubeRows($0) } ?? []
        return CatalogArtistPage(artist: artist, biography: youtubeText(header["description"]), topTracks: top,
            releases: youtubeCollections(root).filter { $0.kind == .album }, related: youtubeArtists(root).filter { $0.uri != uri })
    }

    static func youtubeHome(_ root: Object) throws -> HomeFeedSnapshot {
        guard root["contents"] != nil else { throw CatalogFailure.malformed }
        var shelves: [HomeFeedShelf] = []
        let sections = renderers(root, named: ["musicCarouselShelfRenderer", "musicShelfRenderer", "gridRenderer"])
        for (index, row) in sections.enumerated() {
            let title = youtubeText(row.path("header.musicCarouselShelfBasicHeaderRenderer.title") ?? row["title"])
            var items: [HomeFeedItem] = []
            visitYouTubeRenderers(row) { renderer, card in
                let object: Object = [card ? "musicTwoRowItemRenderer" : "musicResponsiveListItemRenderer": renderer]
                if let entity = youtubeCollections(object).first {
                    items.append(HomeFeedItem(uri: entity.uri, kind: entity.kind == .album ? .album : .playlist,
                        title: entity.title, subtitle: "", artworkURL: entity.artworkURL, song: nil))
                } else if let artist = youtubeArtists(object).first {
                    items.append(HomeFeedItem(uri: artist.uri, kind: .artist, title: artist.name,
                        subtitle: "", artworkURL: artist.artworkURL, song: nil))
                } else if let song = youtubeRows(object).first {
                    items.append(HomeFeedItem(uri: song.uri, kind: .track, title: song.title,
                        subtitle: song.artists.joined(separator: ", "), artworkURL: song.artworkURL, song: song))
                }
            }
            if !items.isEmpty {
                shelves.append(HomeFeedShelf(id: "yt-home-\(index)", title: title, filterKind: .music, items: items))
            }
        }
        return HomeFeedSnapshot(greeting: "", shortcuts: Array((shelves.first?.items ?? []).prefix(8)),
            shelves: shelves, categories: [], supportsPodcastFilter: false, categoryFailure: nil)
    }

    static func continuation(_ node: Object) -> String? {
        let continuations = renderers(node, named: ["nextContinuationData", "continuationCommand"])
        return continuations.compactMap { ($0["continuation"] ?? $0["token"]) as? String }.first { !$0.isEmpty }
    }

    static func youtubePage(_ root: Object, uri: String, cursor: CollectionCursor?, owner: UUID) throws -> CollectionPage {
        // Ignore related lists and their continuation tokens, even if they contain playable songs.
        let playlists = renderers(root, named: ["musicPlaylistShelfRenderer", "musicPlaylistShelfContinuation"])
        let shelf = playlists.first ?? renderers(root, named: ["musicShelfRenderer", "musicShelfContinuation",
                                                               "appendContinuationItemsAction"]).first
        guard let shelf, shelf["contents"] is [Any] || shelf["continuationItems"] is [Any] else {
            throw CatalogFailure.malformed
        }
        let songs = youtubeRows(shelf, deduplicate: false)
        var next: CollectionCursor?
        if let token = continuation(shelf) {
            var seen = cursor?.visited ?? []
            guard token.utf8.count <= 16_384, seen.insert(token).inserted else { throw CatalogFailure.malformed }
            next = CollectionCursor(uri: uri, offset: 0, token: token, visited: seen, owner: owner)
        }
        return CollectionPage(items: songs, totalCount: nil, next: next)
    }
}
