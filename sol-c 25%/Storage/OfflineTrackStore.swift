// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: data/offline/OfflineStore.kt and data/offline/OfflineAccounts.kt.

import Combine
import CryptoKit
import Foundation

/// Whether an offline entry is a music track or a podcast episode.
public enum OfflineTrackKind: String, Codable, Equatable, Sendable {
    case music = "MUSIC"
    case podcast = "PODCAST"
}

/// Metadata for a track or podcast episode stored in private app storage.
/// JSON field names match Android `OfflineTrack` for schema parity.
public struct OfflineTrack: Codable, Equatable, Identifiable, Sendable {
    public let trackId: String
    public let title: String
    public let artist: String
    public let album: String
    public let albumId: String
    public let durationMs: Int64
    public let coverUrl: String
    /// Filename inside `offline/audio/`.
    public let file: String
    /// Filename inside `offline/covers/`, or empty if cover was not fetched.
    public let cover: String
    /// Provider name (e.g. `"Tidal"`, `"Qobuz"`, `"podcast"`).
    public let source: String
    public let verified: Bool
    public let bytes: Int64
    public let addedAt: Int64
    public let kind: OfflineTrackKind
    public let providerId: String?
    public let extensionQuality: String?

    public var id: String { trackId }
    public var isEpisode: Bool { kind == .podcast }

    public init(
        trackId: String,
        title: String,
        artist: String,
        album: String = "",
        albumId: String = "",
        durationMs: Int64 = 0,
        coverUrl: String = "",
        file: String,
        cover: String = "",
        source: String = "",
        verified: Bool = false,
        bytes: Int64 = 0,
        addedAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        kind: OfflineTrackKind = .music,
        providerId: String? = nil,
        extensionQuality: String? = nil
    ) {
        self.trackId = trackId
        self.title = title
        self.artist = artist
        self.album = album
        self.albumId = albumId
        self.durationMs = durationMs
        self.coverUrl = coverUrl
        self.file = file
        self.cover = cover
        self.source = source
        self.verified = verified
        self.bytes = bytes
        self.addedAt = addedAt
        self.kind = kind
        self.providerId = providerId
        self.extensionQuality = extensionQuality
    }

    private enum CodingKeys: String, CodingKey {
        case trackId = "id"
        case title
        case artist
        case album
        case albumId
        case durationMs = "duration"
        case coverUrl
        case file
        case cover
        case source
        case verified
        case bytes
        case addedAt = "added"
        case kind
        case providerId
        case extensionQuality = "extQuality"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.trackId = try c.decode(String.self, forKey: .trackId)
        self.title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        self.artist = (try? c.decodeIfPresent(String.self, forKey: .artist)) ?? ""
        self.album = (try? c.decodeIfPresent(String.self, forKey: .album)) ?? ""
        self.albumId = (try? c.decodeIfPresent(String.self, forKey: .albumId)) ?? ""
        self.durationMs = (try? c.decodeIfPresent(Int64.self, forKey: .durationMs)) ?? 0
        self.coverUrl = (try? c.decodeIfPresent(String.self, forKey: .coverUrl)) ?? ""
        self.file = try c.decode(String.self, forKey: .file)
        self.cover = (try? c.decodeIfPresent(String.self, forKey: .cover)) ?? ""
        self.source = (try? c.decodeIfPresent(String.self, forKey: .source)) ?? ""
        self.verified = (try? c.decodeIfPresent(Bool.self, forKey: .verified)) ?? false
        self.bytes = (try? c.decodeIfPresent(Int64.self, forKey: .bytes)) ?? 0
        self.addedAt = (try? c.decodeIfPresent(Int64.self, forKey: .addedAt)) ?? 0
        let rawKind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? ""
        self.kind = OfflineTrackKind(rawValue: rawKind) ?? .music
        let rawProvider = (try? c.decodeIfPresent(String.self, forKey: .providerId)) ?? ""
        self.providerId = rawProvider.isEmpty ? nil : rawProvider
        let rawQuality = (try? c.decodeIfPresent(String.self, forKey: .extensionQuality)) ?? ""
        self.extensionQuality = rawQuality.isEmpty ? nil : rawQuality
    }
}

/// Download progress state for UI badges and download queues.
public enum OfflineDownloadStatus: Equatable, Sendable {
    case queued
    /// `progress` in `0...1`, or `-1` while resolving/verifying source.
    case downloading(progress: Float)
    case done
    case unavailable
    case failed
}

