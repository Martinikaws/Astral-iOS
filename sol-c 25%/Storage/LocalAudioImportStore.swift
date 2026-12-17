// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Round 3 local audio file import, metadata extraction, persistence, and Spotify local-file matching.
// Ported from Astral Android: data/local/LocalFileMatch.kt & ui/screens/LocalFilesScreen.kt behavior.
// iOS 15.0+ compatible (uses AVFoundation AVURLAsset commonMetadata + CMTimeGetSeconds).

import AVFoundation
import Combine
import CoreMedia
import CryptoKit
import Foundation

// MARK: - Imported Local Audio Models

/// Errors thrown while importing a local audio file from the iOS Files picker.
public enum LocalAudioImportError: Error, Equatable, Sendable {
    case unsupportedExtension(String)
    case unreadableFile
    case emptyFile
    case copyFailed(String)
}

/// Extracted tag metadata for a local audio file.
public struct LocalAudioMetadata: Equatable, Sendable {
    public let title: String
    public let artist: String
    public let album: String
    public let durationMs: Int64
    public let artworkData: Data?

    public init(
        title: String,
        artist: String = "",
        album: String = "",
        durationMs: Int64 = 0,
        artworkData: Data? = nil
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.durationMs = max(0, durationMs)
        self.artworkData = artworkData
    }
}

/// One imported local audio file managed inside Astral's `local_audio/` directory.
public struct ImportedAudioTrack: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let storedFilename: String
    public let originalFilename: String
    public let title: String
    public let artist: String
    public let album: String
    public let durationMs: Int64
    public let fileSizeBytes: Int64
    public let fileExtension: String
    public let artworkFilename: String?
    public let importedAtMs: Int64

    /// Canonical play key (`local:<id>`), matching Android `LocalFileMatch.DEVICE_PREFIX`.
    public var playKey: String {
        LocalFileMatcher.deviceFilePrefix + id
    }

    public init(
        id: String,
        storedFilename: String,
        originalFilename: String,
        title: String,
        artist: String = "",
        album: String = "",
        durationMs: Int64 = 0,
        fileSizeBytes: Int64 = 0,
        fileExtension: String,
        artworkFilename: String? = nil,
        importedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1_000)
    ) {
        self.id = id
        self.storedFilename = storedFilename
        self.originalFilename = originalFilename
        self.title = title
        self.artist = artist
        self.album = album
        self.durationMs = max(0, durationMs)
        self.fileSizeBytes = max(0, fileSizeBytes)
        self.fileExtension = fileExtension
        self.artworkFilename = artworkFilename
        self.importedAtMs = importedAtMs
    }
}

// MARK: - Local File Matcher (mirrors Android LocalFileMatch.kt)

/// Parsed components of a `spotify:local:<artist>:<album>:<title>:<durationSec>` URI.
public struct SpotifyLocalDescriptor: Equatable, Sendable {
    public let artist: String
    public let album: String
    public let title: String
    public let durationMs: Int64

    public init(artist: String, album: String, title: String, durationMs: Int64) {
        self.artist = artist
        self.album = album
        self.title = title
        self.durationMs = max(0, durationMs)
    }
}

/// Matches catalog / `spotify:local:` tracks against device-imported local audio files.
public enum LocalFileMatcher {
    public static let spotifyLocalPrefix = "spotify:local:"
    public static let deviceFilePrefix = "local:"
    /// Tolerance for tag vs Spotify whole-second duration differences (matches Android `TOLERANCE_MS`).
    public static let durationToleranceMs: Int64 = 3_000

    public static func isSpotifyLocalURI(_ uri: String) -> Bool {
        uri.hasPrefix(spotifyLocalPrefix)
    }

    public static func isDeviceFileURI(_ uri: String) -> Bool {
        uri.hasPrefix(deviceFilePrefix)
    }

    public static func deviceTrackID(fromPlayKey playKey: String) -> String? {
        guard playKey.hasPrefix(deviceFilePrefix) else { return nil }
        let id = String(playKey.dropFirst(deviceFilePrefix.count))
        return id.isEmpty ? nil : id
    }

    /// Parses `spotify:local:<artist>:<album>:<title>:<durationSec>` into its decoded components.
    public static func parseSpotifyLocalURI(_ uri: String) -> SpotifyLocalDescriptor? {
        guard uri.hasPrefix(spotifyLocalPrefix) else { return nil }
        let remainder = String(uri.dropFirst(spotifyLocalPrefix.count))
        let parts = remainder.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 4 else { return nil }
        func decodeField(_ raw: String) -> String {
            raw.replacingOccurrences(of: "+", with: " ")
                .removingPercentEncoding ?? raw
        }
        let artist = decodeField(parts[0])
        let album = decodeField(parts[1])
        let title = decodeField(parts[2])
        let sec = Int64(parts[3]) ?? 0
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return SpotifyLocalDescriptor(
            artist: artist,
            album: album,
            title: title,
            durationMs: max(0, sec) * 1_000
        )
    }

