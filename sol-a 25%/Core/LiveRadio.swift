// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public struct CatalogRadioStation: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let country: String
    public let language: String
    public let tags: [String]
    public let codec: String
    public let bitrateKbps: Int
    public let isHLS: Bool
    public let artworkURL: URL?
    // Bookmarks resolve by UUID so expiring stream addresses never reach disk.
    let streamURL: URL?

    public var song: CatalogSong {
        CatalogSong(uri: "astral:radio:" + id, title: name, artists: country.isEmpty ? [] : [country],
                    milliseconds: 0, playable: true, albumTitle: "Live Radio", artworkURL: artworkURL)
    }

    var bookmark: Self {
        let artwork = artworkURL.flatMap { $0.query == nil && $0.fragment == nil ? $0 : nil }
        return Self(id: id, name: name, country: country, language: language, tags: tags, codec: codec,
                    bitrateKbps: bitrateKbps, isHLS: isHLS, artworkURL: artwork, streamURL: nil)
    }
}

public struct CatalogRadioResults: Equatable, Sendable {
    public let stations: [CatalogRadioStation]
    public let unplayable: Int
}

public struct CatalogRadioTag: Equatable, Identifiable, Sendable {
    public var id: String { name }
    public let name: String
    public let stationCount: Int
}

struct RadioBookmarks: Codable, Equatable {
    var favorites: [CatalogRadioStation] = []
    var recent: [CatalogRadioStation] = []

    mutating func record(_ station: CatalogRadioStation) {
        recent.removeAll { $0.id == station.id }
        recent.insert(station.bookmark, at: 0)
        recent = Array(recent.prefix(10))
    }

    mutating func favorite(_ enabled: Bool, station: CatalogRadioStation) {
        favorites.removeAll { $0.id == station.id }
        if enabled { favorites.insert(station.bookmark, at: 0) }
    }

    static func load(scope: String?) -> Self {
        guard let scope, let data = UserDefaults.standard.data(forKey: "astral.radio." + scope),
              let saved = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return saved
    }

    func save(scope: String?) {
        guard let scope, let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: "astral.radio." + scope)
    }
}

enum RadioDirectory {
    typealias Object = CatalogRead.Object

