// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: data/cache/PlaybackCacheStore.kt.

import Combine
import Foundation

/// Metadata for a preloaded track stored in `Caches/Astral/playback_cache/`.
/// JSON field names match Android `CachedTrack`.
public struct CachedTrack: Codable, Equatable, Identifiable, Sendable {
    public let trackId: String
    public let title: String
    public let artist: String
    public let album: String
    public let coverUrl: String
    public let durationMs: Int64
    public let fileName: String
    public let bytes: Int64
    public let cachedAt: Int64
    public let lastPlayedAt: Int64

    public var id: String { trackId }

    public init(
        trackId: String,
        title: String,
        artist: String,
        album: String = "",
        coverUrl: String = "",
        durationMs: Int64 = 0,
        fileName: String,
        bytes: Int64,
        cachedAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        lastPlayedAt: Int64? = nil
    ) {
        self.trackId = trackId
        self.title = title
        self.artist = artist
        self.album = album
        self.coverUrl = coverUrl
        self.durationMs = durationMs
        self.fileName = fileName
        self.bytes = bytes
        self.cachedAt = cachedAt
        self.lastPlayedAt = lastPlayedAt ?? cachedAt
    }

    private enum CodingKeys: String, CodingKey {
        case trackId = "id"
        case title
        case artist
        case album
        case coverUrl
        case durationMs
        case fileName = "file"
        case bytes
        case cachedAt
        case lastPlayedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.trackId = try c.decode(String.self, forKey: .trackId)
        self.title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        self.artist = (try? c.decodeIfPresent(String.self, forKey: .artist)) ?? ""
        self.album = (try? c.decodeIfPresent(String.self, forKey: .album)) ?? ""
        self.coverUrl = (try? c.decodeIfPresent(String.self, forKey: .coverUrl)) ?? ""
        self.durationMs = (try? c.decodeIfPresent(Int64.self, forKey: .durationMs)) ?? 0
        self.fileName = try c.decode(String.self, forKey: .fileName)
        self.bytes = (try? c.decodeIfPresent(Int64.self, forKey: .bytes)) ?? 0
        let cached = (try? c.decodeIfPresent(Int64.self, forKey: .cachedAt)) ?? 0
        self.cachedAt = cached
        self.lastPlayedAt = (try? c.decodeIfPresent(Int64.self, forKey: .lastPlayedAt)) ?? cached
    }

    public func withLastPlayedAt(_ timestampMs: Int64) -> CachedTrack {
        CachedTrack(
            trackId: trackId,
            title: title,
            artist: artist,
            album: album,
            coverUrl: coverUrl,
            durationMs: durationMs,
            fileName: fileName,
            bytes: bytes,
            cachedAt: cachedAt,
            lastPlayedAt: timestampMs
        )
    }
}

/// Manages locally preloaded audio tracks under `cachesRoot/playback_cache/` with
/// LRU byte-cap eviction and cancellable cooldown purges.
///
/// Thread-safe via `NSLock`; notifies SwiftUI observers on the main thread via `objectWillChange`.
public final class PlaybackCacheStore: ObservableObject, @unchecked Sendable {
    public let objectWillChange = ObservableObjectPublisher()

    public static let defaultPurgeCooldownSeconds: TimeInterval = 15.0

    public let cacheDir: URL
    private let indexFile: URL
    private let fileManager: FileManager
    private let lock = NSLock()
    private let purgeQueue = DispatchQueue(label: "app.astral.storage.playback-cache.purge")

    private var tracksMap: [String: CachedTrack] = [:]
    private var pendingPurges: [String: (token: UUID, item: DispatchWorkItem)] = [:]

    public init(directories: StorageDirectories, fileManager: FileManager = .default) {
        self.cacheDir = directories.playbackCacheDir
        self.indexFile = directories.playbackCacheDir.appendingPathComponent("index.json")
        self.fileManager = fileManager
    }

    public var cachedTracks: [String: CachedTrack] {
        lock.withSync { tracksMap }
    }

    /// Loads `index.json`, dropping any entries whose backing file was evicted by iOS.
    public func load() {
        lock.withSync {
            tracksMap.removeAll()
            try? fileManager.createDirectory(at: cacheDir, withIntermediateDirectories: true)
            guard fileManager.fileExists(atPath: indexFile.path),
                  let data = try? Data(contentsOf: indexFile),
                  let decoded = try? JSONDecoder().decode([CachedTrack].self, from: data) else {
                return
            }
            for track in decoded {
                guard Self.isSafeLeafFileName(track.fileName) else { continue }
                let fileURL = cacheDir.appendingPathComponent(track.fileName)
                if fileManager.fileExists(atPath: fileURL.path) {
                    tracksMap[track.trackId] = track
                }
            }
        }
        notifyChange()
    }

    public func isCached(_ trackId: String) -> Bool {
        guard !trackId.isEmpty else { return false }
        return lock.withSync {
            guard let track = tracksMap[trackId],
                  Self.isSafeLeafFileName(track.fileName) else { return false }
            return fileManager.fileExists(atPath: cacheDir.appendingPathComponent(track.fileName).path)
        }
    }

