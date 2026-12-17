// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Round 3 lyrics persistence, local LRC/TTML import, per-track timing offsets,
// provider diagnostics, and unified resolution coordinator.
// Ported from Astral Android: lyrics/local/LocalLyricsFolder.kt, LyricsApi.kt,
// and LyricsSourceSheet.kt behavior.
// Pure Swift (Foundation + CryptoKit, iOS 15.0+ / macOS 12+ compatible).

import CryptoKit
import Foundation

// MARK: - Timing Offset Helper on LyricsTimeline

public extension LyricsTimeline {
    /// Returns a copy of this timeline with all line, word, letter, and syllable timestamps
    /// shifted by `offsetMs` (clamped at `>= 0`). Static/empty timelines are returned unchanged.
    func applyingOffsetMs(_ offsetMs: Int64) -> LyricsTimeline {
        guard offsetMs != 0, isSynced, !lines.isEmpty else { return self }
        let shiftedLines = lines.map { line -> LyricsLine in
            let shiftedWords = line.words.map { Self.shiftWord($0, by: offsetMs) }
            let newStart = Self.clampShifted(line.startMs, by: offsetMs)
            let newEnd = max(newStart, Self.clampShifted(line.endMs, by: offsetMs))
            return LyricsLine(
                words: shiftedWords,
                startMs: newStart,
                endMs: newEnd,
                agent: line.agent,
                role: line.role,
                groupId: line.groupId,
                oppositeAligned: line.oppositeAligned,
                lineTimed: line.lineTimed,
                translation: line.translation,
                untimed: line.untimed
            )
        }
        return LyricsTimeline(
            lines: shiftedLines,
            syncType: syncType,
            provider: provider,
            language: language,
            instrumental: instrumental
        )
    }

    private static func shiftWord(_ word: LyricsWord, by offsetMs: Int64) -> LyricsWord {
        let newStart = clampShifted(word.startMs, by: offsetMs)
        let newEnd = max(newStart, clampShifted(word.endMs, by: offsetMs))
        let shiftedLetters = word.letters.map { letter in
            let ls = clampShifted(letter.startMs, by: offsetMs)
            let le = max(ls, clampShifted(letter.endMs, by: offsetMs))
            return LyricsLetter(char: letter.char, startMs: ls, endMs: le)
        }
        let shiftedSyllables = word.syllables.map { shiftWord($0, by: offsetMs) }
        return LyricsWord(
            text: word.text,
            startMs: newStart,
            endMs: newEnd,
            isPartOfWord: word.isPartOfWord,
            isLetterGroup: word.isLetterGroup,
            letters: shiftedLetters,
            romanizedText: word.romanizedText,
            translatedText: word.translatedText,
            syllables: shiftedSyllables
        )
    }

    private static func clampShifted(_ value: Int64, by offsetMs: Int64) -> Int64 {
        let (sum, overflow) = value.addingReportingOverflow(offsetMs)
        if overflow {
            return offsetMs < 0 ? 0 : Int64.max
        }
        return max(0, sum)
    }
}

// MARK: - Persistent Disk Lyrics Cache

/// Persistent disk-backed cache for resolved `LyricsTimeline` documents, supporting both
/// purgeable streaming cache entries and pinned offline entries (for downloaded tracks).
public final class LyricsDiskCache: @unchecked Sendable {
    public static let defaultMaxBytes: Int64 = 16 * 1024 * 1024 // 16 MB

    private struct CacheEnvelope: Codable {
        let version: Int
        let cacheKey: String
        let cachedAtMs: Int64
        let pinnedForOffline: Bool
        let timeline: LyricsTimeline
    }

    private let directory: URL
    private let maxBytes: Int64
    private let fileManager: FileManager
    private let lock = NSLock()
    private let nowMs: @Sendable () -> Int64

