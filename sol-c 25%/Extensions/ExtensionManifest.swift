// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: base/extensions/Manifest.kt, Actions.kt, and HookBudgets.kt.
// Pure Swift (Foundation only, iOS 15+ / iOS 16+ / macOS 12+ compatible).

import Foundation

public enum ExtensionConstants {
    public static let apiVersion = 1
    public static let maxWhyLength = 80
    public static let maxStorageCharacters = 512 * 1024
}

/// Risk level shown in install consent UI (mirrors Android `Level`).
public enum ExtensionActionLevel: String, Codable, Equatable, Sendable {
    case normal = "NORMAL"
    case critical = "CRITICAL"
}

/// Logical surface area in the Installed Extensions list (mirrors Android `Area`).
public enum ExtensionArea: String, Codable, Equatable, Sendable {
    case playback
    case lyrics
    case audio
    case home
    case menus
    case library
    case other
}

/// Closed catalogue of actions an extension can request in `manifest.json` (mirrors Android `Action`).
public enum ExtensionAction: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case playbackControl = "playback.control"
    case playbackQueue = "playback.queue"
    case playbackMirror = "playback.mirror"
    case playbackEvents = "playback.events"
    case lyricsProvide = "lyrics.provide"
    case lyricsRomanize = "lyrics.romanize"
    case trackInfoProvide = "trackinfo.provide"
    case audioSource = "audio.source"
    case downloadSource = "download.source"
    case homeSections = "home.sections"
    case searchProvide = "search.provide"
    case menuItems = "menu.items"
    case playerButtons = "player.buttons"
    case settingsPage = "settings.page"
    case notify = "notify"
    case libraryRead = "library.read"
    case libraryWrite = "library.write"
    case playlistsWrite = "playlists.write"
    case spotifyCatalog = "spotify.catalog"
    case spotifyRaw = "spotify.raw"
    case network = "network"
    case webviewPage = "webview.page"
    case webviewAuth = "webview.auth"
    case storage = "storage"
    case uiStyle = "ui.style"
    case attest = "attest"

    public static let networkAnyKey = "network.any"

    public var level: ExtensionActionLevel {
        switch self {
        case .playbackMirror, .audioSource, .downloadSource, .libraryWrite,
             .playlistsWrite, .spotifyRaw, .webviewPage, .webviewAuth:
            return .critical
        default:
            return .normal
        }
    }

    public var area: ExtensionArea? {
        switch self {
        case .playbackControl, .playbackQueue, .playbackMirror, .playbackEvents:
            return .playback
        case .lyricsProvide, .lyricsRomanize, .trackInfoProvide:
            return .lyrics
        case .audioSource, .downloadSource:
            return .audio
        case .homeSections, .searchProvide:
            return .home
        case .menuItems, .playerButtons:
            return .menus
        case .libraryRead, .libraryWrite, .playlistsWrite, .spotifyCatalog, .spotifyRaw:
            return .library
        case .webviewPage, .webviewAuth, .uiStyle:
            return .other
        case .settingsPage, .notify, .network, .storage, .attest:
            return nil
        }
    }
}

/// Hooks an extension can register via `myspoti.provide(hook, fn)`.
public enum ExtensionHook: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case lyrics = "lyrics"
    case lyricsRomanize = "lyrics-romanize"
    case audioSource = "audio-source"
    case downloadSource = "download-source"
    case trackInfo = "trackinfo"
    case home = "home"
    case search = "search"
    case menu = "menu"
    case player = "player"
    case page = "page"
    case message = "message"
    case tap = "tap"
    case status = "status"

    /// Action required in the manifest & user grants to register this hook (`nil` = always allowed).
    public var requiredAction: ExtensionAction? {
        switch self {
        case .lyrics: return .lyricsProvide
        case .lyricsRomanize: return .lyricsRomanize
        case .audioSource: return .audioSource
        case .downloadSource: return .downloadSource
        case .trackInfo: return .trackInfoProvide
        case .home: return .homeSections
        case .search: return .searchProvide
        case .menu: return .menuItems
        case .player: return .playerButtons
        case .page, .message: return .webviewPage
        case .tap, .status: return nil
        }
    }
}

/// Events an extension can subscribe to via `myspoti.on(event, fn)`.
public enum ExtensionEvent: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case track = "track"
    case playback = "playback"
    case auth = "auth"
    case online = "online"
    case setting = "setting"

    public var requiredAction: ExtensionAction {
        switch self {
        case .track, .playback: return .playbackEvents
        case .auth: return .webviewAuth
        case .online: return .network
        case .setting: return .settingsPage
        }
    }
}

