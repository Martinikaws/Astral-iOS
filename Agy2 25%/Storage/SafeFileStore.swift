// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: data/SafeWrite.kt and data/AppStorage.kt.

import Foundation

internal extension NSLock {
    /// Runs `body` while holding the lock. Works on all iOS versions without availability gates.
    func withSync<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}

/// Errors thrown by Astral's local storage layer.
public enum StorageError: Error, Equatable, Sendable {
    case invalidIdentifier(String)
    case failedToEncode(String)
    case failedToDecode(String)
    case missingSystemDirectory(String)
    case ioFailure(String)
}

/// Atomic file helpers and directory sizing utilities.
/// Ports Android's `SafeWrite.kt` semantics using Foundation's atomic writes
/// plus optional `.bak` preservation for critical index files.
public enum SafeFileStore {
    /// Writes `data` atomically to `url`, creating parent directories as needed.
    /// When `createBackup` is `true` and `url` already exists, the current file is
    /// first copied to `<filename>.bak` so a fallback survives power loss or corruption.
    public static func writeDataSafely(
        _ data: Data,
        to url: URL,
        createBackup: Bool = false,
        fileManager: FileManager = .default
    ) throws {
        let parent = url.deletingLastPathComponent()
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)

        if createBackup, fileManager.fileExists(atPath: url.path) {
            let backupURL = url.appendingPathExtension("bak")
            if let existing = try? Data(contentsOf: url) {
                try existing.write(to: backupURL, options: [.atomic])
            }
        }

        try data.write(to: url, options: [.atomic])
    }

    /// Writes UTF-8 text atomically to `url`.
    public static func writeTextSafely(
        _ text: String,
        to url: URL,
        createBackup: Bool = false,
        fileManager: FileManager = .default
    ) throws {
        try writeDataSafely(Data(text.utf8), to: url, createBackup: createBackup, fileManager: fileManager)
    }

    /// Reads raw bytes from `url`.
    public static func readData(from url: URL) throws -> Data {
        try Data(contentsOf: url)
    }

    /// Reads UTF-8 text from `url`.
    public static func readText(from url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .utf8) else {
            throw StorageError.failedToDecode("Invalid UTF-8 in \(url.lastPathComponent)")
        }
        return text
    }

    /// Appends a single UTF-8 line (with trailing newline) to a JSONL file,
    /// creating the file and parent directories if needed.
    public static func appendLine(
        _ line: String,
        to url: URL,
        fileManager: FileManager = .default
    ) throws {
        let parent = url.deletingLastPathComponent()
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        let payload = Data((line + "\n").utf8)
        if !fileManager.fileExists(atPath: url.path) {
            try payload.write(to: url, options: [.atomic])
            return
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        _ = try handle.seekToEnd()
        try handle.write(contentsOf: payload)
    }

    /// Marks a file or directory as excluded from iCloud / iTunes backups.
    /// Important on iOS for large offline download directories.
    public static func setExcludedFromBackup(_ excluded: Bool, at url: URL) throws {
        var mutableURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = excluded
        try mutableURL.setResourceValues(values)
    }

    /// Sums the byte size of all regular files recursively under `directory`.
    public static func directorySize(
        at directory: URL,
        fileManager: FileManager = .default
    ) -> Int64 {
        guard fileManager.fileExists(atPath: directory.path) else { return 0 }
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: keys,
            options: []
        ) else {
            return 0
        }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true,
                  let size = values.fileSize else {
                continue
            }
            total += Int64(size)
        }
        return total
    }

    /// Removes all immediate entries inside `directory` while keeping `directory` itself.
    public static func clearDirectoryContents(
        at directory: URL,
        fileManager: FileManager = .default
    ) throws {
        guard fileManager.fileExists(atPath: directory.path) else { return }
        let items = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for item in items {
            try? fileManager.removeItem(at: item)
        }
    }

    /// Matches Android `OfflineStore.SAFE_ID` (`[A-Za-z0-9]{1,64}`): safe for filenames without escaping.
    public static func isSafeAlphanumericID(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 64 else { return false }
        return id.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57)   // 0-9
                || (scalar.value >= 65 && scalar.value <= 90)  // A-Z
                || (scalar.value >= 97 && scalar.value <= 122) // a-z
        }
    }
}

/// Byte usage snapshot across Astral's clearable caches (mirrors Android `AppStorage.Usage`).
/// Offline downloads are counted separately in `OfflineTrackStore` and are never cleared here.
public struct CacheUsage: Equatable, Sendable {
    public let mediaBytes: Int64
    public let playbackCacheBytes: Int64
    public let automixBytes: Int64
    public let imageBytes: Int64

    public var totalCacheBytes: Int64 {
        mediaBytes + playbackCacheBytes + automixBytes + imageBytes
    }

    public init(
        mediaBytes: Int64,
        playbackCacheBytes: Int64,
        automixBytes: Int64,
        imageBytes: Int64
    ) {
        self.mediaBytes = mediaBytes
        self.playbackCacheBytes = playbackCacheBytes
        self.automixBytes = automixBytes
        self.imageBytes = imageBytes
    }
}

/// Canonical iOS sandbox directory layout for Astral's local storage and caches.
/// All paths derive from injectable roots so unit tests can run in temporary directories.
public struct StorageDirectories: Equatable, Sendable {
    /// Persistent app data root (`Application Support/Astral` on iOS).
    public let applicationSupportRoot: URL
    /// Purgeable cache root (`Library/Caches/Astral` on iOS).
    public let cachesRoot: URL

    public init(applicationSupportRoot: URL, cachesRoot: URL) {
        self.applicationSupportRoot = applicationSupportRoot
        self.cachesRoot = cachesRoot
    }

