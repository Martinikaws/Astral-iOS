// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Round 5 — Sideload distribution capabilities and opt-in in-app update notice (switched OFF by default).
// Pure Swift (Foundation only, iOS 15.0+ / macOS 12+ compatible). Zero tokens, zero public URLs.

import Foundation

// MARK: - Sideload Distribution Capabilities

/// Honest platform & signing capability flags for Astral's unsigned sideloaded `.ipa` distribution.
/// UI should hide controls for unsupported capabilities rather than showing broken or fake placeholders.
public enum SideloadDistributionCapabilities {
    /// WidgetKit requires a separate App Extension Bundle ID + App Group entitlement
    /// (`com.apple.security.application-groups`), which free Apple IDs cannot provision reliably
    /// across AltStore/Sideloadly (and interactive WidgetKit buttons require iOS 17.0+).
    /// Lock Screen & Control Center (`MPNowPlayingInfoCenter`) cover Now Playing controls on iOS 15+.
    public static let supportsHomeScreenWidget: Bool = false

    /// CarPlay audio requires Apple approval for `com.apple.developer.carplay-audio` on a paid account.
    public static let supportsCarPlay: Bool = false

    /// watchOS companion requires a separate watchOS target and paired bundle ID.
    public static let supportsWatchCompanion: Bool = false

    /// Lock Screen / Control Center Now Playing card and remote commands work on unsigned sideloaded builds.
    public static let supportsLockScreenNowPlaying: Bool = true

    /// In-app update notice reads a small public JSON manifest ONLY when configured with a non-nil URL.
    public static func isUpdateNoticeEnabled(config: ReleaseUpdateConfig = .disabledByDefault) -> Bool {
        config.manifestURL != nil
    }

    public static let widgetLimitationNote: String =
        "Home-screen widgets are omitted from unsigned sideloaded builds because WidgetKit requires a second App ID and an App Group entitlement that free Apple IDs cannot provision reliably. Use Lock Screen or Control Center controls instead."
}

// MARK: - In-App Update Notice (Off by Default, Silent on Error)

/// Configuration for the optional in-app update notice (replaces Android's APK updater).
/// Defaults to `manifestURL = nil` (switched OFF) until the project decides to publish a public version JSON.
public struct ReleaseUpdateConfig: Equatable, Sendable {
    public let manifestURL: URL?
    public let timeoutSeconds: TimeInterval

    /// Default configuration: switched OFF (zero network requests, nothing public referenced).
    public static let disabledByDefault = ReleaseUpdateConfig(manifestURL: nil)

    public init(manifestURL: URL?, timeoutSeconds: TimeInterval = 6.0) {
        if let url = manifestURL, url.scheme?.lowercased() == "https" {
            self.manifestURL = url
        } else {
            self.manifestURL = nil
        }
        self.timeoutSeconds = max(1.0, min(timeoutSeconds, 15.0))
    }
}

/// Public release version JSON payload (`ios-version.json` when hosted in the future).
/// Contains no tokens or secrets.
public struct ReleaseVersionManifest: Codable, Equatable, Sendable {
    public let latestVersion: String
    public let latestBuild: Int
    public let downloadURL: String
    public let releaseNotes: String?
    public let minIOSVersion: String?

    public init(
        latestVersion: String,
        latestBuild: Int,
        downloadURL: String,
        releaseNotes: String? = nil,
        minIOSVersion: String? = nil
    ) {
        self.latestVersion = latestVersion
        self.latestBuild = latestBuild
        self.downloadURL = downloadURL
        self.releaseNotes = releaseNotes
        self.minIOSVersion = minIOSVersion
    }

    /// Validated HTTPS download link (rejects `http://`, `javascript:`, or malformed URLs).
    public var safeDownloadURL: URL? {
        guard let url = URL(string: downloadURL),
              url.scheme?.lowercased() == "https",
              let host = url.host,
              !host.isEmpty else {
            return nil
        }
        return url
    }
}