    public init(
        directory: URL,
        maxBytes: Int64 = LyricsDiskCache.defaultMaxBytes,
        fileManager: FileManager = .default,
        nowMs: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1_000) }
    ) {
        self.directory = directory
        self.maxBytes = max(64 * 1024, maxBytes)
        self.fileManager = fileManager
        self.nowMs = nowMs
    }

    /// Deterministic SHA-256 hex filename key derived from track identity and metadata.
    public static func cacheKey(for query: LyricsTrackQuery) -> String {
        let rawId = query.trackId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let basis: String
        if !rawId.isEmpty {
            basis = "id|\(rawId)"
        } else {
            let title = LyricsMatch.key(query.title)
            let artist = LyricsMatch.key(query.artist)
            let durBucket = query.durationMs > 0 ? String(query.durationMs / 3_000) : "0"
            basis = "meta|\(title)|\(artist)|\(durBucket)"
        }
        let digest = SHA256.hash(data: Data(basis.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public func load(for query: LyricsTrackQuery) -> LyricsTimeline? {
        let key = Self.cacheKey(for: query)
        return lock.lyricsWithSync {
            let url = fileURL(forKey: key)
            guard fileManager.fileExists(atPath: url.path),
                  let data = try? Data(contentsOf: url),
                  let envelope = try? JSONDecoder().decode(CacheEnvelope.self, from: data) else {
                return nil
            }
            return envelope.timeline
        }
    }

    public func save(
        _ timeline: LyricsTimeline,
        for query: LyricsTrackQuery,
        pinnedForOffline: Bool = false
    ) {
        let key = Self.cacheKey(for: query)
        let envelope = CacheEnvelope(
            version: 1,
            cacheKey: key,
            cachedAtMs: nowMs(),
            pinnedForOffline: pinnedForOffline,
            timeline: timeline
        )
        guard let data = try? JSONEncoder().encode(envelope) else { return }
        lock.lyricsWithSync {
            try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = fileURL(forKey: key)
            try? data.write(to: url, options: [.atomic])
            trimLocked()
        }
    }

    public func remove(for query: LyricsTrackQuery) {
        let key = Self.cacheKey(for: query)
        lock.lyricsWithSync {
            try? fileManager.removeItem(at: fileURL(forKey: key))
        }
    }

    /// Marks an already-cached entry as pinned for offline use without mutating its timeline.
    @discardableResult
    public func pinExisting(for query: LyricsTrackQuery) -> Bool {
        let key = Self.cacheKey(for: query)
        return lock.lyricsWithSync {
            let url = fileURL(forKey: key)
            guard let data = try? Data(contentsOf: url),
                  let env = try? JSONDecoder().decode(CacheEnvelope.self, from: data) else {
                return false
            }
            if env.pinnedForOffline { return true }
            let updated = CacheEnvelope(
                version: env.version,
                cacheKey: env.cacheKey,
                cachedAtMs: env.cachedAtMs,
                pinnedForOffline: true,
                timeline: env.timeline
            )
            guard let encoded = try? JSONEncoder().encode(updated) else { return false }
            try? encoded.write(to: url, options: [.atomic])
            return true
        }
    }

    /// Removes all non-pinned cache entries while keeping lyrics pinned for offline downloads.
    public func clearUnpinned() {
        lock.lyricsWithSync {
            for entry in listEntriesLocked() where !entry.pinnedForOffline {
                try? fileManager.removeItem(at: entry.url)
            }
        }
    }

    /// Removes every cached lyrics file (including pinned entries).
    public func clearAll() {
        lock.lyricsWithSync {
            guard let items = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
                return
            }
            for item in items where item.pathExtension == "json" {
                try? fileManager.removeItem(at: item)
            }
        }
    }

    /// Total bytes currently used by cached lyrics files on disk.
    public func totalBytes() -> Int64 {
        lock.lyricsWithSync {
            listEntriesLocked().reduce(Int64(0)) { $0 + $1.sizeBytes }
        }
    }

    // MARK: - Private helpers

    private struct DiskEntry {
        let url: URL
        let cachedAtMs: Int64
        let sizeBytes: Int64
        let pinnedForOffline: Bool
    }

    private func fileURL(forKey key: String) -> URL {
        directory.appendingPathComponent("\(key).json")
    }

    private func listEntriesLocked() -> [DiskEntry] {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        let decoder = JSONDecoder()
        var result: [DiskEntry] = []
        for url in urls where url.pathExtension == "json" {
            let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            if let data = try? Data(contentsOf: url),
               let env = try? decoder.decode(CacheEnvelope.self, from: data) {
                result.append(DiskEntry(
                    url: url,
                    cachedAtMs: env.cachedAtMs,
                    sizeBytes: size,
                    pinnedForOffline: env.pinnedForOffline
                ))
            } else {
                result.append(DiskEntry(url: url, cachedAtMs: 0, sizeBytes: size, pinnedForOffline: false))
            }
        }
        return result
    }

    private func trimLocked() {
        let entries = listEntriesLocked()
        var unpinnedTotal = entries.filter { !$0.pinnedForOffline }.reduce(Int64(0)) { $0 + $1.sizeBytes }
        guard unpinnedTotal > maxBytes else { return }
        let oldestFirst = entries
            .filter { !$0.pinnedForOffline }
            .sorted { $0.cachedAtMs < $1.cachedAtMs }
        for entry in oldestFirst {
            guard unpinnedTotal > maxBytes else { break }
            try? fileManager.removeItem(at: entry.url)
            unpinnedTotal -= entry.sizeBytes
        }
    }
}

// MARK: - Local LRC / TTML File Import Store

/// Errors thrown while importing a local lyrics file.
public enum LocalLyricsImportError: Error, Equatable, Sendable {
    case unsupportedExtension(String)
    case fileTooLarge(Int)
    case unreadableFile
    case emptyOrUnparseableLyrics
}

/// Metadata record for one imported local lyrics file managed inside Astral's sandbox.
public struct ImportedLyricsFile: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let originalFilename: String
    public let storedFilename: String
    public let fileExtension: String
    public let boundTrackId: String?
    public let importedAtMs: Int64
    public let syncType: LyricsSyncType

    public init(
        id: String = UUID().uuidString,
        originalFilename: String,
        storedFilename: String,
        fileExtension: String,
        boundTrackId: String? = nil,
        importedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1_000),
        syncType: LyricsSyncType
    ) {
        self.id = id
        self.originalFilename = originalFilename
        self.storedFilename = storedFilename
        self.fileExtension = fileExtension
        self.boundTrackId = boundTrackId
        self.importedAtMs = importedAtMs
        self.syncType = syncType
    }
}

