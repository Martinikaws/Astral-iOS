// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import Foundation
import Network

public enum CorePlaybackSource: String, Codable, Sendable {
    case automatic, provider, download, authorized
}

public enum CoreStreamingQuality: String, Sendable {
    case auto, low, normal, high
    case veryHigh = "very_high"

    /// AVPlayer uses this hint for adaptive variants. A fixed stream keeps its original encoding.
    var preferredPeakBitRate: Double {
        switch self {
        case .auto: return 0
        case .low: return 24_000
        case .normal: return 96_000
        case .high: return 160_000
        case .veryHigh: return 320_000
        }
    }

    static func resolve(setting: String, dataSaver: Bool) -> Self {
        dataSaver ? .low : (Self(rawValue: setting) ?? .auto)
    }
}

struct PlaybackChoices {
    let authorized: Bool
    let download: Bool
    let provider: Bool

    func select(_ requested: CorePlaybackSource, requiresDownload: Bool = false) throws -> CorePlaybackSource {
        if requiresDownload && requested == .automatic {
            guard download else { throw PlaybackFailure.unavailable }
            return .download
        }
        switch requested {
        case .automatic:
            if authorized { return .authorized }
            if download { return .download }
            if provider { return .provider }
        case .authorized where authorized: return .authorized
        case .download where download: return .download
        case .provider where provider: return .provider
        default: break
        }
        throw PlaybackFailure.unavailable
    }

    func canRecoverToProvider(requested: CorePlaybackSource, selected: CorePlaybackSource,
                              requiresDownload: Bool) -> Bool {
        provider && !requiresDownload && requested == .automatic && selected == .download
    }
}

enum MediaAddress {
    static func isHTTPS(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil else { return false }
        return true
    }

    static func isPlayable(_ url: URL) -> Bool {
        if url.isFileURL {
            guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
            return (parts.host ?? "").isEmpty || parts.host?.lowercased() == "localhost"
        }
        return isHTTPS(url)
    }

    static func bareID(_ uri: String) -> String? {
        if uri.hasPrefix("local:") {
            let prefix = uri.hasPrefix("local:file:") ? "local:file:" : "local:"
            let id = String(uri.dropFirst(prefix.count))
            if id.utf8.count == 32, id.allSatisfy({ $0.isASCII && $0.isHexDigit }) { return id }
        }
        guard CatalogRead.spotifyID(uri, kind: "track") || CatalogRead.spotifyID(uri, kind: "episode") ||
                uri.hasPrefix("ytmusic:track:") || uri.hasPrefix("astral:offline:") || uri.hasPrefix("local:track:"),
              let tail = uri.split(separator: ":", omittingEmptySubsequences: false).last,
              !tail.isEmpty, tail.utf8.count <= 64,
              tail.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                                   (97...122).contains($0) || $0 == 45 || $0 == 95 }) else { return nil }
        if uri.hasPrefix("ytmusic:track:"), !CatalogRead.validYouTubeID(String(tail)) { return nil }
        guard uri.filter({ $0 == ":" }).count == 2 else { return nil }
        return String(tail)
    }

    /// An import index is metadata, not permission to read an arbitrary file.
    static func managedFile(_ url: URL, in directory: URL, id: String) -> URL? {
        guard url.isFileURL, directory.isFileURL, !url.pathExtension.isEmpty,
              url.deletingPathExtension().lastPathComponent == id,
              url.resolvingSymlinksInPath().standardizedFileURL.deletingLastPathComponent().path ==
                directory.resolvingSymlinksInPath().standardizedFileURL.path,
              FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        return url
    }
}

/// Balance security-scoped access across pauses and release the URL when AVPlayer detaches.
final class MediaFileAccess {
    private let scopedURL: URL?

    init(_ url: URL) throws {
        guard url.isFileURL, MediaAddress.isPlayable(url) else { throw URLError(.unsupportedURL) }
        let acquired = url.startAccessingSecurityScopedResource()
        guard FileManager.default.isReadableFile(atPath: url.path),
              (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            if acquired { url.stopAccessingSecurityScopedResource() }
            throw PlaybackFailure.unavailable
        }
        scopedURL = acquired ? url : nil
    }

    deinit { scopedURL?.stopAccessingSecurityScopedResource() }
}

struct NativeMedia {
    let asset: AVURLAsset
    let owner: AnyObject?
    let streaming: Bool

    init(url: URL) throws {
        guard MediaAddress.isPlayable(url) else { throw URLError(.unsupportedURL) }
        if url.isFileURL { owner = try MediaFileAccess(url) } else { owner = nil }
        asset = AVURLAsset(url: url)
        streaming = !url.isFileURL
    }

    init(asset: AVURLAsset, owner: AnyObject) {
        self.asset = asset
        self.owner = owner
        streaming = false
    }
}

final class PlaybackNetwork: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    var cellular: Bool { monitor.currentPath.usesInterfaceType(.cellular) }
    var online: Bool { monitor.currentPath.status == .satisfied }

    func observe(_ update: @escaping @MainActor @Sendable () -> Void) {
        monitor.pathUpdateHandler = { _ in Task { @MainActor in update() } }
        monitor.start(queue: DispatchQueue(label: "Astral.PlaybackNetwork"))
    }

    deinit { monitor.cancel() }
}
