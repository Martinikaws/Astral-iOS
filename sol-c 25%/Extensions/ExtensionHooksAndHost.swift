// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: base/extensions/Hooks.kt and Host.kt.
// Pure Swift (Foundation only, iOS 15+ / iOS 16+ / macOS 12+ compatible).

import Foundation

// MARK: - Hook Input / Output Wire Models

public struct ExtensionTrackInfo: Codable, Equatable, Sendable {
    public let id: String
    public let uri: String
    public let title: String
    public let artist: String
    public let artists: [String]
    public let album: String
    public let durationMs: Int64
    public let isrc: String?
    public let cover: String?

    public init(
        id: String,
        uri: String,
        title: String,
        artist: String,
        artists: [String] = [],
        album: String = "",
        durationMs: Int64 = 0,
        isrc: String? = nil,
        cover: String? = nil
    ) {
        self.id = id
        self.uri = uri
        self.title = title
        self.artist = artist
        self.artists = artists.isEmpty ? [artist] : artists
        self.album = album
        self.durationMs = durationMs
        self.isrc = isrc
        self.cover = cover
    }

    public func toJSONString() throws -> String {
        let data = try JSONEncoder().encode(self)
        return String(decoding: data, as: UTF8.self)
    }
}

public struct ExtensionLyricsWord: Codable, Equatable, Sendable {
    public let startMs: Int64
    public let endMs: Int64?
    public let text: String

    public init(startMs: Int64, endMs: Int64? = nil, text: String) {
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
    }
}

public struct ExtensionLyricsLine: Codable, Equatable, Sendable {
    public let startMs: Int64
    public let endMs: Int64?
    public let text: String
    public let words: [ExtensionLyricsWord]?
    public let translation: String?
    public let romanization: String?
    public let voice: Int?
    public let background: String?

    public init(
        startMs: Int64,
        endMs: Int64? = nil,
        text: String,
        words: [ExtensionLyricsWord]? = nil,
        translation: String? = nil,
        romanization: String? = nil,
        voice: Int? = nil,
        background: String? = nil
    ) {
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
        self.words = words
        self.translation = translation
        self.romanization = romanization
        self.voice = voice
        self.background = background
    }
}

public struct ExtensionLyricsResult: Equatable, Sendable {
    public static let maxLines = 3_000

    public let provider: String
    public let synced: Bool
    public let lines: [ExtensionLyricsLine]
    public let translationLanguage: String?

    public var isWordSynced: Bool {
        synced && lines.contains { !($0.words?.isEmpty ?? true) }
    }

    public init(
        provider: String,
        synced: Bool,
        lines: [ExtensionLyricsLine],
        translationLanguage: String? = nil
    ) {
        self.provider = provider
        self.synced = synced
        self.lines = lines
        self.translationLanguage = translationLanguage
    }