/// Manages user-imported `.lrc`, `.ttml`, and `.txt` lyrics files copied into Astral's
/// Application Support directory so they remain readable offline without expiring security bookmarks.
/// Matching rules follow Android `LocalLyricsFolder.kt`.
public final class LocalLyricsStore: @unchecked Sendable {
    public static let providerName = "Local lyrics"
    public static let maxFileSizeBytes = 1024 * 1024 // 1 MB (matches Android LocalLyricsFolder.MAX_SIZE)
    public static let supportedExtensions: Set<String> = ["lrc", "ttml", "txt"]

    private let directory: URL
    private let fileManager: FileManager
    private let lock = NSLock()
    private var entries: [ImportedLyricsFile] = []
    private var loaded = false

    public init(directory: URL, fileManager: FileManager = .default) {
        self.directory = directory
        self.fileManager = fileManager
    }

    private var indexURL: URL {
        directory.appendingPathComponent("index.json")
    }

    /// Imports a file chosen via the iOS Files picker (`.fileImporter` / `UIDocumentPickerViewController`),
    /// handling security-scoped access automatically.
    @discardableResult
    public func importFile(
        from sourceURL: URL,
        boundTrackId: String? = nil
    ) throws -> ImportedLyricsFile {
        let ext = sourceURL.pathExtension.lowercased()
        guard Self.supportedExtensions.contains(ext) else {
            throw LocalLyricsImportError.unsupportedExtension(ext)
        }

        let didStartAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        if let values = try? sourceURL.resourceValues(forKeys: [.fileSizeKey]),
           let size = values.fileSize,
           size > Self.maxFileSizeBytes {
            throw LocalLyricsImportError.fileTooLarge(size)
        }

        guard let rawData = try? Data(contentsOf: sourceURL) else {
            throw LocalLyricsImportError.unreadableFile
        }
        if rawData.count > Self.maxFileSizeBytes {
            throw LocalLyricsImportError.fileTooLarge(rawData.count)
        }
        guard let rawText = String(data: rawData, encoding: .utf8)
                ?? String(data: rawData, encoding: .utf16) else {
            throw LocalLyricsImportError.unreadableFile
        }

        return try importText(
            rawText,
            filename: sourceURL.lastPathComponent,
            boundTrackId: boundTrackId
        )
    }

