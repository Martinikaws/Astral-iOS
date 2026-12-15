// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
//
// SponsorBlock for podcast episodes, reimplemented from the behavior of Astral Android v1.1.13
// (podcast/SponsorSegments.kt, podcast/SponsorSkip.kt). The SponsorBlock server
// (https://wiki.sponsor.ajay.app/w/API_Docs) also keeps Spotify episodes (`service=Spotify`,
// keyed by the base62 episode id). It is asked by hash prefix: only 4 hex characters of the id's
// SHA-256 leave the phone, with no account, key or user id.
//
// Beyond Android parity: `SponsorBlockMode.mute` mutes a segment instead of seeking over it.

import CryptoKit
import Foundation

// MARK: - Settings model

/// Category names as the server spells them. The on/off toggles live in
/// `SponsorBlockSettings` (Storage/SettingsStore.swift); pass its `activeCategories`.
public enum SponsorBlockCategory {
    public static let sponsor = "sponsor"
    public static let selfPromo = "selfpromo"
    public static let intro = "intro"
    public static let outro = "outro"
    public static let interaction = "interaction"
    public static let all: [String] = [sponsor, selfPromo, intro, outro, interaction]
}

/// What happens inside a segment: seek past it (Android behavior), or mute it while it plays.
public enum SponsorBlockMode: String, Codable, CaseIterable, Sendable {
    case skip
    case mute
}

public struct SponsorBlockConfig: Equatable, Sendable {
    /// Empty means SponsorBlock is off (`SponsorBlockSettings.activeCategories` is empty when disabled).
    public var categories: Set<String>
    public var mode: SponsorBlockMode

    public init(categories: Set<String>, mode: SponsorBlockMode = .skip) {
        self.categories = categories
        self.mode = mode
    }
}

// MARK: - Segments

public struct SponsorBlockSegment: Equatable, Sendable {
    public let startMs: Int64
    public let endMs: Int64
    public let category: String
    public let uuid: String
    /// Length of the copy the segment was marked on; 0 when the server gave none.
    public let videoDurationMs: Int64

    public init(startMs: Int64, endMs: Int64, category: String, uuid: String, videoDurationMs: Int64 = 0) {
        self.startMs = startMs
        self.endMs = endMs
        self.category = category
        self.uuid = uuid
        self.videoDurationMs = videoDurationMs
    }

    var skipKey: String { uuid.isEmpty ? "\(startMs)-\(endMs)" : uuid }
}

public enum SponsorBlockSegments {
    /// Hex characters of the SHA-256 sent to the server (it accepts 4 to 32).
    public static let hashPrefixLength = 4
    /// A segment marked on a copy longer or shorter than this is not placed on the one playing.
    public static let durationToleranceMs: Int64 = 3_000
    /// Shorter segments are not worth a seek.
    public static let minSegmentMs: Int64 = 1_000
    /// Segments closer than this are handled as one.
    public static let mergeGapMs: Int64 = 1_000