/// Result of claiming an account's offline downloads folder.
public enum OfflineAccountClaimResult: Equatable, Sendable {
    case ready
    case notCleared
    case notBroughtBack
}

/// Manages downloaded tracks, covers, offline lyrics files, corruption-safe index recovery,
/// and per-account parking/claiming (`offline/` and `offline-accounts/<key>/`).
///
/// Thread-safe via `NSLock`; notifies SwiftUI observers on the main thread via `objectWillChange`.
public final class OfflineTrackStore: ObservableObject, @unchecked Sendable {
    public let objectWillChange = ObservableObjectPublisher()

    private let directories: StorageDirectories
    private let fileManager: FileManager
    private let lock = NSLock()

    private var tracksMap: [String: OfflineTrack] = [:]
    private var statusMap: [String: OfflineDownloadStatus] = [:]
    private var notAnsweringMap: [String: String] = [:]

    public var rootDir: URL { directories.offlineRoot }
    public var audioDir: URL { rootDir.appendingPathComponent("audio", isDirectory: true) }
    public var coverDir: URL { rootDir.appendingPathComponent("covers", isDirectory: true) }
    public var lyricsDir: URL { rootDir.appendingPathComponent("lyrics", isDirectory: true) }
    public var recoveredDir: URL { rootDir.appendingPathComponent("recovered", isDirectory: true) }
    public var tmpDir: URL { rootDir.appendingPathComponent("tmp", isDirectory: true) }
    public var indexFile: URL { rootDir.appendingPathComponent("index.json") }
    public var backupFile: URL { rootDir.appendingPathComponent("index.json.bak") }
    public var pendingFile: URL { rootDir.appendingPathComponent("pending.json") }
    public var podcastPendingFile: URL { rootDir.appendingPathComponent("podcasts-pending.json") }
    private var ownerFile: URL { rootDir.appendingPathComponent("owner") }

    public init(directories: StorageDirectories, fileManager: FileManager = .default) {
        self.directories = directories
        self.fileManager = fileManager
    }

    // MARK: - Snapshot accessors

    public var tracks: [String: OfflineTrack] {
        lock.withSync { tracksMap }
    }

    public var statuses: [String: OfflineDownloadStatus] {
        lock.withSync { statusMap }
    }

    public var notAnsweringReasons: [String: String] {
        lock.withSync { notAnsweringMap }
    }

    /// Downloaded tracks ordered newest first.
    public func list() -> [OfflineTrack] {
        lock.withSync {
            tracksMap.values.sorted { $0.addedAt > $1.addedAt }
        }
    }

    public func isDownloaded(_ trackId: String) -> Bool {
        guard !trackId.isEmpty else { return false }
        return lock.withSync { tracksMap[trackId] != nil }
    }

    public func track(for trackId: String) -> OfflineTrack? {
        lock.withSync { tracksMap[trackId] }
    }

    public func statusOf(_ trackId: String) -> OfflineDownloadStatus? {
        lock.withSync {
            if !trackId.isEmpty, tracksMap[trackId] != nil {
                return .done
            }
            return statusMap[trackId]
        }
    }

    public func totalBytes() -> Int64 {
        lock.withSync { tracksMap.values.reduce(0) { $0 + $1.bytes } }
    }

    // MARK: - File path helpers

    public func audioFileURL(for track: OfflineTrack) -> URL {
        let safeFile = Self.isSafeLeafFileName(track.file) ? track.file : URL(fileURLWithPath: track.file).lastPathComponent
        return audioDir.appendingPathComponent(safeFile)
    }

