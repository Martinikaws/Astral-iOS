// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
//
// In-app update notice checker. Fetches a small public JSON manifest
// `{"version":"x.y.z","build":1,"url":"https://..."}` on launch without any auth token,
// compares it against the running app version/build, and stays completely silent if the URL
// constant is nil or unreachable.

import Combine
import Foundation

struct AppUpdateNotice: Equatable, Sendable {
    let version: String
    let build: Int
    let url: URL
}

enum AppUpdateChecker {
    /// Single URL constant for the public update manifest JSON
    /// (`{"version":"x.y.z","build":1,"url":"https://..."}`).
    /// Intentionally `nil` (feature disabled) until hosting is decided; nothing public may be
    /// published yet, and no authentication token may ever be embedded in the app.
    static let manifestURL: URL? = nil

    static let maxManifestBytes: Int = 16_384

    private struct RawManifest: Decodable {
        let version: String
        let build: Int
        let url: String
    }

    /// Parses a dotted numeric version string (e.g. `"1.2.3"` or `"v1.2.3"`) into non-negative integers.
    /// Returns `nil` for empty, malformed, negative, or non-numeric strings.
    static func parseVersionComponents(_ raw: String) -> [Int]? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            let dropped = trimmed.dropFirst()
            if let first = dropped.first, first >= "0" && first <= "9" {
                trimmed = String(dropped)
            }
        }
        guard !trimmed.isEmpty else { return nil }

        let segments = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard !segments.isEmpty else { return nil }

        var components: [Int] = []
        components.reserveCapacity(segments.count)
        for segment in segments {
            guard !segment.isEmpty,
                  segment.allSatisfy({ $0 >= "0" && $0 <= "9" }),
                  let value = Int(segment),
                  value >= 0 else {
                return nil
            }
            components.append(value)
        }
        return components
    }

    /// Pure parser for the update manifest JSON (`{"version":"x.y.z","build":1,"url":"https://..."}`).
    /// Rejects malformed JSON, oversized payloads, invalid versions, negative build numbers,
    /// and non-HTTPS download URLs.
    static func parseNotice(from data: Data) -> AppUpdateNotice? {
        guard !data.isEmpty, data.count <= maxManifestBytes else { return nil }
        guard let raw = try? JSONDecoder().decode(RawManifest.self, from: data) else {
            return nil
        }

        let trimmedVersion = raw.version.trimmingCharacters(in: .whitespacesAndNewlines)
        guard parseVersionComponents(trimmedVersion) != nil else { return nil }
        guard raw.build >= 0 else { return nil }

        let normalizedVersion: String
        if trimmedVersion.hasPrefix("v") || trimmedVersion.hasPrefix("V") {
            normalizedVersion = String(trimmedVersion.dropFirst())
        } else {
            normalizedVersion = trimmedVersion
        }

        let trimmedURL = raw.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmedURL),
              url.scheme?.lowercased() == "https",
              let host = extractHost(from: url),
              !host.isEmpty else {
            return nil
        }

        return AppUpdateNotice(version: normalizedVersion, build: raw.build, url: url)
    }

    /// Pure version/build comparator.
    /// Returns `true` strictly when `(remoteVersion, remoteBuild)` is newer than `(currentVersion, currentBuild)`.
    /// Numeric version segments are compared left-to-right (missing trailing zeros are treated as `0`),
    /// and `build` breaks ties when the version numbers match.
    static func isRemoteNewer(
        remoteVersion: String,
        remoteBuild: Int,
        currentVersion: String,
        currentBuild: Int
    ) -> Bool {
        guard remoteBuild >= 0, currentBuild >= 0 else { return false }
        guard let remoteParts = parseVersionComponents(remoteVersion),
              let currentParts = parseVersionComponents(currentVersion) else {
            return false
        }

        let count = max(remoteParts.count, currentParts.count)
        for index in 0..<count {
            let remoteValue = index < remoteParts.count ? remoteParts[index] : 0
            let currentValue = index < currentParts.count ? currentParts[index] : 0
            if remoteValue != currentValue {
                return remoteValue > currentValue
            }
        }
        return remoteBuild > currentBuild
    }

    /// Parses the manifest JSON and returns the notice only when valid and newer than the running app.
    static func evaluateUpdate(
        data: Data,
        currentVersion: String,
        currentBuild: Int
    ) -> AppUpdateNotice? {
        guard let notice = parseNotice(from: data) else { return nil }
        guard isRemoteNewer(
            remoteVersion: notice.version,
            remoteBuild: notice.build,
            currentVersion: currentVersion,
            currentBuild: currentBuild
        ) else {
            return nil
        }
        return notice
    }

    private static func extractHost(from url: URL) -> String? {
        if #available(iOS 16.0, *) {
            return url.host(percentEncoded: false)
        } else {
            return url.host
        }
    }
}

