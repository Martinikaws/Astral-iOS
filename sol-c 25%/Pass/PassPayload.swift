// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: base/pass/PassPayload.kt and base/app/.../pass/PassAndroid.kt.
// Note: PassCrypto (key agreement / AEAD framing) and PassServer / PassClient / PassInvite / PassLink
// are intentionally deferred to a later round.

import Foundation
#if canImport(AstralStorage)
import AstralStorage
#endif

// MARK: - Exclusion Lists (mirrors Android PassAndroid.kt)

/// Device-local preference suite, key, and extension-file exclusion rules for `:pass` transfer.
/// Preserves Android's exact `NOT_SENT`, `NOT_SENT_PARTS`, and `OWN_KEYS` rules so Android <-> iOS
/// payloads never leak per-install secrets, webview state, or device-local flags.
public enum PassExclusionFilter {
    /// Exact preference suite names that stay on this device and are never exported or imported
    /// (mirrors `PassAndroid.NOT_SENT`).
    public static let notSentSuites: Set<String> = [
        "WebViewChromiumPrefs",
        "AwOriginVisitLoggerPrefs",
        "last_exit",
        "web_player",
        "library_outbox",
        "extension_answers",
        "extension_isrcs",
        "catalog_scripts",
        "myspoti_last_track",
        "support_reminder",
        "new_releases",
        "RecentItems",
    ]

    /// Case-insensitive substrings disqualifying a preference suite from `:pass` transfer
    /// (mirrors `PassAndroid.NOT_SENT_PARTS`). Includes `"spotiflac"` so `SpotiflacSession_*`
    /// install secrets never leave the device.
    public static let notSentSubstrings: [String] = [
        "token",
        "device",
        "fingerprint",
        "profileinstaller",
        "android.app.",
        "cli",
        "pass",
        "spotiflac",
    ]

    /// Keys inside otherwise transferable suites that remain device-local
    /// (mirrors `PassAndroid.OWN_KEYS`).
    public static let ownKeys: [String: Set<String>] = [
        "myspoti_prefs": ["SetupDone", "LoggedIn", "active_storage_account"],
    ]

    /// Returns `true` if the named preference suite may be included in a `:pass` transfer.
    public static func isSuiteSent(_ suiteName: String) -> Bool {
        let trimmed = suiteName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if notSentSuites.contains(trimmed) {
            return false
        }
        return !notSentSubstrings.contains { part in
            trimmed.range(of: part, options: .caseInsensitive) != nil
        }
    }

    /// Returns `true` if `key` inside `suiteName` may be sent/applied during a `:pass` transfer.
    public static func isKeySent(suite suiteName: String, key: String) -> Bool {
        guard isSuiteSent(suiteName) else { return false }
        return !(ownKeys[suiteName]?.contains(key) ?? false)
    }

    /// Filters a `suite -> key -> PassPrefValue` map, removing excluded suites, device-local keys,
    /// and any suites that become empty.
    public static func filterPreferences(
        _ prefs: [String: [String: PassPrefValue]]
    ) -> [String: [String: PassPrefValue]] {
        var result: [String: [String: PassPrefValue]] = [:]
        for (suite, entries) in prefs {
            guard isSuiteSent(suite) else { continue }
            let kept = entries.filter { isKeySent(suite: suite, key: $0.key) }
            if !kept.isEmpty {
                result[suite] = kept
            }
        }
        return result
    }

    /// Validates a relative path in `extensionFiles` to block path traversal (`..`, absolute paths,
    /// backslashes, NUL bytes) and exclude Android's `cache/` files and `log.txt`.
    public static func isExtensionFilePathAllowed(_ relativePath: String) -> Bool {
        guard !relativePath.isEmpty,
              !relativePath.hasPrefix("/"),
              !relativePath.hasPrefix("\\"),
              !relativePath.contains("\0"),
              !relativePath.contains("\\") else {
            return false
        }
        let segments = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard !segments.isEmpty else { return false }
        for segment in segments {
            if segment.isEmpty || segment == "." || segment == ".." {
                return false
            }
        }
        if segments.first == "cache" {
            return false
        }
        if segments.last == "log.txt" {
            return false
        }
        return true
    }

