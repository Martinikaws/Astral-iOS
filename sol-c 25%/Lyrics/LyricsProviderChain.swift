// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: base/catalog/LrcLib.kt, base/catalog/ProviderChain.kt,
// and base/catalog/OpenLyrics.kt.
// Pure Swift (Foundation only, no UIKit/SwiftUI).

import Foundation

// MARK: - Query & Transport Contracts

/// Metadata needed by lyrics providers to look up a track.
public struct LyricsTrackQuery: Equatable, Sendable {
    public let trackId: String?
    public let title: String
    public let artist: String
    public let album: String?
    public let durationMs: Int64

    public init(
        trackId: String? = nil,
        title: String,
        artist: String,
        album: String? = nil,
        durationMs: Int64 = 0
    ) {
        self.trackId = trackId
        self.title = title
        self.artist = artist
        self.album = album
        self.durationMs = durationMs
    }
}

/// Raw HTTP response returned by `LyricsHTTPClient`.
public struct LyricsHTTPResponse: Equatable, Sendable {
    public let statusCode: Int
    public let body: Data

    public init(statusCode: Int, body: Data) {
        self.statusCode = statusCode
        self.body = body
    }
}

/// Injectable HTTP transport so lyrics providers can be unit-tested offline without live network calls.
public protocol LyricsHTTPClient: Sendable {
    func get(url: URL, headers: [String: String]) async throws -> LyricsHTTPResponse
}

/// Errors thrown by lyrics providers when an upstream service is unreachable or returns an error.
public enum LyricsProviderError: Error, Equatable, Sendable {
    case invalidURL(String)
    case providerDown(id: String, reason: String)
    case invalidResponse(id: String, reason: String)
}

/// Default `URLSession`-backed HTTP client for lyrics providers.
public final class URLSessionLyricsHTTPClient: LyricsHTTPClient, @unchecked Sendable {
    private let session: URLSession
    private let userAgent: String
    private let timeoutSeconds: TimeInterval

    public init(
        session: URLSession = .shared,
        userAgent: String = "Astral (https://github.com/)",
        timeoutSeconds: TimeInterval = 8.0
    ) {
        self.session = session
        self.userAgent = userAgent
        self.timeoutSeconds = timeoutSeconds
    }

