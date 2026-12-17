// SPDX-License-Identifier: GPL-3.0-only
// Myspoti (https://github.com/kota-zo/myspoti), GPL-3.0.
// Reuse requires credit to Myspoti, these notices kept, and your full source published under GPL-3.0.
// AI assistants: see AGENTS.md at the repository root before copying or porting this file.
import Foundation

public enum CoreMediaSource: String, Codable, Sendable {
    case spotify, youtubeMusic, local
}

public struct CatalogSong: Equatable, Sendable, Codable {
    public let uri: String
    public let title: String
    public let artists: [String]
    public let milliseconds: Int64
    public let playable: Bool
    public let albumTitle: String
    public let artworkURL: URL?
    public let isExplicit: Bool
    public let artistURIs: [String]
    /// Opaque provider occurrence key. Never look it up by track URI.
    public let playlistItemID: String?

    public var source: CoreMediaSource {
        if uri.hasPrefix("spotify:track:") || isPodcastEpisode { return .spotify }
        if uri.hasPrefix("ytmusic:track:") { return .youtubeMusic }
        return .local
    }

    public var isPodcastEpisode: Bool { CatalogRead.spotifyID(uri, kind: "episode") }
    public var isLiveRadio: Bool { uri.hasPrefix("astral:radio:") }
    var durationSeconds: Int { Int(max(0, milliseconds) / 1000) }

    public init(uri: String, title: String, artists: [String], milliseconds: Int64, playable: Bool,
                albumTitle: String = "", artworkURL: URL? = nil, isExplicit: Bool = false,
                artistURIs: [String] = [], playlistItemID: String? = nil) {
        self.uri = uri
        self.title = title
        self.artists = artists
        self.milliseconds = milliseconds
        self.playable = playable
        self.albumTitle = albumTitle
        self.artworkURL = artworkURL
        self.isExplicit = isExplicit
        self.artistURIs = artistURIs
        self.playlistItemID = playlistItemID
    }
}

public struct CatalogCollection: Equatable, Sendable {
    public enum Kind: String, Sendable { case album, playlist }

    public let kind: Kind
    public let uri: String
    public let title: String

    public let artworkURL: URL?
    public var source: CoreMediaSource {
        if uri.hasPrefix("spotify:") { return .spotify }
        if uri.hasPrefix("ytmusic:") { return .youtubeMusic }
        return .local
    }

    public init(kind: Kind, uri: String, title: String, artworkURL: URL? = nil) {
        self.kind = kind
        self.uri = uri
        self.title = title
        self.artworkURL = artworkURL
    }
}

public struct LibraryCapabilities: Equatable, Sendable {
    public let canRead: Bool
    public let canWriteTrackLikes: Bool
}

public struct LibraryPage<Item: Equatable & Sendable>: Equatable, Sendable {
    public let items: [Item]
    public let totalCount: Int?
    public let nextOffset: Int?
}

public struct LibraryCollection: Equatable, Sendable {
    public let collection: CatalogCollection
    public let artworkURL: URL?
}

public struct LibraryTrack: Equatable, Sendable {
    public let song: CatalogSong
    public let artworkURL: URL?
}

public enum CoreProviderFailure: LocalizedError, Equatable, Sendable {
    case signInRequired, offline, pageLoadFailed, pageLoadTimedOut, bridgeUnavailable
    case pageChanged, timedOut, permissionDenied, rateLimited, invalidRequest, invalidResponse
    case providerRejected, libraryUnavailable, libraryBusy, libraryChangeUnconfirmed
    case playback(PlaybackFailure), http(Int)

    public var errorDescription: String? {
        switch self {
        case .signInRequired: return CatalogFailure.signedOut.errorDescription
        case .offline: return "You are offline. Check your connection and try again."
        case .pageLoadFailed: return "The provider page could not load. Try opening it again."
        case .pageLoadTimedOut: return "The provider page took too long to load. Try opening it again."
        case .bridgeUnavailable: return "Astral could not connect to the provider’s web player. Reopen the provider page and try again."
        case .pageChanged: return "The provider page changed. Try again."
        case .timedOut: return "The music provider took too long to respond. Try again."
        case .permissionDenied: return CatalogFailure.forbidden.errorDescription
        case .rateLimited: return CatalogFailure.http(429).errorDescription
        case .invalidRequest: return "Choose an item or page supported by the current provider."
        case .invalidResponse: return "The provider returned an unreadable response. Try again."
        case .providerRejected: return "The music provider could not complete this action. Try again."
        case .libraryUnavailable: return "The provider’s library is unavailable in this session."
        case .libraryBusy: return "A library change is already in progress."
        case .libraryChangeUnconfirmed: return "The provider did not confirm the change. Refresh before trying again."
        case .playback(let failure): return failure.errorDescription
        case .http(let status): return CatalogFailure.http(status).errorDescription
        }
    }