    public static func sha256Hex(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public static func hashPrefix(_ id: String) -> String {
        String(sha256Hex(id).prefix(hashPrefixLength))
    }

    /// The base62 id of a `spotify:episode:<id>` URI; nil for anything else.
    public static func episodeId(fromURI uri: String) -> String? {
        let prefix = "spotify:episode:"
        guard uri.hasPrefix(prefix) else { return nil }
        let id = String(uri.dropFirst(prefix.count))
        return id.isEmpty ? nil : id
    }

    /// The `skip` segments of `videoId` in a hash-prefix answer
    /// (`[{videoID, segments: [{segment: [start, end], category, actionType, UUID, videoDuration}]}]`).
    /// Other ids sharing the prefix are ignored; one malformed segment drops only itself.
    /// Returns nil when the body is not a JSON array, `[]` when the id is absent.
    public static func parse(_ data: Data, videoId: String) -> [SponsorBlockSegment]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return nil }
        guard let entry = root.compactMap({ $0 as? [String: Any] }).first(where: { ($0["videoID"] as? String) == videoId }),
              let segments = entry["segments"] as? [Any] else {
            return []
        }
        return segments.compactMap { element -> SponsorBlockSegment? in
            guard let o = element as? [String: Any] else { return nil }
            // `mute`, `full` (a label for the whole episode) and `poi` are not parts to jump over.
            guard ((o["actionType"] as? String) ?? "skip") == "skip",
                  let range = o["segment"] as? [Any], range.count == 2,
                  let start = milliseconds(range[0]),
                  let end = milliseconds(range[1]),
                  let category = o["category"] as? String else {
                return nil
            }
            return SponsorBlockSegment(
                startMs: start,
                endMs: end,
                category: category,
                uuid: (o["UUID"] as? String) ?? "",
                videoDurationMs: o["videoDuration"].flatMap(milliseconds) ?? 0
            )
        }
    }

    /// The segments to act on in an episode `durationMs` long (0: not known yet), sorted, of the
    /// chosen `categories`. Segments marked on a copy of another length are left out; overlapping or
    /// touching ones become one (the first names the category); none runs past the episode's end.
    public static func usable(
        _ segments: [SponsorBlockSegment],
        durationMs: Int64,
        categories: Set<String>
    ) -> [SponsorBlockSegment] {
        let kept = segments
            .filter { categories.contains($0.category) }
            .filter { durationMs <= 0 || $0.videoDurationMs <= 0 || abs($0.videoDurationMs - durationMs) <= durationToleranceMs }
            .map { s -> SponsorBlockSegment in
                guard durationMs > 0, s.endMs > durationMs else { return s }
                return SponsorBlockSegment(startMs: s.startMs, endMs: durationMs, category: s.category, uuid: s.uuid, videoDurationMs: s.videoDurationMs)
            }
            .filter { $0.endMs - $0.startMs >= minSegmentMs }
            .sorted { $0.startMs < $1.startMs }

        var merged: [SponsorBlockSegment] = []
        for s in kept {
            if let last = merged.last, s.startMs <= last.endMs + mergeGapMs {
                merged[merged.count - 1] = SponsorBlockSegment(
                    startMs: last.startMs,
                    endMs: max(last.endMs, s.endMs),
                    category: last.category,
                    uuid: last.uuid + "+" + s.uuid,
                    videoDurationMs: last.videoDurationMs
                )
            } else {
                merged.append(s)
            }
        }
        return merged
    }

    private static func milliseconds(_ value: Any) -> Int64? {
        guard let seconds = (value as? NSNumber)?.doubleValue,
              seconds.isFinite, seconds >= 0, seconds < 1e9 else { return nil }
        return Int64((seconds * 1000).rounded())
    }
}

// MARK: - Playback policy

/// A seek over a segment; `fromMs` is where Undo goes back to.
public struct SponsorSkipEvent: Equatable, Sendable {
    public let segment: SponsorBlockSegment
    public let fromMs: Int64
    public let toMs: Int64

    public init(segment: SponsorBlockSegment, fromMs: Int64, toMs: Int64) {
        self.segment = segment
        self.fromMs = fromMs
        self.toMs = toMs
    }
}

public enum SponsorBlockAction: Equatable, Sendable {
    case none
    case seek(SponsorSkipEvent)
    /// Keep the output muted while this is returned; unmute on `.none`.
    case mute(SponsorBlockSegment)
}

/// Decides, for one episode, what to do at a playback position.
/// Skip mode: each segment is skipped once when the playhead enters it; going back into it (Undo or by
/// hand) plays it, and a playhead already in its last `endMarginMs` lets it end by itself.
/// Mute mode: muted whenever the playhead is inside a segment.
public struct SponsorBlockPlaybackPolicy: Sendable {
    public static let endMarginMs: Int64 = 1_500

    public let segments: [SponsorBlockSegment]
    public let durationMs: Int64
    public let mode: SponsorBlockMode
    private(set) var skipped: Set<String> = []

    /// `segments` are the raw server segments; they are filtered with `SponsorBlockSegments.usable`.
    public init(segments: [SponsorBlockSegment], durationMs: Int64, config: SponsorBlockConfig) {
        self.segments = SponsorBlockSegments.usable(segments, durationMs: durationMs, categories: config.categories)
        self.durationMs = durationMs
        self.mode = config.mode
    }

    /// Keeps what was already skipped in the same episode when the policy is rebuilt.
    public mutating func carrySkipped(from other: SponsorBlockPlaybackPolicy) {
        skipped.formUnion(other.skipped)
    }

