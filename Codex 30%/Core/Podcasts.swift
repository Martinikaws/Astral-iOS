// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public struct CatalogPodcastShow: Identifiable, Equatable, Sendable {
    public let uri: String
    public var id: String { uri }
    public let title: String
    public let publisher: String
    public let summary: String
    public let artworkURL: URL?
    public let saved: Bool?
}

public struct CatalogEpisode: Identifiable, Equatable, Sendable {
    public var id: String { song.uri }
    public let song: CatalogSong
    public let showURI: String?
    public let showName: String
    public let summary: String
    public let releaseDate: String?
    public let playedPositionMs: Int64
    public let completed: Bool
}

enum EpisodePlayback {
    static func validSpeed(_ speed: Double) -> Bool {
        [0.75, 1, 1.25, 1.5, 1.75, 2].contains(speed)
    }

    static func milliseconds(_ seconds: TimeInterval) -> Int64 {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int64(min(seconds, Double(Int32.max)) * 1_000)
    }

    static func resumePosition(_ episode: CatalogEpisode, local: Int64?) -> TimeInterval {
        let ms = local ?? (episode.completed ? 0 : episode.playedPositionMs)
        let duration = episode.song.milliseconds
        guard ms > 0, ms <= Int64(Int32.max) * 1_000,
              duration == 0 || ms < duration - 1_000 else { return 0 }
        return Double(ms) / 1_000
    }
}

extension CatalogRead {
    static func spotifyShow(_ root: Object, uri: String) throws -> CatalogPodcastShow {
        guard let item = root.path("data.podcastUnionV2") as? Object,
              spotifyID(uri, kind: "show"), item["uri"] as? String == uri,
              let name = item["name"] as? String, !name.isEmpty else { throw CatalogFailure.malformed }
        return CatalogPodcastShow(uri: uri, title: name, publisher: item.path("publisher.name") as? String ?? "",
            summary: item["description"] as? String ?? "",
            artworkURL: spotifyArtwork(item.path("coverArt.sources") as? [Object] ?? []),
            saved: item["saved"] as? Bool)
    }

    static func spotifyEpisode(_ item: Object, fallbackURI: String? = nil, showURI: String? = nil,
                               uid: String? = nil) -> CatalogEpisode? {
        guard let uri = item["uri"] as? String ?? fallbackURI, spotifyID(uri, kind: "episode"),
              let title = item["name"] as? String, !title.isEmpty else { return nil }
        let parent = item.path("podcastV2.data") as? Object
        let parentURI = parent?["uri"] as? String ?? showURI
        if let parentURI, !spotifyID(parentURI, kind: "show") || (showURI != nil && parentURI != showURI) {
            return nil
        }
        let show = parent?["name"] as? String ?? ""
        let artwork = spotifyArtwork(item.path("coverArt.sources") as? [Object] ?? [])
            ?? spotifyArtwork(parent?.path("coverArt.sources") as? [Object] ?? [])
        let duration = (item.path("duration.totalMilliseconds") as? NSNumber)?.int64Value ?? 0
        let played = (item.path("playedState.playPositionMilliseconds") as? NSNumber)?.int64Value ?? 0
        let song = CatalogSong(uri: uri, title: title, artists: show.isEmpty ? [] : [show],
            milliseconds: max(0, duration), playable: item.path("playability.playable") as? Bool ?? true,
            albumTitle: show, artworkURL: artwork, isExplicit: item.path("contentRating.label") as? String == "EXPLICIT",
            playlistItemID: uid)
        return CatalogEpisode(song: song, showURI: parentURI, showName: show,
            summary: item["description"] as? String ?? "", releaseDate: item.path("releaseDate.isoString") as? String,
            playedPositionMs: max(0, played), completed: item.path("playedState.state") as? String == "COMPLETED")
    }

    static func spotifyEpisodes(_ root: Object, showURI: String, offset: Int, limit: Int) throws -> LibraryPage<CatalogEpisode> {
        guard spotifyID(showURI, kind: "show") else { throw CatalogFailure.malformed }
        if let parent = root.path("data.podcastUnionV2.uri") as? String, parent != showURI { throw CatalogFailure.malformed }
        return try spotifyPage(root, path: "data.podcastUnionV2.episodesV2", offset: offset, limit: limit) { row in
            guard let item = row.path("entity.data") as? Object else { return nil }
            return spotifyEpisode(item, showURI: showURI)
        }
    }
}