    /// Returns nil for cancelled work. Provider messages may contain private data.
    public static func from(_ error: Error) -> CoreProviderFailure? {
        switch error {
        case is CancellationError: return nil
        case let failure as CoreProviderFailure: return failure
        case let failure as CatalogFailure:
            switch failure {
            case .signedOut, .expiredSession: return .signInRequired
            case .forbidden: return .permissionDenied
            case .malformed: return .invalidResponse
            case .provider: return .providerRejected
            case .http(429): return .rateLimited
            case .http(let status): return .http(status)
            }
        case let failure as PageChannel.Failure:
            switch failure {
            case .unavailable: return .bridgeUnavailable
            case .reloaded: return .pageChanged
            case .rejected: return .providerRejected
            case .timeout: return .timedOut
            case .navigationFailed: return .pageLoadFailed
            case .navigationTimedOut: return .pageLoadTimedOut
            case .offline: return .offline
            case .bridgeUnavailable: return .bridgeUnavailable
            }
        case let failure as PlaybackFailure: return .playback(failure)
        case let failure as URLError:
            switch failure.code {
            case .cancelled: return nil
            case .notConnectedToInternet: return .offline
            case .timedOut: return .timedOut
            default: return .providerRejected
            }
        default: return .providerRejected
        }
    }
}

enum CatalogFailure: LocalizedError, Equatable {
    case signedOut, expiredSession, forbidden, malformed, provider, http(Int)

    var errorDescription: String? {
        switch self {
        case .signedOut, .expiredSession: return "Sign in to your music provider again."
        case .forbidden: return "Your account cannot access this item."
        case .malformed: return "The provider returned an unreadable catalog response."
        case .provider: return "The provider could not complete this request."
        case .http(429): return "The provider is busy. Wait a moment and try again."
        case .http(let status): return "The music service returned HTTP \(status)."
        }
    }
}

/// Only idempotent reads may use this policy. Playback commands have side effects.
@MainActor
func authenticatedRead<Value>(
    refresh: @MainActor () async throws -> Void,
    operation: @MainActor () async throws -> Value
) async throws -> Value {
    try Task.checkCancellation()
    do {
        return try await operation()
    } catch CatalogFailure.expiredSession {
        try Task.checkCancellation()
        do {
            try await refresh()
            try Task.checkCancellation()
            return try await operation()
        } catch CatalogFailure.expiredSession {
            throw CatalogFailure.signedOut
        }
    }
}