    public mutating func evaluate(positionMs: Int64) -> SponsorBlockAction {
        switch mode {
        case .mute:
            if let s = segments.first(where: { positionMs >= $0.startMs && positionMs < $0.endMs }) {
                return .mute(s)
            }
            return .none
        case .skip:
            guard let s = segments.first(where: {
                positionMs >= $0.startMs && positionMs < $0.endMs - Self.endMarginMs && !skipped.contains($0.skipKey)
            }) else {
                return .none
            }
            skipped.insert(s.skipKey)
            // The episode's very end ends it: a segment up to there lands just before it.
            let target = durationMs > 0 ? min(s.endMs, durationMs - 1_000) : s.endMs
            guard target > positionMs else { return .none }
            return .seek(SponsorSkipEvent(segment: s, fromMs: positionMs, toMs: target))
        }
    }

    /// Milliseconds until the next segment still to act on starts (0 when inside one), or nil when none is ahead.
    public func untilNext(positionMs: Int64) -> Int64? {
        let ahead: [SponsorBlockSegment]
        switch mode {
        case .mute:
            ahead = segments.filter { $0.endMs > positionMs }
        case .skip:
            ahead = segments.filter { !skipped.contains($0.skipKey) && $0.endMs - Self.endMarginMs > positionMs }
        }
        return ahead.map { max(0, $0.startMs - positionMs) }.min()
    }
}

// MARK: - Fetch and cache

public protocol SponsorBlockTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionSponsorBlockTransport: SponsorBlockTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}

/// Looks up and keeps each episode's segments (all categories; the config filters them later).
/// A failed lookup is not repeated for `retryInterval`. Data Saver / offline policy is the caller's:
/// do not call `segments(episodeId:)` when lookups are not allowed.
public actor SponsorBlockService {
    public static let defaultHost = "sponsor.ajay.app"

    private let transport: SponsorBlockTransport
    private let host: String
    private let cacheSize: Int
    private let retryInterval: TimeInterval
    private let now: @Sendable () -> Date

    private var cache: [String: [SponsorBlockSegment]] = [:]
    private var recency: [String] = []
    private var failedAt: [String: Date] = [:]
    private var inFlight: [String: Task<[SponsorBlockSegment]?, Never>] = [:]

    public init(
        transport: SponsorBlockTransport = URLSessionSponsorBlockTransport(),
        host: String = SponsorBlockService.defaultHost,
        cacheSize: Int = 48,
        retryInterval: TimeInterval = 60,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.transport = transport
        self.host = host
        self.cacheSize = max(1, cacheSize)
        self.retryInterval = retryInterval
        self.now = now
    }

    /// The raw segments of a Spotify episode id, or nil when the lookup failed (or failed recently).
    public func segments(episodeId id: String) async -> [SponsorBlockSegment]? {
        if let hit = cache[id] {
            touch(id)
            return hit
        }
        if let running = inFlight[id] {
            return await running.value
        }
        if let failed = failedAt[id], now().timeIntervalSince(failed) < retryInterval {
            return nil
        }
        guard let request = Self.request(episodeId: id, host: host) else { return nil }
        let transport = self.transport
        let task = Task { await Self.fetch(request, id: id, transport: transport) }
        inFlight[id] = task
        let result = await task.value
        inFlight[id] = nil
        if let result {
            failedAt[id] = nil
            cache[id] = result
            touch(id)
            while recency.count > cacheSize {
                cache[recency.removeFirst()] = nil
            }
        } else {
            failedAt[id] = now()
        }
        return result
    }

    public static func request(episodeId: String, host: String = defaultHost) -> URLRequest? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = "/api/skipSegments/" + SponsorBlockSegments.hashPrefix(episodeId)
        let categories = "[" + SponsorBlockCategory.all.map { "\"\($0)\"" }.joined(separator: ",") + "]"
        components.queryItems = [
            URLQueryItem(name: "service", value: "Spotify"),
            URLQueryItem(name: "categories", value: categories),
            URLQueryItem(name: "actionTypes", value: "[\"skip\"]"),
        ]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("Astral", forHTTPHeaderField: "X-CLIENT-NAME")
        return request
    }

    private func touch(_ id: String) {
        recency.removeAll { $0 == id }
        recency.append(id)
    }

    private static func fetch(_ request: URLRequest, id: String, transport: SponsorBlockTransport) async -> [SponsorBlockSegment]? {
        do {
            let (data, response) = try await transport.data(for: request)
            // 404: no segment for any id of that prefix.
            if response.statusCode == 404 { return [] }
            guard (200..<300).contains(response.statusCode) else { return nil }
            return SponsorBlockSegments.parse(data, videoId: id)
        } catch {
            return nil
        }
    }
}

