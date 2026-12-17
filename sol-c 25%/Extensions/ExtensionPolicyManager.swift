// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: base/extensions/Updates.kt, Store.kt, and app/extensions/ExtensionRegistry.kt.
// iOS 15.0+ / macOS 12+ compatible (Foundation + Combine + CryptoKit + JavaScriptCore).

import Combine
import Foundation

// MARK: - Update Consent Gate (mirrors Android Updates.kt)

/// What the user accepted when installing or approving an extension update.
/// Future updates are always diffed against this snapshot rather than the last silent version.
public struct ExtensionAcceptedSnapshot: Codable, Equatable, Sendable {
    public let id: String
    public let version: String
    public let versionCode: Int
    public let author: String
    public let repo: String?
    public let actions: [ExtensionActionRequest]
    public let replaces: [String]
    public let conflictsWith: [String]
    public let scriptSHA256: String?
    public let repoId: String?
    public let ownerId: String?

    public init(
        id: String,
        version: String,
        versionCode: Int,
        author: String,
        repo: String? = nil,
        actions: [ExtensionActionRequest] = [],
        replaces: [String] = [],
        conflictsWith: [String] = [],
        scriptSHA256: String? = nil,
        repoId: String? = nil,
        ownerId: String? = nil
    ) {
        self.id = id
        self.version = version
        self.versionCode = versionCode
        self.author = author
        self.repo = repo
        self.actions = actions
        self.replaces = replaces
        self.conflictsWith = conflictsWith
        self.scriptSHA256 = scriptSHA256
        self.repoId = repoId
        self.ownerId = ownerId
    }

    public static func from(
        manifest: ExtensionManifest,
        repo: String? = nil,
        scriptSHA256: String? = nil,
        repoId: String? = nil,
        ownerId: String? = nil
    ) -> ExtensionAcceptedSnapshot {
        ExtensionAcceptedSnapshot(
            id: manifest.id,
            version: manifest.version,
            versionCode: manifest.versionCode,
            author: manifest.author,
            repo: repo,
            actions: manifest.actions,
            replaces: manifest.replaces,
            conflictsWith: manifest.conflictsWith,
            scriptSHA256: scriptSHA256,
            repoId: repoId,
            ownerId: ownerId
        )
    }

    /// True if any declared action is critical/unknown or requests wildcard network hosts.
    public var isSensitive: Bool {
        actions.contains { req in
            guard let action = ExtensionAction(rawValue: req.name) else { return true }
            if action.level == .critical { return true }
            if action == .network && req.hosts.contains(where: { $0 == "*" || $0.hasPrefix("*.") }) {
                return true
            }
            return false
        }
    }

    public func networkHosts() -> [String] {
        actions.first(where: { $0.name == ExtensionAction.network.rawValue })?.hosts ?? []
    }

    public func spotifyRawWrites() -> [String] {
        actions.first(where: { $0.name == ExtensionAction.spotifyRaw.rawValue })?.writes ?? []
    }
}

public struct ExtensionUpdateChange: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Equatable, Sendable {
        case code = "CODE"
        case action = "ACTION"
        case host = "HOST"
        case write = "WRITE"
        case why = "WHY"
        case repo = "REPO"
        case author = "AUTHOR"
        case replaces = "REPLACES"
        case conflicts = "CONFLICTS"
    }

    public let kind: Kind
    public let key: String
    public let why: String
    public let before: String
    public let critical: Bool
    public let addedLines: Int
    public let removedLines: Int

    public init(
        kind: Kind,
        key: String,
        why: String = "",
        before: String = "",
        critical: Bool = false,
        addedLines: Int = 0,
        removedLines: Int = 0
    ) {
        self.kind = kind
        self.key = key
        self.why = why
        self.before = before
        self.critical = critical
        self.addedLines = addedLines
        self.removedLines = removedLines
    }
}

/// Order-blind multiset line count diff between two versions of an extension's text files.
public struct ExtensionCodeDiff: Equatable, Sendable {
    public let added: Int
    public let removed: Int
    public let files: [String]

    public var totalChangedLines: Int { added + removed }

    public init(added: Int, removed: Int, files: [String]) {
        self.added = added
        self.removed = removed
        self.files = files
    }

    public static func compute(old: [String: String], new: [String: String]) -> ExtensionCodeDiff {
        let allNames = Set(old.keys).union(new.keys).sorted()
        var changedFiles: [String] = []
        var added = 0
        var removed = 0

        for name in allNames where old[name] != new[name] {
            changedFiles.append(name)
            var counts: [String: Int] = [:]
            for line in (old[name] ?? "").components(separatedBy: .newlines) {
                counts[line, default: 0] += 1
            }
            for line in (new[name] ?? "").components(separatedBy: .newlines) {
                if let existing = counts[line], existing > 0 {
                    counts[line] = existing - 1
                } else {
                    added += 1
                }
            }
            removed += counts.values.reduce(0, +)
        }
        return ExtensionCodeDiff(added: added, removed: removed, files: changedFiles)
    }
}