    /// Filters `extensionFiles` to entries with safe, transferable relative paths.
    public static func filterExtensionFiles(_ files: [String: String]) -> [String: String] {
        files.filter { isExtensionFilePathAllowed($0.key) }
    }
}

// MARK: - PassPayload Wire Models (JSON Version 1)

/// One installed extension transferred in a `:pass` payload (mirrors Android `PassExtension`).
public struct PassExtension: Codable, Equatable, Sendable {
    public let id: String
    /// Base64-encoded extension `.zip` package.
    public let packageZip: String
    public let granted: [String]
    public let enabled: Bool
    /// JSON text of the extension's key-value storage, if present.
    public let storage: String?
    /// JSON text of the extension's settings, if present.
    public let settings: String?

    private enum CodingKeys: String, CodingKey {
        case id
        case packageZip
        case granted
        case enabled
        case storage
        case settings
    }

    public init(
        id: String,
        packageZip: String,
        granted: [String] = [],
        enabled: Bool = true,
        storage: String? = nil,
        settings: String? = nil
    ) {
        self.id = id
        self.packageZip = packageZip
        self.granted = granted
        self.enabled = enabled
        self.storage = storage
        self.settings = settings
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.packageZip = try c.decode(String.self, forKey: .packageZip)
        self.granted = (try c.decodeIfPresent([String].self, forKey: .granted)) ?? []
        self.enabled = (try c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
        self.storage = try c.decodeIfPresent(String.self, forKey: .storage)
        self.settings = try c.decodeIfPresent(String.self, forKey: .settings)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(packageZip, forKey: .packageZip)
        if !granted.isEmpty {
            try c.encode(granted, forKey: .granted)
        }
        if !enabled {
            try c.encode(enabled, forKey: .enabled)
        }
        try c.encodeIfPresent(storage, forKey: .storage)
        try c.encodeIfPresent(settings, forKey: .settings)
    }
}

/// One web session cookie transferred in a `:pass` payload (mirrors Android `PassCookie`).
public struct PassCookie: Codable, Equatable, Sendable {
    public let name: String
    public let value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }

    /// Parses a `Cookie` header string (`a=1; b=2`) into `PassCookie` entries,
    /// matching Android `PassAndroid.collect`.
    public static func parseCookieHeader(_ header: String) -> [PassCookie] {
        header.split(separator: ";").compactMap { rawPart -> PassCookie? in
            let part = String(rawPart)
            guard let eqIndex = part.firstIndex(of: "=") else { return nil }
            let name = part[..<eqIndex].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            let valueStart = part.index(after: eqIndex)
            let value = part[valueStart...].trimmingCharacters(in: .whitespacesAndNewlines)
            return PassCookie(name: name, value: value)
        }
    }

    /// Formats a `Set-Cookie` header value matching Android `PassAndroid.apply`.
    public func toSetCookieHeader(
        domain: String = ".spotify.com",
        path: String = "/",
        maxAgeSeconds: Int = 31_536_000,
        secure: Bool = true
    ) -> String {
        var header = "\(name)=\(value); Domain=\(domain); Path=\(path); Max-Age=\(maxAgeSeconds)"
        if secure {
            header += "; Secure"
        }
        return header
    }

    /// Builds an `HTTPCookie` suitable for `HTTPCookieStorage` or `WKHTTPCookieStore`.
    public func toHTTPCookie(
        domain: String = ".spotify.com",
        path: String = "/",
        maxAgeSeconds: Int = 31_536_000,
        secure: Bool = true
    ) -> HTTPCookie? {
        var props: [HTTPCookiePropertyKey: Any] = [
            .name: name,
            .value: value,
            .domain: domain,
            .path: path,
            .maximumAge: String(maxAgeSeconds),
        ]
        if secure {
            props[.secure] = "TRUE"
        }
        return HTTPCookie(properties: props)
    }
}

