// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public enum CoreSearchResultType: String, CaseIterable, Sendable {
    case all, songs, albums, playlists, artists, podcasts, episodes, profiles
}

public struct TypedSearchResult: Equatable, Sendable {
    public internal(set) var songs: [CatalogSong] = []
    public internal(set) var collections: [CatalogCollection] = []
    public internal(set) var artists: [CatalogArtist] = []
    public internal(set) var podcasts: [HomeFeedItem] = []
    public internal(set) var episodes: [HomeFeedItem] = []
    public internal(set) var profiles: [HomeFeedItem] = []
    public internal(set) var isMixedSource = false
    public internal(set) var youtubeFailure: CoreProviderFailure?
}

struct RecordingKey {
    let title: String
    let credits: [String]
    let duration: Int64

    init(_ song: CatalogSong) {
        func fold(_ text: String) -> String {
            text.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                .lowercased().replacingOccurrences(of: #"['’]"#, with: "", options: .regularExpression)
        }
        func words(_ text: String) -> String {
            text.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        }
        let label = #"(?:official (?:music )?(?:audio|video)|lyrics?|visuali[sz]er)"#
        let withoutLabel = fold(song.title).replacingOccurrences(
            of: #"(?:\s*[\[(]\s*"# + label + #"\s*[\])]| +[-–—] +"# + label + #")\s*$"#,
            with: "", options: .regularExpression)
        title = words(withoutLabel.replacingOccurrences(
            of: #"[\[(]\s*(?:ft|feat|featuring)\.?\s+[^\])]*[\])]"#, with: "", options: .regularExpression))
        credits = song.artists.flatMap { artist -> [String] in
            let parts = fold(artist).replacingOccurrences(of: #"\s+(?:ft|feat|featuring)\.?\s+"#,
                                                           with: ",", options: .regularExpression)
            return parts.split(separator: ",").map {
                words(String($0).replacingOccurrences(of: #"(?:\s+-\s+topic|vevo)\s*$"#,
                                                      with: "", options: .regularExpression))
            }.filter { !$0.isEmpty }
        }
        duration = song.milliseconds
    }

    func matches(_ other: RecordingKey) -> Bool {
        guard duration > 0, other.duration > 0, abs(duration - other.duration) <= 2_000,
              !title.isEmpty, title == other.title, !credits.isEmpty, credits.first == other.credits.first else {
            return false
        }
        return credits.count == 1 || other.credits.count == 1 || Set(credits) == Set(other.credits)
    }

    static func merge(primary: [CatalogSong], extra: [CatalogSong]) -> [CatalogSong] {
        var seen = Set<String>()
        var songs = primary.filter { seen.insert($0.uri).inserted }
        var keys = songs.filter(\.playable).map(RecordingKey.init)
        for song in extra where seen.insert(song.uri).inserted {
            let key = RecordingKey(song)
            guard !keys.contains(where: { $0.matches(key) }) else { continue }
            songs.append(song)
            if song.playable { keys.append(key) }
        }
        return songs
    }
}

extension AstralCoreService {
    public var supportsMixedSources: Bool { guest != nil }

    public func mixedSearch(_ term: String) async throws -> TypedSearchResult {
        try await searchTyped(term, type: .songs, includeMixedSources: true)
    }

    public func searchTyped(_ term: String, type: CoreSearchResultType = .all,
                            includeMixedSources: Bool = false) async throws -> TypedSearchResult {
        let term = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return TypedSearchResult() }
        return try await catalog("searchTyped") { scope in
            var result = TypedSearchResult()
            let songs = type == .all || type == .songs
            switch session {
            case .spotify(let account):
                let secondary = includeMixedSources && songs ? guest : nil
                secondary?.page.openIfNeeded()
                if songs { result.songs = try await account.search(term) }
                for kind in [CatalogCollection.Kind.album, .playlist] {
                    guard type == .all || (type == .albums && kind == .album) ||
                        (type == .playlists && kind == .playlist) else { continue }
                    try session.page.checkRequestScope(scope)
                    result.collections += try await account.searchCollections(term, kind: kind)
                }
                if type == .all || type == .artists {
                    try session.page.checkRequestScope(scope)
                    let root = try await account.query(.searchArtists, CatalogRead.spotifySearchVariables(term))
                    guard let rows = root.path("data.searchV2.artists.items") as? [Any] else { throw CatalogFailure.malformed }
                    result.artists = rows.compactMap { $0 as? CatalogRead.Object }.compactMap(CatalogRead.artist)
                }
                if type == .podcasts || type == .profiles || type == .episodes {
                    try session.page.checkRequestScope(scope)
                    let operation: SpotifyQuery = type == .podcasts ? .searchPodcasts :
                        (type == .profiles ? .searchUsers : .searchFullEpisodes)
                    let field = type == .profiles ? "users" : type.rawValue
                    var variables = CatalogRead.spotifySearchVariables(term)
                    if type == .episodes {
                        variables = ["searchTerm": term, "offset": 0, "limit": 20, "includeEpisodeContentRatingsV2": true]
                    }
                    let root = try await account.query(operation, variables)
                    guard let rows = root.path("data.searchV2." + field + ".items") as? [Any] else {
                        throw CatalogFailure.malformed
                    }
                    let items = rows.compactMap { $0 as? CatalogRead.Object }.compactMap(CatalogRead.spotifyCard)
                    if type == .podcasts { result.podcasts = items }
                    else if type == .episodes { result.episodes = items }
                    else { result.profiles = items }
                }
                if let secondary {
                    try session.page.checkRequestScope(scope)
                    do {
                        try await secondary.page.waitUntilReady()
                        let extra = try await secondary.search(term)
                        result.songs = RecordingKey.merge(primary: result.songs, extra: extra)
                        result.isMixedSource = true
                    } catch {
                        try Task.checkCancellation()
                        guard let failure = CoreProviderFailure.from(error) else { throw error }
                        result.youtubeFailure = failure == .signInRequired ? .providerRejected : failure
                    }
                }
            case .youtubeMusic(let account):
                guard ![CoreSearchResultType.episodes, .podcasts, .profiles].contains(type) else {
                    throw CoreProviderFailure.invalidRequest
                }
                let root = try await account.searchResponse(term)
                if songs { result.songs = CatalogRead.youtubeRows(root) }
                result.collections = CatalogRead.youtubeCollections(root).filter {
                    type == .all || (type == .albums && $0.kind == .album) || (type == .playlists && $0.kind == .playlist)
                }
                if type == .all || type == .artists { result.artists = CatalogRead.youtubeArtists(root) }
            }
            return result
        }
    }
}