public enum ExtensionUpdateDecision: Equatable, Sendable {
    /// Update asks no new permissions/identity changes and passed any holdback delay.
    case apply
    /// Update requires explicit user approval for `changes`.
    case ask([ExtensionUpdateChange])
    /// Repository or owner identity changed; never apply automatically.
    case block(String)
    /// Harmless background update held back until `untilEpochMs` (24h kill-switch window).
    case wait(untilEpochMs: Int64)
}

public enum ExtensionUpdateGate {
    public static let delayMs: Int64 = 24 * 3_600 * 1_000

    public static func identityChange(
        accepted: ExtensionAcceptedSnapshot,
        next: ExtensionAcceptedSnapshot
    ) -> String? {
        if let oldRepo = accepted.repoId, let newRepo = next.repoId, oldRepo != newRepo {
            return "repository id \(oldRepo) -> \(newRepo)"
        }
        if let oldOwner = accepted.ownerId, let newOwner = next.ownerId, oldOwner != newOwner {
            return "owner id \(oldOwner) -> \(newOwner)"
        }
        return nil
    }

    public static func diff(
        accepted: ExtensionAcceptedSnapshot,
        next: ExtensionAcceptedSnapshot
    ) -> [ExtensionUpdateChange] {
        var changes: [ExtensionUpdateChange] = []
        if next.id != accepted.id {
            changes.append(ExtensionUpdateChange(kind: .repo, key: next.id, before: accepted.id, critical: true))
        }
        if let oldRepo = accepted.repo, next.repo != oldRepo {
            changes.append(ExtensionUpdateChange(kind: .repo, key: next.repo ?? "", before: oldRepo, critical: true))
        }
        if next.author.trimmingCharacters(in: .whitespacesAndNewlines) != accepted.author.trimmingCharacters(in: .whitespacesAndNewlines) {
            changes.append(ExtensionUpdateChange(kind: .author, key: next.author, before: accepted.author, critical: true))
        }

        let oldByName = Dictionary(uniqueKeysWithValues: accepted.actions.map { ($0.name, $0) })
        for req in next.actions {
            let action = ExtensionAction(rawValue: req.name)
            if let old = oldByName[req.name] {
                if old.why.trimmingCharacters(in: .whitespacesAndNewlines) != req.why.trimmingCharacters(in: .whitespacesAndNewlines) {
                    changes.append(ExtensionUpdateChange(
                        kind: .why,
                        key: req.name,
                        why: req.why,
                        before: old.why,
                        critical: action?.level == .critical
                    ))
                }
            } else {
                let isCrit = (action == nil)
                    || (action?.level == .critical)
                    || (action == .network && req.hosts.contains("*"))
                changes.append(ExtensionUpdateChange(kind: .action, key: req.name, why: req.why, critical: isCrit))
            }
        }

        let oldHosts = Set(accepted.networkHosts())
        for host in next.networkHosts() where !oldHosts.contains(host) {
            changes.append(ExtensionUpdateChange(kind: .host, key: host, critical: host == "*"))
        }

        let oldWrites = Set(accepted.spotifyRawWrites())
        for write in next.spotifyRawWrites() where !oldWrites.contains(write) {
            changes.append(ExtensionUpdateChange(kind: .write, key: write, critical: true))
        }

        let oldReplaces = Set(accepted.replaces)
        for rep in next.replaces where !oldReplaces.contains(rep) {
            changes.append(ExtensionUpdateChange(kind: .replaces, key: rep))
        }

        let oldConflicts = Set(accepted.conflictsWith)
        for conf in next.conflictsWith where !oldConflicts.contains(conf) {
            changes.append(ExtensionUpdateChange(kind: .conflicts, key: conf))
        }
        return changes
    }

    public static func decide(
        accepted: ExtensionAcceptedSnapshot,
        next: ExtensionAcceptedSnapshot,
        code: ExtensionCodeDiff? = nil,
        firstSeenMs: Int64? = nil,
        nowMs: Int64 = 0
    ) -> ExtensionUpdateDecision {
        if let reason = identityChange(accepted: accepted, next: next) {
            return .block(reason)
        }
        var changes = diff(accepted: accepted, next: next)
        let codeChanged = accepted.scriptSHA256 != nil
            && next.scriptSHA256 != nil
            && accepted.scriptSHA256 != next.scriptSHA256
        if codeChanged && (accepted.isSensitive || next.isSensitive) {
            changes.append(ExtensionUpdateChange(
                kind: .code,
                key: (code?.files ?? []).joined(separator: ", "),
                critical: true,
                addedLines: code?.added ?? 0,
                removedLines: code?.removed ?? 0
            ))
        }
        if !changes.isEmpty {
            return .ask(changes)
        }
        if let firstSeenMs, nowMs - firstSeenMs < delayMs {
            return .wait(untilEpochMs: firstSeenMs + delayMs)
        }
        return .apply
    }
}

// MARK: - BlockList & Repository Index

public struct ExtensionBlockList: Codable, Equatable, Sendable {
    public struct BlockedEntry: Codable, Equatable, Sendable {
        public let id: String
        public let sha256: [String]
        public let reason: String

        public init(id: String, sha256: [String] = [], reason: String = "") {
            self.id = id
            self.sha256 = sha256
            self.reason = reason
        }