    /// Parses and validates a `lyrics` hook JSON answer (mirrors Android `LyricsResult.parse`).
    public static func parse(json: String, fallbackProvider: String) throws -> ExtensionLyricsResult? {
        guard let data = json.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ExtensionRuntimeError.invalidHookOutput("lyrics: not an object")
        }
        let rawProvider = (obj["provider"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let provider = (rawProvider?.isEmpty == false) ? String(rawProvider!.prefix(40)) : fallbackProvider

        if obj["lines"] == nil, let plain = obj["plain"] as? String {
            let lines = plain
                .components(separatedBy: .newlines)
                .prefix(maxLines)
                .map { ExtensionLyricsLine(startMs: 0, endMs: nil, text: String($0.prefix(500))) }
            guard lines.contains(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                return nil
            }
            return ExtensionLyricsResult(provider: provider, synced: false, lines: lines)
        }

        guard let rawLines = obj["lines"] as? [Any] else {
            throw ExtensionRuntimeError.invalidHookOutput("lyrics: missing \"lines\" array or \"plain\" text")
        }
        guard rawLines.count <= maxLines else {
            throw ExtensionRuntimeError.invalidHookOutput("lyrics: more than \(maxLines) lines")
        }

        var lines: [ExtensionLyricsLine] = []
        lines.reserveCapacity(rawLines.count)
        var anyTime = false

        for item in rawLines {
            guard let l = item as? [String: Any] else {
                throw ExtensionRuntimeError.invalidHookOutput("lyrics: each line must be an object")
            }
            let lineStart = parseMs(l["time"])
            if lineStart != nil { anyTime = true }
            let lineEnd = parseMs(l["end"])
            let text = String(((l["text"] as? String) ?? "").prefix(500))

            var words: [ExtensionLyricsWord]?
            if let rawWords = l["words"] as? [[String: Any]] {
                var parsed: [ExtensionLyricsWord] = []
                for w in rawWords.prefix(200) {
                    guard let ws = parseMs(w["time"]) else {
                        throw ExtensionRuntimeError.invalidHookOutput("lyrics: word missing time")
                    }
                    parsed.append(ExtensionLyricsWord(
                        startMs: ws,
                        endMs: parseMs(w["end"]),
                        text: String(((w["text"] as? String) ?? "").prefix(500))
                    ))
                }
                if !parsed.isEmpty { words = parsed }
            }

            lines.append(ExtensionLyricsLine(
                startMs: lineStart ?? 0,
                endMs: lineEnd,
                text: text,
                words: words,
                translation: optText(l["translation"]),
                romanization: optText(l["romanization"]),
                voice: parseVoice(l["voice"]),
                background: optText(l["background"])
            ))
        }

        guard lines.contains(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            return nil
        }
        let synced = (obj["synced"] as? Bool) ?? anyTime
        let lang = (obj["translationLanguage"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ExtensionLyricsResult(
            provider: provider,
            synced: synced,
            lines: lines,
            translationLanguage: (lang?.isEmpty == false) ? lang : nil
        )
    }

    private static func parseMs(_ value: Any?) -> Int64? {
        if let n = value as? NSNumber { return max(0, n.int64Value) }
        if let s = value as? String, let d = Double(s) { return max(0, Int64(d)) }
        return nil
    }

    private static func optText(_ value: Any?) -> String? {
        guard let s = value as? String else { return nil }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(500))
    }

    private static func parseVoice(_ value: Any?) -> Int? {
        let parsed: Int?
        if let n = value as? NSNumber {
            parsed = n.intValue
        } else if let s = value as? String {
            let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
            parsed = Int(cleaned.hasPrefix("v") ? String(cleaned.dropFirst()) : cleaned)
        } else {
            parsed = nil
        }
        return parsed.flatMap { (0...99).contains($0) ? $0 : nil }
    }
}

public struct ExtensionAudioStream: Equatable, Sendable {
    public static let maxManifestLength = 1024 * 1024

    public let url: String
    public let headers: [String: String]
    public let mimeType: String?
    public let durationMs: Int64?
    public let providerId: String?
    public let manifest: String?
    public let expiresInMs: Int64?
    public let bitDepth: Int?
    public let sampleRate: Int?
    public let codec: String?
    public let source: String?

    public init(
        url: String,
        headers: [String: String] = [:],
        mimeType: String? = nil,
        durationMs: Int64? = nil,
        providerId: String? = nil,
        manifest: String? = nil,
        expiresInMs: Int64? = nil,
        bitDepth: Int? = nil,
        sampleRate: Int? = nil,
        codec: String? = nil,
        source: String? = nil
    ) {
        self.url = url
        self.headers = headers
        self.mimeType = mimeType
        self.durationMs = durationMs
        self.providerId = providerId
        self.manifest = manifest
        self.expiresInMs = expiresInMs
        self.bitDepth = bitDepth
        self.sampleRate = sampleRate
        self.codec = codec
        self.source = source
    }

    public static func parse(json: String, providerId: String? = nil) throws -> ExtensionAudioStream? {
        guard let data = json.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ExtensionRuntimeError.invalidHookOutput("audio-source: not an object")
        }
        let rawHeaders = (obj["headers"] as? [String: Any])?.reduce(into: [String: String]()) { acc, pair in
            if let s = pair.value as? String { acc[pair.key] = s }
        } ?? [:]
        let headers = ExtensionNetGuard.sanitizeHeaders(rawHeaders)
        let mimeType = obj["mimeType"] as? String
        let durationMs = (obj["durationMs"] as? NSNumber)?.int64Value
        let expiresInMs = (obj["expiresInMs"] as? NSNumber).map { max(0, $0.int64Value) }
        let bitDepth = (obj["bitDepth"] as? NSNumber).map(\.intValue).flatMap { (8...32).contains($0) ? $0 : nil }
        let sampleRate = (obj["sampleRate"] as? NSNumber).map(\.intValue).flatMap { (8_000...768_000).contains($0) ? $0 : nil }
        let codec = (obj["codec"] as? String)?.lowercased()
        let source = (obj["source"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        if let manifest = obj["manifest"] as? String {
            guard manifest.count <= maxManifestLength else {
                throw ExtensionRuntimeError.invalidHookOutput("audio-source: manifest over 1 MB")
            }
            guard let decoded = Data(base64Encoded: manifest, options: [.ignoreUnknownCharacters]),
                  let text = String(data: decoded, encoding: .utf8),
                  text.contains("<MPD") else {
                throw ExtensionRuntimeError.invalidHookOutput("audio-source: manifest is not base64 MPEG-DASH")
            }
            return ExtensionAudioStream(
                url: "",
                headers: headers,
                mimeType: mimeType,
                durationMs: durationMs,
                providerId: providerId,
                manifest: manifest,
                expiresInMs: expiresInMs,
                bitDepth: bitDepth,
                sampleRate: sampleRate,
                codec: codec,
                source: source.map { String($0.prefix(80)) }
            )
        }

        guard let url = obj["url"] as? String else { return nil }
        guard ExtensionNetGuard.validatePublicHTTPURL(url) != nil else {
            throw ExtensionRuntimeError.invalidHookOutput("audio-source: url must be a public http(s) URL")
        }
        return ExtensionAudioStream(
            url: url,
            headers: headers,
            mimeType: mimeType,
            durationMs: durationMs,
            providerId: providerId,
            manifest: nil,
            expiresInMs: expiresInMs,
            bitDepth: bitDepth,
            sampleRate: sampleRate,
            codec: codec,
            source: source.map { String($0.prefix(80)) }
        )
    }
}

// MARK: - Host API Contracts (mirrors Android Host.kt)

public struct ExtensionHTTPRequest: Codable, Equatable, Sendable {
    public let url: String
    public let method: String
    public let headers: [String: String]
    public let body: String?
    public let timeoutMs: Int?

    public init(
        url: String,
        method: String = "GET",
        headers: [String: String] = [:],
        body: String? = nil,
        timeoutMs: Int? = nil
    ) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.timeoutMs = timeoutMs
    }
}

public struct ExtensionHTTPResponse: Codable, Equatable, Sendable {
    public let status: Int
    public let headers: [String: String]
    public let body: String

    public init(status: Int, headers: [String: String] = [:], body: String) {
        self.status = status
        self.headers = headers
        self.body = body
    }
}

/// Per-extension key-value storage (`key -> JSON text`), capped at 512 KB.
public protocol ExtensionStorage: Sendable {
    func get(key: String) -> String?
    func set(key: String, json: String)
    func remove(key: String)
    func characterCount() -> Int
}

public final class InMemoryExtensionStorage: ExtensionStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]