public struct ReleaseUpdateNotice: Equatable, Sendable {
    public let latestVersion: String
    public let latestBuild: Int
    public let downloadURL: URL
    public let releaseNotes: String?

    public init(latestVersion: String, latestBuild: Int, downloadURL: URL, releaseNotes: String?) {
        self.latestVersion = latestVersion
        self.latestBuild = latestBuild
        self.downloadURL = downloadURL
        self.releaseNotes = releaseNotes
    }
}

public enum ReleaseUpdateCheckResult: Equatable, Sendable {
    case disabled
    case upToDate
    case updateAvailable(ReleaseUpdateNotice)
    case silentFailure
}

/// Pure-Swift version comparison and silent launch-time update notice checker.
public enum ReleaseUpdateChecker {
    public typealias DataFetcher = @Sendable (URL, TimeInterval) async throws -> Data

    /// Compares dotted numeric version strings (e.g., `"1.1.13"` vs `"1.2.0"`).
    /// Returns `< 0` if `lhs < rhs`, `0` if equal, `> 0` if `lhs > rhs`.
    public static func compareVersions(_ lhs: String, _ rhs: String) -> Int {
        let a = numericComponents(lhs)
        let b = numericComponents(rhs)
        let count = max(a.count, b.count)
        for i in 0..<count {
            let va = i < a.count ? a[i] : 0
            let vb = i < b.count ? b[i] : 0
            if va != vb { return va < vb ? -1 : 1 }
        }
        return 0
    }

    /// Returns `true` when `manifest` is strictly newer than `(currentVersion, currentBuild)`
    /// and carries a valid HTTPS download link.
    public static func isNewer(
        manifest: ReleaseVersionManifest,
        currentVersion: String,
        currentBuild: Int,
        deviceIOSVersion: String? = nil
    ) -> Bool {
        guard manifest.safeDownloadURL != nil else { return false }
        if let minIOS = manifest.minIOSVersion,
           let deviceIOS = deviceIOSVersion,
           compareVersions(deviceIOS, minIOS) < 0 {
            return false
        }
        let cmp = compareVersions(currentVersion, manifest.latestVersion)
        if cmp < 0 { return true }
        if cmp > 0 { return false }
        return manifest.latestBuild > currentBuild
    }

    /// Evaluates a fetched JSON manifest against the installed version.
    /// Always silent (`.silentFailure`) on decode/network errors or non-HTTPS download URLs.
    public static func check(
        config: ReleaseUpdateConfig = .disabledByDefault,
        currentVersion: String,
        currentBuild: Int,
        deviceIOSVersion: String? = nil,
        fetcher: DataFetcher? = nil
    ) async -> ReleaseUpdateCheckResult {
        guard let manifestURL = config.manifestURL else {
            return .disabled
        }
        let fetch = fetcher ?? defaultFetch
        guard let data = try? await fetch(manifestURL, config.timeoutSeconds),
              data.count <= 64 * 1024,
              let manifest = try? JSONDecoder().decode(ReleaseVersionManifest.self, from: data),
              let downloadURL = manifest.safeDownloadURL else {
            return .silentFailure
        }

        if isNewer(
            manifest: manifest,
            currentVersion: currentVersion,
            currentBuild: currentBuild,
            deviceIOSVersion: deviceIOSVersion
        ) {
            return .updateAvailable(ReleaseUpdateNotice(
                latestVersion: manifest.latestVersion,
                latestBuild: manifest.latestBuild,
                downloadURL: downloadURL,
                releaseNotes: manifest.releaseNotes
            ))
        }
        return .upToDate
    }

    private static func defaultFetch(url: URL, timeout: TimeInterval) async throws -> Data {
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    private static func numericComponents(_ version: String) -> [Int] {
        let core = version.split(separator: "-", maxSplits: 1).first.map(String.init) ?? version
        return core.split(separator: ".").map { Int($0.trimmingCharacters(in: .whitespaces)) ?? 0 }
    }
}
