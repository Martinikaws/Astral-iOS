// SPDX-License-Identifier: GPL-3.0-only
// Round 5: what Core gives the JavaScript extensions and takes back from them (see ROUND5-API-REQUESTS.md).
// Behaviour follows Android v1.1.13 (extensions Blocks and PlaybackEvent); the runtime is Agy2's
// Extensions folder, bound in the app target by CC 25%/Contracts/Round5Extensions.swift.
// Status: unbuilt.
import Foundation

public enum CoreExtensionEvent: String, Sendable { case track, playback }

/// One extension's raw `home` hook answer. `json` nil and `problem` nil: it gave nothing.
public struct CoreExtensionAnswer: Sendable {
    public let extensionID: String
    public let name: String
    public let json: String?
    public let problem: String?

    public init(extensionID: String, name: String, json: String?, problem: String? = nil) {
        self.extensionID = extensionID
        self.name = name
        self.json = json
        self.problem = problem
    }
}

/// Implemented over the JavaScriptCore runtimes in the app target. Both calls must leave the
/// main actor: a hook blocks its caller for up to its budget.
public protocol CoreExtensionHooks: AnyObject, Sendable {
    /// Fire and forget, delivered in order.
    func emit(_ event: CoreExtensionEvent, payloadJSON: String)
    func homeAnswers() async -> [CoreExtensionAnswer]
}

/// The now-playing TrackInfo JSON for `myspoti.player.current()`, readable from any thread.
public final class CoreExtensionNowPlaying: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?

    public init() {}

    public var json: String? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func update(_ json: String?) {
        lock.lock()
        value = json
        lock.unlock()
    }
}

// MARK: - Home feed blocks

public struct CoreExtensionFeed: Equatable, Sendable {
    public let extensionID: String
    public let name: String
    public let sections: [CoreExtensionSection]
    /// Why this extension's answer was refused; its sections are then empty.
    public let problem: String?
}

public struct CoreExtensionSection: Equatable, Sendable {
    public let title: String
    public let subtitle: String?
    public let blocks: [CoreExtensionBlock]
}

/// A tap opens a Spotify page or goes back to the extension's `tap` hook with the action.
public enum CoreExtensionTarget: Equatable, Sendable {
    case open(uri: String)
    case action(String)
}

public struct CoreExtensionItem: Equatable, Sendable {
    public let uri: String
    public let title: String
    public let subtitle: String?
    public let image: URL?
}

/// Drawn by the app with its own fonts, colours and icons, never the extension's.
public enum CoreExtensionBlock: Equatable, Sendable {
    public enum ItemKind: String, Sendable { case tracks, albums, playlists, artists }
    public enum TextStyle: String, Sendable { case title, body, caption }

    case card(title: String, subtitle: String?, image: URL?, target: CoreExtensionTarget?)
    case items(ItemKind, title: String?, items: [CoreExtensionItem])
    case button(label: String, icon: String, action: String)
    case text(String, style: TextStyle)
    case image(URL, ratio: Double, target: CoreExtensionTarget?)
}

public struct CoreExtensionFeedError: LocalizedError, Equatable {
    public let message: String
    public var errorDescription: String? { message }
}

/// Validates a `home` answer. An unknown block type is skipped (a newer extension on an older
/// app); a block that breaks the rules refuses the whole answer.
enum ExtensionBlocks {
    static let icons: Set<String> = [
        "add", "album", "artist", "bolt", "bookmark", "chart", "check", "download", "edit", "extension", "favorite",
        "headphones", "info", "language", "link", "lyrics", "mic", "music", "open", "play", "playlist", "queue",
        "radio", "refresh", "repeat", "search", "settings", "share", "shuffle", "star", "timer", "translate", "tune",
        "volume",
    ]
    static let maxJSON = 512 * 1024
    static let maxTop = 10
    static let maxInSection = 12
    static let maxItems = 50
    private static let known: Set<String> = ["section", "card", "tracks", "albums", "playlists", "artists", "button",
                                              "menu", "text", "image"]
    private static let homeTypes: Set<String> = known.subtracting(["menu"])

    typealias Object = [String: Any]

    private enum Parsed {
        case section(CoreExtensionSection)
        case block(CoreExtensionBlock)
    }