        private enum CodingKeys: String, CodingKey {
            case id, sha256, reason
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.id = try c.decode(String.self, forKey: .id)
            self.sha256 = (try c.decodeIfPresent([String].self, forKey: .sha256)) ?? []
            self.reason = (try c.decodeIfPresent(String.self, forKey: .reason)) ?? ""
        }
    }

    public struct FlaggedEntry: Codable, Equatable, Sendable {
        public let id: String
        public let reason: String

        public init(id: String, reason: String = "") {
            self.id = id
            self.reason = reason
        }

        private enum CodingKeys: String, CodingKey {
            case id, reason
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.id = try c.decode(String.self, forKey: .id)
            self.reason = (try c.decodeIfPresent(String.self, forKey: .reason)) ?? ""
        }
    }

    public static let empty = ExtensionBlockList(blocked: [], flagged: [])

    public let blocked: [BlockedEntry]
    public let flagged: [FlaggedEntry]

    public init(blocked: [BlockedEntry] = [], flagged: [FlaggedEntry] = []) {
        self.blocked = blocked
        self.flagged = flagged
    }

    public func blocks(id: String, sha256: String?) -> BlockedEntry? {
        blocked.first { entry in
            guard entry.id == id else { return false }
            if entry.sha256.isEmpty { return true }
            guard let sha256 else { return false }
            return entry.sha256.contains { $0.caseInsensitiveCompare(sha256) == .orderedSame }
        }
    }

    public func flags(id: String) -> FlaggedEntry? {
        flagged.first { $0.id == id }
    }

    public static func parse(_ data: Data) throws -> ExtensionBlockList {
        guard !data.isEmpty else { return .empty }
        return try JSONDecoder().decode(ExtensionBlockList.self, from: data)
    }
}

/// Format-1 extension repository `index.json` (`FEED-EXTENSIONS.md` §7).
public struct ExtensionRepositoryIndex: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let version: String
        public let versionCode: Int
        public let apiVersion: Int
        public let author: String
        public let description: String
        public let actions: [ExtensionActionRequest]
        public let url: String
        public let sha256: String?
        public let category: String?
        public let tags: [String]

        private enum CodingKeys: String, CodingKey {
            case id, name, version, versionCode, apiVersion, author, description, actions, url, sha256, category, tags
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
            self.actions = (try c.decodeIfPresent([ExtensionActionRequest].self, forKey: .actions)) ?? []
            self.url = try c.decode(String.self, forKey: .url)
            self.sha256 = try c.decodeIfPresent(String.self, forKey: .sha256)
            self.category = try c.decodeIfPresent(String.self, forKey: .category)
            self.tags = (try c.decodeIfPresent([String].self, forKey: .tags)) ?? []
        }

        /// Resolves relative or absolute `url` against `baseURL`, accepting public `https://` only.
        public func resolvedDownloadURL(relativeTo baseURL: URL) -> URL? {
            guard let resolved = URL(string: url, relativeTo: baseURL)?.absoluteURL,
                  resolved.scheme?.lowercased() == "https",
                  let host = resolved.host?.lowercased(),
                  !ExtensionNetGuard.isPrivateHost(host) else {
                return nil
            }
            return resolved
        }
    }

    public let format: Int
    public let name: String
    public let extensions: [Entry]

    public static func parse(_ data: Data) throws -> ExtensionRepositoryIndex {
        let index = try JSONDecoder().decode(ExtensionRepositoryIndex.self, from: data)
        guard index.format == 1 else {
            throw ExtensionPackageError.malformedArchive("unsupported repository index format \(index.format)")
        }
        return index
    }
}

// MARK: - Persistent Per-Extension Storage & Live Host

/// Atomic file-backed per-extension key-value storage (`<extensionsRoot>/<id>/storage.json`).
public final class FileExtensionStorage: ExtensionStorage, @unchecked Sendable {
    private let fileURL: URL
    private let lock = NSLock()
    private var values: [String: String]

    public init(fileURL: URL) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            self.values = decoded
        } else {
            self.values = [:]
        }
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
        persistLocked()
    }

    public func remove(key: String) {
        lock.lock()
        defer { lock.unlock() }
        values.removeValue(forKey: key)
        persistLocked()
    }

    public func characterCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return values.reduce(0) { $0 + $1.key.count + $1.value.count }
    }

    public func clearAll() {
        lock.lock()
        defer { lock.unlock() }
        values.removeAll()
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func persistLocked() {
        let parent = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(values) {
            try? data.write(to: fileURL, options: [.atomic])
        }
    }
}

/// Blocks HTTP redirects to private/loopback hosts or non-HTTP(S) schemes during extension requests.
private final class ExtensionHTTPRedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let url = request.url,
              ExtensionNetGuard.validatePublicHTTPURL(url.absoluteString) != nil else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

/// Production `ExtensionHost` backed by persistent per-extension files, SSRF-guarded `URLSession`,
/// and injectable callbacks for Core playback and UI notifications.
public final class LiveExtensionHost: ExtensionHost, @unchecked Sendable {
    public static let maxResponseBytes = 2 * 1024 * 1024

