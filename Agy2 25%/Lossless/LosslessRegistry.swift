// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: base/app/.../lossless/LosslessRegistry.kt & LosslessSource.kt.
// Uses Apple CryptoKit (`SHA256`, `AES.GCM`) verified in Apple documentation.

import CryptoKit
import Foundation

/// Errors thrown while decoding or decrypting the community lossless endpoint registry.
public enum LosslessRegistryError: Error, Equatable, Sendable {
    case invalidBase64
    case decryptionFailed
    case invalidJSON
}

/// Decoded snapshot of community lossless backend endpoints.
public struct LosslessRegistrySnapshot: Equatable, Sendable {
    public let tidalStreamEndpoints: [String]
    public let amazonEndpoints: [String]

    public init(tidalStreamEndpoints: [String], amazonEndpoints: [String]) {
        self.tidalStreamEndpoints = tidalStreamEndpoints
        self.amazonEndpoints = amazonEndpoints
    }
}

/// Fetches, decrypts, and caches the rotating community lossless backend registry
/// (mirrors Android `LosslessRegistry.kt`), falling back to known-good defaults on failure.
public actor LosslessRegistry {
    public static let communityAPIKey = "ak_8e3f1a7c2b5d9e4f0a6c3b8d1e5f2a9c7b4d0e6f"
    public static let defaultGistURL =
        "https://gist.githubusercontent.com/BartolomeoRusso9/ef9fdbbc894818aea89d25a8d99f8c77/raw"

    public static let defaultTidalEndpoints = ["https://tidal.anandserver.cfd"]
    public static let defaultAmazonEndpoints = ["https://amazon.anandserver.cfd"]

    private static let seedParts = ["spotif", "lac:co", "mmunity:url:v1"]
    private static let aad = Data("spotiflac|community|url|v1".utf8)

    private let httpClient: any LosslessHTTPClient
    private let gistURL: String
    private let cacheTTLMs: Int64
    private let failureRetryMs: Int64
    private let nowMs: @Sendable () -> Int64

    private var cachedSnapshot: LosslessRegistrySnapshot?
    private var cachedAtMs: Int64 = 0
    private var failedAtMs: Int64 = 0

    public init(
        httpClient: any LosslessHTTPClient = URLSessionLosslessHTTPClient(),
        gistURL: String = LosslessRegistry.defaultGistURL,
        cacheTTLMs: Int64 = 30 * 60 * 1_000,
        failureRetryMs: Int64 = 5 * 60 * 1_000,
        nowMs: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1_000) }
    ) {
        self.httpClient = httpClient
        self.gistURL = gistURL
        self.cacheTTLMs = cacheTTLMs
        self.failureRetryMs = failureRetryMs
        self.nowMs = nowMs
    }

    /// Current Tidal community endpoints, freshest first, with default fallback appended.
    public func tidalEndpoints() async -> [String] {
        let snap = await currentSnapshot()
        return Self.deduplicatedTrimmed((snap?.tidalStreamEndpoints ?? []) + Self.defaultTidalEndpoints)
    }

    /// Current Amazon community endpoints, freshest first, with default fallback appended.
    public func amazonEndpoints() async -> [String] {
        let snap = await currentSnapshot()
        return Self.deduplicatedTrimmed((snap?.amazonEndpoints ?? []) + Self.defaultAmazonEndpoints)
    }

    public func invalidateCache() {
        cachedSnapshot = nil
        cachedAtMs = 0
        failedAtMs = 0
    }

    // MARK: - CryptoKit AES-256-GCM Registry Codec (matches Android LosslessRegistry.decrypt)

    /// Decrypts a URL-safe Base64 AES-256-GCM registry blob (`12-byte nonce || ciphertext || 16-byte tag`).
    public static func decryptRegistryBlob(_ base64Input: String) throws -> Data {
        var normalized = base64Input
            .filter { !$0.isWhitespace }
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while normalized.count % 4 != 0 {
            normalized.append("=")
        }
        guard let raw = Data(base64Encoded: normalized), raw.count > 28 else {
            throw LosslessRegistryError.invalidBase64
        }
        let key = derivedRegistryKey()
        do {
            let box = try AES.GCM.SealedBox(combined: raw)
            return try AES.GCM.open(box, using: key, authenticating: aad)
        } catch {
            throw LosslessRegistryError.decryptionFailed
        }
    }

    /// Encrypts plaintext JSON into the registry's URL-safe Base64 AES-256-GCM format (used in tests).
    public static func encryptRegistryBlob(_ plaintext: Data) throws -> String {
        let key = derivedRegistryKey()
        let box = try AES.GCM.seal(plaintext, using: key, authenticating: aad)
        guard let combined = box.combined else {
            throw LosslessRegistryError.decryptionFailed
        }
        return combined.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Parses the decrypted JSON blob into a `LosslessRegistrySnapshot`.
    public static func parseRegistryJSON(_ data: Data) throws -> LosslessRegistrySnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw LosslessRegistryError.invalidJSON
        }
        let tidalList: [String]
        if let tidal = root["tidal"] as? [String: Any],
           let stream = tidal["stream"] as? [String] {
            tidalList = stream.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        } else {
            tidalList = []
        }

        var amazonList: [String] = []
        if let amazon = root["amazon"] as? [String: Any],
           let antra = amazon["antra"] as? String,
           !antra.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            amazonList.append(antra)
        }
        return LosslessRegistrySnapshot(
            tidalStreamEndpoints: deduplicatedTrimmed(tidalList),
            amazonEndpoints: deduplicatedTrimmed(amazonList)
        )
    }

    // MARK: - Private Helpers

    private static func derivedRegistryKey() -> SymmetricKey {
        let seed = Data(seedParts.joined().utf8)
        let digest = SHA256.hash(data: seed)
        return SymmetricKey(data: digest)
    }

    private func currentSnapshot() async -> LosslessRegistrySnapshot? {
        let now = nowMs()
        if let cachedSnapshot, now - cachedAtMs < cacheTTLMs {
            return cachedSnapshot
        }
        if failedAtMs > 0 && now - failedAtMs < failureRetryMs {
            return cachedSnapshot
        }
        guard let url = URL(string: "\(gistURL)?t=\(now)") else {
            failedAtMs = now
            return cachedSnapshot
        }
        do {
            let response = try await httpClient.get(url: url, headers: ["User-Agent": "SpotiFLAC-Agent"])
            guard (200...299).contains(response.statusCode),
                  let text = String(data: response.body, encoding: .utf8) else {
                failedAtMs = now
                return cachedSnapshot
            }
            let decrypted = try Self.decryptRegistryBlob(text)
            let snapshot = try Self.parseRegistryJSON(decrypted)
            cachedSnapshot = snapshot
            cachedAtMs = now
            return snapshot
        } catch {
            failedAtMs = now
            return cachedSnapshot
        }
    }

    private static func deduplicatedTrimmed(_ urls: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for raw in urls {
            var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            while trimmed.hasSuffix("/") {
                trimmed.removeLast()
            }
            guard !trimmed.isEmpty else { continue }
            if seen.insert(trimmed).inserted {
                result.append(trimmed)
            }
        }
        return result
    }
}