// MARK: - Player driver

/// The player surface SponsorBlock needs. Core's player is expected to conform
/// (requested in `Codex 30%/ROUND3-API-REQUESTS.md`).
public protocol SponsorBlockPlayer: AnyObject {
    /// e.g. `spotify:episode:<id>`; anything else is ignored.
    var currentURI: String { get }
    var positionMs: Int64 { get }
    /// 0 while not known.
    var durationMs: Int64 { get }
    /// True only while content plays (not paused, buffering or in an ad).
    var isPlayingContent: Bool { get }
    func seek(toMs: Int64)
    func setSponsorMuted(_ muted: Bool)
}

/// Call `tick()` in a loop on the main actor and wait the returned milliseconds between calls.
@MainActor
public final class SponsorBlockController {
    public static let checkMs: Int64 = 500
    public static let idleMs: Int64 = 3_000

    /// The last skip, for an Undo affordance. Clear it once shown.
    public var lastSkip: SponsorSkipEvent?
    public var onSkip: ((SponsorSkipEvent) -> Void)?

    private let service: SponsorBlockService
    private weak var player: SponsorBlockPlayer?
    private let config: () -> SponsorBlockConfig
    private var policy: SponsorBlockPlaybackPolicy?
    private var policyURI = ""
    private var policyKey = ""
    private var muted = false

    public init(service: SponsorBlockService, player: SponsorBlockPlayer, config: @escaping () -> SponsorBlockConfig) {
        self.service = service
        self.player = player
        self.config = config
    }

    /// One check; returns how long to wait before the next one (ms).
    public func tick() async -> Int64 {
        let config = self.config()
        guard let player, !config.categories.isEmpty,
              let id = SponsorBlockSegments.episodeId(fromURI: player.currentURI) else {
            setMuted(false)
            return Self.idleMs
        }
        let uri = player.currentURI
        guard let raw = await service.segments(episodeId: id), player.currentURI == uri else {
            setMuted(false)
            return Self.idleMs
        }

        let duration = player.durationMs
        // Rebuilt when the episode, its length (known after it starts), the config or the answer changes;
        // the same episode keeps what it already skipped.
        let key = "\(uri)|\(duration)|\(config.categories.sorted())|\(config.mode.rawValue)|\(raw.count)"
        if key != policyKey {
            var next = SponsorBlockPlaybackPolicy(segments: raw, durationMs: duration, config: config)
            if uri == policyURI, let old = policy { next.carrySkipped(from: old) }
            policy = next
            policyURI = uri
            policyKey = key
        }
        guard var current = policy, !current.segments.isEmpty, player.isPlayingContent else {
            if policy?.segments.isEmpty ?? true { setMuted(false) }
            return Self.idleMs
        }

        let position = player.positionMs
        let action = current.evaluate(positionMs: position)
        policy = current
        switch action {
        case .seek(let event):
            setMuted(false)
            player.seek(toMs: event.toMs)
            lastSkip = event
            onSkip?(event)
            return Self.checkMs
        case .mute:
            setMuted(true)
            return Self.checkMs
        case .none:
            setMuted(false)
            guard let next = current.untilNext(positionMs: position) else { return Self.idleMs }
            return min(max(next, Self.checkMs), Self.idleMs)
        }
    }

    /// Goes back to where a skip started; the segment then plays.
    public func undo(_ event: SponsorSkipEvent) {
        player?.seek(toMs: event.fromMs)
        if lastSkip == event { lastSkip = nil }
    }

    private func setMuted(_ value: Bool) {
        guard value != muted else { return }
        muted = value
        player?.setSponsorMuted(value)
    }
}