    /// Normalizes a metadata string to lowercase letters and digits (matches Android `LocalFileMatch.norm`).
    public static func normalize(_ value: String) -> String {
        value.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Finds the best matching imported local audio file for a song by title, optional artist, and duration.
    public static func findMatch(
        title: String,
        artist: String,
        durationMs: Int64,
        in tracks: [ImportedAudioTrack]
    ) -> ImportedAudioTrack? {
        let wantTitle = normalize(title)
        guard !wantTitle.isEmpty else { return nil }
        let wantArtist = normalize(artist)

        let candidates = tracks.filter { track in
            guard normalize(track.title) == wantTitle else { return false }
            if !wantArtist.isEmpty {
                let candidateArtist = normalize(track.artist)
                if !candidateArtist.isEmpty
                    && !candidateArtist.contains(wantArtist)
                    && !wantArtist.contains(candidateArtist) {
                    return false
                }
            }
            if durationMs > 0 && track.durationMs > 0 {
                if abs(track.durationMs - durationMs) > durationToleranceMs {
                    return false
                }
            }
            return true
        }

        guard !candidates.isEmpty else { return nil }
        if durationMs <= 0 {
            return candidates.first
        }
        return candidates.min { lhs, rhs in
            let lDelta = lhs.durationMs > 0 ? abs(lhs.durationMs - durationMs) : Int64.max
            let rDelta = rhs.durationMs > 0 ? abs(rhs.durationMs - durationMs) : Int64.max
            return lDelta < rDelta
        }
    }

    /// Matches a `spotify:local:...` URI against `tracks`.
    public static func findMatch(
        forSpotifyLocalURI uri: String,
        in tracks: [ImportedAudioTrack]
    ) -> ImportedAudioTrack? {
        guard let descriptor = parseSpotifyLocalURI(uri) else { return nil }
        return findMatch(
            title: descriptor.title,
            artist: descriptor.artist,
            durationMs: descriptor.durationMs,
            in: tracks
        )
    }
}

// MARK: - Local Audio Import Store

/// Manages user-imported local audio files copied into `StorageDirectories.localAudioDir`,
/// extracting tags via `AVURLAsset`, persisting the index, and vending authorized `file://` URLs
/// for `SingleTrackPlayer`.
public final class LocalAudioImportStore: ObservableObject, @unchecked Sendable {
    public let objectWillChange = ObservableObjectPublisher()

    public typealias MetadataExtractor = @Sendable (URL) -> LocalAudioMetadata

    public static let supportedExtensions: Set<String> = [
        "mp3", "m4a", "aac", "flac", "wav", "aiff", "aif", "alac", "caf", "ogg", "opus",
    ]

    private let directory: URL
    private let fileManager: FileManager
    private let metadataExtractor: MetadataExtractor
    private let lock = NSLock()
    private var tracksMap: [String: ImportedAudioTrack] = [:]
    private var loaded = false

    public init(
        directories: StorageDirectories,
        fileManager: FileManager = .default,
        metadataExtractor: MetadataExtractor? = nil
    ) {
        self.directory = directories.localAudioDir
        self.fileManager = fileManager
        self.metadataExtractor = metadataExtractor ?? Self.defaultExtractMetadata(from:)
    }

    private var indexURL: URL {
        directory.appendingPathComponent("index.json")
    }

    public func load() {
        lock.withSync {
            ensureLoadedLocked()
        }
        notifyChange()
    }

    /// All imported local tracks ordered newest first.
    public func list() -> [ImportedAudioTrack] {
        lock.withSync {
            ensureLoadedLocked()
            return tracksMap.values.sorted { $0.importedAtMs > $1.importedAtMs }
        }
    }

    /// Looks up an imported track by its `id` or `playKey` (`local:<id>`).
    public func track(forIdOrPlayKey value: String) -> ImportedAudioTrack? {
        let id = LocalFileMatcher.deviceTrackID(fromPlayKey: value) ?? value
        return lock.withSync {
            ensureLoadedLocked()
            return tracksMap[id]
        }
    }