    public init(initial: [String: String] = [:]) {
        self.values = initial
    }

    public func get(key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return values[key]
    }

    public func set(key: String, json: String) {
        lock.lock()
        defer { lock.unlock() }
        values[key] = json
    }

    public func remove(key: String) {
        lock.lock()
        defer { lock.unlock() }
        values.removeValue(forKey: key)
    }

    public func characterCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return values.reduce(0) { $0 + $1.key.count + $1.value.count }
    }

    public func snapshot() -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

/// Host services exposed to sandboxed JS extensions (every call is pre-checked by `ExtensionRuntime`).
public protocol ExtensionHost: Sendable {
    func http(extensionId: String, request: ExtensionHTTPRequest) throws -> ExtensionHTTPResponse
    func log(extensionId: String, message: String)
    func storage(extensionId: String) -> any ExtensionStorage
    func setting(extensionId: String, key: String) -> String?
    func nowPlayingJSON() -> String?
    func localeTag() -> String
    func control(extensionId: String, action: String, argumentMs: Int64?) -> Bool
    func notify(extensionId: String, text: String)
    func refresh(extensionId: String, surface: String)
    func postToPage(extensionId: String, json: String)
    func whenOnline(extensionId: String)
}

/// Default in-memory / mockable `ExtensionHost` suitable for tests and offline verification.
public final class DefaultExtensionHost: ExtensionHost, @unchecked Sendable {
    private let lock = NSLock()
    private var storages: [String: InMemoryExtensionStorage] = [:]
    private var settingsMap: [String: [String: String]] = [:]
    // All mutable state is guarded by `lock`: the JS runtime calls into the host from its worker queue while
    // tests/app code read or replace these from other threads.
    private var _logs: [(extensionId: String, message: String)] = []
    private var _notifications: [(extensionId: String, text: String)] = []
    private var _httpHandler: (@Sendable (String, ExtensionHTTPRequest) throws -> ExtensionHTTPResponse)?
    private var _nowPlayingProvider: (@Sendable () -> String?)?
    private var _localeProvider: @Sendable () -> String