extension AstralCoreService {
    /// Fetch only the requested slice. Rows that have been removed from the catalog
    /// still count toward the next offset in the provider's listen-later list.
    public func savedEpisodes(offset: Int = 0, limit: Int = 20) async throws -> LibraryPage<CatalogEpisode> {
        try SpotifyWebSession.validateLibraryPage(offset: offset, limit: limit)
        let account = try session.spotifyLibrary()
        return try await catalog("savedEpisodes") { scope in
            _ = try await account.authenticatedGeneration()
            guard let uris = try await account.page.request("savedEpisodes") as? [String],
                  uris.allSatisfy({ CatalogRead.spotifyID($0, kind: "episode") }) else { throw CatalogFailure.malformed }
            let slice = uris.dropFirst(offset).prefix(limit)
            var episodes: [CatalogEpisode] = []
            for uri in slice {
                try session.page.checkRequestScope(scope)
                let root: CatalogRead.Object
                do {
                    root = try await account.query(.getEpisodeOrChapter, ["uri": uri, "includeEpisodeContentRatingsV2": true])
                } catch CatalogFailure.http(404) {
                    continue
                } catch CatalogFailure.http(410) {
                    continue
                }
                if let item = root.path("data.episodeUnionV2") as? CatalogRead.Object,
                   let episode = CatalogRead.spotifyEpisode(item), episode.id == uri { episodes.append(episode) }
            }
            let next = offset + slice.count
            return LibraryPage(items: episodes, totalCount: uris.count, nextOffset: next < uris.count ? next : nil)
        }
    }

    public func podcastShow(uri: String) async throws -> CatalogPodcastShow {
        guard CatalogRead.spotifyID(uri, kind: "show") else { throw CoreProviderFailure.invalidRequest }
        let account = try session.spotifyLibrary()
        return try await catalog("podcastShow") { _ in
            let root = try await account.query(.queryShowMetadataV2, [
                "uri": uri, "includeContentCapabilityTrait": true, "includeEpisodeContentRatingsV2": true
            ])
            return try CatalogRead.spotifyShow(root, uri: uri)
        }
    }

    public func podcastEpisodes(showURI: String, offset: Int = 0, limit: Int = 30) async throws -> LibraryPage<CatalogEpisode> {
        try SpotifyWebSession.validateLibraryPage(offset: offset, limit: limit)
        guard CatalogRead.spotifyID(showURI, kind: "show") else { throw CoreProviderFailure.invalidRequest }
        let account = try session.spotifyLibrary()
        return try await catalog("podcastEpisodes") { _ in
            let root = try await account.query(.queryPodcastEpisodes, [
                "uri": showURI, "offset": offset, "limit": limit, "includeEpisodeContentRatingsV2": true
            ])
            return try CatalogRead.spotifyEpisodes(root, showURI: showURI, offset: offset, limit: limit)
        }
    }

    public func podcastEpisode(uri: String) async throws -> CatalogEpisode {
        guard CatalogRead.spotifyID(uri, kind: "episode") else { throw CoreProviderFailure.invalidRequest }
        let account = try session.spotifyLibrary()
        return try await catalog("podcastEpisode") { _ in
            let root = try await account.query(.getEpisodeOrChapter, ["uri": uri, "includeEpisodeContentRatingsV2": true])
            guard let item = root.path("data.episodeUnionV2") as? CatalogRead.Object,
                  let episode = CatalogRead.spotifyEpisode(item), episode.id == uri else { throw CatalogFailure.malformed }
            return episode
        }
    }

    public func episodeResumePosition(_ episode: CatalogEpisode) -> TimeInterval {
        let local = accountScope.flatMap { scope in
            UserDefaults.standard.object(forKey: "astral.episode.\(scope).\(episode.id)") as? NSNumber
        }
        return EpisodePlayback.resumePosition(episode, local: local?.int64Value)
    }

    func saveEpisodeProgress(_ position: TimeInterval) {
        guard let scope = accountScope, let song = queue.current?.song, song.isPodcastEpisode else { return }
        UserDefaults.standard.set(EpisodePlayback.milliseconds(position), forKey: "astral.episode.\(scope).\(song.uri)")
    }

    public func playEpisode(_ episode: CatalogEpisode, resume: Bool = true) async throws {
        guard episode.song.isPodcastEpisode else { throw CoreProviderFailure.invalidRequest }
        let position = resume ? episodeResumePosition(episode) : 0
        try await playQueue([.init(episode.song)], contextURI: episode.showURI, initialPosition: position)
    }
}