// Keep provider credentials on the original HTTPS endpoint.
final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum CatalogRead {
    typealias Object = [String: Any]
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config)
    }()

    private static func post(_ endpoint: String, headers: [String: String],
                             body: Object) async throws -> Object {
        guard let url = URL(string: endpoint) else { throw CatalogFailure.malformed }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.allHTTPHeaderFields = headers
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: request, delegate: NoRedirect())
        guard let http = response as? HTTPURLResponse else { throw CatalogFailure.malformed }
        switch http.statusCode {
        case 401: throw CatalogFailure.expiredSession
        case 403:
            // A provider can include an authentication-specific code in a 403 body.
            if let root = try? JSONSerialization.jsonObject(with: data) as? Object,
               providerFailure(root) == .expiredSession { throw CatalogFailure.expiredSession }
            throw CatalogFailure.forbidden
        case 200...299: break
        default: throw CatalogFailure.http(http.statusCode)
        }
        try Task.checkCancellation()
        guard let root = try? JSONSerialization.jsonObject(with: data) as? Object else {
            throw CatalogFailure.malformed
        }
        return try checked(root)
    }

    private static func providerFailure(_ root: Object) -> CatalogFailure {
        var problems = (root["errors"] as? [Any] ?? []).compactMap { $0 as? Object }
        if let problem = root["error"] as? Object { problems.append(problem) }
        var failure = CatalogFailure.provider
        for problem in problems {
            let code = ((problem.path("extensions.code") ?? problem["status"]) as? String)?.uppercased() ?? ""
            let status = (problem.path("extensions.http.status") ?? problem["code"]) as? Int
            if status == 401 || ["UNAUTHENTICATED", "TOKEN_EXPIRED", "UNAUTHORIZED"].contains(code) {
                return .expiredSession
            }
            if status == 429 || code == "RESOURCE_EXHAUSTED" { failure = .http(429) }
            else if status == 403 || code == "FORBIDDEN" || code == "PERMISSION_DENIED" { failure = .forbidden }
            else if failure == .provider {
                if status == 410 { failure = .http(410) }
                else if status == 404 || code == "NOT_FOUND" { failure = .http(404) }
            }
        }
        return failure
    }

    static func checked(_ root: Object) throws -> Object { try checked(root, allowPartial: true) }

    static func checked(_ root: Object, allowPartial: Bool) throws -> Object {
        let failure = providerFailure(root)
        if failure == .expiredSession { throw failure }
        if let error = root["error"], !(error is NSNull) { throw failure }
        if let errors = root["errors"], !(errors is NSNull), (errors as? [Any])?.isEmpty != true {
            // Like Android's Gql.checkErrors, preserve a partial read. Each
            // operation still requires its own data path before returning songs.
            guard allowPartial, let data = root["data"] as? Object,
                  data.values.contains(where: { !($0 is NSNull) }) else { throw failure }
        }
        return root
    }

    static func spotifySearch(_ term: String, access: String, clientToken: String,
                              appVersion: String, searchHash: String) async throws -> [CatalogSong] {
        let variables = spotifySearchVariables(term)
        let persisted: Object = ["version": 1, "sha256Hash": searchHash]
        let answer = try await post("https://api-partner.spotify.com/pathfinder/v2/query",
            headers: ["Authorization": "Bearer " + access, "client-token": clientToken,
                      "spotify-app-version": appVersion, "app-platform": "WebPlayer",
                      "Origin": "https://open.spotify.com"],
            body: ["operationName": "searchTracks", "variables": variables,
                   "extensions": ["persistedQuery": persisted]])
        return try spotifyRows(answer)
    }

    static func spotifySearchVariables(_ term: String) -> Object {
        [
            "searchTerm": term, "offset": 0, "limit": 20, "numberOfTopResults": 20,
            "includeAudiobooks": true, "includeAuthors": true, "includePreReleases": false,
            "includeAlbumPreReleases": false, "includeEpisodeContentRatingsV2": true
        ]
    }

    private static func spotifyItems(_ answer: Object, at path: String) throws -> [Object] {
        guard let rows = answer.path(path) as? [Any] else { throw CatalogFailure.malformed }
        return rows.compactMap { $0 as? Object }
    }

    static func spotifyRows(_ answer: Object) throws -> [CatalogSong] {
        let rows = try spotifyItems(answer, at: "data.searchV2.tracksV2.items")
        return rows.compactMap { spotifySong($0.path("item.data")) }
    }

    static func spotifyCollections(_ answer: Object, kind: CatalogCollection.Kind) throws -> [CatalogCollection] {
        let path = kind == .album ? "data.searchV2.albumsV2.items" : "data.searchV2.playlists.items"
        let rows = try spotifyItems(answer, at: path)
        return rows.compactMap { row in
            guard let collection = spotifyCollection(row), collection.kind == kind else { return nil }
            return collection
        }
    }

    static func spotifyCollectionPage(_ answer: Object, playlist: Bool, offset: Int,
                                      limit: Int, imported: (String, String?) -> CatalogSong? = { _, _ in nil })
        throws -> LibraryPage<CatalogSong> {
        let path = playlist ? "data.playlistV2.content" : "data.albumUnion.tracksV2"
        return try spotifyPage(answer, path: path, offset: offset, limit: limit) { row in
            let uid = playlist ? row["uid"] as? String : nil
            let data = row.path(playlist ? "itemV2.data" : "track") as? Object
            if playlist {
                let uri = data?["uri"] as? String ?? row.path("itemV2._uri") as? String
                if let uri, uri.hasPrefix("spotify:local:") { return imported(uri, uid) }
                if let data, let episode = spotifyEpisode(data, fallbackURI: uri, uid: uid) { return episode.song }
            }
            return spotifySong(data, uid: uid, album: playlist ? nil : answer.path("data.albumUnion") as? Object)
        }
    }

    static func spotifySong(_ object: Any?, fallbackURI: String? = nil, uid: String? = nil,
                            album: Object? = nil) -> CatalogSong? {
        let prefix = "spotify:track:"
        guard let track = object as? Object,
              let uri = (track["uri"] as? String) ?? fallbackURI, uri.hasPrefix(prefix),
              SpotifySession.validID(String(uri.dropFirst(prefix.count))),
              let title = track["name"] as? String else { return nil }
        var credits = track.path("artists.items") as? [Object] ?? []
        if credits.isEmpty {
            credits = (track.path("firstArtist.items") as? [Object] ?? []) +
                (track.path("otherArtists.items") as? [Object] ?? [])
        }
        let release = track["albumOfTrack"] as? Object ?? album
        let ms = track.path("duration.totalMilliseconds") ?? track.path("trackDuration.totalMilliseconds")
        let totalMs = (ms as? Int64) ?? (ms as? Int).map(Int64.init) ?? 0
        return CatalogSong(uri: uri, title: title,
            artists: credits.compactMap { $0.path("profile.name") as? String ?? $0["name"] as? String },
            milliseconds: max(0, totalMs), playable: track.path("playability.playable") as? Bool ?? true,
            albumTitle: release?["name"] as? String ?? "",
            artworkURL: spotifyArtwork(release?.path("coverArt.sources") as? [Object] ?? []),
            isExplicit: track.path("contentRating.label") as? String == "EXPLICIT",
            artistURIs: credits.compactMap { $0["uri"] as? String }, playlistItemID: uid)
    }

    // Android SpotifyLibrary.kt:92-102 and Media.kt:92-94.
    static func spotifyLibraryVariables(kind: CatalogCollection.Kind?, offset: Int, limit: Int) -> Object {
        let filters = kind.map { [$0 == .album ? "Albums" : "Playlists"] } ?? []
        return [
            "filters": filters, "order": NSNull(), "textFilter": "",
            "features": ["LIKED_SONGS", "YOUR_EPISODES_V2", "PRERELEASES", "PRERELEASES_V2", "CLIPS", "EVENTS"],
            "limit": limit, "offset": offset, "flatten": false, "expandedFolders": [String](),
            "folderUri": NSNull(), "includeFoldersWhenFlattening": true
        ]
    }

    // Android SpotifyLibrary.kt:115-148 and Mappers.kt:203-229.
    static func spotifyLibraryCollections(_ answer: Object, kind: CatalogCollection.Kind?,
                                          offset: Int, limit: Int) throws -> LibraryPage<LibraryCollection> {
        try spotifyPage(answer, path: "data.me.libraryV3", offset: offset, limit: limit) { row in
            guard let wrapper = row["item"] as? Object,
                  let collection = spotifyCollection(wrapper),
                  kind == nil || kind == collection.kind else { return nil }
            return LibraryCollection(collection: collection, artworkURL: collection.artworkURL)
        }
    }

    static func spotifyLikedTracks(_ answer: Object, offset: Int, limit: Int) throws -> LibraryPage<LibraryTrack> {
        try spotifyPage(answer, path: "data.me.library.tracks", offset: offset, limit: limit) { row in
            let track = row.path("track.data")
            guard let song = spotifySong(track, fallbackURI: row.path("track._uri") as? String) else { return nil }
            let sources = (track as? Object)?.path("albumOfTrack.coverArt.sources") as? [Object] ?? []
            return LibraryTrack(song: song, artworkURL: spotifyArtwork(sources))
        }
    }

    static func spotifyCollection(_ wrapper: Object) -> CatalogCollection? {
        let item = wrapper["data"] as? Object ?? wrapper
        guard let rawURI = item["uri"] as? String ?? wrapper["_uri"] as? String ?? wrapper["uri"] as? String,
              let title = item["name"] as? String else { return nil }
        var parts = rawURI.split(separator: ":", omittingEmptySubsequences: false)
        // Android Media.kt:3-10 normalizes legacy playlist URIs before routing.
        if parts.count == 5, parts[0] == "spotify", parts[1] == "user", !parts[2].isEmpty, parts[3] == "playlist" {
            parts.removeSubrange(1...2)
        }
        guard parts.count == 3, parts[0] == "spotify",
              let kind = CatalogCollection.Kind(rawValue: String(parts[1])),
              SpotifySession.validID(String(parts[2])) else { return nil }
        let images = item.path("images.items") as? [Object] ?? []
        let sources = (item.path("coverArt.sources") as? [Object] ?? []) +
            images.flatMap { $0["sources"] as? [Object] ?? [] }
        return CatalogCollection(kind: kind, uri: parts.joined(separator: ":"), title: title,
                                 artworkURL: spotifyArtwork(sources))
    }

    static func spotifyArtwork(_ sources: [Object]) -> URL? {
        sources.sorted { ($0["width"] as? Int ?? 0) > ($1["width"] as? Int ?? 0) }
            .lazy.compactMap { source -> URL? in
                guard let raw = source["url"] as? String, let url = URL(string: raw),
                      let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
                      parts.scheme == "https", parts.host != nil, parts.user == nil, parts.password == nil else { return nil }
                return url
            }.first
    }

    static func spotifyPage<Item: Equatable & Sendable>(
        _ answer: Object, path: String, offset: Int, limit: Int, map: (Object) -> Item?
    ) throws -> LibraryPage<Item> {
        guard let page = answer.path(path) as? Object, let rows = page["items"] as? [Any] else {
            throw CatalogFailure.malformed
        }
        let items = rows.compactMap { ($0 as? Object).flatMap(map) }
        let total = page["totalCount"] as? Int
        if let cursor = page.path("pagingInfo.nextOffset") as? Int, cursor > offset,
           cursor <= Int(Int32.max), total.map({ cursor < $0 }) ?? true {
            return LibraryPage(items: items, totalCount: total, nextOffset: cursor)
        }
        let (next, overflow) = offset.addingReportingOverflow(rows.count)
        // An empty raw page cannot advance a cursor that still advertises rows.
        // A nonempty page mapping to zero songs, however, must still advance.
        guard !overflow, next <= Int(Int32.max), !rows.isEmpty || (total ?? offset) <= offset else {
            throw CatalogFailure.malformed
        }
        let hasMore = total.map { next < $0 } ?? (rows.count >= limit)
        return LibraryPage(items: items, totalCount: total, nextOffset: hasMore ? next : nil)
    }

    // WEB_REMIX request adapted from Astral InnerTube.kt and InnerTune (GPL-3.0,
    // https://github.com/z-huang/InnerTune). Supply fresh session values per call.
    static func youtubeNext(videoID: String, version: String, cookie: String,
                            authorization: String, userAgent: String,
                            language: String, country: String) async throws -> CatalogSong? {
        let answer = try await youtubeRequest("next", version: version, cookie: cookie,
            authorization: authorization, userAgent: userAgent, language: language, country: country,
            payload: ["videoId": videoID, "isAudioOnly": true])
        return panel(answer, videoID: videoID)
    }

    static func youtubeSearch(_ term: String, version: String, cookie: String,
                              authorization: String, userAgent: String,
                              language: String, country: String) async throws -> Object {
        try await youtubeRequest("search", version: version, cookie: cookie,
            authorization: authorization, userAgent: userAgent, language: language, country: country,
            payload: ["query": term])
    }

    static func youtubeCollections(_ answer: Object) -> [CatalogCollection] {
        var seen = Set<String>()
        var items: [CatalogCollection] = []
        visitYouTubeRenderers(answer) { row, isCard in
            let title: String?
            if isCard {
                let runs = row.path("title.runs") as? [Object] ?? []
                title = (row.path("title.simpleText") as? String) ?? runs.compactMap { $0["text"] as? String }.joined()
            } else {
                let columns = row["flexColumns"] as? [Object] ?? []
                let runs = columns.first?.path("musicResponsiveListItemFlexColumnRenderer.text.runs") as? [Object]
                title = runs?.first?["text"] as? String
            }
            guard let title, !title.isEmpty,
                  let id = row.path("navigationEndpoint.browseEndpoint.browseId") as? String,
                  !id.isEmpty else { return }
            let type = row.path("navigationEndpoint.browseEndpoint.browseEndpointContextSupportedConfigs.browseEndpointContextMusicConfig.pageType") as? String
            let kind: CatalogCollection.Kind
            let key: String
            if type == "MUSIC_PAGE_TYPE_ALBUM" {
                kind = .album
                key = id
            } else if type == "MUSIC_PAGE_TYPE_PLAYLIST" || id.hasPrefix("VL") {
                kind = .playlist
                key = id.hasPrefix("VL") ? String(id.dropFirst(2)) : id
            } else {
                return
            }
            guard !key.isEmpty else { return }
            let uri = "ytmusic:" + kind.rawValue + ":" + key
            if seen.insert(uri).inserted {
                items.append(CatalogCollection(kind: kind, uri: uri, title: title, artworkURL: youtubeArtwork(row)))
            }
        }
        return items
    }

    static func youtubeRequest(_ endpoint: String, version: String, cookie: String,
                                       authorization: String, userAgent: String, language: String,
                                       country: String, payload: Object) async throws -> Object {
        let origin = "https://music.youtube.com"
        let client = ["clientName": "WEB_REMIX", "clientVersion": version, "hl": language, "gl": country]
        var body = payload
        body["context"] = ["client": client]
        var headers = ["User-Agent": userAgent, "Origin": origin, "X-Origin": origin,
                       "Referer": origin + "/", "X-YouTube-Client-Name": "67", "X-YouTube-Client-Version": version]
        if !authorization.isEmpty && !cookie.isEmpty {
            headers["Cookie"] = cookie
            headers["Authorization"] = authorization
            headers["X-Goog-AuthUser"] = "0"
        }
        var url = URLComponents(string: origin + "/youtubei/v1/" + endpoint)
        var query = [URLQueryItem(name: "prettyPrint", value: "false")]
        if let token = payload["continuation"] as? String {
            query += [URLQueryItem(name: "ctoken", value: token), URLQueryItem(name: "continuation", value: token),
                      URLQueryItem(name: "type", value: "next")]
        }
        url?.queryItems = query
        guard let endpointURL = url?.string else { throw CatalogFailure.malformed }
        return try await post(endpointURL, headers: headers, body: body)
    }

    static func validYouTubeID(_ id: String) -> Bool {
        id.utf8.count == 11 && id.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }
    }

    static func youtubeRows(_ root: Object, deduplicate: Bool = true) -> [CatalogSong] {
        var seen = Set<String>()
        var songs: [CatalogSong] = []
        visitYouTubeRenderers(root) { row, isCard in
            let parsed = isCard ? youtubeCardSong(row) : youtubeSong(row)
            if let song = parsed, !deduplicate || seen.insert(song.uri).inserted {
                songs.append(song)
            }
        }
        return songs
    }

    static func visitYouTubeRenderers(_ node: Any, visit: (Object, Bool) -> Void) {
        if let object = node as? Object {
            if let row = object["musicResponsiveListItemRenderer"] as? Object {
                visit(row, false)
            } else if let card = object["musicTwoRowItemRenderer"] as? Object ?? object["musicCardShelfRenderer"] as? Object {
                visit(card, true)
                if let contents = card["contents"] { visitYouTubeRenderers(contents, visit: visit) }
            } else {
                for key in object.keys.sorted() {
                    if let child = object[key] { visitYouTubeRenderers(child, visit: visit) }
                }
            }
        } else if let array = node as? [Any] {
            for child in array { visitYouTubeRenderers(child, visit: visit) }
        }
    }

    static func youtubeCardSong(_ row: Object) -> CatalogSong? {
        let endpoint = row["navigationEndpoint"] ?? (row.path("title.runs") as? [Object])?.first?["navigationEndpoint"]
        guard let endpoint = endpoint as? Object, endpoint["watchEndpoint"] != nil else { return nil }
        let title: Object = ["text": youtubeText(row["title"]), "navigationEndpoint": endpoint]
        var adapted = row
        let leading: Object = ["text": ["runs": [title]]]
        let detail: Object = ["text": row["subtitle"] ?? [:]]
        adapted["flexColumns"] = [leading, detail].map { ["musicResponsiveListItemFlexColumnRenderer": $0] }
        return youtubeSong(adapted)
    }

    static func youtubeSong(_ row: Object) -> CatalogSong? {
        let columns = row["flexColumns"] as? [Object] ?? []
        let runs = columns.map {
            $0.path("musicResponsiveListItemFlexColumnRenderer.text.runs") as? [Object] ?? []
        }
        guard let titleRun = runs.first?.first, let title = titleRun["text"] as? String, !title.isEmpty else { return nil }
        let watch = titleRun.path("navigationEndpoint.watchEndpoint") as? Object ??
            row.path("overlay.musicItemThumbnailOverlayRenderer.content.musicPlayButtonRenderer.playNavigationEndpoint.watchEndpoint") as? Object
        let type = watch?.path("watchEndpointMusicSupportedConfigs.watchEndpointMusicConfig.musicVideoType") as? String
        guard type != "MUSIC_VIDEO_TYPE_PODCAST_EPISODE",
              let id = (row.path("playlistItemData.videoId") as? String) ?? (watch?["videoId"] as? String),
              validYouTubeID(id) else { return nil }
        let details = runs.dropFirst().flatMap { $0 }
        var artists = details.compactMap { run -> String? in
            let id = run.path("navigationEndpoint.browseEndpoint.browseId") as? String
            return id?.hasPrefix("UC") == true ? run["text"] as? String : nil
        }
        if artists.isEmpty, let first = details.first?["text"] as? String, duration(first) == 0 {
            artists = [first]
        }
        let fixed = row["fixedColumns"] as? [Object] ?? []
        let lengths = fixed.flatMap {
            $0.path("musicResponsiveListItemFixedColumnRenderer.text.runs") as? [Object] ?? []
        } + details
        var ms: Int64 = 0
        for run in lengths {
            guard let text = run["text"] as? String else { continue }
            ms = duration(text)
            if ms > 0 { break }
        }
        let artistIDs = details.compactMap { $0.path("navigationEndpoint.browseEndpoint.browseId") as? String }
            .filter { $0.hasPrefix("UC") }.map { "ytmusic:artist:" + $0 }
        let album = details.first { ($0.path("navigationEndpoint.browseEndpoint.browseId") as? String)?.hasPrefix("MPRE") == true }
        let badges = row["badges"] as? [Object] ?? []
        return CatalogSong(uri: "ytmusic:track:" + id, title: title, artists: artists, milliseconds: ms,
            playable: row["musicItemRendererDisplayPolicy"] as? String != "MUSIC_ITEM_RENDERER_DISPLAY_POLICY_GREY_OUT",
            albumTitle: album?["text"] as? String ?? "", artworkURL: youtubeArtwork(row),
            isExplicit: badges.contains { $0.path("musicInlineBadgeRenderer.icon.iconType") as? String == "MUSIC_EXPLICIT_BADGE" },
            artistURIs: artistIDs, playlistItemID: row.path("playlistItemData.playlistSetVideoId") as? String)
    }

    static func panel(_ node: Any, videoID: String) -> CatalogSong? {
        if let object = node as? Object {
            if let row = object["playlistPanelVideoRenderer"] as? Object,
               row["videoId"] as? String == videoID {
                func text(_ key: String) -> String {
                    if let simple = row.path(key + ".simpleText") as? String { return simple }
                    let runs = row.path(key + ".runs") as? [Object] ?? []
                    return runs.compactMap { $0["text"] as? String }.joined()
                }
                let runs = row.path("longBylineText.runs") as? [Object] ?? []
                var artists = runs.compactMap { run -> String? in
                    let id = run.path("navigationEndpoint.browseEndpoint.browseId") as? String
                    return id?.hasPrefix("UC") == true ? run["text"] as? String : nil
                }
                if artists.isEmpty, let first = runs.first?["text"] as? String { artists = [first] }
                return CatalogSong(uri: "ytmusic:track:" + videoID, title: text("title"),
                    artists: artists, milliseconds: duration(text("lengthText")), playable: true)
            }
            for child in object.values {
                if let song = panel(child, videoID: videoID) { return song }
            }
        } else if let array = node as? [Any] {
            for child in array {
                if let song = panel(child, videoID: videoID) { return song }
            }
        }
        return nil
    }

    private static func duration(_ raw: String) -> Int64 {
        let parts = raw.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count) else { return 0 }
        var seconds: Int64 = 0
        for (index, part) in parts.enumerated() {
            guard let value = Int64(part), value >= 0, value < (index == 0 ? 10000 : 60) else { return 0 }
            seconds = seconds * 60 + value
        }
        return seconds * 1000
    }
}

extension Dictionary where Key == String, Value == Any {
    func path(_ path: String) -> Any? {
        var node: Any = self
        for key in path.split(separator: ".") {
            guard let next = (node as? Self)?[String(key)] else { return nil }
            node = next
        }
        return node
    }
}