@MainActor
final class AppUpdateStore: ObservableObject {
    @Published private(set) var availableUpdate: AppUpdateNotice?

    private let manifestURL: URL?
    private let currentVersion: String
    private let currentBuild: Int
    private let defaults: UserDefaults
    private var hasCheckedThisLaunch: Bool = false
    private var checkTask: Task<Void, Never>?

    private static let dismissedReleaseKey = "astral.ui.dismissedUpdateRelease"

    init(
        manifestURL: URL? = AppUpdateChecker.manifestURL,
        bundle: Bundle = .main,
        defaults: UserDefaults = .standard
    ) {
        self.manifestURL = manifestURL
        let bundleVersion = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let bundleBuildString = (bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.currentVersion = (bundleVersion?.isEmpty == false) ? bundleVersion! : "0.0.0"
        self.currentBuild = bundleBuildString.flatMap(Int.init) ?? 0
        self.defaults = defaults
    }

    /// Checks for a newer release once per launch. Immediately returns without network activity when
    /// `manifestURL` is `nil`, and stays silent on any network or decoding failure.
    func checkOnLaunch() {
        guard !hasCheckedThisLaunch else { return }
        hasCheckedThisLaunch = true
        guard let url = manifestURL else { return }

        let runningVersion = currentVersion
        let runningBuild = currentBuild

        checkTask?.cancel()
        checkTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let notice = await Self.fetchUpdateIfNewer(
                from: url,
                currentVersion: runningVersion,
                currentBuild: runningBuild
            )
            guard !Task.isCancelled, let notice else { return }
            let identifier = Self.releaseIdentifier(for: notice)
            guard self.defaults.string(forKey: Self.dismissedReleaseKey) != identifier else { return }
            self.availableUpdate = notice
        }
    }

    func dismissNotice() {
        if let notice = availableUpdate {
            defaults.set(Self.releaseIdentifier(for: notice), forKey: Self.dismissedReleaseKey)
        }
        availableUpdate = nil
    }

    private static func releaseIdentifier(for notice: AppUpdateNotice) -> String {
        "\(notice.version)#\(notice.build)"
    }

    private static func fetchUpdateIfNewer(
        from url: URL,
        currentVersion: String,
        currentBuild: Int
    ) async -> AppUpdateNotice? {
        guard url.scheme?.lowercased() == "https" else { return nil }

        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15

        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard !Task.isCancelled,
                  let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  http.url?.scheme?.lowercased() == "https" else {
                return nil
            }
            if http.expectedContentLength > Int64(AppUpdateChecker.maxManifestBytes) {
                return nil
            }
            var data = Data()
            data.reserveCapacity(min(Int(max(http.expectedContentLength, 0)), AppUpdateChecker.maxManifestBytes))
            for try await byte in bytes {
                if Task.isCancelled || data.count >= AppUpdateChecker.maxManifestBytes {
                    return nil
                }
                data.append(byte)
            }
            return AppUpdateChecker.evaluateUpdate(
                data: data,
                currentVersion: currentVersion,
                currentBuild: currentBuild
            )
        } catch {
            return nil
        }
    }
}