    static func results(_ rows: [Object], limit: Int) -> CatalogRadioResults {
        var seen = Set<String>()
        var rejected = 0
        var stations: [CatalogRadioStation] = []
        for row in rows {
            func string(_ key: String) -> String {
                (row[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let name = string("name")
            let resolved = string("url_resolved")
            let address = resolved.isEmpty ? string("url") : resolved
            guard let uuid = UUID(uuidString: string("stationuuid")), !name.isEmpty,
                  (row["lastcheckok"] as? NSNumber)?.boolValue != false,
                  let url = URL(string: address), MediaAddress.isHTTPS(url) else {
                rejected += 1
                continue
            }
            let id = uuid.uuidString.lowercased()
            guard seen.insert(id).inserted, stations.count < limit else { continue }
            let icon = URL(string: string("favicon")).flatMap { MediaAddress.isHTTPS($0) ? $0 : nil }
            let tags = string("tags").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            stations.append(CatalogRadioStation(id: id, name: name, country: string("country"),
                language: string("language"), tags: tags.filter { !$0.isEmpty }, codec: string("codec"),
                bitrateKbps: max(0, row["bitrate"] as? Int ?? 0),
                isHLS: (row["hls"] as? NSNumber)?.boolValue == true || url.pathExtension.lowercased() == "m3u8",
                artworkURL: icon, streamURL: url))
        }
        return CatalogRadioResults(stations: stations, unplayable: rejected)
    }

    static func search(query: String, tag: String, limit: Int) async throws -> CatalogRadioResults {
        let name = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let genre = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...100).contains(limit), name.utf8.count <= 256, genre.utf8.count <= 128 else {
            throw CoreProviderFailure.invalidRequest
        }
        if let uuid = UUID(uuidString: name) {
            let id = uuid.uuidString.lowercased()
            let rows = try await request("/json/stations/byuuid", params: ["uuids": id])
            return results(rows.filter { ($0["stationuuid"] as? String)?.lowercased() == id }, limit: 1)
        }
        var params = ["order": "votes", "reverse": "true", "hidebroken": "true", "limit": String(limit * 2)]
        if !name.isEmpty { params["name"] = name }
        if !genre.isEmpty { params["tag"] = genre }
        return results(try await request("/json/stations/search", params: params), limit: limit)
    }

    static func tags(limit: Int) async throws -> [CatalogRadioTag] {
        guard (1...100).contains(limit) else { throw CoreProviderFailure.invalidRequest }
        let rows = try await request("/json/tags", params: [
            "order": "stationcount", "reverse": "true", "limit": String(limit)
        ])
        var seen = Set<String>()
        return rows.compactMap { row in
            guard let name = row["name"] as? String, !name.isEmpty, seen.insert(name).inserted else { return nil }
            return CatalogRadioTag(name: name, stationCount: row["stationcount"] as? Int ?? 0)
        }
    }

    private static func request(_ path: String, params: [String: String]) async throws -> [Object] {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 10
        let client = URLSession(configuration: config)
        defer { client.finishTasksAndInvalidate() }
        var failure = CoreProviderFailure.invalidResponse
        for mirror in ["de1", "nl1", "at1"].shuffled() {
            try Task.checkCancellation()
            var parts = URLComponents()
            parts.scheme = "https"
            parts.host = mirror + ".api.radio-browser.info"
            parts.path = path
            parts.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
            guard let url = parts.url else { throw CoreProviderFailure.invalidRequest }
            var request = URLRequest(url: url)
            request.setValue("Astral-iOS/1.0 (Live Radio)", forHTTPHeaderField: "User-Agent")
            do {
                let (data, response) = try await client.data(for: request, delegate: NoRedirect())
                guard let http = response as? HTTPURLResponse else { throw CatalogFailure.malformed }
                guard http.statusCode == 200 else { throw CatalogFailure.http(http.statusCode) }
                guard let rows = try JSONSerialization.jsonObject(with: data) as? [Object] else { throw CatalogFailure.malformed }
                return rows
            } catch {
                guard let reason = CoreProviderFailure.from(error) else { throw CancellationError() }
                failure = reason
                if reason == .offline { break }
            }
        }
        throw failure
    }
}

extension AstralCoreService {
    public var favoriteRadioStations: [CatalogRadioStation] { radioBookmarks.favorites }
    public var recentRadioStations: [CatalogRadioStation] { radioBookmarks.recent }

    public func setRadioFavorite(_ enabled: Bool, station: CatalogRadioStation) throws {
        guard !endedProviderSession, UUID(uuidString: station.id) != nil else { throw CoreProviderFailure.invalidRequest }
        radioBookmarks.favorite(enabled, station: station)
        radioBookmarks.save(scope: accountScope)
    }

    public func radioStations(query: String = "", tag: String = "", limit: Int = 40) async throws -> CatalogRadioResults {
        guard !endedProviderSession else { throw CancellationError() }
        let scope = session.page.requestScope
        let results = try await RadioDirectory.search(query: query, tag: tag, limit: limit)
        try session.page.checkRequestScope(scope)
        return results
    }

    public func radioTags(limit: Int = 60) async throws -> [CatalogRadioTag] {
        guard !endedProviderSession else { throw CancellationError() }
        let scope = session.page.requestScope
        let tags = try await RadioDirectory.tags(limit: limit)
        try session.page.checkRequestScope(scope)
        return tags
    }

    public func playRadio(_ station: CatalogRadioStation) async throws {
        guard UUID(uuidString: station.id) != nil else { throw CoreProviderFailure.invalidRequest }
        let token = revision
        let route = routeRevision
        var selected = station
        if station.streamURL == nil {
            let result = try await radioStations(query: station.id)
            guard let match = result.stations.first else { throw PlaybackFailure.unavailable }
            selected = match
        }
        guard token == revision, route == routeRevision else { throw CancellationError() }
        guard let url = selected.streamURL, MediaAddress.isHTTPS(url) else { throw PlaybackFailure.unavailable }
        try await play(selected.song, authorizedURL: url)
        radioBookmarks.record(selected)
        radioBookmarks.save(scope: accountScope)
    }
}