    public func coverFileURL(for track: OfflineTrack) -> URL? {
        guard Self.isSafeLeafFileName(track.cover) else { return nil }
        let url = coverDir.appendingPathComponent(track.cover)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    public func lyricsFileURL(for trackId: String) -> URL? {
        guard SafeFileStore.isSafeAlphanumericID(trackId) else { return nil }
        return lyricsDir.appendingPathComponent("\(trackId).json")
    }

    // MARK: - Load & recovery

    /// Loads `index.json` (or falls back to `index.json.bak` if corrupt).
    /// Only sweeps unlisted files when `index.json` itself is read completely;
    /// otherwise preserves unlisted files under `recovered/` so downloads are never lost.
    @discardableResult
    public func load() -> [URL] {
        let result: [URL] = lock.withSync {
            tracksMap.removeAll()
            try? fileManager.createDirectory(at: audioDir, withIntermediateDirectories: true)
            try? fileManager.createDirectory(at: coverDir, withIntermediateDirectories: true)
            try? fileManager.createDirectory(at: lyricsDir, withIntermediateDirectories: true)
            try? SafeFileStore.setExcludedFromBackup(true, at: rootDir)

            let read: IndexRead?
            if let primary = readIndexLocked(at: indexFile) {
                read = primary
            } else {
                if fileManager.fileExists(atPath: indexFile.path) {
                    let ts = Int64(Date().timeIntervalSince1970 * 1000)
                    let corruptCopy = rootDir.appendingPathComponent("index.corrupt-\(ts).json")
                    try? fileManager.copyItem(at: indexFile, to: corruptCopy)
                }
                read = readIndexLocked(at: backupFile)
            }

            let list = read?.tracks ?? []
            let kept = list.filter { track in
                Self.isSafeLeafFileName(track.file)
                    && fileManager.fileExists(atPath: audioDir.appendingPathComponent(track.file).path)
            }
            for track in kept {
                tracksMap[track.trackId] = track
            }

            let keptAudioNames = Set(kept.map(\.file))
            let keptCoverNames = Set(kept.map(\.cover).filter { Self.isSafeLeafFileName($0) })
            let keptLyricsNames = Set(kept.compactMap { track -> String? in
                SafeFileStore.isSafeAlphanumericID(track.trackId) ? "\(track.trackId).json" : nil
            })

            if let read, read.complete, read.file == indexFile {
                if kept.count != list.count {
                    writeIndexLocked()
                }
                sweepUnlistedLocked(in: audioDir, keeping: keptAudioNames)
                sweepUnlistedLocked(in: coverDir, keeping: keptCoverNames)
                sweepUnlistedLocked(in: lyricsDir, keeping: keptLyricsNames)
            } else {
                keepAsideUnlistedLocked(
                    from: audioDir,
                    keeping: keptAudioNames,
                    into: recoveredDir.appendingPathComponent("audio", isDirectory: true)
                )
                keepAsideUnlistedLocked(
                    from: coverDir,
                    keeping: keptCoverNames,
                    into: recoveredDir.appendingPathComponent("covers", isDirectory: true)
                )
                keepAsideUnlistedLocked(
                    from: lyricsDir,
                    keeping: keptLyricsNames,
                    into: recoveredDir.appendingPathComponent("lyrics", isDirectory: true)
                )
                if let read, read.complete {
                    writeIndexLocked()
                }
            }

            return kept.map { audioDir.appendingPathComponent($0.file) }
        }
        notifyChange()
        return result
    }

    // MARK: - Mutations

    public func add(_ track: OfflineTrack) {
        lock.withSync {
            tracksMap[track.trackId] = track
            statusMap.removeValue(forKey: track.trackId)
            notAnsweringMap.removeValue(forKey: track.trackId)
            writeIndexLocked()
        }
        notifyChange()
    }

    @discardableResult
    public func remove(trackId: String) -> OfflineTrack? {
        let removed: OfflineTrack? = lock.withSync {
            guard let track = tracksMap.removeValue(forKey: trackId) else { return nil }
            if Self.isSafeLeafFileName(track.file) {
                try? fileManager.removeItem(at: audioDir.appendingPathComponent(track.file))
            }
            if Self.isSafeLeafFileName(track.cover) {
                try? fileManager.removeItem(at: coverDir.appendingPathComponent(track.cover))
            }
            if let lyricsURL = lyricsFileURL(for: trackId) {
                try? fileManager.removeItem(at: lyricsURL)
            }
            writeIndexLocked()
            return track
        }
        if removed != nil {
            notifyChange()
        }
        return removed
    }

    @discardableResult
    public func removeAll() -> [OfflineTrack] {
        let removed: [OfflineTrack] = lock.withSync {
            let all = Array(tracksMap.values)
            tracksMap.removeAll()
            statusMap.removeAll()
            notAnsweringMap.removeAll()
            try? SafeFileStore.clearDirectoryContents(at: audioDir, fileManager: fileManager)
            try? SafeFileStore.clearDirectoryContents(at: coverDir, fileManager: fileManager)
            try? SafeFileStore.clearDirectoryContents(at: lyricsDir, fileManager: fileManager)
            writeIndexLocked()
            return all
        }
        notifyChange()
        return removed
    }

    public func setStatus(_ status: OfflineDownloadStatus?, for trackId: String) {
        lock.withSync {
            if let status {
                statusMap[trackId] = status
            } else {
                statusMap.removeValue(forKey: trackId)
            }
        }
        notifyChange()
    }

    public func setNotAnsweringReason(_ reason: String?, for trackId: String) {
        lock.withSync {
            if let reason, !reason.isEmpty {
                notAnsweringMap[trackId] = reason
            } else {
                notAnsweringMap.removeValue(forKey: trackId)
            }
        }
        notifyChange()
    }

    // MARK: - Per-account parking & claiming (ports OfflineAccounts.kt)

    /// Stable, opaque folder key derived from a Spotify user ID (first 12 bytes of SHA-256 as lowercase hex).
    public static func accountFolderKey(forUserId userId: String) -> String {
        let digest = SHA256.hash(data: Data(userId.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    /// Parks the active `offline/` directory under `offline-accounts/<key>/` on sign-out.
    @discardableResult
    public func parkForSignOut(userId: String?) -> Bool {
        let moved: Bool = lock.withSync {
            let ownerRead = readOwnerStatusLocked()
            let owner: String?
            switch ownerRead {
            case .valid(let existing):
                owner = existing
            case .missing:
                owner = userId.map(Self.accountFolderKey(forUserId:))
            case .unreadable:
                owner = "unclaimed-\(Int64(Date().timeIntervalSince1970 * 1000))"
            }
            guard owner != nil || hasDownloadedFilesLocked() else { return true }
            let key = owner ?? "unclaimed-\(Int64(Date().timeIntervalSince1970 * 1000))"
            let destination = directories.offlineAccountsRoot.appendingPathComponent(key, isDirectory: true)
            return putAsideLocked(from: rootDir, to: destination)
        }
        if moved {
            lock.withSync {
                statusMap.removeAll()
                notAnsweringMap.removeAll()
            }
            _ = load()
        }
        return moved
    }

    /// Claims `offline/` for the signed-in `userId`, parking any other account's downloads
    /// and restoring this account's parked folder if present.
    public func claimForAccount(userId: String) -> OfflineAccountClaimResult {
        let key = Self.accountFolderKey(forUserId: userId)
        var switchedAccount = false
        let result: OfflineAccountClaimResult = lock.withSync {
            let ownerRead = readOwnerStatusLocked()
            let owner: String?
            switch ownerRead {
            case .valid(let existing):
                owner = existing
            case .missing:
                owner = nil
            case .unreadable:
                // Never let another account adopt downloads when the owner marker exists but cannot be read.
                return .notCleared
            }

            if owner == key {
                return .ready
            }
            if owner == nil && hasDownloadedFilesLocked() {
                guard stampOwnerLocked(key) else { return .notCleared }
                return .ready
            }

            let cleared: Bool
            if let owner {
                let target = directories.offlineAccountsRoot.appendingPathComponent(owner, isDirectory: true)
                cleared = putAsideLocked(from: rootDir, to: target)
            } else {
                if fileManager.fileExists(atPath: rootDir.path) {
                    cleared = (try? fileManager.removeItem(at: rootDir)) != nil
                } else {
                    cleared = true
                }
            }
            guard cleared else { return .notCleared }

            let parked = directories.offlineAccountsRoot.appendingPathComponent(key, isDirectory: true)
            if fileManager.fileExists(atPath: parked.path) {
                do {
                    try fileManager.createDirectory(at: rootDir.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fileManager.moveItem(at: parked, to: rootDir)
                } catch {
                    return .notBroughtBack
                }
            } else {
                try? fileManager.createDirectory(at: rootDir, withIntermediateDirectories: true)
            }
            guard stampOwnerLocked(key) else { return .notBroughtBack }
            switchedAccount = true
            return .ready
        }
        if switchedAccount {
            lock.withSync {
                statusMap.removeAll()
                notAnsweringMap.removeAll()
            }
            _ = load()
        } else if result == .ready && tracks.isEmpty {
            _ = load()
        }
        return result
    }

    // MARK: - Private helpers

    private struct IndexRead {
        let file: URL
        let tracks: [OfflineTrack]
        let complete: Bool
    }

    private func readIndexLocked(at file: URL) -> IndexRead? {
        if !fileManager.fileExists(atPath: file.path) {
            if file == indexFile
                && !fileManager.fileExists(atPath: backupFile.path)
                && !hasAnyMediaFilesLocked() {
                return IndexRead(file: file, tracks: [], complete: true)
            }
            return nil
        }

        guard let data = try? Data(contentsOf: file),
              let rawArray = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
            return nil
        }

        let decoder = JSONDecoder()
        var decoded: [OfflineTrack] = []
        var complete = true
        for element in rawArray {
            guard JSONSerialization.isValidJSONObject(element),
                  let itemData = try? JSONSerialization.data(withJSONObject: element),
                  let track = try? decoder.decode(OfflineTrack.self, from: itemData) else {
                complete = false
                continue
            }
            decoded.append(track)
        }
        return IndexRead(file: file, tracks: decoded, complete: complete)
    }

    private func writeIndexLocked() {
        let encoder = JSONEncoder()
        let values = Array(tracksMap.values)
        guard let data = try? encoder.encode(values) else { return }
        let shouldBackup = fileManager.fileExists(atPath: indexFile.path)
            && (readIndexLocked(at: indexFile)?.complete == true)
        try? SafeFileStore.writeDataSafely(
            data,
            to: indexFile,
            createBackup: shouldBackup,
            fileManager: fileManager
        )
    }

    private func sweepUnlistedLocked(in dir: URL, keeping names: Set<String>) {
        guard let items = try? fileManager.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return
        }
        for item in items where !names.contains(item.lastPathComponent) {
            try? fileManager.removeItem(at: item)
        }
    }

    private func keepAsideUnlistedLocked(from dir: URL, keeping names: Set<String>, into destination: URL) {
        guard let items = try? fileManager.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return
        }
        for item in items where !names.contains(item.lastPathComponent) {
            try? fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
            var target = destination.appendingPathComponent(item.lastPathComponent)
            if fileManager.fileExists(atPath: target.path) {
                let ts = Int64(Date().timeIntervalSince1970 * 1000)
                target = destination.appendingPathComponent("\(ts)-\(item.lastPathComponent)")
            }
            try? fileManager.moveItem(at: item, to: target)
        }
    }

    private enum OwnerReadStatus {
        case missing
        case valid(String)
        case unreadable
    }

    private func readOwnerStatusLocked() -> OwnerReadStatus {
        guard fileManager.fileExists(atPath: ownerFile.path) else {
            return .missing
        }
        guard let text = try? SafeFileStore.readText(from: ownerFile) else {
            return .unreadable
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, Self.isSafeLeafFileName(trimmed) else {
            return .unreadable
        }
        return .valid(trimmed)
    }

    @discardableResult
    private func stampOwnerLocked(_ key: String) -> Bool {
        do {
            try SafeFileStore.writeTextSafely(key, to: ownerFile, fileManager: fileManager)
            return true
        } catch {
            return false
        }
    }

    private func hasDownloadedFilesLocked() -> Bool {
        if !tracksMap.isEmpty { return true }
        let audioItems = (try? fileManager.contentsOfDirectory(at: audioDir, includingPropertiesForKeys: nil)) ?? []
        return !audioItems.isEmpty
    }

    private func hasAnyMediaFilesLocked() -> Bool {
        for dir in [audioDir, coverDir, lyricsDir] {
            let items = (try? fileManager.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            if !items.isEmpty {
                return true
            }
        }
        return false
    }

    private static func isSafeLeafFileName(_ name: String) -> Bool {
        guard !name.isEmpty,
              name != ".",
              name != "..",
              !name.contains("/"),
              !name.contains("\\"),
              !name.contains("\0") else {
            return false
        }
        return URL(fileURLWithPath: name).lastPathComponent == name
    }

    private func putAsideLocked(from source: URL, to destination: URL) -> Bool {
        guard fileManager.fileExists(atPath: source.path) else { return true }
        do {
            let parent = destination.deletingLastPathComponent()
            try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: destination.path) {
                let ts = Int64(Date().timeIntervalSince1970 * 1000)
                let aside = parent.appendingPathComponent("\(destination.lastPathComponent)-\(ts)", isDirectory: true)
                try fileManager.moveItem(at: destination, to: aside)
            }
            try fileManager.moveItem(at: source, to: destination)
            return true
        } catch {
            return false
        }
    }

    private func notifyChange() {
        if Thread.isMainThread {
            objectWillChange.send()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.objectWillChange.send()
            }
        }
    }
}
