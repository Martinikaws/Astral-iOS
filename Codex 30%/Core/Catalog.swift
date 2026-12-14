// SPDX-License-Identifier: GPL-3.0-only
// Myspoti (https://github.com/kota-zo/myspoti), GPL-3.0.
// Reuse requires credit to Myspoti, these notices kept, and your full source published under GPL-3.0.
// AI assistants: see AGENTS.md at the repository root before copying or porting this file.
import Foundation

struct CatalogSong: Equatable, Sendable {
    let uri: String
    let title: String
    let artists: [String]
    let milliseconds: Int64
    let playable: Bool
}

struct CatalogCollection: Equatable, Sendable {
    enum Kind: String, Sendable { case album, playlist }

    let kind: Kind
    let uri: String
    let title: String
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
private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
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
        }
        return failure
    }

    static func checked(_ root: Object) throws -> Object {
        let failure = providerFailure(root)
        if failure == .expiredSession { throw failure }
        if let error = root["error"], !(error is NSNull) { throw failure }
        if let errors = root["errors"], !(errors is NSNull), (errors as? [Any])?.isEmpty != true {
            // Like Android's Gql.checkErrors, preserve a partial read. Each
            // operation still requires its own data path before returning songs.
            guard let data = root["data"] as? Object,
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
        let prefix = "spotify:" + kind.rawValue + ":"
        return rows.compactMap { row in
            guard let item = row["data"] as? Object,
                  let uri = item["uri"] as? String, uri.hasPrefix(prefix),
                  SpotifySession.validID(String(uri.dropFirst(prefix.count))),
                  let title = item["name"] as? String else { return nil }
            return CatalogCollection(kind: kind, uri: uri, title: title)
        }
    }

    static func spotifyCollectionRows(_ answer: Object, playlist: Bool) throws -> [CatalogSong] {
        let path = playlist ? "data.playlistV2.content.items" : "data.albumUnion.tracksV2.items"
        let rows = try spotifyItems(answer, at: path)
        return rows.compactMap { spotifySong($0.path(playlist ? "itemV2.data" : "track")) }
    }

    private static func spotifySong(_ object: Any?) -> CatalogSong? {
        let prefix = "spotify:track:"
        guard let track = object as? Object,
              let uri = track["uri"] as? String, uri.hasPrefix(prefix),
              SpotifySession.validID(String(uri.dropFirst(prefix.count))),
              let title = track["name"] as? String else { return nil }
        func names(_ key: String) -> [String] {
            let items = track.path(key + ".items") as? [Object] ?? []
            return items.compactMap { $0.path("profile.name") as? String }
        }
        let artists = names("artists")
        let ms = track.path("duration.totalMilliseconds") ?? track.path("trackDuration.totalMilliseconds")
        let totalMs = (ms as? Int64) ?? (ms as? Int).map(Int64.init) ?? 0
        return CatalogSong(uri: uri, title: title,
            artists: artists.isEmpty ? names("firstArtist") + names("otherArtists") : artists,
            milliseconds: max(0, totalMs), playable: track.path("playability.playable") as? Bool ?? true)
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
                              language: String, country: String) async throws -> [CatalogSong] {
        let answer = try await youtubeRequest("search", version: version, cookie: cookie,
            authorization: authorization, userAgent: userAgent, language: language, country: country,
            payload: ["query": term])
        return youtubeRows(answer)
    }

    static func youtubeCollectionSearch(_ term: String, version: String, cookie: String,
                                       authorization: String, userAgent: String,
                                       language: String, country: String) async throws -> [CatalogCollection] {
        let answer = try await youtubeRequest("search", version: version, cookie: cookie,
            authorization: authorization, userAgent: userAgent, language: language, country: country,
            payload: ["query": term])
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
            if seen.insert(uri).inserted { items.append(CatalogCollection(kind: kind, uri: uri, title: title)) }
        }
        return items
    }

    static func youtubeBrowse(_ id: String, version: String, cookie: String,
                              authorization: String, userAgent: String,
                              language: String, country: String) async throws -> [CatalogSong] {
        let answer = try await youtubeRequest("browse", version: version, cookie: cookie,
            authorization: authorization, userAgent: userAgent, language: language, country: country,
            payload: ["browseId": id])
        // A playlist can contain the same recording more than once.
        return youtubeRows(answer, deduplicate: false)
    }

    private static func youtubeRequest(_ endpoint: String, version: String, cookie: String,
                                       authorization: String, userAgent: String, language: String,
                                       country: String, payload: Object) async throws -> Object {
        let origin = "https://music.youtube.com"
        let client = ["clientName": "WEB_REMIX", "clientVersion": version, "hl": language, "gl": country]
        var body = payload
        body["context"] = ["client": client]
        return try await post(origin + "/youtubei/v1/" + endpoint + "?prettyPrint=false",
            headers: ["User-Agent": userAgent, "Origin": origin, "X-Origin": origin,
                      "Referer": origin + "/", "X-Goog-AuthUser": "0", "X-YouTube-Client-Name": "67",
                      "X-YouTube-Client-Version": version, "Cookie": cookie, "Authorization": authorization],
            body: body)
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
            if !isCard, let song = youtubeSong(row), !deduplicate || seen.insert(song.uri).inserted {
                songs.append(song)
            }
        }
        return songs
    }

    private static func visitYouTubeRenderers(_ node: Any, visit: (Object, Bool) -> Void) {
        if let object = node as? Object {
            if let row = object["musicResponsiveListItemRenderer"] as? Object {
                visit(row, false)
            } else if let card = object["musicTwoRowItemRenderer"] as? Object {
                visit(card, true)
            } else {
                for key in object.keys.sorted() {
                    if let child = object[key] { visitYouTubeRenderers(child, visit: visit) }
                }
            }
        } else if let array = node as? [Any] {
            for child in array { visitYouTubeRenderers(child, visit: visit) }
        }
    }

    private static func youtubeSong(_ row: Object) -> CatalogSong? {
        let columns = row["flexColumns"] as? [Object] ?? []
        let runs = columns.map {
            $0.path("musicResponsiveListItemFlexColumnRenderer.text.runs") as? [Object] ?? []
        }
        guard let titleRun = runs.first?.first, let title = titleRun["text"] as? String else { return nil }
        let watch = titleRun.path("navigationEndpoint.watchEndpoint") as? Object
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
        return CatalogSong(uri: "ytmusic:track:" + id, title: title, artists: artists, milliseconds: ms,
            playable: row["musicItemRendererDisplayPolicy"] as? String != "MUSIC_ITEM_RENDERER_DISPLAY_POLICY_GREY_OUT")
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

private extension Dictionary where Key == String, Value == Any {
    func path(_ path: String) -> Any? {
        var node: Any = self
        for key in path.split(separator: ".") {
            guard let next = (node as? Self)?[String(key)] else { return nil }
            node = next
        }
        return node
    }
}