    public var logs: [(extensionId: String, message: String)] {
        lock.lock()
        defer { lock.unlock() }
        return _logs
    }

    public var notifications: [(extensionId: String, text: String)] {
        lock.lock()
        defer { lock.unlock() }
        return _notifications
    }

    public var httpHandler: (@Sendable (String, ExtensionHTTPRequest) throws -> ExtensionHTTPResponse)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _httpHandler
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _httpHandler = newValue
        }
    }

    public var nowPlayingProvider: (@Sendable () -> String?)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _nowPlayingProvider
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _nowPlayingProvider = newValue
        }
    }

    public var localeProvider: @Sendable () -> String {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _localeProvider
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _localeProvider = newValue
        }
    }

    public init(locale: String = "en-US") {
        self._localeProvider = { locale }
    }

    public func setSetting(_ jsonValue: String, forKey key: String, extensionId: String) {
        lock.lock()
        defer { lock.unlock() }
        settingsMap[extensionId, default: [:]][key] = jsonValue
    }

    public func http(extensionId: String, request: ExtensionHTTPRequest) throws -> ExtensionHTTPResponse {
        // Copy the handler out under the lock and invoke it outside, so a blocking handler never holds the lock.
        if let handler = httpHandler {
            return try handler(extensionId, request)
        }
        throw ExtensionRuntimeError.hostError("No HTTP transport configured")
    }

    public func log(extensionId: String, message: String) {
        lock.lock()
        defer { lock.unlock() }
        _logs.append((extensionId, message))
    }

    public func storage(extensionId: String) -> any ExtensionStorage {
        lock.lock()
        defer { lock.unlock() }
        if let existing = storages[extensionId] { return existing }
        let created = InMemoryExtensionStorage()
        storages[extensionId] = created
        return created
    }

    public func setting(extensionId: String, key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return settingsMap[extensionId]?[key]
    }

    public func nowPlayingJSON() -> String? {
        nowPlayingProvider?()
    }

    public func localeTag() -> String {
        localeProvider()
    }

    public func control(extensionId: String, action: String, argumentMs: Int64?) -> Bool {
        false
    }

    public func notify(extensionId: String, text: String) {
        lock.lock()
        defer { lock.unlock() }
        _notifications.append((extensionId, text))
    }

    public func refresh(extensionId: String, surface: String) {}
    public func postToPage(extensionId: String, json: String) {}
    public func whenOnline(extensionId: String) {}
}

/// Errors thrown by the JavaScriptCore extension runtime.
public enum ExtensionRuntimeError: Error, Equatable, Sendable {
    case invalidManifest([String])
    case contextCreationFailed
    case permissionDenied(String)
    case hostBlocked(String)
    case budgetExceeded(String)
    case scriptException(String)
    case invalidHookOutput(String)
    case hostError(String)
    case closed
}