    public func get(url: URL, headers: [String: String] = [:]) async throws -> LyricsHTTPResponse {
        var request = URLRequest(url: url, timeoutInterval: timeoutSeconds)
        request.httpMethod = "GET"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json, text/plain;q=0.9, */*;q=0.8", forHTTPHeaderField: "Accept")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw LyricsProviderError.invalidResponse(id: "http", reason: "Non-HTTP response")
        }
        return LyricsHTTPResponse(statusCode: http.statusCode, body: data)
    }
}

// MARK: - Provider Protocol

/// One lyrics source participating in `LyricsProviderChain`.
public protocol LyricsProvider: Sendable {
    var id: String { get }
    var displayName: String { get }
    var supportsWordSync: Bool { get }

    /// Returns `false` when this provider cannot handle `query` at all (e.g., Spotify-ID-only
    /// providers receiving a YouTube Music URI), so skipped providers are not counted as clean misses.
    func supports(query: LyricsTrackQuery) -> Bool

    /// Fetches lyrics for `query`, returning `nil` when the provider answered cleanly with no match.
    /// Throws when the provider failed (network error, 5xx, rate limit) so the chain can track health.
    func fetchLyrics(for query: LyricsTrackQuery) async throws -> LyricsTimeline?
}

public extension LyricsProvider {
    func supports(query: LyricsTrackQuery) -> Bool { true }
}

// MARK: - LRCLIB Provider (ported from base/catalog/LrcLib.kt)

/// LRCLIB (`https://lrclib.net`), a free and open lyrics database requiring no API key.
/// Tries `/api/get` with exact metadata + duration first; on 404 falls back to `/api/search`
/// filtering candidates within `±3_000ms` of `durationMs` and preferring synced lyrics.
public struct LrcLibLyricsProvider: LyricsProvider {
    public static let defaultBaseURL = "https://lrclib.net"
    public static let maxDurationDeltaMs: Int64 = 3_000

    public let id = "lrclib"
    public let displayName = "LRCLIB"
    public let supportsWordSync = false

    private let httpClient: any LyricsHTTPClient
    private let baseURL: String

    private struct Record: Decodable {
        let trackName: String?
        let artistName: String?
        let albumName: String?
        let syncedLyrics: String?
        let plainLyrics: String?
        let instrumental: Bool?
        let duration: Double?
    }

    public init(
        httpClient: any LyricsHTTPClient = URLSessionLyricsHTTPClient(),
        baseURL: String = LrcLibLyricsProvider.defaultBaseURL
    ) {
        self.httpClient = httpClient
        self.baseURL = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
    }

    public func fetchLyrics(for query: LyricsTrackQuery) async throws -> LyricsTimeline? {
        let title = query.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = query.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !artist.isEmpty else { return nil }

        // 1. Exact lookup via /api/get
        let exactURL = try buildURL(
            path: "/api/get",
            items: exactQueryItems(title: title, artist: artist, album: query.album, durationMs: query.durationMs)
        )
        let exactResponse = try await httpClient.get(url: exactURL, headers: [:])
        if exactResponse.statusCode == 200 {
            let record = try decodeRecord(from: exactResponse.body)
            if Self.matches(record: record, query: query),
               let result = timeline(from: record, songDurationMs: query.durationMs) {
                return result
            }
        } else if exactResponse.statusCode != 404 {
            throw LyricsProviderError.providerDown(id: id, reason: "HTTP \(exactResponse.statusCode)")
        }

        // 2. Fallback search via /api/search
        let searchURL = try buildURL(
            path: "/api/search",
            items: [
                URLQueryItem(name: "track_name", value: title),
                URLQueryItem(name: "artist_name", value: artist),
            ]
        )
        let searchResponse = try await httpClient.get(url: searchURL, headers: [:])
        if searchResponse.statusCode == 404 {
            return nil
        }
        guard searchResponse.statusCode == 200 else {
            throw LyricsProviderError.providerDown(id: id, reason: "HTTP \(searchResponse.statusCode)")
        }

        let candidates = try decodeRecords(from: searchResponse.body)
        let matching = candidates.filter { Self.matches(record: $0, query: query) }
        let ordered = matching.sorted { lhs, rhs in
            let lhsSynced = !(lhs.syncedLyrics?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            let rhsSynced = !(rhs.syncedLyrics?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            if lhsSynced != rhsSynced { return lhsSynced }
            if query.durationMs > 0 {
                let lhsDelta = Self.durationDeltaMs(for: lhs, targetMs: query.durationMs) ?? Int64.max
                let rhsDelta = Self.durationDeltaMs(for: rhs, targetMs: query.durationMs) ?? Int64.max
                if lhsDelta != rhsDelta { return lhsDelta < rhsDelta }
            }
            return false
        }
        guard let best = ordered.first else { return nil }
        return timeline(from: best, songDurationMs: query.durationMs)
    }

    private static func durationDeltaMs(for record: Record, targetMs: Int64) -> Int64? {
        guard let sec = record.duration,
              let candidateMs = LyricsTimeMath.safeMs(fromSeconds: sec) else {
            return nil
        }
        return abs(candidateMs - targetMs)
    }

    private static func matches(record: Record, query: LyricsTrackQuery) -> Bool {
        let candTitle = record.trackName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let candArtist = record.artistName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let candAlbum = record.albumName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        // Reject different versions (live, remix, acoustic, sped up, etc.) when metadata is present.
        let theirs = [candTitle, candAlbum].filter { !$0.isEmpty }.joined(separator: " ")
        let ours = [query.title, query.album ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        if !theirs.isEmpty && LyricsVersions.otherVersion(theirs: theirs, ours: ours) {
            return false
        }

        // Validate returned song/artist identity whenever the record includes them.
        if !candTitle.isEmpty || !candArtist.isEmpty {
            let effectiveTitle = candTitle.isEmpty ? query.title : candTitle
            let effectiveArtist = candArtist.isEmpty ? query.artist : candArtist
            let candDurationMs = record.duration.flatMap(LyricsTimeMath.safeMs(fromSeconds:)) ?? 0
            if !LyricsMatch.sameSong(
                candidateTitle: effectiveTitle,
                candidateArtist: effectiveArtist,
                candidateDurationMs: candDurationMs,
                title: query.title,
                artist: query.artist,
                durationMs: query.durationMs
            ) {
                return false
            }
        }

        if query.durationMs > 0 {
            guard let delta = durationDeltaMs(for: record, targetMs: query.durationMs),
                  delta <= Self.maxDurationDeltaMs else {
                return false
            }
        }
        return true
    }

    private func exactQueryItems(
        title: String,
        artist: String,
        album: String?,
        durationMs: Int64
    ) -> [URLQueryItem] {
        var items = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "duration", value: String(max(0, durationMs / 1000))),
        ]
        if let album, !album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "album_name", value: album))
        }
        return items
    }

    private func buildURL(path: String, items: [URLQueryItem]) throws -> URL {
        guard var components = URLComponents(string: baseURL + path) else {
            throw LyricsProviderError.invalidURL(baseURL + path)
        }
        components.queryItems = items
        guard let url = components.url else {
            throw LyricsProviderError.invalidURL(baseURL + path)
        }
        return url
    }

    private func decodeRecord(from data: Data) throws -> Record {
        do {
            return try JSONDecoder().decode(Record.self, from: data)
        } catch {
            throw LyricsProviderError.invalidResponse(id: id, reason: "Malformed LRCLIB object JSON")
        }
    }

    private func decodeRecords(from data: Data) throws -> [Record] {
        do {
            return try JSONDecoder().decode([Record].self, from: data)
        } catch {
            throw LyricsProviderError.invalidResponse(id: id, reason: "Malformed LRCLIB array JSON")
        }
    }

    private func timeline(from record: Record, songDurationMs: Int64) -> LyricsTimeline? {
        if let synced = record.syncedLyrics,
           !synced.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let parsed = LyricsParser.parseLRC(synced, provider: displayName, songDurationMs: songDurationMs)
            if !parsed.isEmpty {
                return parsed
            }
        }
        if let plain = record.plainLyrics,
           !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let parsed = LyricsParser.parsePlain(plain, provider: displayName)
            if !parsed.isEmpty {
                return parsed
            }
        }
        if record.instrumental == true {
            return LyricsTimeline(lines: [], syncType: .static, provider: displayName, instrumental: true)
        }
        return nil
    }
}

// MARK: - Provider Chain Skeleton (ported from base/catalog/ProviderChain.kt & OpenLyrics.kt)

/// Ordered lyrics provider chain with per-provider failure circuit-breaking (`failuresToRest` / `restMs`)
/// and preference for word-synced > line-synced > plain results.
public actor LyricsProviderChain {
    private struct HealthState {
        var failures: Int = 0
        var restUntilMs: Int64 = 0
    }

    private let providers: [any LyricsProvider]
    private let failuresToRest: Int
    private let restMs: Int64
    private let nowMs: @Sendable () -> Int64
    private let isProviderEnabled: @Sendable (String) -> Bool
    private var health: [String: HealthState] = [:]

    /// Default chain starting with LRCLIB; additional providers (AMLL TTML, LyricsPlus, NetEase,
    /// Spotify color-lyrics) plug into this same ordered list in later rounds.
    public static func defaultChain(
        httpClient: any LyricsHTTPClient = URLSessionLyricsHTTPClient()
    ) -> LyricsProviderChain {
        LyricsProviderChain(providers: [
            LrcLibLyricsProvider(httpClient: httpClient),
        ])
    }

    public init(
        providers: [any LyricsProvider],
        failuresToRest: Int = 3,
        restMs: Int64 = 60_000,
        nowMs: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) },
        isProviderEnabled: @escaping @Sendable (String) -> Bool = { _ in true }
    ) {
        self.providers = providers
        self.failuresToRest = max(1, failuresToRest)
        self.restMs = max(0, restMs)
        self.nowMs = nowMs
        self.isProviderEnabled = isProviderEnabled
    }

    /// Provider IDs in chain priority order.
    public nonisolated var providerIDs: [String] {
        providers.map(\.id)
    }

    /// Whether `providerId` is currently resting after repeated failures.
    public func isResting(providerId: String) -> Bool {
        let now = nowMs()
        return (health[providerId]?.restUntilMs ?? 0) > now
    }

    /// Resets failure counts and rest timers for all providers.
    public func resetHealth() {
        health.removeAll()
    }

    /// Resolves the best lyrics across available providers in order.
    /// - When `preferWordSync` is `true`, returns immediately on the first word-synced result;
    ///   otherwise keeps the best line-synced or plain fallback and continues querying word-capable providers.
    /// - Only throws if every attempted provider failed with an error.
    public func fetchLyrics(
        for query: LyricsTrackQuery,
        preferWordSync: Bool = true
    ) async throws -> LyricsTimeline? {
        let candidates = availableProviders().filter { isProviderEnabled($0.id) && $0.supports(query: query) }
        guard !candidates.isEmpty else { return nil }

        var bestLineSynced: LyricsTimeline?
        var bestPlain: LyricsTimeline?
        var firstError: Error?
        var failureCount = 0

        for provider in candidates {
            try Task.checkCancellation()
            if preferWordSync, bestLineSynced != nil, !provider.supportsWordSync {
                continue
            }

            do {
                let result = try await provider.fetchLyrics(for: query)
                try Task.checkCancellation()
                recordSuccess(providerId: provider.id)

                guard let result else { continue }
                if result.isWordSynced {
                    return result
                }
                if result.isSynced {
                    if !preferWordSync {
                        return result
                    }
                    if bestLineSynced == nil {
                        bestLineSynced = result
                    }
                } else if bestPlain == nil {
                    bestPlain = result
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch let urlError as URLError where urlError.code == .cancelled {
                throw CancellationError()
            } catch {
                recordFailure(providerId: provider.id)
                failureCount += 1
                if firstError == nil {
                    firstError = error
                }
            }
        }

        if let best = bestLineSynced ?? bestPlain {
            return best
        }
        // Only return `nil` (definitive miss) when every attempted candidate completed without error.
        // If any provider failed transiently, propagate the error so callers do not cache `.notFound`.
        if failureCount > 0, let firstError {
            throw firstError
        }
        return nil
    }

    /// Queries a single provider directly by ID (manual "Try another source"), bypassing rest timers.
    public func fetchLyrics(
        from providerId: String,
        for query: LyricsTrackQuery
    ) async throws -> LyricsTimeline? {
        guard let provider = providers.first(where: { $0.id == providerId }) else {
            return nil
        }
        try Task.checkCancellation()
        do {
            let result = try await provider.fetchLyrics(for: query)
            try Task.checkCancellation()
            recordSuccess(providerId: provider.id)
            return result
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw CancellationError()
        } catch {
            recordFailure(providerId: provider.id)
            throw error
        }
    }

    // MARK: - Private helpers

    private func availableProviders() -> [any LyricsProvider] {
        let now = nowMs()
        let ready = providers.filter { (health[$0.id]?.restUntilMs ?? 0) <= now }
        return ready.isEmpty ? providers : ready
    }

    private func recordSuccess(providerId: String) {
        health[providerId] = HealthState(failures: 0, restUntilMs: 0)
    }

    private func recordFailure(providerId: String) {
        var state = health[providerId] ?? HealthState()
        state.failures += 1
        if state.failures >= failuresToRest {
            state.restUntilMs = nowMs() + restMs
        }
        health[providerId] = state
    }
}