    /// Validates, parses, and stores raw LRC/TTML/plain lyrics text into the managed local lyrics directory.
    @discardableResult
    public func importText(
        _ rawText: String,
        filename: String,
        boundTrackId: String? = nil
    ) throws -> ImportedLyricsFile {
        let trimmedName = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        let ext = URL(fileURLWithPath: trimmedName).pathExtension.lowercased()
        let effectiveExt = ext.isEmpty ? "lrc" : ext
        guard Self.supportedExtensions.contains(effectiveExt) else {
            throw LocalLyricsImportError.unsupportedExtension(effectiveExt)
        }

        let cleanText = rawText.hasPrefix("\u{FEFF}") ? String(rawText.dropFirst()) : rawText
        let data = Data(cleanText.utf8)
        if data.count > Self.maxFileSizeBytes {
            throw LocalLyricsImportError.fileTooLarge(data.count)
        }

        guard let parsed = Self.parse(text: cleanText, fileExtension: effectiveExt, songDurationMs: 0),
              !parsed.isEmpty else {
            throw LocalLyricsImportError.emptyOrUnparseableLyrics
        }

        let id = UUID().uuidString
        let storedFilename = "\(id).\(effectiveExt)"
        let normalizedTrackId = boundTrackId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTrackId = (normalizedTrackId?.isEmpty == false) ? normalizedTrackId : nil
        let entry = ImportedLyricsFile(
            id: id,
            originalFilename: trimmedName.isEmpty ? storedFilename : trimmedName,
            storedFilename: storedFilename,
            fileExtension: effectiveExt,
            boundTrackId: effectiveTrackId,
            syncType: parsed.syncType
        )

        try lock.lyricsWithSync {
            ensureLoadedLocked()
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let destURL = directory.appendingPathComponent(storedFilename)
            try data.write(to: destURL, options: [.atomic])

            // Replace any prior file explicitly bound to the same track ID.
            if let effectiveTrackId {
                let replaced = entries.filter { $0.boundTrackId == effectiveTrackId }
                for old in replaced {
                    try? fileManager.removeItem(at: directory.appendingPathComponent(old.storedFilename))
                }
                entries.removeAll { $0.boundTrackId == effectiveTrackId }
            }
            entries.insert(entry, at: 0)
            persistIndexLocked()
        }
        return entry
    }

    public func list() -> [ImportedLyricsFile] {
        lock.lyricsWithSync {
            ensureLoadedLocked()
            return entries
        }
    }

    @discardableResult
    public func remove(id: String) -> Bool {
        lock.lyricsWithSync {
            ensureLoadedLocked()
            guard let idx = entries.firstIndex(where: { $0.id == id }) else { return false }
            let removed = entries.remove(at: idx)
            try? fileManager.removeItem(at: directory.appendingPathComponent(removed.storedFilename))
            persistIndexLocked()
            return true
        }
    }

    public func clearAll() {
        lock.lyricsWithSync {
            ensureLoadedLocked()
            for item in entries {
                try? fileManager.removeItem(at: directory.appendingPathComponent(item.storedFilename))
            }
            entries.removeAll()
            try? fileManager.removeItem(at: indexURL)
        }
    }