/// Cross-device setup transfer payload (`:pass`, JSON schema version 1).
/// Mirrors Android `app.myspoti.pass.PassPayload`: every field is optional on decode so
/// receivers can consume the parts they understand and ignore unknown keys.
public struct PassPayload: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public let version: Int
    /// Sending device's display name (e.g. `"iPhone 15"`, `"Pixel 8"`).
    public let from: String
    /// App preferences: suite name -> key -> typed value (`b`/`i`/`l`/`f`/`s`/`ss`).
    public let prefs: [String: [String: PassPrefValue]]
    /// Installed extensions with base64 zip packages, grants, enabled state, storage, and settings.
    public let extensions: [PassExtension]
    /// Raw extensions directory tree (`relativePath -> base64 bytes`).
    public let extensionFiles: [String: String]
    /// Web session cookies (e.g. for `spotify.com`).
    public let cookies: [PassCookie]

    public var isSupportedVersion: Bool {
        version == Self.currentVersion
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case from
        case prefs
        case extensions
        case extensionFiles
        case cookies
    }

    public init(
        version: Int = PassPayload.currentVersion,
        from: String = "",
        prefs: [String: [String: PassPrefValue]] = [:],
        extensions: [PassExtension] = [],
        extensionFiles: [String: String] = [:],
        cookies: [PassCookie] = []
    ) {
        self.version = version
        self.from = from
        self.prefs = prefs
        self.extensions = extensions
        self.extensionFiles = extensionFiles
        self.cookies = cookies
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.version = (try c.decodeIfPresent(Int.self, forKey: .version)) ?? Self.currentVersion
        self.from = (try c.decodeIfPresent(String.self, forKey: .from)) ?? ""
        self.prefs = (try c.decodeIfPresent([String: [String: PassPrefValue]].self, forKey: .prefs)) ?? [:]
        self.extensions = (try c.decodeIfPresent([PassExtension].self, forKey: .extensions)) ?? []
        self.extensionFiles = (try c.decodeIfPresent([String: String].self, forKey: .extensionFiles)) ?? [:]
        self.cookies = (try c.decodeIfPresent([PassCookie].self, forKey: .cookies)) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        if !from.isEmpty {
            try c.encode(from, forKey: .from)
        }
        if !prefs.isEmpty {
            try c.encode(prefs, forKey: .prefs)
        }
        if !extensions.isEmpty {
            try c.encode(extensions, forKey: .extensions)
        }
        if !extensionFiles.isEmpty {
            try c.encode(extensionFiles, forKey: .extensionFiles)
        }
        if !cookies.isEmpty {
            try c.encode(cookies, forKey: .cookies)
        }
    }

    // MARK: - Serialization & Filtering Helpers

    /// Encodes this payload to UTF-8 JSON bytes compatible with Android `PassPayload.of(bytes)`.
    public func toJSONBytes(sortedKeys: Bool = false) throws -> Data {
        let encoder = JSONEncoder()
        if sortedKeys {
            encoder.outputFormatting = [.sortedKeys]
        }
        return try encoder.encode(self)
    }

    /// Decodes a `PassPayload` from UTF-8 JSON bytes (compatible with Android `PassPayload.toBytes()`).
    public static func fromJSONBytes(_ data: Data) throws -> PassPayload {
        try JSONDecoder().decode(PassPayload.self, from: data)
    }

    /// Returns a copy with device-local preference suites/keys and unsafe extension file paths stripped.
    public func filteredForTransfer() -> PassPayload {
        PassPayload(
            version: version,
            from: from,
            prefs: PassExclusionFilter.filterPreferences(prefs),
            extensions: extensions,
            extensionFiles: PassExclusionFilter.filterExtensionFiles(extensionFiles),
            cookies: cookies
        )
    }

    /// Builds a filtered `:pass` payload from a `PreferenceStore` plus optional extensions and cookies.
    public static func export(
        from deviceName: String,
        preferenceStore: PreferenceStore,
        extensions: [PassExtension] = [],
        extensionFiles: [String: String] = [:],
        cookies: [PassCookie] = []
    ) -> PassPayload {
        PassPayload(
            version: currentVersion,
            from: deviceName,
            prefs: PassExclusionFilter.filterPreferences(preferenceStore.exportTransferablePreferences()),
            extensions: extensions,
            extensionFiles: PassExclusionFilter.filterExtensionFiles(extensionFiles),
            cookies: cookies
        )
    }

    /// Applies the transferable preferences in this payload into `preferenceStore`, respecting both
    /// `PassExclusionFilter` and `PreferenceSuite` device-local restrictions.
    public func applyPreferences(to preferenceStore: PreferenceStore) {
        preferenceStore.applyTransferablePreferences(PassExclusionFilter.filterPreferences(prefs))
    }

    /// Walks `extensionsDirectory` and collects all transferable files (excluding `cache/` and
    /// `log.txt`) as `relativePath -> base64` entries, matching Android `PassAndroid.collect`.
    public static func collectExtensionFiles(
        from extensionsDirectory: URL,
        fileManager: FileManager = .default
    ) throws -> [String: String] {
        let root = extensionsDirectory.standardizedFileURL
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
            return [:]
        }
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return [:]
        }

        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        var collected: [String: String] = [:]
        for case let fileURL as URL in enumerator {
            let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey])
            guard values.isRegularFile == true else { continue }
            let standardized = fileURL.standardizedFileURL
            guard standardized.path.hasPrefix(rootPrefix) else { continue }
            let relPath = String(standardized.path.dropFirst(rootPrefix.count))
            guard PassExclusionFilter.isExtensionFilePathAllowed(relPath) else { continue }
            let data = try Data(contentsOf: standardized)
            collected[relPath] = data.base64EncodedString()
        }
        return collected
    }

    /// Safely extracts `extensionFiles` into a staging directory (`extensions.passing`) with strict
    /// path-containment checks before replacing `extensionsDirectory`, matching Android `PassAndroid.apply`.
    /// Returns the number of files written.
    @discardableResult
    public func applyExtensionFiles(
        to extensionsDirectory: URL,
        fileManager: FileManager = .default
    ) throws -> Int {
        let safeFiles = PassExclusionFilter.filterExtensionFiles(extensionFiles)
        guard !safeFiles.isEmpty else { return 0 }

        let target = extensionsDirectory.standardizedFileURL
        let parent = target.deletingLastPathComponent()
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)

        let staging = parent.appendingPathComponent("extensions.passing", isDirectory: true).standardizedFileURL
        if fileManager.fileExists(atPath: staging.path) {
            try fileManager.removeItem(at: staging)
        }
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)

        let stagingPrefix = staging.path.hasSuffix("/") ? staging.path : staging.path + "/"
        var writtenCount = 0

        for (relativePath, base64Data) in safeFiles {
            guard PassExclusionFilter.isExtensionFilePathAllowed(relativePath),
                  let bytes = Data(base64Encoded: base64Data) else {
                continue
            }
            let dest = staging.appendingPathComponent(relativePath).standardizedFileURL
            guard dest.path.hasPrefix(stagingPrefix) else {
                continue
            }
            try fileManager.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: dest, options: [.atomic])
            writtenCount += 1
        }

        if fileManager.fileExists(atPath: target.path) {
            try fileManager.removeItem(at: target)
        }
        try fileManager.moveItem(at: staging, to: target)
        return writtenCount
    }
}