    /// Returns the authorized local `file://` URL for playback in `SingleTrackPlayer`, or `nil` if missing.
    public func fileURL(for track: ImportedAudioTrack) -> URL? {
        let url = directory.appendingPathComponent(track.storedFilename)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    /// Returns the authorized local `file://` URL for a `local:<id>` play key, or `nil` if missing.
    public func fileURL(forPlayKey playKey: String) -> URL? {
        guard let track = track(forIdOrPlayKey: playKey) else { return nil }
        return fileURL(for: track)
    }

    /// Returns the cached embedded artwork `file://` URL if extracted during import.
    public func artworkURL(for track: ImportedAudioTrack) -> URL? {
        guard let name = track.artworkFilename else { return nil }
        let url = directory.appendingPathComponent(name)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    /// Converts an imported audio track into a `LocalPlaylistItem` suitable for `LocalPlaylistsStore`.
    public func playlistItem(for track: ImportedAudioTrack) -> LocalPlaylistItem {
        LocalPlaylistItem(
            uri: track.playKey,
            title: track.title,
            artist: track.artist,
            album: track.album,
            durationMs: track.durationMs,
            artUri: artworkURL(for: track)?.absoluteString ?? ""
        )
    }

    /// Imports one audio file chosen via the iOS Files picker (`.fileImporter` / `UIDocumentPickerViewController`).
    /// Deduplicates identical content by SHA-256 hash so re-importing the same file updates/returns the existing entry.
    @discardableResult
    public func importFile(from sourceURL: URL) throws -> ImportedAudioTrack {
        let ext = sourceURL.pathExtension.lowercased()
        guard Self.supportedExtensions.contains(ext) else {
            throw LocalAudioImportError.unsupportedExtension(ext)
        }

        let didStartAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        guard fileManager.fileExists(atPath: sourceURL.path) else {
            throw LocalAudioImportError.unreadableFile
        }

        let (contentID, fileSize) = try Self.hashAndSize(of: sourceURL)
        guard fileSize > 0 else {
            throw LocalAudioImportError.emptyFile
        }

        let existingTrack: ImportedAudioTrack? = lock.withSync {
            ensureLoadedLocked()
            return tracksMap[contentID]
        }
        if let existingTrack, fileURL(for: existingTrack) != nil {
            return existingTrack
        }

        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try? SafeFileStore.setExcludedFromBackup(true, at: directory)

        let storedFilename = "\(contentID).\(ext)"
        let destURL = directory.appendingPathComponent(storedFilename)
        do {
            if fileManager.fileExists(atPath: destURL.path) {
                try fileManager.removeItem(at: destURL)
            }
            try fileManager.copyItem(at: sourceURL, to: destURL)
        } catch {
            throw LocalAudioImportError.copyFailed(error.localizedDescription)
        }

        let rawMeta = metadataExtractor(destURL)
        let fallback = Self.parseTitleAndArtist(fromFilename: sourceURL.lastPathComponent)
        let resolvedTitle = rawMeta.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? fallback.title
            : rawMeta.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedArtist = rawMeta.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? fallback.artist
            : rawMeta.artist.trimmingCharacters(in: .whitespacesAndNewlines)

        var artworkFilename: String?
        if let artData = rawMeta.artworkData, !artData.isEmpty {
            let artName = "\(contentID).art"
            let artURL = directory.appendingPathComponent(artName)
            if (try? artData.write(to: artURL, options: [.atomic])) != nil {
                artworkFilename = artName
            }
        }

        let track = ImportedAudioTrack(
            id: contentID,
            storedFilename: storedFilename,
            originalFilename: sourceURL.lastPathComponent,
            title: resolvedTitle,
            artist: resolvedArtist,
            album: rawMeta.album.trimmingCharacters(in: .whitespacesAndNewlines),
            durationMs: rawMeta.durationMs,
            fileSizeBytes: fileSize,
            fileExtension: ext,
            artworkFilename: artworkFilename
        )

        lock.withSync {
            ensureLoadedLocked()
            tracksMap[track.id] = track
            persistIndexLocked()
        }
        notifyChange()
        return track
    }

    /// Removes an imported track and its stored audio + artwork files from disk.
    @discardableResult
    public func remove(id: String) -> Bool {
        let removed: Bool = lock.withSync {
            ensureLoadedLocked()
            guard let track = tracksMap.removeValue(forKey: id) else { return false }
            try? fileManager.removeItem(at: directory.appendingPathComponent(track.storedFilename))
            if let art = track.artworkFilename {
                try? fileManager.removeItem(at: directory.appendingPathComponent(art))
            }
            persistIndexLocked()
            return true
        }
        if removed {
            notifyChange()
        }
        return removed
    }

    /// Removes all imported local audio files and clears the index.
    public func removeAll() {
        lock.withSync {
            ensureLoadedLocked()
            for track in tracksMap.values {
                try? fileManager.removeItem(at: directory.appendingPathComponent(track.storedFilename))
                if let art = track.artworkFilename {
                    try? fileManager.removeItem(at: directory.appendingPathComponent(art))
                }
            }
            tracksMap.removeAll()
            try? fileManager.removeItem(at: indexURL)
        }
        notifyChange()
    }

    /// Searches imported local tracks by title, artist, or album.
    public func search(query: String) -> [ImportedAudioTrack] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return list() }
        return list().filter {
            $0.title.localizedCaseInsensitiveContains(needle)
                || $0.artist.localizedCaseInsensitiveContains(needle)
                || $0.album.localizedCaseInsensitiveContains(needle)
        }
    }