    /// Finds the best matching imported lyrics file for `query`:
    /// 1. Exact `boundTrackId` match (when `query.trackId` is non-empty).
    /// 2. Filename match (`artist title` / `title artist` priority 2, else unique `title` priority 1),
    ///    preferring `.ttml` over `.lrc` (matching Android `LocalLyricsFolder.find`).
    public func find(for query: LyricsTrackQuery) -> LyricsTimeline? {
        let candidates: [ImportedLyricsFile] = lock.lyricsWithSync {
            ensureLoadedLocked()
            let trimmedTrackId = query.trackId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !trimmedTrackId.isEmpty {
                let bound = entries.filter { $0.boundTrackId == trimmedTrackId }
                if !bound.isEmpty {
                    return Self.preferTTMLFirst(bound)
                }
            }

            let titleKey = LyricsMatch.key(query.title)
            guard !titleKey.isEmpty else { return [] }
            let firstArtist = query.artist.split(separator: ",", maxSplits: 1).first.map(String.init) ?? query.artist
            let artistKey = LyricsMatch.key(firstArtist)

            var exactArtistTitle: [ImportedLyricsFile] = []
            var titleOnly: [ImportedLyricsFile] = []

            for item in entries where item.boundTrackId == nil {
                let stem = URL(fileURLWithPath: item.originalFilename).deletingPathExtension().lastPathComponent
                let score = Self.filenameMatchScore(stem: stem, titleKey: titleKey, artistKey: artistKey)
                if score == 2 {
                    exactArtistTitle.append(item)
                } else if score == 1 {
                    titleOnly.append(item)
                }
            }

            if !exactArtistTitle.isEmpty {
                return Self.preferTTMLFirst(exactArtistTitle)
            }
            if titleOnly.count == 1 {
                return titleOnly
            }
            return []
        }

        for candidate in candidates {
            let fileURL = directory.appendingPathComponent(candidate.storedFilename)
            guard let data = try? Data(contentsOf: fileURL),
                  let text = String(data: data, encoding: .utf8),
                  let timeline = Self.parse(
                      text: text,
                      fileExtension: candidate.fileExtension,
                      songDurationMs: query.durationMs
                  ),
                  !timeline.isEmpty else {
                continue
            }
            return timeline
        }
        return nil
    }

    // MARK: - Private helpers

    private static func preferTTMLFirst(_ list: [ImportedLyricsFile]) -> [ImportedLyricsFile] {
        list.sorted { lhs, rhs in
            let lTtml = lhs.fileExtension == "ttml"
            let rTtml = rhs.fileExtension == "ttml"
            if lTtml != rTtml { return lTtml }
            return lhs.importedAtMs > rhs.importedAtMs
        }
    }

    private static func filenameMatchScore(stem: String, titleKey: String, artistKey: String) -> Int {
        let name = LyricsMatch.key(stem)
        guard !name.isEmpty else { return 0 }
        if !artistKey.isEmpty {
            let artistTitle = LyricsMatch.key("\(artistKey) \(titleKey)")
            let titleArtist = LyricsMatch.key("\(titleKey) \(artistKey)")
            if name == artistTitle || name == titleArtist {
                return 2
            }
        }
        if name == titleKey {
            return 1
        }
        return 0
    }

    private static func parse(text: String, fileExtension: String, songDurationMs: Int64) -> LyricsTimeline? {
        if fileExtension == "ttml" || text.range(of: "<tt", options: .caseInsensitive) != nil {
            return LyricsTTMLParser.parse(text, provider: Self.providerName)
        }
        if fileExtension == "lrc" {
            let parsed = LyricsParser.parseLRC(text, provider: Self.providerName, songDurationMs: songDurationMs)
            if !parsed.isEmpty { return parsed }
        }
        let auto = LyricsParser.parseAuto(text, provider: Self.providerName, songDurationMs: songDurationMs)
        return auto.isEmpty ? nil : auto
    }

    private func ensureLoadedLocked() {
        guard !loaded else { return }
        loaded = true
        guard fileManager.fileExists(atPath: indexURL.path),
              let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([ImportedLyricsFile].self, from: data) else {
            return
        }
        entries = decoded
    }

    private func persistIndexLocked() {
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: indexURL, options: [.atomic])
    }
}

// MARK: - Per-Track Timing Offset Store

/// Persists per-track lyrics timing offsets in milliseconds (`-15_000...15_000` ms).
public final class LyricsTimingOffsetStore: @unchecked Sendable {
    public static let minOffsetMs: Int64 = -15_000
    public static let maxOffsetMs: Int64 = 15_000
    public static let defaultStepMs: Int64 = 100