    private let extensionsRoot: URL
    private let lock = NSLock()
    private var storages: [String: FileExtensionStorage] = [:]
    private var settingsCache: [String: [String: String]] = [:]
    private let redirectGuard = ExtensionHTTPRedirectGuard()
    private let session: URLSession

    public var httpTransportOverride: (@Sendable (String, ExtensionHTTPRequest) throws -> ExtensionHTTPResponse)?
    public var nowPlayingProvider: (@Sendable () -> String?)?
    public var localeProvider: @Sendable () -> String
    public var controlHandler: (@Sendable (String, String, Int64?) -> Bool)?
    public var notifyHandler: (@Sendable (String, String) -> Void)?
    public var refreshHandler: (@Sendable (String, String) -> Void)?
    public var pagePostHandler: (@Sendable (String, String) -> Void)?
    public var whenOnlineHandler: (@Sendable (String) -> Void)?
    public var logHandler: (@Sendable (String, String) -> Void)?

    public init(
        extensionsRoot: URL,
        localeProvider: @escaping @Sendable () -> String = { Locale.current.identifier }
    ) {
        self.extensionsRoot = extensionsRoot
        self.localeProvider = localeProvider
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 20
        self.session = URLSession(configuration: config, delegate: redirectGuard, delegateQueue: nil)
    }

    public func setSetting(_ jsonValue: String, forKey key: String, extensionId: String) {
        lock.lock()
        var map = loadSettingsLocked(extensionId: extensionId)
        map[key] = jsonValue
        settingsCache[extensionId] = map
        persistSettingsLocked(map, extensionId: extensionId)
        lock.unlock()
    }

    public func allSettings(extensionId: String) -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        return loadSettingsLocked(extensionId: extensionId)
    }

    public func purgeExtensionData(extensionId: String) {
        lock.lock()
        let existing = storages.removeValue(forKey: extensionId)
        settingsCache.removeValue(forKey: extensionId)
        lock.unlock()
        existing?.clearAll()
    }

    public func http(extensionId: String, request: ExtensionHTTPRequest) throws -> ExtensionHTTPResponse {
        if let override = httpTransportOverride {
            return try override(extensionId, request)
        }
        guard let url = ExtensionNetGuard.validatePublicHTTPURL(request.url) else {
            throw ExtensionRuntimeError.hostBlocked("Blocked URL: \(request.url)")
        }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = request.method
        let timeoutSec = max(1.0, min(15.0, Double(request.timeoutMs ?? 8_000) / 1_000.0))
        urlRequest.timeoutInterval = timeoutSec
        for (k, v) in ExtensionNetGuard.sanitizeHeaders(request.headers) {
            urlRequest.setValue(v, forHTTPHeaderField: k)
        }
        if let body = request.body {
            urlRequest.httpBody = Data(body.utf8)
        }

        let semaphore = DispatchSemaphore(value: 0)
        final class HTTPResultBox: @unchecked Sendable {
            var response: ExtensionHTTPResponse?
            var error: Error?
        }
        let box = HTTPResultBox()

        let task = session.dataTask(with: urlRequest) { data, response, error in
            defer { semaphore.signal() }
            if let error {
                box.error = ExtensionRuntimeError.hostError(error.localizedDescription)
                return
            }
            guard let httpResp = response as? HTTPURLResponse else {
                box.error = ExtensionRuntimeError.hostError("Non-HTTP response")
                return
            }
            let payload = data ?? Data()
            guard payload.count <= Self.maxResponseBytes else {
                box.error = ExtensionRuntimeError.budgetExceeded("HTTP response exceeded 2 MB limit")
                return
            }
            var headers: [String: String] = [:]
            for (k, v) in httpResp.allHeaderFields {
                if let ks = k as? String, let vs = v as? String {
                    headers[ks.lowercased()] = vs
                }
            }
            let bodyText = String(decoding: payload, as: UTF8.self)
            box.response = ExtensionHTTPResponse(status: httpResp.statusCode, headers: headers, body: bodyText)
        }
        task.resume()

        let waitResult = semaphore.wait(timeout: .now() + timeoutSec + 1.0)
        if waitResult == .timedOut {
            task.cancel()
            throw ExtensionRuntimeError.budgetExceeded("HTTP request timed out")
        }
        if let err = box.error { throw err }
        guard let result = box.response else {
            throw ExtensionRuntimeError.hostError("Empty HTTP result")
        }
        return result
    }

    public func log(extensionId: String, message: String) {
        logHandler?(extensionId, message)
    }

    public func storage(extensionId: String) -> any ExtensionStorage {
        lock.lock()
        defer { lock.unlock() }
        if let existing = storages[extensionId] { return existing }
        let url = extensionsRoot
            .appendingPathComponent(extensionId, isDirectory: true)
            .appendingPathComponent("storage.json")
        let created = FileExtensionStorage(fileURL: url)
        storages[extensionId] = created
        return created
    }

    public func setting(extensionId: String, key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return loadSettingsLocked(extensionId: extensionId)[key]
    }

    public func nowPlayingJSON() -> String? { nowPlayingProvider?() }
    public func localeTag() -> String { localeProvider() }
    public func control(extensionId: String, action: String, argumentMs: Int64?) -> Bool {
        controlHandler?(extensionId, action, argumentMs) ?? false
    }
    public func notify(extensionId: String, text: String) { notifyHandler?(extensionId, text) }
    public func refresh(extensionId: String, surface: String) { refreshHandler?(extensionId, surface) }
    public func postToPage(extensionId: String, json: String) { pagePostHandler?(extensionId, json) }
    public func whenOnline(extensionId: String) { whenOnlineHandler?(extensionId) }

    private func settingsURL(extensionId: String) -> URL {
        extensionsRoot
            .appendingPathComponent(extensionId, isDirectory: true)
            .appendingPathComponent("settings.json")
    }

    private func loadSettingsLocked(extensionId: String) -> [String: String] {
        if let cached = settingsCache[extensionId] { return cached }
        let url = settingsURL(extensionId: extensionId)
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            settingsCache[extensionId] = decoded
            return decoded
        }
        return [:]
    }

    private func persistSettingsLocked(_ map: [String: String], extensionId: String) {
        let url = settingsURL(extensionId: extensionId)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(map) {
            try? data.write(to: url, options: [.atomic])
        }
    }
}