/// Execution time and resource budgets for extension hooks and events (mirrors Android `HookBudgets`).
public struct ExtensionExecutionBudget: Equatable, Sendable {
    public let timeoutMs: Int64
    public let maxHttpCalls: Int
    public let maxLogLines: Int
    public let maxSingleSleepMs: Int64

    public init(
        timeoutMs: Int64,
        maxHttpCalls: Int = 16,
        maxLogLines: Int = 200,
        maxSingleSleepMs: Int64 = 2_000
    ) {
        self.timeoutMs = max(100, timeoutMs)
        self.maxHttpCalls = max(1, maxHttpCalls)
        self.maxLogLines = max(1, maxLogLines)
        self.maxSingleSleepMs = max(0, min(maxSingleSleepMs, 2_000))
    }
}

public enum ExtensionHookBudgets {
    public static let loadMs: Int64 = 5_000
    public static let lyricsMs: Int64 = 8_000
    public static let romanizeMs: Int64 = 8_000
    public static let audioMs: Int64 = 15_000
    public static let downloadMs: Int64 = 30_000
    public static let blocksMs: Int64 = 3_000
    public static let pageMs: Int64 = 5_000
    public static let statusMs: Int64 = 5_000
    public static let trackMs: Int64 = 3_000
    public static let onlineMs: Int64 = 30_000
    public static let settingMs: Int64 = 30_000
    public static let authMs: Int64 = 10_000

    public static func budget(for hook: ExtensionHook) -> ExtensionExecutionBudget {
        switch hook {
        case .lyrics: return ExtensionExecutionBudget(timeoutMs: lyricsMs)
        case .lyricsRomanize: return ExtensionExecutionBudget(timeoutMs: romanizeMs)
        case .audioSource: return ExtensionExecutionBudget(timeoutMs: audioMs)
        case .downloadSource: return ExtensionExecutionBudget(timeoutMs: downloadMs, maxHttpCalls: 32)
        case .page: return ExtensionExecutionBudget(timeoutMs: pageMs)
        case .status: return ExtensionExecutionBudget(timeoutMs: statusMs, maxHttpCalls: 4)
        case .trackInfo, .home, .search, .menu, .player, .message, .tap:
            return ExtensionExecutionBudget(timeoutMs: blocksMs, maxHttpCalls: 8)
        }
    }

    public static func budget(for event: ExtensionEvent) -> ExtensionExecutionBudget {
        switch event {
        case .online: return ExtensionExecutionBudget(timeoutMs: onlineMs, maxHttpCalls: 32)
        case .setting: return ExtensionExecutionBudget(timeoutMs: settingMs)
        case .auth: return ExtensionExecutionBudget(timeoutMs: authMs)
        case .track, .playback: return ExtensionExecutionBudget(timeoutMs: trackMs, maxHttpCalls: 8)
        }
    }
}

// MARK: - Manifest Wire Models (mirrors Manifest.kt)

public struct ExtensionActionRequest: Codable, Equatable, Sendable {
    public let name: String
    public let why: String
    public let hosts: [String]
    public let writes: [String]

    private enum CodingKeys: String, CodingKey {
        case name, why, hosts, writes
    }

    public init(name: String, why: String = "", hosts: [String] = [], writes: [String] = []) {
        self.name = name
        self.why = why
        self.hosts = hosts
        self.writes = writes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.name = try c.decode(String.self, forKey: .name)
        self.why = (try c.decodeIfPresent(String.self, forKey: .why)) ?? ""
        self.hosts = (try c.decodeIfPresent([String].self, forKey: .hosts)) ?? []
        self.writes = (try c.decodeIfPresent([String].self, forKey: .writes)) ?? []
    }
}

public struct ExtensionMediaDeclaration: Codable, Equatable, Sendable {
    public let hosts: [String]

    public init(hosts: [String] = []) {
        self.hosts = hosts
    }
}

public struct ExtensionSettingSpec: Codable, Equatable, Sendable {
    public let key: String
    public let type: String
    public let label: String
    public let description: String
    public let options: [String]

    private enum CodingKeys: String, CodingKey {
        case key, type, label, description, options
    }

    public init(
        key: String,
        type: String = "string",
        label: String,
        description: String = "",
        options: [String] = []
    ) {
        self.key = key
        self.type = type
        self.label = label
        self.description = description
        self.options = options
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.key = try c.decode(String.self, forKey: .key)
        self.type = (try c.decodeIfPresent(String.self, forKey: .type)) ?? "string"
        self.label = (try c.decodeIfPresent(String.self, forKey: .label)) ?? self.key
        self.description = (try c.decodeIfPresent(String.self, forKey: .description)) ?? ""
        self.options = (try c.decodeIfPresent([String].self, forKey: .options)) ?? []
    }
}