    static func home(_ json: String) throws -> [CoreExtensionSection] {
        guard json.utf8.count <= maxJSON else { throw fail("the answer is over 512 KB") }
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            throw fail("not JSON")
        }
        if root is NSNull { return [] }
        let list: [Any]
        if let array = root as? [Any] {
            list = array
        } else if let object = root as? Object {
            list = (object["blocks"] as? [Any]) ?? [object]
        } else {
            throw fail("a list of blocks")
        }
        guard list.count <= maxTop else { throw fail("\(maxTop) blocks at most on Home, \(list.count) given") }
        var sections: [CoreExtensionSection] = []
        var loose: [CoreExtensionBlock] = []
        for element in list {
            switch try block(element, allowed: homeTypes, top: true) {
            case .section(let section)?: sections.append(section)
            case .block(let block)?: loose.append(block)
            case nil: break
            }
        }
        // Home is a list of sections: loose blocks go together under no title.
        if !loose.isEmpty { sections.append(CoreExtensionSection(title: "", subtitle: nil, blocks: loose)) }
        return sections
    }

    private static func block(_ element: Any, allowed: Set<String>, top: Bool) throws -> Parsed? {
        guard let o = element as? Object else { throw fail("each block is an object { type, … }") }
        guard let type = string(o, "type") else { throw fail("a block without its \"type\"") }
        guard known.contains(type) else { return nil }
        guard allowed.contains(type) else { throw fail("\"\(type)\" is not allowed here") }
        switch type {
        case "section":
            guard top else { throw fail("a section cannot hold another section") }
            guard let inner = o["blocks"] as? [Any] else { throw fail("a section needs \"blocks\"") }
            guard inner.count <= maxInSection else { throw fail("\(maxInSection) blocks at most in a section") }
            var blocks: [CoreExtensionBlock] = []
            for element in inner {
                if case .block(let block)? = try self.block(element, allowed: allowed.subtracting(["section"]), top: false) {
                    blocks.append(block)
                }
            }
            return .section(CoreExtensionSection(title: text(o, "title", 80) ?? "", subtitle: text(o, "subtitle", 80),
                                                 blocks: blocks))
        case "card":
            return .block(.card(title: try need(o, "title", 80, type), subtitle: text(o, "subtitle", 80),
                                image: try image(o, "image"), target: try target(o, type)))
        case "tracks", "albums", "playlists", "artists":
            let kind = CoreExtensionBlock.ItemKind(rawValue: type)!
            guard let raw = o["items"] as? [Any] else { throw fail("\"\(type)\" needs \"items\"") }
            guard raw.count <= maxItems else { throw fail("\(maxItems) items at most") }
            return .block(.items(kind, title: text(o, "title", 80), items: try raw.map { try item($0, kind) }))
        case "button":
            guard let id = try Self.action(o, type) else { throw fail("a button needs its \"action\"") }
            return .block(.button(label: try need(o, "label", 40, type), icon: icon(o), action: id))
        case "text":
            let style = CoreExtensionBlock.TextStyle(rawValue: string(o, "style") ?? "") ?? .body
            return .block(.text(try need(o, "text", 1_000, type), style: style))
        case "image":
            guard let url = try image(o, "url") else { throw fail("an image needs its \"url\"") }
            let ratio = min(3, max(0.5, (o["ratio"] as? NSNumber)?.doubleValue ?? 1.78))
            return .block(.image(url, ratio: ratio, target: try target(o, type)))
        default:
            return nil
        }
    }

    private static func item(_ element: Any, _ kind: CoreExtensionBlock.ItemKind) throws -> CoreExtensionItem {
        guard let o = element as? Object else { throw fail("each item is an object { uri, title }") }
        guard let uri = string(o, "uri") else { throw fail("an item needs its \"uri\"") }
        let expected: String
        switch kind {
        case .tracks: expected = "track"
        case .albums: expected = "album"
        case .playlists: expected = "playlist"
        case .artists: expected = "artist"
        }
        guard spotifyURI(uri), uri.split(separator: ":")[1] == expected else {
            throw fail("an item of \"\(kind.rawValue)\" needs a spotify:\(expected): uri")
        }
        return CoreExtensionItem(uri: uri, title: try need(o, "title", 80, "item"), subtitle: text(o, "subtitle", 80),
                                 image: try image(o, "image"))
    }

    private static func target(_ o: Object, _ type: String) throws -> CoreExtensionTarget? {
        let open = string(o, "open")
        if let uri = open, !spotifyURI(uri) {
            throw fail("\"open\" is a spotify: uri of a song, album, playlist, artist, show or episode")
        }
        let id = try Self.action(o, type)
        switch (open, id) {
        case (.some(let uri), .none): return .open(uri: uri)
        case (.none, .some(let id)): return .action(id)
        case (.none, .none): return nil
        default: throw fail("\"\(type)\" has \"open\" or \"action\", not both")
        }
    }

    private static func action(_ o: Object, _ type: String) throws -> String? {
        guard let action = string(o, "action") else { return nil }
        guard action.range(of: "^[A-Za-z0-9_.:-]{1,64}$", options: .regularExpression) != nil else {
            throw fail("\(type) action: 1 to 64 letters, digits, _ . : -")
        }
        return action
    }

    private static func icon(_ o: Object) -> String {
        string(o, "icon").flatMap { icons.contains($0) ? $0 : nil } ?? "extension"
    }

    static func spotifyURI(_ uri: String) -> Bool {
        uri.range(of: "^spotify:(track|album|playlist|artist|show|episode):[A-Za-z0-9]{1,40}$",
                  options: .regularExpression) != nil
    }

    private static func image(_ o: Object, _ key: String) throws -> URL? {
        guard let raw = string(o, key) else { return nil }
        guard raw.hasPrefix("https://"), let url = URL(string: raw), let host = url.host?.lowercased(),
              publicHost(host) else {
            throw fail("\(key) must be an https address on a public host")
        }
        return url
    }

    /// shortcut: refuses every IP literal and local name instead of classifying address ranges;
    /// upgrade if extensions need images from IP hosts.
    static func publicHost(_ host: String) -> Bool {
        guard host.contains("."), !host.contains(":"), !host.hasSuffix("."),
              !["localhost", "local", "internal", "lan", "home.arpa"].contains(where: { host == $0 || host.hasSuffix("." + $0) })
        else { return false }
        return host.rangeOfCharacter(from: CharacterSet(charactersIn: "0123456789.").inverted) != nil
    }

    private static func need(_ o: Object, _ key: String, _ max: Int, _ type: String) throws -> String {
        guard let value = text(o, key, max), !value.isEmpty else { throw fail("\"\(type)\" needs \"\(key)\"") }
        return value
    }

    private static func text(_ o: Object, _ key: String, _ max: Int) -> String? {
        string(o, key).map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(max)) }
    }

    private static func string(_ o: Object, _ key: String) -> String? { o[key] as? String }

    private static func fail(_ message: String) -> CoreExtensionFeedError {
        CoreExtensionFeedError(message: "blocks: " + message)
    }
}