// MARK: - Community Lossless Resolver

/// Resolves a track to a community lossless FLAC stream (Tidal community backends first,
/// then Amazon self-resolve by Spotify ID) with FLAC STREAMINFO preview rejection.
public actor LosslessSourceResolver {
    private let registry: LosslessRegistry
    private let httpClient: any LosslessHTTPClient

    public init(
        registry: LosslessRegistry? = nil,
        httpClient: any LosslessHTTPClient = URLSessionLosslessHTTPClient()
    ) {
        self.httpClient = httpClient
        self.registry = registry ?? LosslessRegistry(httpClient: httpClient)
    }

    public func resolveCommunity(
        spotifyId: String,
        info: LosslessTrackInfo,
        preferHiRes: Bool = false
    ) async -> LosslessResolveResult {
        if let hit = await searchTidal(info: info),
           let result = await resolveTidalDirect(hit: hit, info: info, preferHiRes: preferHiRes) {
            return result
        }
        if let result = await resolveAmazon(spotifyId: spotifyId) {
            return result
        }
        return .notFound
    }

    private func searchTidal(info: LosslessTrackInfo) async -> LosslessTidalHit? {
        guard !info.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let query = "\(info.title) \(info.artist)"
        let endpoints = await registry.tidalEndpoints()
        for endpoint in endpoints {
            guard var components = URLComponents(string: "\(endpoint)/search/") else { continue }
            components.queryItems = [URLQueryItem(name: "s", value: query)]
            guard let url = components.url else { continue }
            do {
                let response = try await httpClient.get(url: url, headers: ["X-API-Key": LosslessRegistry.communityAPIKey])
                guard (200...299).contains(response.statusCode),
                      let root = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any],
                      let dataObj = root["data"] as? [String: Any],
                      let items = dataObj["items"] as? [[String: Any]] else {
                    continue
                }
                let hits: [LosslessTidalHit] = items.map { item in
                    let id = (item["id"] as? String) ?? (item["id"] as? NSNumber)?.stringValue ?? ""
                    let title = (item["title"] as? String) ?? ""
                    let artist = (item["artist"] as? [String: Any])?["name"] as? String ?? ""
                    let duration = (item["duration"] as? NSNumber)?.intValue ?? 0
                    let isrc = (item["isrc"] as? String) ?? ""
                    return LosslessTidalHit(id: id, title: title, artist: artist, durationSec: duration, isrc: isrc)
                }
                if let match = LosslessMatcher.pickTidalHit(from: hits, info: info) {
                    return match
                }
            } catch {
                continue
            }
        }
        return nil
    }

    private func resolveTidalDirect(
        hit: LosslessTidalHit,
        info: LosslessTrackInfo,
        preferHiRes: Bool
    ) async -> LosslessResolveResult? {
        let qualities = preferHiRes ? ["HI_RES", "LOSSLESS"] : ["LOSSLESS"]
        let endpoints = await registry.tidalEndpoints()
        for endpoint in endpoints {
            for quality in qualities {
                guard var components = URLComponents(string: "\(endpoint)/track/") else { continue }
                components.queryItems = [
                    URLQueryItem(name: "id", value: hit.id),
                    URLQueryItem(name: "quality", value: quality),
                ]
                guard let url = components.url else { continue }
                do {
                    let response = try await httpClient.get(url: url, headers: ["X-API-Key": LosslessRegistry.communityAPIKey])
                    guard (200...299).contains(response.statusCode),
                          let file = TidalManifestParser.parseTidalTrack(data: response.body, endpoint: endpoint) else {
                        continue
                    }
                    if file.url.isEmpty {
                        return .success(file: file, isrcMatched: LosslessMatcher.isrcMatches(hit.isrc, expectedISRC: info.isrc))
                    }
                    if await isFullTrackURL(file.url, expectedSec: info.durationSec) {
                        return .success(file: file, isrcMatched: LosslessMatcher.isrcMatches(hit.isrc, expectedISRC: info.isrc))
                    }
                } catch {
                    continue
                }
            }
        }
        return nil
    }

    private func resolveAmazon(spotifyId: String) async -> LosslessResolveResult? {
        let cleanId = spotifyId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else { return nil }
        let endpoints = await registry.amazonEndpoints()
        for endpoint in endpoints {
            guard let url = URL(string: "\(endpoint)/api/resolve/spotify/\(cleanId)") else { continue }
            do {
                let response = try await httpClient.get(url: url, headers: ["X-API-Key": LosslessRegistry.communityAPIKey])
                guard (200...299).contains(response.statusCode),
                      let json = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any] else {
                    continue
                }
                let dataObj = (json["data"] as? [String: Any]) ?? json
                if dataObj["decryption_key"] != nil || json["decryption_key"] != nil {
                    continue
                }
                let candidate = ["url", "stream_url", "download_url", "streamUrl"]
                    .compactMap { dataObj[$0] as? String }
                    .first { $0.hasPrefix("http") && $0.range(of: "flac", options: .caseInsensitive) != nil }
                if let candidate {
                    return .success(
                        file: LosslessFile(url: candidate, provider: "Amazon", bitDepth: 16),
                        isrcMatched: false
                    )
                }
            } catch {
                continue
            }
        }
        return nil
    }

    private func isFullTrackURL(_ urlString: String, expectedSec: Int) async -> Bool {
        guard expectedSec > 0, let url = URL(string: urlString) else { return true }
        do {
            let response = try await httpClient.get(url: url, headers: ["Range": "bytes=0-41"])
            guard (200...299).contains(response.statusCode) else { return true }
            let actual = FlacHeaderInspector.durationSeconds(from: response.body)
            return FlacHeaderInspector.isFullTrack(actualSeconds: actual, expectedSeconds: expectedSec)
        } catch {
            return true
        }
    }
}