/// Extension package `manifest.json` model with validation and host-access checks.
public struct ExtensionManifest: Codable, Equatable, Sendable {
    private static let idRegex = try! NSRegularExpression(pattern: #"^[a-z][a-z0-9_-]*(\.[a-z0-9_-]+)+$"#)

    public let id: String
    public let name: String
    public let version: String
    public let versionCode: Int
    public let apiVersion: Int
    public let author: String
    public let description: String
    public let homepage: String?
    public let main: String
    public let icon: String?
    public let category: String?
    public let actions: [ExtensionActionRequest]
    public let media: ExtensionMediaDeclaration?
    public let settings: [ExtensionSettingSpec]
    public let tags: [String]
    public let minAppVersion: String?
    public let changelog: String
    public let replaces: [String]
    public let conflictsWith: [String]
    public let ui: ExtensionUIStyle?

    private enum CodingKeys: String, CodingKey {
        case id, name, version, versionCode, apiVersion, author, description, homepage
        case main, icon, category, actions, media, settings, tags, minAppVersion, changelog, replaces, conflictsWith, ui
    }

    public init(
        id: String,
        name: String,
        version: String,
        versionCode: Int = 1,
        apiVersion: Int = ExtensionConstants.apiVersion,
        author: String,
        description: String = "",
        homepage: String? = nil,
        main: String = "main.js",
        icon: String? = nil,
        category: String? = nil,
        actions: [ExtensionActionRequest] = [],
        media: ExtensionMediaDeclaration? = nil,
        settings: [ExtensionSettingSpec] = [],
        tags: [String] = [],
        minAppVersion: String? = nil,
        changelog: String = "",
        replaces: [String] = [],
        conflictsWith: [String] = [],
        ui: ExtensionUIStyle? = nil
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.versionCode = versionCode
        self.apiVersion = apiVersion
        self.author = author
        self.description = description
        self.homepage = homepage
        self.main = main
        self.icon = icon
        self.category = category
        self.actions = actions
        self.media = media
        self.settings = settings
        self.tags = tags
        self.minAppVersion = minAppVersion
        self.changelog = changelog
        self.replaces = replaces
        self.conflictsWith = conflictsWith
        self.ui = ui
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.version = try c.decode(String.self, forKey: .version)
        self.versionCode = (try c.decodeIfPresent(Int.self, forKey: .versionCode)) ?? 1
        self.apiVersion = (try c.decodeIfPresent(Int.self, forKey: .apiVersion)) ?? ExtensionConstants.apiVersion
        self.author = try c.decode(String.self, forKey: .author)
        self.description = (try c.decodeIfPresent(String.self, forKey: .description)) ?? ""
        self.homepage = try c.decodeIfPresent(String.self, forKey: .homepage)
        self.main = (try c.decodeIfPresent(String.self, forKey: .main)) ?? "main.js"
        self.icon = try c.decodeIfPresent(String.self, forKey: .icon)
        self.category = try c.decodeIfPresent(String.self, forKey: .category)
        self.actions = (try c.decodeIfPresent([ExtensionActionRequest].self, forKey: .actions)) ?? []
        self.media = try c.decodeIfPresent(ExtensionMediaDeclaration.self, forKey: .media)
        self.settings = (try c.decodeIfPresent([ExtensionSettingSpec].self, forKey: .settings)) ?? []
        self.tags = (try c.decodeIfPresent([String].self, forKey: .tags)) ?? []
        self.minAppVersion = try c.decodeIfPresent(String.self, forKey: .minAppVersion)
        self.changelog = (try c.decodeIfPresent(String.self, forKey: .changelog)) ?? ""
        self.replaces = (try c.decodeIfPresent([String].self, forKey: .replaces)) ?? []
        self.conflictsWith = (try c.decodeIfPresent([String].self, forKey: .conflictsWith)) ?? []
        self.ui = try c.decodeIfPresent(ExtensionUIStyle.self, forKey: .ui)
    }

    public var declaredActions: Set<ExtensionAction> {
        Set(actions.compactMap { ExtensionAction(rawValue: $0.name) })
    }

    public func declares(_ action: ExtensionAction) -> Bool {
        declaredActions.contains(action)
    }

    public func networkHosts() -> [String] {
        actions.first(where: { $0.name == ExtensionAction.network.rawValue })?.hosts ?? []
    }

    public var isCritical: Bool {
        if actions.contains(where: { $0.name == ExtensionAction.network.rawValue && $0.hosts.contains("*") }) {
            return true
        }
        return declaredActions.contains(where: { $0.level == .critical })
    }

    /// Validates manifest fields (empty array = valid for installation).
    public func problems() -> [String] {
        var issues: [String] = []
        let nsId = id as NSString
        if Self.idRegex.firstMatch(in: id, range: NSRange(location: 0, length: nsId.length)) == nil {
            issues.append("id \"\(id)\": must be lowercase reverse-domain (e.g. io.github.you.name)")
        }
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.count > 40 {
            issues.append("name: 1 to 40 characters")
        }
        if version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || version.count > 20 {
            issues.append("version: 1 to 20 characters")
        }
        if versionCode < 1 {
            issues.append("versionCode: must be >= 1")
        }
        if apiVersion < 1 || apiVersion > ExtensionConstants.apiVersion {
            issues.append("apiVersion \(apiVersion): unsupported (host speaks \(ExtensionConstants.apiVersion))")
        }
        if author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || author.count > 60 {
            issues.append("author: 1 to 60 characters")
        }
        if description.count > 500 {
            issues.append("description: at most 500 characters")
        }
        if !main.hasSuffix(".js") || main.contains("/") || main.contains("\\") || main.contains("..") {
            issues.append("main \"\(main)\": must be a .js file at the package root")
        }
        if let icon {
            if !icon.lowercased().hasSuffix(".png") || icon.contains("/") || icon.contains("\\") || icon.contains("..") {
                issues.append("icon \"\(icon)\": must be a .png file at the package root")
            }
        }
        if let ui {
            if !declares(.uiStyle) {
                issues.append("ui: requires action \"ui.style\"")
            }
            issues.append(contentsOf: ui.problems())
        }
        if replaces.count > 10 {
            issues.append("replaces: at most 10 extension IDs")
        }
        if conflictsWith.count > 10 {
            issues.append("conflictsWith: at most 10 extension IDs")
        }
        return issues
    }

    /// True when this manifest is a theme-only package (`ui.style` + `ui`, no non-style actions).
    public var isThemeOnly: Bool {
        ui != nil && declaredActions == [.uiStyle]
    }

    /// Checks whether `host` is permitted by the manifest's `network` hosts list and not private/loopback.
    public func allowsNetworkHost(_ host: String) -> Bool {
        let lower = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty, !ExtensionNetGuard.isPrivateHost(lower) else { return false }
        for pattern in networkHosts() {
            let p = pattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if p == "*" { return true }
            if p == lower { return true }
            if p.hasPrefix("*.") {
                let suffix = String(p.dropFirst(1)) // ".example.com"
                if lower.hasSuffix(suffix) && lower.count > suffix.count {
                    return true
                }
            }
        }
        return false
    }
}

/// SSRF & URL hygiene guards shared between the manifest, host HTTP bridge, and hook output parsers.
public enum ExtensionNetGuard {
    public static let forbiddenMediaHeaders: Set<String> = [
        "host", "content-length", "connection", "cookie", "set-cookie",
        "transfer-encoding", "proxy-authorization", "upgrade", "x-forwarded-for",
    ]