// MARK: - Playback events

/// Which `playback` events a change produces. A song that started leaves with exactly one
/// `skip` or `end` (Android PlaybackEvent.TYPES; `progress` and `seek` are not sent on iOS yet).
struct ExtensionPlaybackFeed: Equatable {
    struct Event: Equatable {
        let type: String
        let reason: String?
    }

    private(set) var current: String?
    private var playing = false
    private var afterFinish = false

    /// A new queue occurrence became current. The same one again (a source switch) tells nothing.
    mutating func start(_ key: String) -> [Event] {
        guard key != current else { return [] }
        var out: [Event] = []
        if current != nil { out.append(Event(type: "skip", reason: "other")) }
        out.append(Event(type: "start", reason: afterFinish ? "next" : (current == nil ? "play" : "skip")))
        current = key
        playing = true
        afterFinish = false
        return out
    }

    mutating func setPlaying(_ now: Bool) -> [Event] {
        guard current != nil, now != playing else { return [] }
        playing = now
        return [Event(type: now ? "resume" : "pause", reason: nil)]
    }

    mutating func end(finished: Bool) -> [Event] {
        guard current != nil else { return [] }
        current = nil
        playing = false
        afterFinish = finished
        return [Event(type: "end", reason: finished ? "finished" : "stop")]
    }
}

enum ExtensionPayload {
    /// Android TrackInfo. A cover that is not https (a local file's artwork) is left out.
    static func track(_ song: CatalogSong) -> [String: Any] {
        let artist = song.artists.first ?? ""
        let cover = song.artworkURL.flatMap { $0.scheme == "https" ? $0.absoluteString : nil }
        return [
            "id": song.uri.split(separator: ":").last.map(String.init) ?? song.uri,
            "uri": song.uri,
            "title": song.title,
            "artist": artist,
            "artists": song.artists.isEmpty ? [artist] : song.artists,
            "album": song.albumTitle,
            "durationMs": max(0, song.milliseconds),
            "isrc": NSNull(),
            "cover": cover.map { $0 as Any } ?? NSNull(),
        ]
    }

    static func origin(_ song: CatalogSong, source: CorePlaybackSource?) -> String {
        switch source {
        case .download?: return "download"
        case .authorized?: return "local-file"
        default: return song.source == .youtubeMusic ? "youtube-music" : "spotify"
        }
    }

    static func trackEvent(_ song: CatalogSong, origin: String) -> String {
        var o = track(song)
        o["origin"] = origin
        o["providerId"] = NSNull()
        return json(o)
    }

    static func playbackEvent(_ event: ExtensionPlaybackFeed.Event, song: CatalogSong, positionMs: Int64,
                              timestampMs: Int64, local: Bool, origin: String, contextURI: String?,
                              shuffle: Bool) -> String {
        json([
            "type": event.type,
            "track": track(song),
            "positionMs": max(0, positionMs),
            "durationMs": max(0, song.milliseconds),
            "timestamp": timestampMs,
            "source": local ? "local" : "spotify",
            "contextUri": contextURI ?? "",
            "shuffle": shuffle,
            "reason": event.reason.map { $0 as Any } ?? NSNull(),
            "playedMs": 0,
            "origin": origin,
            "providerId": NSNull(),
        ])
    }

    static func json(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return "null" }
        return String(decoding: data, as: UTF8.self)
    }
}

/// `myspoti.player.*` actions as the runtime sends them.
enum ExtensionControl: Equatable {
    case play, pause, next, previous, seek(TimeInterval)

    init?(action: String, argumentMs: Int64?) {
        switch action {
        case "play": self = .play
        case "pause": self = .pause
        case "next": self = .next
        case "previous": self = .previous
        case "seek":
            guard let ms = argumentMs, ms >= 0 else { return nil }
            self = .seek(Double(ms) / 1000)
        default: return nil
        }
    }
}