// MARK: - Installed Extension Record, Install Plan & Policy Manager

public struct InstalledExtensionRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let manifest: ExtensionManifest
    public var enabled: Bool
    public var grantedActions: Set<ExtensionAction>
    public let packageSHA256: String
    public let scriptSHA256: String
    public let installedAtMs: Int64
    public var updatedAtMs: Int64
    public var sourceRepo: String?
    public var repoId: String?
    public var ownerId: String?
    public var acceptedSnapshot: ExtensionAcceptedSnapshot
    public var disabledReason: String?

    public init(
        id: String,
        manifest: ExtensionManifest,
        enabled: Bool,
        grantedActions: Set<ExtensionAction>,
        packageSHA256: String,
        scriptSHA256: String,
        installedAtMs: Int64,
        updatedAtMs: Int64,
        sourceRepo: String? = nil,
        repoId: String? = nil,
        ownerId: String? = nil,
        acceptedSnapshot: ExtensionAcceptedSnapshot,
        disabledReason: String? = nil
    ) {
        self.id = id
        self.manifest = manifest
        self.enabled = enabled
        self.grantedActions = grantedActions
        self.packageSHA256 = packageSHA256
        self.scriptSHA256 = scriptSHA256
        self.installedAtMs = installedAtMs
        self.updatedAtMs = updatedAtMs
        self.sourceRepo = sourceRepo
        self.repoId = repoId
        self.ownerId = ownerId
        self.acceptedSnapshot = acceptedSnapshot
        self.disabledReason = disabledReason
    }
}

/// Pre-install review payload surfaced to Agy1's permission consent & theme preview UI.
public struct ExtensionInstallPlan: Equatable, Sendable {
    public let package: ExtensionPackage
    public let styleWarnings: [String]
    public let isUpgrade: Bool
    public let updateDecision: ExtensionUpdateDecision?
    public let conflictingInstalledIds: [String]
    public let replacedInstalledIds: [String]
    public let blockReason: String?
    public let sourceRepo: String?
    public let repoId: String?
    public let ownerId: String?

    public var isBlocked: Bool { blockReason != nil }
    public var isCritical: Bool { package.manifest.isCritical }
}

public enum ExtensionPolicyError: Error, Equatable, Sendable {
    case blocked(String)
    case updateBlocked(String)
    case notInstalled(String)
    case extensionDisabled(String)
    case conflictActive([String])
    case storageFailure(String)
}

private struct ExtensionRegistryFile: Codable {
    var version: Int = 1
    var records: [InstalledExtensionRecord]
    var areaPriority: [String: [String]]
}

/// Owns the full extension & custom theme lifecycle: staging/consent review, atomic persistence,
/// conflict & replacement enforcement, blocklist kill-switch, lazy JavaScriptCore runtimes with
/// timeout circuit-breaking, and live theme composition via `ExtensionThemeCoordinator`.
@MainActor
public final class ExtensionPolicyManager: ObservableObject {
    @Published public private(set) var records: [InstalledExtensionRecord] = []
    @Published public private(set) var areaPriority: [String: [String]] = [:]
    @Published public private(set) var blockList: ExtensionBlockList = .empty

    public let extensionsRoot: URL
    public let host: LiveExtensionHost
    public let themeCoordinator: ExtensionThemeCoordinator

    private var runtimes: [String: ExtensionRuntime] = [:]
    private let fileManager: FileManager
    private let clockMs: @Sendable () -> Int64
    private var registryURL: URL { extensionsRoot.appendingPathComponent("registry.json") }