    public func audioFileURL(for trackId: String) -> URL? {
        lock.withSync {
            guard let track = tracksMap[trackId],
                  Self.isSafeLeafFileName(track.fileName) else { return nil }
            let url = cacheDir.appendingPathComponent(track.fileName)
            return fileManager.fileExists(atPath: url.path) ? url : nil
        }
    }

    /// Returns a destination URL inside `playback_cache/` for writing a newly preloaded file.
    public func makeCacheFileURL(trackId: String, fileExtension: String = "m4a") throws -> URL {
        guard SafeFileStore.isSafeAlphanumericID(trackId) else {
            throw StorageError.invalidIdentifier(trackId)
        }
        guard SafeFileStore.isSafeAlphanumericID(fileExtension) else {
            throw StorageError.invalidIdentifier(fileExtension)
        }
        try fileManager.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        return cacheDir.appendingPathComponent("\(trackId).\(fileExtension)")
    }

    public func addTrack(_ track: CachedTrack) {
        guard Self.isSafeLeafFileName(track.fileName) else { return }
        lock.withSync {
            pendingPurges.removeValue(forKey: track.trackId)?.item.cancel()
            tracksMap[track.trackId] = track
            saveIndexLocked()
        }
        notifyChange()
    }

    public func touchLastPlayed(
        trackId: String,
        atMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        let updated: Bool = lock.withSync {
            guard let existing = tracksMap[trackId] else { return false }
            tracksMap[trackId] = existing.withLastPlayedAt(atMs)
            saveIndexLocked()
            return true
        }
        if updated {
            notifyChange()
        }
    }

    public func removeTrack(_ trackId: String) {
        let removed: CachedTrack? = lock.withSync {
            removeTrackLocked(trackId)
        }
        if removed != nil {
            notifyChange()
        }
    }

    public func schedulePurge(
        trackId: String,
        delaySeconds: TimeInterval = PlaybackCacheStore.defaultPurgeCooldownSeconds
    ) {
        lock.withSync {
            guard tracksMap[trackId] != nil else { return }
            pendingPurges.removeValue(forKey: trackId)?.item.cancel()
            let token = UUID()
            let workItem = DispatchWorkItem { [weak self] in
                guard let self else { return }
                let didRemove: Bool = self.lock.withSync {
                    guard let current = self.pendingPurges[trackId], current.token == token else {
                        return false
                    }
                    self.pendingPurges.removeValue(forKey: trackId)
                    return self.removeTrackLocked(trackId) != nil
                }
                if didRemove {
                    self.notifyChange()
                }
            }
            pendingPurges[trackId] = (token: token, item: workItem)
            purgeQueue.asyncAfter(deadline: .now() + max(0, delaySeconds), execute: workItem)
        }
    }

    public func cancelPendingPurge(trackId: String) {
        lock.withSync {
            pendingPurges.removeValue(forKey: trackId)?.item.cancel()
        }
    }

    public func totalBytes() -> Int64 {
        lock.withSync {
            tracksMap.values.reduce(0) { $0 + $1.bytes }
        }
    }

    /// Evicts oldest-played tracks until cached size is at or below `maxCapBytes`.
    public func enforceCap(maxCapBytes: Int64) {
        guard maxCapBytes > 0 else { return }
        var evictedAny = false
        lock.withSync {
            var currentSize = tracksMap.values.reduce(Int64(0)) { $0 + $1.bytes }
            guard currentSize > maxCapBytes else { return }

            let sorted = tracksMap.values.sorted { $0.lastPlayedAt < $1.lastPlayedAt }
            for track in sorted {
                if currentSize <= maxCapBytes { break }
                pendingPurges.removeValue(forKey: track.trackId)?.item.cancel()
                tracksMap.removeValue(forKey: track.trackId)
                if Self.isSafeLeafFileName(track.fileName) {
                    try? fileManager.removeItem(at: cacheDir.appendingPathComponent(track.fileName))
                }
                currentSize -= track.bytes
                evictedAny = true
            }
            if evictedAny {
                saveIndexLocked()
            }
        }
        if evictedAny {
            notifyChange()
        }
    }

    public func clearAll() {
        lock.withSync {
            for entry in pendingPurges.values {
                entry.item.cancel()
            }
            pendingPurges.removeAll()
            tracksMap.removeAll()
            try? SafeFileStore.clearDirectoryContents(at: cacheDir, fileManager: fileManager)
            saveIndexLocked()
        }
        notifyChange()
    }

    // MARK: - Private helpers

    private func removeTrackLocked(_ trackId: String) -> CachedTrack? {
        pendingPurges.removeValue(forKey: trackId)?.item.cancel()
        guard let track = tracksMap.removeValue(forKey: trackId) else { return nil }
        if Self.isSafeLeafFileName(track.fileName) {
            try? fileManager.removeItem(at: cacheDir.appendingPathComponent(track.fileName))
        }
        saveIndexLocked()
        return track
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

    private func saveIndexLocked() {
        try? fileManager.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(Array(tracksMap.values)) else { return }
        try? SafeFileStore.writeDataSafely(data, to: indexFile, fileManager: fileManager)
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