    private let userDefaults: UserDefaults
    private let storageKey: String
    private let lock = NSLock()

    public init(
        userDefaults: UserDefaults = .standard,
        storageKey: String = "astral.lyrics.timing_offsets_ms"
    ) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
    }

    public func offsetMs(forTrackId trackId: String) -> Int64 {
        let key = trackId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return 0 }
        return lock.lyricsWithSync {
            let map = readMapLocked()
            return Self.clamp(map[key] ?? 0)
        }
    }

    public func setOffsetMs(_ offsetMs: Int64, forTrackId trackId: String) {
        let key = trackId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        let clamped = Self.clamp(offsetMs)
        lock.lyricsWithSync {
            var map = readMapLocked()
            if clamped == 0 {
                map.removeValue(forKey: key)
            } else {
                map[key] = clamped
            }
            writeMapLocked(map)
        }
    }

    @discardableResult
    public func nudgeOffsetMs(by deltaMs: Int64, forTrackId trackId: String) -> Int64 {
        let key = trackId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return 0 }
        return lock.lyricsWithSync {
            var map = readMapLocked()
            let updated = Self.clamp((map[key] ?? 0) + deltaMs)
            if updated == 0 {
                map.removeValue(forKey: key)
            } else {
                map[key] = updated
            }
            writeMapLocked(map)
            return updated
        }
    }

    public func clearAll() {
        lock.lyricsWithSync {
            userDefaults.removeObject(forKey: storageKey)
        }
    }

    private static func clamp(_ value: Int64) -> Int64 {
        min(max(value, minOffsetMs), maxOffsetMs)
    }

    private func readMapLocked() -> [String: Int64] {
        guard let data = userDefaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([String: Int64].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func writeMapLocked(_ map: [String: Int64]) {
        if map.isEmpty {
            userDefaults.removeObject(forKey: storageKey)
            return
        }
        if let data = try? JSONEncoder().encode(map) {
            userDefaults.set(data, forKey: storageKey)
        }
    }
}

// MARK: - Provider Diagnostics & Unified Lyrics Coordinator

/// Outcome recorded for one lyrics source during a resolution pass (for Source Diagnostics UI).
public enum LyricsAttemptStatus: Equatable, Sendable {
    case hit(LyricsSyncType)
    case miss
    case disabled
    case unsupported
    case skippedOffline
    case error(String)
}

/// One diagnostic entry describing what a lyrics source did for a track lookup.
public struct LyricsSourceAttempt: Equatable, Sendable {
    public let sourceId: String
    public let displayName: String
    public let status: LyricsAttemptStatus
    public let elapsedMs: Int64

    public init(
        sourceId: String,
        displayName: String,
        status: LyricsAttemptStatus,
        elapsedMs: Int64 = 0
    ) {
        self.sourceId = sourceId
        self.displayName = displayName
        self.status = status
        self.elapsedMs = elapsedMs
    }
}

/// Complete result returned by `LyricsCoordinator.resolve(for:...)`.
public struct LyricsResolutionReport: Equatable, Sendable {
    public let timeline: LyricsTimeline?
    public let appliedOffsetMs: Int64
    public let servedFromLocalImport: Bool
    public let servedFromDiskCache: Bool
    public let attempts: [LyricsSourceAttempt]

    public init(
        timeline: LyricsTimeline?,
        appliedOffsetMs: Int64 = 0,
        servedFromLocalImport: Bool = false,
        servedFromDiskCache: Bool = false,
        attempts: [LyricsSourceAttempt] = []
    ) {
        self.timeline = timeline
        self.appliedOffsetMs = appliedOffsetMs
        self.servedFromLocalImport = servedFromLocalImport
        self.servedFromDiskCache = servedFromDiskCache
        self.attempts = attempts
    }
}

/// Unified lyrics coordinator wiring:
/// 1. Local imported LRC/TTML files (`LocalLyricsStore`)
/// 2. Persistent disk cache (`LyricsDiskCache`, supporting offline-pinned lyrics)
/// 3. Ordered online providers (`[any LyricsProvider]`) with per-source enable/consent checks
/// 4. Per-track timing offsets (`LyricsTimingOffsetStore`) and source diagnostics (`LyricsResolutionReport`)
public actor LyricsCoordinator {
    public let localStore: LocalLyricsStore
    public let diskCache: LyricsDiskCache
    public let offsetStore: LyricsTimingOffsetStore

    private let providers: [any LyricsProvider]
    private let isProviderEnabled: @Sendable (String) -> Bool
    private let isOffline: @Sendable () -> Bool
    private let preferWordSync: @Sendable () -> Bool
    private let nowMs: @Sendable () -> Int64

    public init(
        localStore: LocalLyricsStore,
        diskCache: LyricsDiskCache,
        offsetStore: LyricsTimingOffsetStore = LyricsTimingOffsetStore(),
        providers: [any LyricsProvider] = [
            AMLLLyricsProvider(),
            LrcMuxLyricsProvider(),
            UnisonLyricsProvider(),
            LrcLibLyricsProvider(),
        ],
        isProviderEnabled: @escaping @Sendable (String) -> Bool = {
            LyricsProviderChain.defaultSavedPreferenceCheck(providerId: $0)
        },
        isOffline: @escaping @Sendable () -> Bool = { false },
        preferWordSync: @escaping @Sendable () -> Bool = { true },
        nowMs: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1_000) }
    ) {
        self.localStore = localStore
        self.diskCache = diskCache
        self.offsetStore = offsetStore
        self.providers = providers
        self.isProviderEnabled = isProviderEnabled
        self.isOffline = isOffline
        self.preferWordSync = preferWordSync
        self.nowMs = nowMs
    }

    /// Available online provider metadata in priority order (for "Try another source" and Settings).
    public nonisolated var availableProviders: [(id: String, displayName: String, supportsWordSync: Bool)] {
        providers.map { ($0.id, $0.displayName, $0.supportsWordSync) }
    }

    /// Resolves lyrics for `query`, checking local imports, disk cache, and enabled online providers.
    /// Pass `forcedProviderId` to bypass local/cache and query one specific provider ("Try another source").
    public func resolve(
        for query: LyricsTrackQuery,
        allowCache: Bool = true,
        forcedProviderId: String? = nil,
        pinResultForOffline: Bool = false
    ) async -> LyricsResolutionReport {
        let offset = query.trackId.map { offsetStore.offsetMs(forTrackId: $0) } ?? 0
        var attempts: [LyricsSourceAttempt] = []

        if forcedProviderId == nil {
            // 1. Local imported LRC/TTML
            let localStart = nowMs()
            if let localTimeline = localStore.find(for: query) {
                attempts.append(LyricsSourceAttempt(
                    sourceId: "local",
                    displayName: LocalLyricsStore.providerName,
                    status: .hit(localTimeline.syncType),
                    elapsedMs: max(0, nowMs() - localStart)
                ))
                return LyricsResolutionReport(
                    timeline: localTimeline.applyingOffsetMs(offset),
                    appliedOffsetMs: offset,
                    servedFromLocalImport: true,
                    servedFromDiskCache: false,
                    attempts: attempts
                )
            } else {
                attempts.append(LyricsSourceAttempt(
                    sourceId: "local",
                    displayName: LocalLyricsStore.providerName,
                    status: .miss,
                    elapsedMs: max(0, nowMs() - localStart)
                ))
            }

            // 2. Persistent disk cache
            if allowCache {
                let cacheStart = nowMs()
                if let cached = diskCache.load(for: query) {
                    attempts.append(LyricsSourceAttempt(
                        sourceId: "cache",
                        displayName: "Disk Cache",
                        status: .hit(cached.syncType),
                        elapsedMs: max(0, nowMs() - cacheStart)
                    ))
                    return LyricsResolutionReport(
                        timeline: cached.applyingOffsetMs(offset),
                        appliedOffsetMs: offset,
                        servedFromLocalImport: false,
                        servedFromDiskCache: true,
                        attempts: attempts
                    )
                } else {
                    attempts.append(LyricsSourceAttempt(
                        sourceId: "cache",
                        displayName: "Disk Cache",
                        status: .miss,
                        elapsedMs: max(0, nowMs() - cacheStart)
                    ))
                }
            }
        }

        // 3. Offline guard before network calls
        if isOffline() {
            for provider in providers {
                if let forced = forcedProviderId, provider.id != forced { continue }
                attempts.append(LyricsSourceAttempt(
                    sourceId: provider.id,
                    displayName: provider.displayName,
                    status: .skippedOffline
                ))
            }
            return LyricsResolutionReport(
                timeline: nil,
                appliedOffsetMs: offset,
                servedFromLocalImport: false,
                servedFromDiskCache: false,
                attempts: attempts
            )
        }

        // 4. Online providers in priority order
        let wantWordSync = preferWordSync()
        var bestLineSynced: LyricsTimeline?
        var bestPlain: LyricsTimeline?

        for provider in providers {
            if let forced = forcedProviderId, provider.id != forced { continue }

            if forcedProviderId == nil, !isProviderEnabled(provider.id) {
                attempts.append(LyricsSourceAttempt(
                    sourceId: provider.id,
                    displayName: provider.displayName,
                    status: .disabled
                ))
                continue
            }

            guard provider.supports(query: query) else {
                attempts.append(LyricsSourceAttempt(
                    sourceId: provider.id,
                    displayName: provider.displayName,
                    status: .unsupported
                ))
                continue
            }

            if forcedProviderId == nil, wantWordSync, bestLineSynced != nil, !provider.supportsWordSync {
                continue
            }

            let start = nowMs()
            do {
                let result = try await provider.fetchLyrics(for: query)
                let elapsed = max(0, nowMs() - start)
                guard let result, (!result.isEmpty || result.instrumental) else {
                    attempts.append(LyricsSourceAttempt(
                        sourceId: provider.id,
                        displayName: provider.displayName,
                        status: .miss,
                        elapsedMs: elapsed
                    ))
                    continue
                }
                attempts.append(LyricsSourceAttempt(
                    sourceId: provider.id,
                    displayName: provider.displayName,
                    status: .hit(result.syncType),
                    elapsedMs: elapsed
                ))

                if forcedProviderId != nil || result.isWordSynced || (!wantWordSync && result.isSynced) {
                    diskCache.save(result, for: query, pinnedForOffline: pinResultForOffline)
                    return LyricsResolutionReport(
                        timeline: result.applyingOffsetMs(offset),
                        appliedOffsetMs: offset,
                        servedFromLocalImport: false,
                        servedFromDiskCache: false,
                        attempts: attempts
                    )
                }

                if result.isSynced {
                    if bestLineSynced == nil { bestLineSynced = result }
                } else if bestPlain == nil {
                    bestPlain = result
                }
            } catch {
                let elapsed = max(0, nowMs() - start)
                attempts.append(LyricsSourceAttempt(
                    sourceId: provider.id,
                    displayName: provider.displayName,
                    status: .error(String(describing: error)),
                    elapsedMs: elapsed
                ))
            }
        }

        if let best = bestLineSynced ?? bestPlain {
            diskCache.save(best, for: query, pinnedForOffline: pinResultForOffline)
            return LyricsResolutionReport(
                timeline: best.applyingOffsetMs(offset),
                appliedOffsetMs: offset,
                servedFromLocalImport: false,
                servedFromDiskCache: false,
                attempts: attempts
            )
        }

        return LyricsResolutionReport(
            timeline: nil,
            appliedOffsetMs: offset,
            servedFromLocalImport: false,
            servedFromDiskCache: false,
            attempts: attempts
        )
    }

    /// Pre-fetches and pins lyrics to disk for an offline-downloaded track.
    @discardableResult
    public func prefetchForOffline(query: LyricsTrackQuery) async -> Bool {
        let report = await resolve(for: query, allowCache: true, forcedProviderId: nil, pinResultForOffline: true)
        if report.servedFromDiskCache {
            _ = diskCache.pinExisting(for: query)
        }
        return report.timeline != nil
    }
}

private extension NSLock {
    func lyricsWithSync<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