    /// Rejects loopback, RFC1918 private IPv4, link-local, metadata, and local hostnames.
    public static func isPrivateHost(_ rawHost: String) -> Bool {
        var host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        if host.isEmpty || host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") {
            return true
        }
        if host == "::1" || host == "::" || host.hasPrefix("fe80:") || host.hasPrefix("fc") || host.hasPrefix("fd") {
            return true
        }
        let octets = host.split(separator: ".").compactMap { Int($0) }
        if octets.count == 4, octets.allSatisfy({ (0...255).contains($0) }) {
            let (a, b) = (octets[0], octets[1])
            if a == 0 || a == 10 || a == 127 { return true }
            if a == 169 && b == 254 { return true }
            if a == 172 && (16...31).contains(b) { return true }
            if a == 192 && b == 168 { return true }
            if a == 100 && (64...127).contains(b) { return true } // CGNAT
        }
        return false
    }

    /// Validates that `urlString` is a public `http` or `https` URL.
    public static func validatePublicHTTPURL(_ urlString: String) -> URL? {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = url.host?.lowercased(),
              !isPrivateHost(host) else {
            return nil
        }
        return url
    }

    /// Filters headers according to Astral's sandbox limits (max 20 headers, no forbidden/control chars).
    public static func sanitizeHeaders(_ headers: [String: String]) -> [String: String] {
        var clean: [String: String] = [:]
        for (key, value) in headers {
            if clean.count >= 20 { break }
            let lower = key.lowercased()
            guard !forbiddenMediaHeaders.contains(lower),
                  !key.isEmpty, key.count <= 64, value.count <= 2_000,
                  !key.contains(":"),
                  !key.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
                  !value.contains("\r"), !value.contains("\n") else {
                continue
            }
            clean[key] = value
        }
        return clean
    }
}