    /// Standard iOS sandbox locations under Application Support and Caches.
    public static func appDefault(
        subdirectory: String = "Astral",
        fileManager: FileManager = .default
    ) throws -> StorageDirectories {
        guard let supportBase = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw StorageError.missingSystemDirectory("applicationSupportDirectory")
        }
        guard let cachesBase = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            throw StorageError.missingSystemDirectory("cachesDirectory")
        }
        return StorageDirectories(
            applicationSupportRoot: supportBase.appendingPathComponent(subdirectory, isDirectory: true),
            cachesRoot: cachesBase.appendingPathComponent(subdirectory, isDirectory: true)
        )
    }

    // MARK: - Persistent storage paths (Application Support)

    /// Private offline downloads root (`offline/`), excluded from iCloud backup.
    public var offlineRoot: URL { applicationSupportRoot.appendingPathComponent("offline", isDirectory: true) }
    /// Parked per-account offline folders (`offline-accounts/`), excluded from iCloud backup.
    public var offlineAccountsRoot: URL { applicationSupportRoot.appendingPathComponent("offline-accounts", isDirectory: true) }
    /// Installed JS extensions directory (`extensions/`).
    public var extensionsRoot: URL { applicationSupportRoot.appendingPathComponent("extensions", isDirectory: true) }
    /// Device-only local playlists and Spotify playlist local additions (`local_playlists.json`).
    public var localPlaylistsFile: URL { applicationSupportRoot.appendingPathComponent("local_playlists.json") }
    /// Append-only local listen history (`listen_history.jsonl`).
    public var listenHistoryFile: URL { applicationSupportRoot.appendingPathComponent("listen_history.jsonl") }
    /// Aggregated daily/monthly/top stats cache (`listen_stats.json`).
    public var listenStatsFile: URL { applicationSupportRoot.appendingPathComponent("listen_stats.json") }
    /// Account ownership stamp for active listen history (`listen_history.owner`).
    public var listenHistoryOwnerFile: URL { applicationSupportRoot.appendingPathComponent("listen_history.owner") }
    /// Parked per-account listen history files (`listen-history/`).
    public var listenHistoryParkedRoot: URL { applicationSupportRoot.appendingPathComponent("listen-history", isDirectory: true) }
    /// User-imported local lyrics files (`.lrc`, `.ttml`, `.txt`).
    public var localLyricsDir: URL { applicationSupportRoot.appendingPathComponent("local_lyrics", isDirectory: true) }
    /// User-imported local audio files and index (`local_audio/`), excluded from iCloud backup.
    public var localAudioDir: URL { applicationSupportRoot.appendingPathComponent("local_audio", isDirectory: true) }

    // MARK: - Clearable cache paths (Caches)

    /// Stream / Canvas media cache (`media/`).
    public var mediaCacheDir: URL { cachesRoot.appendingPathComponent("media", isDirectory: true) }
    /// Preloaded track audio cache (`playback_cache/`).
    public var playbackCacheDir: URL { cachesRoot.appendingPathComponent("playback_cache", isDirectory: true) }
    /// AutoMix beat/section analysis cache (`automix/`).
    public var automixCacheDir: URL { cachesRoot.appendingPathComponent("automix", isDirectory: true) }
    /// Cover artwork disk cache (`images/`).
    public var imageCacheDir: URL { cachesRoot.appendingPathComponent("images", isDirectory: true) }
    /// Persistent lyrics disk cache (`lyrics/`).
    public var lyricsCacheDir: URL { cachesRoot.appendingPathComponent("lyrics", isDirectory: true) }

    /// Creates base directories and marks large offline folders as excluded from iCloud backup.
    public func ensureBaseDirectoriesExist(fileManager: FileManager = .default) throws {
        let persistentDirs = [
            applicationSupportRoot,
            offlineRoot,
            offlineAccountsRoot,
            extensionsRoot,
            listenHistoryParkedRoot,
            localLyricsDir,
            localAudioDir,
        ]
        for dir in persistentDirs {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try? SafeFileStore.setExcludedFromBackup(true, at: offlineRoot)
        try? SafeFileStore.setExcludedFromBackup(true, at: offlineAccountsRoot)
        try? SafeFileStore.setExcludedFromBackup(true, at: localAudioDir)

        let cacheDirs = [
            cachesRoot,
            mediaCacheDir,
            playbackCacheDir,
            automixCacheDir,
            imageCacheDir,
            lyricsCacheDir,
        ]
        for dir in cacheDirs {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    /// Computes total byte sizes across all clearable caches.
    public func measureCacheUsage(fileManager: FileManager = .default) -> CacheUsage {
        CacheUsage(
            mediaBytes: SafeFileStore.directorySize(at: mediaCacheDir, fileManager: fileManager),
            playbackCacheBytes: SafeFileStore.directorySize(at: playbackCacheDir, fileManager: fileManager),
            automixBytes: SafeFileStore.directorySize(at: automixCacheDir, fileManager: fileManager),
            imageBytes: SafeFileStore.directorySize(at: imageCacheDir, fileManager: fileManager)
        )
    }

    /// Empties all clearable caches; offline downloads and user data are untouched.
    public func clearAllCaches(fileManager: FileManager = .default) throws {
        try SafeFileStore.clearDirectoryContents(at: mediaCacheDir, fileManager: fileManager)
        try SafeFileStore.clearDirectoryContents(at: playbackCacheDir, fileManager: fileManager)
        try SafeFileStore.clearDirectoryContents(at: automixCacheDir, fileManager: fileManager)
        try SafeFileStore.clearDirectoryContents(at: imageCacheDir, fileManager: fileManager)
    }
}