    public init(
        extensionsRoot: URL,
        host: LiveExtensionHost? = nil,
        themeCoordinator: ExtensionThemeCoordinator? = nil,
        fileManager: FileManager = .default,
        clockMs: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1_000) }
    ) {
        self.extensionsRoot = extensionsRoot
        self.host = host ?? LiveExtensionHost(extensionsRoot: extensionsRoot)
        let themeCoordinator = themeCoordinator ?? ExtensionThemeCoordinator()
        self.themeCoordinator = themeCoordinator
        self.fileManager = fileManager
        self.clockMs = clockMs
        loadRegistry()
        syncThemes()
    }

    // MARK: - Staging & Installation

    public func stage(
        zipData: Data,
        sourceRepo: String? = nil,
        repoId: String? = nil,
        ownerId: String? = nil
    ) throws -> ExtensionInstallPlan {
        let pkg = try ExtensionPackage.read(zipData: zipData)
        return buildPlan(package: pkg, sourceRepo: sourceRepo, repoId: repoId, ownerId: ownerId)
    }

    public func stageThemeJSON(
        _ data: Data,
        sourceRepo: String? = nil
    ) throws -> ExtensionInstallPlan {
        let pkg = try ExtensionPackage.readThemeJSON(data)
        return buildPlan(package: pkg, sourceRepo: sourceRepo, repoId: nil, ownerId: nil)
    }

    private func buildPlan(
        package: ExtensionPackage,
        sourceRepo: String?,
        repoId: String?,
        ownerId: String?
    ) -> ExtensionInstallPlan {
        let manifest = package.manifest
        let existing = records.first(where: { $0.id == manifest.id })
        let blocked = blockList.blocks(id: manifest.id, sha256: package.packageSHA256)

        var decision: ExtensionUpdateDecision?
        if let existing {
            let nextSnapshot = ExtensionAcceptedSnapshot.from(
                manifest: manifest,
                repo: sourceRepo,
                scriptSHA256: package.scriptSHA256,
                repoId: repoId,
                ownerId: ownerId
            )
            let oldScript = (try? loadScript(for: existing)) ?? ""
            let diff = ExtensionCodeDiff.compute(
                old: [existing.manifest.main: oldScript],
                new: [manifest.main: package.script]
            )
            decision = ExtensionUpdateGate.decide(
                accepted: existing.acceptedSnapshot,
                next: nextSnapshot,
                code: diff
            )
        }

        let conflicts = records
            .filter { rec in
                rec.id != manifest.id
                    && rec.enabled
                    && (manifest.conflictsWith.contains(rec.id) || rec.manifest.conflictsWith.contains(manifest.id))
            }
            .map(\.id)

        let replaced = records
            .filter { $0.id != manifest.id && manifest.replaces.contains($0.id) }
            .map(\.id)

        return ExtensionInstallPlan(
            package: package,
            styleWarnings: manifest.ui?.warnings() ?? [],
            isUpgrade: existing != nil,
            updateDecision: decision,
            conflictingInstalledIds: conflicts,
            replacedInstalledIds: replaced,
            blockReason: blocked?.reason.isEmpty == false ? blocked?.reason : (blocked != nil ? "Blocked by safety list" : nil),
            sourceRepo: sourceRepo,
            repoId: repoId,
            ownerId: ownerId
        )
    }

    @discardableResult
    public func install(
        plan: ExtensionInstallPlan,
        grantedActions: Set<ExtensionAction>? = nil,
        enableImmediately: Bool = true
    ) throws -> InstalledExtensionRecord {
        if let reason = plan.blockReason {
            throw ExtensionPolicyError.blocked(reason)
        }
        if case .block(let reason)? = plan.updateDecision {
            throw ExtensionPolicyError.updateBlocked(reason)
        }

        let pkg = plan.package
        let manifest = pkg.manifest
        let dir = extensionsRoot.appendingPathComponent(manifest.id, isDirectory: true)
        do {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(pkg.manifestJSON.utf8).write(to: dir.appendingPathComponent("manifest.json"), options: [.atomic])
            try Data(pkg.script.utf8).write(to: dir.appendingPathComponent(manifest.main), options: [.atomic])
            if let iconData = pkg.iconData {
                let iconName = manifest.icon ?? "icon.png"
                try iconData.write(to: dir.appendingPathComponent(iconName), options: [.atomic])
            }
        } catch {
            throw ExtensionPolicyError.storageFailure(error.localizedDescription)
        }

        // Disable replaced extensions and any active conflicting extensions.
        for idx in records.indices {
            let otherId = records[idx].id
            guard otherId != manifest.id else { continue }
            if manifest.replaces.contains(otherId) && records[idx].enabled {
                records[idx].enabled = false
                records[idx].disabledReason = "Replaced by \(manifest.name)"
                closeRuntime(for: otherId)
            } else if enableImmediately && (manifest.conflictsWith.contains(otherId) || records[idx].manifest.conflictsWith.contains(manifest.id)) && records[idx].enabled {
                records[idx].enabled = false
                records[idx].disabledReason = "Conflicts with \(manifest.name)"
                closeRuntime(for: otherId)
            }
        }

        let now = clockMs()
        let allowedGrants = (grantedActions ?? manifest.declaredActions).intersection(manifest.declaredActions)
        let snapshot = ExtensionAcceptedSnapshot.from(
            manifest: manifest,
            repo: plan.sourceRepo,
            scriptSHA256: pkg.scriptSHA256,
            repoId: plan.repoId,
            ownerId: plan.ownerId
        )

        let existingIndex = records.firstIndex(where: { $0.id == manifest.id })
        let installedAt = existingIndex.map { records[$0].installedAtMs } ?? now
        let record = InstalledExtensionRecord(
            id: manifest.id,
            manifest: manifest,
            enabled: enableImmediately,
            grantedActions: allowedGrants,
            packageSHA256: pkg.packageSHA256,
            scriptSHA256: pkg.scriptSHA256,
            installedAtMs: installedAt,
            updatedAtMs: now,
            sourceRepo: plan.sourceRepo,
            repoId: plan.repoId,
            ownerId: plan.ownerId,
            acceptedSnapshot: snapshot,
            disabledReason: nil
        )

        closeRuntime(for: manifest.id)
        if let idx = existingIndex {
            records[idx] = record
        } else {
            records.append(record)
        }

        saveRegistry()
        syncThemes()
        return record
    }

    // MARK: - Enable / Disable / Grants / Priority / BlockList / Uninstall

    public func setEnabled(_ enabled: Bool, id: String) throws {
        guard let idx = records.firstIndex(where: { $0.id == id }) else {
            throw ExtensionPolicyError.notInstalled(id)
        }
        if enabled {
            if let blocked = blockList.blocks(id: id, sha256: records[idx].packageSHA256) {
                throw ExtensionPolicyError.blocked(blocked.reason.isEmpty ? "Blocked by safety list" : blocked.reason)
            }
            let manifest = records[idx].manifest
            let activeConflicts = records
                .filter { $0.id != id && $0.enabled && (manifest.conflictsWith.contains($0.id) || $0.manifest.conflictsWith.contains(id)) }
                .map(\.id)
            guard activeConflicts.isEmpty else {
                throw ExtensionPolicyError.conflictActive(activeConflicts)
            }
            records[idx].enabled = true
            records[idx].disabledReason = nil
        } else {
            records[idx].enabled = false
            closeRuntime(for: id)
        }
        saveRegistry()
        syncThemes()
    }

    public func updateGrants(_ grants: Set<ExtensionAction>, id: String) throws {
        guard let idx = records.firstIndex(where: { $0.id == id }) else {
            throw ExtensionPolicyError.notInstalled(id)
        }
        records[idx].grantedActions = grants.intersection(records[idx].manifest.declaredActions)
        closeRuntime(for: id)
        saveRegistry()
        syncThemes()
    }

    public func setPriorityOrder(_ orderedIds: [String], for area: ExtensionArea) {
        areaPriority[area.rawValue] = orderedIds
        saveRegistry()
        if area == .other {
            syncThemes()
        }
    }

    /// Applies an updated safety blocklist, immediately disabling any matching installed extensions.
    @discardableResult
    public func applyBlockList(_ list: ExtensionBlockList) -> [String] {
        self.blockList = list
        var newlyDisabled: [String] = []
        for idx in records.indices {
            if let blocked = list.blocks(id: records[idx].id, sha256: records[idx].packageSHA256) {
                if records[idx].enabled {
                    records[idx].enabled = false
                    records[idx].disabledReason = blocked.reason.isEmpty ? "Disabled by safety blocklist" : blocked.reason
                    closeRuntime(for: records[idx].id)
                    newlyDisabled.append(records[idx].id)
                }
            }
        }
        if !newlyDisabled.isEmpty {
            saveRegistry()
            syncThemes()
        }
        return newlyDisabled
    }

    public func uninstall(id: String) {
        closeRuntime(for: id)
        host.purgeExtensionData(extensionId: id)
        records.removeAll { $0.id == id }
        for (areaKey, list) in areaPriority {
            areaPriority[areaKey] = list.filter { $0 != id }
        }
        let dir = extensionsRoot.appendingPathComponent(id, isDirectory: true)
        try? fileManager.removeItem(at: dir)
        if themeCoordinator.previewingThemeId == id {
            themeCoordinator.endPreview()
        }
        saveRegistry()
        syncThemes()
    }

    // MARK: - Priority Ordering & Theme Sync

    public func orderedEnabledRecords(for area: ExtensionArea, requiring action: ExtensionAction) -> [InstalledExtensionRecord] {
        let matching = records.filter { $0.enabled && $0.grantedActions.contains(action) && $0.manifest.declares(action) }
        let order = areaPriority[area.rawValue] ?? []
        let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
        return matching.sorted { a, b in
            let ra = rank[a.id] ?? Int.max
            let rb = rank[b.id] ?? Int.max
            if ra != rb { return ra < rb }
            return a.installedAtMs < b.installedAtMs
        }
    }

    private func syncThemes() {
        let ordered = orderedEnabledRecords(for: .other, requiring: .uiStyle)
        let styles: [(extensionId: String, style: ExtensionUIStyle)] = ordered.compactMap { rec in
            guard let ui = rec.manifest.ui else { return nil }
            return (rec.id, ui)
        }
        themeCoordinator.updateInstalledThemes(styles)
    }

    // MARK: - Runtime Lifecycle & Hook Dispatch

    public func runtime(for id: String) throws -> ExtensionRuntime {
        guard let record = records.first(where: { $0.id == id }) else {
            throw ExtensionPolicyError.notInstalled(id)
        }
        guard record.enabled else {
            throw ExtensionPolicyError.extensionDisabled(record.disabledReason ?? "Extension is disabled")
        }
        if let existing = runtimes[id] {
            return existing
        }
        let script = try loadScript(for: record)
        let rt = try ExtensionRuntime(
            manifest: record.manifest,
            sourceCode: script,
            grantedActions: record.grantedActions,
            host: host
        )
        runtimes[id] = rt
        return rt
    }

    /// Invokes a hook on a single enabled extension with automatic circuit-breaking if a timeout poisons its runtime.
    public func callHook(
        _ hook: ExtensionHook,
        extensionId: String,
        inputJSON: String = "null",
        budget: ExtensionExecutionBudget? = nil
    ) throws -> String? {
        do {
            let rt = try runtime(for: extensionId)
            return try rt.callHook(hook, inputJSON: inputJSON, budget: budget)
        } catch let error as ExtensionRuntimeError {
            if case .budgetExceeded(let msg) = error, msg.contains("timed out") || msg.contains("disabled") {
                disableAfterPoison(extensionId: extensionId, reason: "Disabled after exceeding execution budget")
            }
            throw error
        }
    }

    /// Queries enabled `lyrics.provide` extensions in priority order, returning the first non-nil result.
    public func dispatchLyricsHook(track: ExtensionTrackInfo) -> ExtensionLyricsResult? {
        guard let input = try? track.toJSONString() else { return nil }
        for rec in orderedEnabledRecords(for: .lyrics, requiring: .lyricsProvide) {
            if let output = try? callHook(.lyrics, extensionId: rec.id, inputJSON: input),
               let parsed = try? ExtensionLyricsResult.parse(json: output, fallbackProvider: rec.manifest.name) {
                return parsed
            }
        }
        return nil
    }

    /// Queries enabled `audio.source` extensions in priority order, returning the first valid public stream.
    public func dispatchAudioSourceHook(track: ExtensionTrackInfo, ahead: Bool = false) -> ExtensionAudioStream? {
        guard let trackData = try? JSONEncoder().encode(track),
              var obj = (try? JSONSerialization.jsonObject(with: trackData) as? [String: Any]) else {
            return nil
        }
        obj["ahead"] = ahead
        guard let inputData = try? JSONSerialization.data(withJSONObject: obj) else { return nil }
        let input = String(decoding: inputData, as: UTF8.self)
        for rec in orderedEnabledRecords(for: .audio, requiring: .audioSource) {
            if let output = try? callHook(.audioSource, extensionId: rec.id, inputJSON: input),
               let stream = try? ExtensionAudioStream.parse(json: output, providerId: rec.id) {
                return stream
            }
        }
        return nil
    }

    public func closeAllRuntimes() {
        for rt in runtimes.values {
            rt.close()
        }
        runtimes.removeAll()
    }

    private func closeRuntime(for id: String) {
        runtimes.removeValue(forKey: id)?.close()
    }

    private func disableAfterPoison(extensionId: String, reason: String) {
        closeRuntime(for: extensionId)
        if let idx = records.firstIndex(where: { $0.id == extensionId }) {
            records[idx].enabled = false
            records[idx].disabledReason = reason
            saveRegistry()
            syncThemes()
        }
    }

    private func loadScript(for record: InstalledExtensionRecord) throws -> String {
        let url = extensionsRoot
            .appendingPathComponent(record.id, isDirectory: true)
            .appendingPathComponent(record.manifest.main)
        do {
            let data = try Data(contentsOf: url)
            guard let text = String(data: data, encoding: .utf8) else {
                throw ExtensionPolicyError.storageFailure("Invalid UTF-8 in \(record.manifest.main)")
            }
            return text
        } catch let err as ExtensionPolicyError {
            throw err
        } catch {
            throw ExtensionPolicyError.storageFailure(error.localizedDescription)
        }
    }

    // MARK: - Registry Persistence (Atomic + .bak)

    private func loadRegistry() {
        let candidates = [registryURL, registryURL.appendingPathExtension("bak")]
        for url in candidates {
            guard let data = try? Data(contentsOf: url),
                  let decoded = try? JSONDecoder().decode(ExtensionRegistryFile.self, from: data) else {
                continue
            }
            self.records = decoded.records
            self.areaPriority = decoded.areaPriority
            return
        }
        self.records = []
        self.areaPriority = [:]
    }

    private func saveRegistry() {
        do {
            try fileManager.createDirectory(at: extensionsRoot, withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: registryURL.path),
               let existing = try? Data(contentsOf: registryURL) {
                try? existing.write(to: registryURL.appendingPathExtension("bak"), options: [.atomic])
            }
            let payload = ExtensionRegistryFile(records: records, areaPriority: areaPriority)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(payload)
            try data.write(to: registryURL, options: [.atomic])
        } catch {
            // Non-fatal in memory; caller state remains consistent.
        }
    }
}