    /// Matches a catalog or `spotify:local:` track against imported local files.
    public func match(title: String, artist: String, durationMs: Int64) -> ImportedAudioTrack? {
        LocalFileMatcher.findMatch(title: title, artist: artist, durationMs: durationMs, in: list())
    }

    /// Matches a `spotify:local:...` URI against imported local files.
    public func match(spotifyLocalURI: String) -> ImportedAudioTrack? {
        LocalFileMatcher.findMatch(forSpotifyLocalURI: spotifyLocalURI, in: list())
    }

    /// Total bytes occupied by imported local audio files.
    public func totalBytes() -> Int64 {
        list().reduce(Int64(0)) { $0 + $1.fileSizeBytes }
    }

    // MARK: - Default AVFoundation Metadata Extractor (iOS 15.0+ safe)

    public static func defaultExtractMetadata(from url: URL) -> LocalAudioMetadata {
        let asset = AVURLAsset(url: url)
        let seconds = CMTimeGetSeconds(asset.duration)
        let durationMs: Int64 = (seconds.isFinite && seconds > 0) ? Int64((seconds * 1_000.0).rounded()) : 0

        let common = asset.commonMetadata
        func stringMeta(_ key: AVMetadataKey) -> String {
            let items = AVMetadataItem.metadataItems(from: common, withKey: key, keySpace: .common)
            return items.first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        let artworkItems = AVMetadataItem.metadataItems(
            from: common,
            withKey: AVMetadataKey.commonKeyArtwork,
            keySpace: .common
        )
        let artData = artworkItems.first?.dataValue

        return LocalAudioMetadata(
            title: stringMeta(.commonKeyTitle),
            artist: stringMeta(.commonKeyArtist),
            album: stringMeta(.commonKeyAlbumName),
            durationMs: durationMs,
            artworkData: artData
        )
    }

    /// Fallback parser for untagged filenames (`"Artist - Title.flac"` -> artist + title).
    public static func parseTitleAndArtist(fromFilename filename: String) -> (title: String, artist: String) {
        let stem = URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stem.isEmpty else { return ("Untitled", "") }
        if let sepRange = stem.range(of: " - ") {
            let left = String(stem[..<sepRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let right = String(stem[sepRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !left.isEmpty && !right.isEmpty {
                return (title: right, artist: left)
            }
        }
        return (title: stem, artist: "")
    }

    // MARK: - Private helpers

    private static func hashAndSize(of url: URL) throws -> (id: String, size: Int64) {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            throw LocalAudioImportError.unreadableFile
        }
        defer { try? handle.close() }
        var hasher = SHA256()
        var total: Int64 = 0
        while true {
            let chunk: Data
            do {
                chunk = try handle.read(upToCount: 64 * 1024) ?? Data()
            } catch {
                throw LocalAudioImportError.unreadableFile
            }
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
            total += Int64(chunk.count)
        }
        let digest = hasher.finalize()
        let hex = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        return (id: hex, size: total)
    }

    private func ensureLoadedLocked() {
        guard !loaded else { return }
        loaded = true
        let backupURL = indexURL.appendingPathExtension("bak")
        let data = (try? Data(contentsOf: indexURL)) ?? (try? Data(contentsOf: backupURL))
        guard let data,
              let decoded = try? JSONDecoder().decode([ImportedAudioTrack].self, from: data) else {
            return
        }
        tracksMap = Dictionary(uniqueKeysWithValues: decoded.map { ($0.id, $0) })
    }

    private func persistIndexLocked() {
        let sorted = tracksMap.values.sorted { $0.importedAtMs > $1.importedAtMs }
        guard let data = try? JSONEncoder().encode(sorted) else { return }
        try? SafeFileStore.writeDataSafely(data, to: indexURL, createBackup: true, fileManager: fileManager)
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
