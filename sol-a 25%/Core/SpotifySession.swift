// SPDX-License-Identifier: GPL-3.0-only
// Search operation and bundled hash sourced from Astral api-spotify (GPL-3.0).
import Foundation

struct SpotifySession {
    struct Credentials: Sendable {
        let accessToken: String
        let clientToken: String
        let appVersion: String
    }

    // Android api-spotify/src/main/resources/spotify/gql-ops.json:648. Accept the active hash
    // from the caller when it has a newer operation map.
    static let bundledSearchHash = "b02683192a98dde7966b5e6655a79eeb62713eab703eda9902c932818dd52751"

    private let searchHash: String
    private let credentials: (_ forceRefresh: Bool) async throws -> Credentials

    init(searchHash: String = bundledSearchHash,
         credentials: @escaping (_ forceRefresh: Bool) async throws -> Credentials) {
        self.searchHash = searchHash
        self.credentials = credentials
    }

    func search(_ term: String) async throws -> [CatalogSong] {
        let query = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        try Task.checkCancellation()
        do {
            let current = try await credentials(false)
            return try await search(query, with: current)
        } catch CatalogFailure.expiredSession {
            try Task.checkCancellation()
            do {
                let refreshed = try await credentials(true)
                return try await search(query, with: refreshed)
            } catch CatalogFailure.expiredSession {
                throw CatalogFailure.signedOut
            }
        }
    }

    private func search(_ query: String, with session: Credentials) async throws -> [CatalogSong] {
        try Task.checkCancellation()
        guard !session.accessToken.isEmpty, !session.clientToken.isEmpty else {
            throw CatalogFailure.expiredSession
        }
        return try await CatalogRead.spotifySearch(query, access: session.accessToken,
            clientToken: session.clientToken, appVersion: session.appVersion, searchHash: searchHash)
    }

    static func webTrackURL(for song: CatalogSong) throws -> URL {
        let kind = song.isPodcastEpisode ? "episode" : "track"
        let prefix = "spotify:\(kind):"
        guard song.playable, song.uri.hasPrefix(prefix) else { throw CatalogFailure.malformed }
        let id = String(song.uri.dropFirst(prefix.count))
        guard validID(id), let url = URL(string: "https://open.spotify.com/\(kind)/" + id) else {
            throw CatalogFailure.malformed
        }
        return url
    }

    static func validID(_ id: String) -> Bool {
        id.utf8.count == 22 && id.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0)
        }
    }
}
