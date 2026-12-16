// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import AudioToolbox
import Foundation

/// A download grant is separate from a playable URL and never goes into pending.json.
struct AuthorizedAudio: Equatable, Sendable {
    let uri: String
    let url: URL
    let quality: String
    let fileExtension: String

    static let formats: Set<String> = ["aac", "mp3", "m4a", "flac", "wav", "aiff", "aif", "caf"]

    static func matches(quality: String, lossless: Bool, sampleRate: Double, bits: UInt32) -> Bool {
        guard sampleRate.isFinite, sampleRate > 0 else { return false }
        switch quality {
        case "SMALL": return !lossless
        case "CD": return lossless && sampleRate >= 44_100 && (bits == 0 || bits >= 16)
        case "HI_RES": return lossless && (bits >= 24 || sampleRate > 48_000)
        default: return false
        }
    }

    init(uri: String, url: URL, quality: String, fileExtension: String) throws {
        let ext = fileExtension.lowercased()
        guard MediaAddress.bareID(uri) != nil, !CatalogRead.spotifyID(uri, kind: "episode"),
              MediaAddress.isPlayable(url), Self.formats.contains(ext),
              ["SMALL", "CD", "HI_RES"].contains(quality) else { throw CoreProviderFailure.invalidRequest }
        self.uri = uri
        self.url = url
        self.quality = quality
        self.fileExtension = ext
    }

    /// Keep the temporary file outside the index until audio validation and cancellation checks pass.
    func write(to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try Task.checkCancellation()
        progress(-1)
        let file: URL
        let access: MediaFileAccess?
        let manager = FileManager.default
        if url.isFileURL {
            access = try MediaFileAccess(url)
            file = url
        } else {
            access = nil
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.urlCredentialStorage = nil
            configuration.urlCache = nil
            configuration.timeoutIntervalForRequest = 30
            let client = URLSession(configuration: configuration)
            defer { client.finishTasksAndInvalidate() }
            let (temporary, response) = try await client.download(for: URLRequest(url: url), delegate: NoRedirect())
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                try? manager.removeItem(at: temporary)
                throw CatalogFailure.http((response as? HTTPURLResponse)?.statusCode ?? 0)
            }
            file = temporary
        }
        defer {
            withExtendedLifetime(access) {}
            if !url.isFileURL { try? manager.removeItem(at: file) }
        }
        try Task.checkCancellation()
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        let length = try input.seekToEnd()
        guard length > 0 else { throw PlaybackFailure.loadingFailed }
        try input.seek(toOffset: 0)
        // Keep the staging file out of the account folder while it can be parked or
        // claimed. Only the manager's uniquely named .dlpart enters that folder.
        let scratch = manager.temporaryDirectory.appendingPathComponent("AstralTransfer-\(UUID().uuidString)")
            .appendingPathExtension(fileExtension)
        guard !manager.fileExists(atPath: scratch.path), manager.createFile(atPath: scratch.path, contents: nil) else {
            throw PlaybackFailure.loadingFailed
        }
        defer { try? manager.removeItem(at: scratch) }
        let output = try FileHandle(forWritingTo: scratch)
        do {
            var count: UInt64 = 0
            while count < length {
                try Task.checkCancellation()
                guard let chunk = try input.read(upToCount: 256 * 1024), !chunk.isEmpty else { throw PlaybackFailure.loadingFailed }
                try output.write(contentsOf: chunk)
                count += UInt64(chunk.count)
                progress(min(0.99, Double(count) / Double(length)))
            }
            try output.close()
        } catch {
            try? output.close()
            throw error
        }
        try Task.checkCancellation()
        let audio: AVAudioFile
        do { audio = try AVAudioFile(forReading: scratch) }
        catch { throw PlaybackFailure.unavailable }
        let format = audio.fileFormat.streamDescription.pointee
        let lossless = [kAudioFormatFLAC, kAudioFormatAppleLossless, kAudioFormatLinearPCM].contains(format.mFormatID)
        guard audio.length > 0, audio.fileFormat.channelCount > 0,
              Self.matches(quality: quality, lossless: lossless, sampleRate: format.mSampleRate,
                           bits: format.mBitsPerChannel) else { throw PlaybackFailure.unavailable }
        // Account switches cancel on the main actor and can move the entire destination
        // directory. Serialize just the final rename with that cancellation boundary.
        try await MainActor.run {
            try Task.checkCancellation()
            try manager.moveItem(at: scratch, to: destination)
        }
        progress(1)
    }
}

#if !SWIFT_PACKAGE
/// Only the owner of the source may supply a rendition. Neither WebKit cookies nor page
/// playback state can be turned into a grant. A restored job needs fresh authorization.
@MainActor
final class DownloadPermissions {
    private var grants: [String: [String: AuthorizedAudio]] = [:]
    private let coordinator: AstralStorageCoordinator
    private var settings: AppSettings { coordinator.settings }

    init(coordinator: AstralStorageCoordinator) {
        self.coordinator = coordinator
    }

    func register(_ audio: AuthorizedAudio, id: String) {
        grants[id, default: [:]][audio.quality] = audio
    }

    func reset() { grants.removeAll() }

    func retainPending(_ ids: Set<String>) {
        grants = grants.filter { ids.contains($0.key) }
    }

    func resolve(_ request: OfflineDownloadRequest) throws -> AuthorizedAudio {
        try Task.checkCancellation()
        let preference = settings.downloadQuality
        guard preference != .off else { throw OfflineDownloadFetchError.unavailable("Downloads are disabled.") }
        let quality = request.quality.isEmpty ? preference.rawValue : request.quality
        let source: AuthorizedAudio?
        if let grant = grants[request.trackId]?[quality] {
            source = grant
        } else if let track = coordinator.localAudio.track(forIdOrPlayKey: request.trackId),
                  track.id == request.trackId, track.title == request.title, track.artist == request.artist,
                  let url = coordinator.importedAudioURL(for: track) {
            // A previously imported file may be reopened after relaunch by its content
            // ID. Never derive download permission from a title/artist search.
            source = try? AuthorizedAudio(uri: track.playKey, url: url, quality: quality,
                                          fileExtension: track.fileExtension)
        } else {
            source = nil
        }
        guard let audio = source else {
            throw OfflineDownloadFetchError.unavailable("No authorized download is available at this quality.")
        }
        guard audio.url.isFileURL || !settings.dataSaverEnabled else {
            throw OfflineDownloadFetchError.unavailable("Turn off Data Saver to download audio.")
        }
        return audio
    }
}

struct CoreOfflineFetcher: OfflineDownloadFetching {
    let permissions: DownloadPermissions

    func fetch(_ request: OfflineDownloadRequest, to destination: URL,
               progress: @escaping @Sendable (Double) -> Void) async throws -> OfflineDownloadFetchResult {
        try Task.checkCancellation()
        let audio = try await permissions.resolve(request)
        do {
            try await audio.write(to: destination, progress: progress)
            try Task.checkCancellation()
        } catch {
            try Task.checkCancellation()
            switch error {
            case CatalogFailure.http(401), CatalogFailure.http(403), CatalogFailure.http(404), CatalogFailure.http(410),
                 PlaybackFailure.unavailable:
                throw OfflineDownloadFetchError.unavailable("The authorized audio is no longer available.")
            default:
                // The manager persists localizedDescription. Keep private file paths and URLs out of it.
                throw PlaybackFailure.loadingFailed
            }
        }
        return OfflineDownloadFetchResult(fileExtension: audio.fileExtension, source: "Authorized audio",
            verified: false, providerId: audio.uri, quality: audio.quality)
    }
}
#endif
