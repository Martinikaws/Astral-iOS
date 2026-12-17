// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: data/local/LocalPlaylists.kt, data/local/ListenHistory.kt,
// and the persistence model of data/LibraryOutbox.kt.

import Combine
import CryptoKit
import Foundation

// MARK: - Local Playlists (local_playlists.json)

/// One occurrence of a local audio file inside a playlist (each entry has its own `key`
/// so the same file can appear more than once). JSON keys match Android `LocalItem`.
public struct LocalPlaylistItem: Codable, Equatable, Identifiable, Sendable {
    public let key: String
    public let uri: String
    public let title: String
    public let artist: String
    public let album: String
    public let durationMs: Int64
    public let artUri: String

    public var id: String { key }

    public init(
        key: String = UUID().uuidString,
        uri: String,
        title: String,
        artist: String = "",
        album: String = "",
        durationMs: Int64 = 0,
        artUri: String = ""
    ) {
        self.key = key
        self.uri = uri
        self.title = title
        self.artist = artist
        self.album = album
        self.durationMs = durationMs
        self.artUri = artUri
    }

    private enum CodingKeys: String, CodingKey {
        case key
        case uri
        case title
        case artist
        case album
        case durationMs = "duration"
        case artUri = "art"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.key = try c.decode(String.self, forKey: .key)
        self.uri = try c.decode(String.self, forKey: .uri)
        self.title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        self.artist = (try? c.decodeIfPresent(String.self, forKey: .artist)) ?? ""
        self.album = (try? c.decodeIfPresent(String.self, forKey: .album)) ?? ""
        self.durationMs = (try? c.decodeIfPresent(Int64.self, forKey: .durationMs)) ?? 0
        self.artUri = (try? c.decodeIfPresent(String.self, forKey: .artUri)) ?? ""
    }
}

/// A playlist stored only on this device. JSON keys match Android `LocalPlaylist`.
public struct LocalPlaylist: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let items: [LocalPlaylistItem]
    public let createdAt: Int64

    public init(
        id: String = UUID().uuidString,
        name: String,
        items: [LocalPlaylistItem] = [],
        createdAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.name = name
        self.items = items
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case items
        case createdAt = "created"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        self.items = (try? c.decodeIfPresent([LocalPlaylistItem].self, forKey: .items)) ?? []
        self.createdAt = (try? c.decodeIfPresent(Int64.self, forKey: .createdAt)) ?? 0
    }
}

/// Persists device-only playlists and local files appended to Spotify playlists (`local_playlists.json`).
public final class LocalPlaylistsStore: ObservableObject, @unchecked Sendable {
    public let objectWillChange = ObservableObjectPublisher()

    private static let schemaVersion = 1

    private struct Envelope: Codable {
        let version: Int
        let playlists: [LocalPlaylist]
        let additions: [String: [LocalPlaylistItem]]
    }

    private struct LegacyV0Envelope: Codable {
        let playlists: [LocalPlaylist]?
        let additions: [String: [LocalPlaylistItem]]?
    }

    private enum DecodeOutcome {
        case loaded(Envelope, needsMigrationSave: Bool)
        case newerSchema(Int)
        case corrupt
    }

    private let fileURL: URL
    private let fileManager: FileManager
    private let lock = NSLock()

    private var playlistsMap: [String: LocalPlaylist] = [:]
    private var additionsMap: [String: [LocalPlaylistItem]] = [:]
    private var loaded = false
    private var loadFailed = false

    public init(directories: StorageDirectories, fileManager: FileManager = .default) {
        self.fileURL = directories.localPlaylistsFile
        self.fileManager = fileManager
    }

    /// `true` when `local_playlists.json` could not be loaded (e.g. written by a newer schema
    /// version or corrupt with no recoverable backup) and writes are paused to prevent data loss.
    public var isLoadFailed: Bool {
        lock.withSync {
            ensureLoadedLocked()
            return loadFailed
        }
    }

    public var playlists: [String: LocalPlaylist] {
        lock.withSync {
            ensureLoadedLocked()
            return playlistsMap
        }
    }

    public var additions: [String: [LocalPlaylistItem]] {
        lock.withSync {
            ensureLoadedLocked()
            return additionsMap
        }
    }

    /// Loads `local_playlists.json` from disk if not yet loaded.
    public func load() {
        lock.withSync {
            ensureLoadedLocked()
        }
        notifyChange()
    }

    /// Device playlists ordered newest first.
    public func list() -> [LocalPlaylist] {
        lock.withSync {
            ensureLoadedLocked()
            return playlistsMap.values.sorted { $0.createdAt > $1.createdAt }
        }
    }

    /// Looks up a single device playlist by ID.
    public func playlist(id: String) -> LocalPlaylist? {
        lock.withSync {
            ensureLoadedLocked()
            return playlistsMap[id]
        }
    }

    @discardableResult
    public func create(name: String, items: [LocalPlaylistItem] = []) -> LocalPlaylist {
        let playlist = LocalPlaylist(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            items: items
        )
        mutate {
            playlistsMap[playlist.id] = playlist
        }
        return playlist
    }

    public func rename(id: String, name: String) {
        mutate {
            guard let existing = playlistsMap[id] else { return }
            playlistsMap[id] = LocalPlaylist(
                id: existing.id,
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                items: existing.items,
                createdAt: existing.createdAt
            )
        }
    }

    public func delete(id: String) {
        mutate {
            playlistsMap.removeValue(forKey: id)
        }
    }

    public func addItem(_ item: LocalPlaylistItem, toPlaylist id: String) {
        addItems([item], toPlaylist: id)
    }

    public func addItems(_ items: [LocalPlaylistItem], toPlaylist id: String) {
        guard !items.isEmpty else { return }
        mutate {
            guard let existing = playlistsMap[id] else { return }
            playlistsMap[id] = LocalPlaylist(
                id: existing.id,
                name: existing.name,
                items: existing.items + items,
                createdAt: existing.createdAt
            )
        }
    }

    public func removeItem(key: String, fromPlaylist id: String) {
        mutate {
            guard let existing = playlistsMap[id] else { return }
            playlistsMap[id] = LocalPlaylist(
                id: existing.id,
                name: existing.name,
                items: existing.items.filter { $0.key != key },
                createdAt: existing.createdAt
            )
        }
    }

    /// Reorders an item inside a local playlist by index. Out-of-bounds indices are ignored.
    public func reorderItem(inPlaylist id: String, fromIndex: Int, toIndex: Int) {
        mutate {
            guard let existing = playlistsMap[id],
                  existing.items.indices.contains(fromIndex) else { return }
            var updated = existing.items
            let moved = updated.remove(at: fromIndex)
            let clampedTarget = max(0, min(toIndex, updated.count))
            updated.insert(moved, at: clampedTarget)
            playlistsMap[id] = LocalPlaylist(
                id: existing.id,
                name: existing.name,
                items: updated,
                createdAt: existing.createdAt
            )
        }
    }

    /// Returns `true` if the playlist already contains at least one entry with `uri`.
    public func containsTrack(uri: String, inPlaylist id: String) -> Bool {
        lock.withSync {
            ensureLoadedLocked()
            return playlistsMap[id]?.items.contains(where: { $0.uri == uri }) ?? false
        }
    }

    /// Case-insensitive search across playlist names and their track metadata, ordered newest first.
    public func searchPlaylists(query: String) -> [LocalPlaylist] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return list() }
        return lock.withSync {
            ensureLoadedLocked()
            return playlistsMap.values
                .filter { playlist in
                    playlist.name.localizedCaseInsensitiveContains(needle)
                        || playlist.items.contains {
                            $0.title.localizedCaseInsensitiveContains(needle)
                                || $0.artist.localizedCaseInsensitiveContains(needle)
                                || $0.album.localizedCaseInsensitiveContains(needle)
                        }
                }
                .sorted { $0.createdAt > $1.createdAt }
        }
    }

    /// Case-insensitive search within a single playlist's items.
    public func searchItems(inPlaylist id: String, query: String) -> [LocalPlaylistItem] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return lock.withSync {
            ensureLoadedLocked()
            guard let items = playlistsMap[id]?.items else { return [] }
            guard !needle.isEmpty else { return items }
            return items.filter {
                $0.title.localizedCaseInsensitiveContains(needle)
                    || $0.artist.localizedCaseInsensitiveContains(needle)
                    || $0.album.localizedCaseInsensitiveContains(needle)
            }
        }
    }

    public func addToSpotifyPlaylist(spotifyPlaylistId: String, item: LocalPlaylistItem) {
        mutate {
            additionsMap[spotifyPlaylistId, default: []].append(item)
        }
    }

    public func removeFromSpotifyPlaylist(spotifyPlaylistId: String, itemKey: String) {
        mutate {
            let remaining = (additionsMap[spotifyPlaylistId] ?? []).filter { $0.key != itemKey }
            if remaining.isEmpty {
                additionsMap.removeValue(forKey: spotifyPlaylistId)
            } else {
                additionsMap[spotifyPlaylistId] = remaining
            }
        }
    }

    public func additions(forSpotifyPlaylist spotifyPlaylistId: String) -> [LocalPlaylistItem] {
        lock.withSync {
            ensureLoadedLocked()
            return additionsMap[spotifyPlaylistId] ?? []
        }
    }

    // MARK: - Private helpers

    private func ensureLoadedLocked() {
        guard !loaded else { return }
        let backupURL = fileURL.appendingPathExtension("bak")

        if !fileManager.fileExists(atPath: fileURL.path) {
            if fileManager.fileExists(atPath: backupURL.path),
               let bakData = try? Data(contentsOf: backupURL),
               case .loaded(let envelope, _) = Self.decodeEnvelope(from: bakData) {
                applyEnvelopeLocked(envelope)
                persistLocked(createBackup: false)
                return
            }
            loaded = true
            loadFailed = false
            return
        }

        guard let data = try? Data(contentsOf: fileURL) else {
            loadFailed = true
            return
        }

        switch Self.decodeEnvelope(from: data) {
        case .loaded(let envelope, let needsMigrationSave):
            applyEnvelopeLocked(envelope)
            if needsMigrationSave {
                persistLocked(createBackup: true)
            }
        case .newerSchema:
            // Preserve the newer-schema file; do not fall back to backup or overwrite it.
            loadFailed = true
        case .corrupt:
            if fileManager.fileExists(atPath: backupURL.path),
               let bakData = try? Data(contentsOf: backupURL),
               case .loaded(let envelope, _) = Self.decodeEnvelope(from: bakData) {
                applyEnvelopeLocked(envelope)
                persistLocked(createBackup: false)
            } else {
                // Preserve the corrupt primary file rather than overwriting it with an empty store.
                loadFailed = true
            }
        }
    }

    private func applyEnvelopeLocked(_ envelope: Envelope) {
        loaded = true
        loadFailed = false
        playlistsMap.removeAll()
        for playlist in envelope.playlists {
            playlistsMap[playlist.id] = playlist
        }
        additionsMap = envelope.additions.filter { !$0.value.isEmpty }
    }

    private func persistLocked(createBackup: Bool) {
        let envelope = Envelope(
            version: Self.schemaVersion,
            playlists: Array(playlistsMap.values),
            additions: additionsMap
        )
        if let data = try? JSONEncoder().encode(envelope) {
            try? SafeFileStore.writeDataSafely(data, to: fileURL, createBackup: createBackup, fileManager: fileManager)
        }
    }

    private struct VersionProbe: Decodable {
        let version: Int?
    }

    private static func decodeEnvelope(from data: Data) -> DecodeOutcome {
        guard let rawObject = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .corrupt
        }
        let decoder = JSONDecoder()
        if rawObject["version"] != nil {
            guard let probe = try? decoder.decode(VersionProbe.self, from: data),
                  let version = probe.version else {
                return .corrupt
            }
            if version > schemaVersion {
                return .newerSchema(version)
            }
            if version < 0 {
                return .corrupt
            }
        }
        if let envelope = try? decoder.decode(Envelope.self, from: data) {
            if envelope.version == schemaVersion {
                return .loaded(envelope, needsMigrationSave: false)
            }
            if envelope.version == 0 {
                let migrated = Envelope(
                    version: schemaVersion,
                    playlists: envelope.playlists,
                    additions: envelope.additions
                )
                return .loaded(migrated, needsMigrationSave: true)
            }
            return .corrupt
        }
        // Legacy v0 schema: no "version" field, at least one of "playlists" or "additions".
        if rawObject["version"] == nil,
           rawObject["playlists"] != nil || rawObject["additions"] != nil,
           let legacy = try? decoder.decode(LegacyV0Envelope.self, from: data) {
            let migrated = Envelope(
                version: schemaVersion,
                playlists: legacy.playlists ?? [],
                additions: legacy.additions ?? [:]
            )
            return .loaded(migrated, needsMigrationSave: true)
        }
        return .corrupt
    }

    private func mutate(_ change: () -> Void) {
        let didMutate: Bool = lock.withSync {
            ensureLoadedLocked()
            guard loaded && !loadFailed else { return false }
            change()
            persistLocked(createBackup: true)
            return true
        }
        if didMutate {
            notifyChange()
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

// MARK: - Listen History & Recap Stats (listen_history.jsonl / listen_stats.json)

/// Where a recorded listen originated.
public enum ListenSource: String, Codable, Equatable, Hashable, Sendable {
    case spotify = "SPOTIFY"
    case youtubeMusic = "YOUTUBE_MUSIC"
    case download = "DOWNLOAD"
    case local = "LOCAL"
}

/// One listen event (>= 30s played), serialized one JSON object per line in `listen_history.jsonl`.
public struct ListenRecord: Codable, Equatable, Sendable {
    public let atMs: Int64
    public let key: String
    public let title: String
    public let artist: String
    public let album: String
    public let cover: String
    public let playedMs: Int64
    public let source: ListenSource
    public let artists: [String]

    public init(
        atMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        key: String,
        title: String,
        artist: String,
        album: String = "",
        cover: String = "",
        playedMs: Int64,
        source: ListenSource,
        artists: [String]? = nil
    ) {
        self.atMs = atMs
        self.key = key
        self.title = title
        self.artist = artist
        self.album = album
        self.cover = cover
        self.playedMs = playedMs
        self.source = source
        if let artists, !artists.isEmpty {
            self.artists = artists
        } else {
            let first = artist.split(separator: ",", maxSplits: 1).first
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
            self.artists = first.isEmpty ? [] : [first]
        }
    }

    private enum CodingKeys: String, CodingKey {
        case atMs = "at"
        case key
        case title
        case artist
        case album
        case cover
        case playedMs = "ms"
        case source = "src"
        case artists
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.atMs = try c.decode(Int64.self, forKey: .atMs)
        self.key = try c.decode(String.self, forKey: .key)
        self.title = try c.decode(String.self, forKey: .title)
        let artistStr = (try? c.decodeIfPresent(String.self, forKey: .artist)) ?? ""
        self.artist = artistStr
        self.album = (try? c.decodeIfPresent(String.self, forKey: .album)) ?? ""
        self.cover = (try? c.decodeIfPresent(String.self, forKey: .cover)) ?? ""
        self.playedMs = try c.decode(Int64.self, forKey: .playedMs)
        let rawSrc = (try? c.decodeIfPresent(String.self, forKey: .source)) ?? ListenSource.spotify.rawValue
        self.source = ListenSource(rawValue: rawSrc) ?? .spotify
        let decodedArtists = ((try? c.decodeIfPresent([String].self, forKey: .artists)) ?? [])
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if !decodedArtists.isEmpty {
            self.artists = decodedArtists
        } else {
            let first = artistStr.split(separator: ",", maxSplits: 1).first
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
            self.artists = first.isEmpty ? [] : [first]
        }
    }
}

public struct RankedListenItem: Equatable, Sendable {
    public let name: String
    public let subtitle: String
    public let cover: String
    public let count: Int
    public let minutes: Int64

    public init(name: String, subtitle: String, cover: String, count: Int, minutes: Int64) {
        self.name = name
        self.subtitle = subtitle
        self.cover = cover
        self.count = count
        self.minutes = minutes
    }
}

public struct ListenRecap: Equatable, Sendable {
    public let listens: Int
    public let minutes: Int64
    public let bySource: [ListenSource: Int64]
    public let topTracks: [RankedListenItem]
    public let topArtists: [RankedListenItem]
    public let topAlbums: [RankedListenItem]

    public init(
        listens: Int,
        minutes: Int64,
        bySource: [ListenSource: Int64],
        topTracks: [RankedListenItem],
        topArtists: [RankedListenItem],
        topAlbums: [RankedListenItem]
    ) {
        self.listens = listens
        self.minutes = minutes
        self.bySource = bySource
        self.topTracks = topTracks
        self.topArtists = topArtists
        self.topAlbums = topAlbums
    }
}

public struct WeeklyListenBucket: Equatable, Sendable {
    public let startMs: Int64
    public let minutes: Int64

    public init(startMs: Int64, minutes: Int64) {
        self.startMs = startMs
        self.minutes = minutes
    }
}

public struct DayListenStat: Equatable, Sendable {
    public let date: String
    public let label: String
    public let minutes: Int64
    public let seconds: Int64

    public init(date: String, label: String, minutes: Int64, seconds: Int64) {
        self.date = date
        self.label = label
        self.minutes = minutes
        self.seconds = seconds
    }
}

public struct MonthlyListenRecap: Equatable, Sendable {
    public let month: String
    public let monthLabel: String
    public let totalMinutes: Int64
    public let listens: Int
    public let streakDays: Int
    public let topTrack: RankedListenItem?
    public let topArtist: RankedListenItem?

    public init(
        month: String,
        monthLabel: String,
        totalMinutes: Int64,
        listens: Int,
        streakDays: Int,
        topTrack: RankedListenItem?,
        topArtist: RankedListenItem?
    ) {
        self.month = month
        self.monthLabel = monthLabel
        self.totalMinutes = totalMinutes
        self.listens = listens
        self.streakDays = streakDays
        self.topTrack = topTrack
        self.topArtist = topArtist
    }
}

public struct TimeListenedSummary: Equatable, Sendable {
    public let todayMinutes: Int64
    public let todaySeconds: Int64
    public let totalMinutes: Int64
    public let last7Days: [DayListenStat]
    public let streakDays: Int
    public let monthlyRecap: MonthlyListenRecap

    public init(
        todayMinutes: Int64,
        todaySeconds: Int64,
        totalMinutes: Int64,
        last7Days: [DayListenStat],
        streakDays: Int,
        monthlyRecap: MonthlyListenRecap
    ) {
        self.todayMinutes = todayMinutes
        self.todaySeconds = todaySeconds
        self.totalMinutes = totalMinutes
        self.last7Days = last7Days
        self.streakDays = streakDays
        self.monthlyRecap = monthlyRecap
    }
}

/// On-device listening history (`listen_history.jsonl`), incremental stats cache (`listen_stats.json`),
/// and per-account parking/claiming (`listen-history/<key>.jsonl`).
/// Nothing is reported externally.
public final class ListenHistoryStore: ObservableObject, @unchecked Sendable {
    public let objectWillChange = ObservableObjectPublisher()

    public static let minPlayedMs: Int64 = 30_000

    private struct AggItem: Codable {
        let name: String
        let sub: String
        var cover: String
        var count: Int
        var ms: Int64
    }

    private struct StatsSnapshot: Codable {
        var totalMs: Int64 = 0
        var listenCount: Int = 0
        var daily: [String: Int64] = [:]
        var monthly: [String: Int64] = [:]
        var tracks: [String: AggItem] = [:]
        var artists: [String: AggItem] = [:]

        mutating func add(_ listen: ListenRecord, dateKey: String) {
            let sec = max(0, listen.playedMs / 1_000)
            let month = String(dateKey.prefix(7))
            daily[dateKey, default: 0] += sec
            monthly[month, default: 0] += sec
            totalMs += listen.playedMs
            listenCount += 1

            let trackKey = "\(listen.title)\u{0000}\(listen.artist)"
            if var existing = tracks[trackKey] {
                existing.count += 1
                existing.ms += listen.playedMs
                if existing.cover.isEmpty && !listen.cover.isEmpty {
                    existing.cover = listen.cover
                }
                tracks[trackKey] = existing
            } else {
                tracks[trackKey] = AggItem(
                    name: listen.title,
                    sub: listen.artist,
                    cover: listen.cover,
                    count: 1,
                    ms: listen.playedMs
                )
            }

            for artistName in listen.artists {
                let trimmed = artistName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                if var existing = artists[trimmed] {
                    existing.count += 1
                    existing.ms += listen.playedMs
                    if existing.cover.isEmpty && !listen.cover.isEmpty {
                        existing.cover = listen.cover
                    }
                    artists[trimmed] = existing
                } else {
                    artists[trimmed] = AggItem(
                        name: trimmed,
                        sub: "",
                        cover: listen.cover,
                        count: 1,
                        ms: listen.playedMs
                    )
                }
            }
        }
    }

    private let directories: StorageDirectories
    private let fileManager: FileManager
    private let lock = NSLock()

    private var cachedHistory: [ListenRecord]?
    private var cachedStats: StatsSnapshot?

    public init(directories: StorageDirectories, fileManager: FileManager = .default) {
        self.directories = directories
        self.fileManager = fileManager
    }

    /// Splits `"A, B"` only when artist IDs agree in count, preserving comma-containing names
    /// like `"Tyler, The Creator"` when `artistIds.count <= 1`.
    public static func splitArtists(line: String, artistIds: [String]) -> [String] {
        let names = line.components(separatedBy: ", ")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if artistIds.count > 1 && names.count == artistIds.count {
            return names
        }
        let whole = line.trimmingCharacters(in: .whitespacesAndNewlines)
        return whole.isEmpty ? [] : [whole]
    }

    /// Records a listen if it meets `minPlayedMs` (30 seconds) and has a non-blank title.
    public func record(_ listen: ListenRecord, timeZone: TimeZone = .current) {
        guard listen.playedMs >= Self.minPlayedMs,
              !listen.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        guard let data = try? JSONEncoder().encode(listen),
              let line = String(data: data, encoding: .utf8) else {
            return
        }
        let recorded: Bool = lock.withSync {
            // Load or rebuild prior stats BEFORE appending the new listen so missing stats
            // do not count the newly appended listen twice.
            var stats = loadOrBuildStatsLocked(timeZone: timeZone)
            do {
                try SafeFileStore.appendLine(line, to: directories.listenHistoryFile, fileManager: fileManager)
            } catch {
                return false
            }
            if cachedHistory != nil {
                cachedHistory?.append(listen)
            }
            stats.add(listen, dateKey: Self.dateKey(forMs: listen.atMs, timeZone: timeZone))
            cachedStats = stats
            saveStatsLocked(stats)
            return true
        }
        if recorded {
            notifyChange()
        }
    }

    public func all() -> [ListenRecord] {
        lock.withSync { allLocked() }
    }

    /// Returns listens ordered newest-first, optionally deduplicated by track key.
    public func recent(limit: Int = 50, deduplicateByKey: Bool = false) -> [ListenRecord] {
        guard limit > 0 else { return [] }
        return lock.withSync {
            let newestFirst = allLocked().reversed()
            if !deduplicateByKey {
                return Array(newestFirst.prefix(limit))
            }
            var seen: Set<String> = []
            var result: [ListenRecord] = []
            result.reserveCapacity(min(limit, newestFirst.count))
            for item in newestFirst {
                let dedupeKey = item.key.isEmpty ? "\(item.title)\u{0000}\(item.artist)" : item.key
                if seen.insert(dedupeKey).inserted {
                    result.append(item)
                    if result.count >= limit { break }
                }
            }
            return result
        }
    }

    /// Returns the number of recorded listens matching `key`.
    public func playCount(forKey key: String) -> Int {
        guard !key.isEmpty else { return 0 }
        return lock.withSync {
            allLocked().reduce(0) { $0 + ($1.key == key ? 1 : 0) }
        }
    }

    /// Removes matching listen entries and rebuilds cached stats. Returns `true` if any entry was removed.
    @discardableResult
    public func remove(atMs: Int64, key: String, timeZone: TimeZone = .current) -> Bool {
        let removed: Bool = lock.withSync {
            let current = allLocked()
            let remaining = current.filter { !($0.atMs == atMs && $0.key == key) }
            guard remaining.count != current.count else { return false }

            if remaining.isEmpty {
                try? fileManager.removeItem(at: directories.listenHistoryFile)
                try? fileManager.removeItem(at: directories.listenStatsFile)
                cachedHistory = []
                cachedStats = StatsSnapshot()
                return true
            }

            let encoder = JSONEncoder()
            let lines: [String] = remaining.compactMap { item in
                guard let data = try? encoder.encode(item) else { return nil }
                return String(data: data, encoding: .utf8)
            }
            let payload = lines.joined(separator: "\n") + "\n"
            do {
                try SafeFileStore.writeTextSafely(payload, to: directories.listenHistoryFile, fileManager: fileManager)
            } catch {
                return false
            }
            cachedHistory = remaining
            var rebuilt = StatsSnapshot()
            for item in remaining {
                rebuilt.add(item, dateKey: Self.dateKey(forMs: item.atMs, timeZone: timeZone))
            }
            cachedStats = rebuilt
            saveStatsLocked(rebuilt)
            return true
        }
        if removed {
            notifyChange()
        }
        return removed
    }

    /// The account key currently stamped on active listen history, if any.
    public var currentOwner: String? {
        lock.withSync { readOwnerLocked() }
    }

    public func clear() {
        lock.withSync {
            cachedHistory = nil
            cachedStats = nil
            try? fileManager.removeItem(at: directories.listenHistoryFile)
            try? fileManager.removeItem(at: directories.listenStatsFile)
            try? fileManager.removeItem(at: directories.listenHistoryOwnerFile)
        }
        notifyChange()
    }

    // MARK: - Per-account parking & claiming

    public func park(accountKey: String?) {
        let didPark: Bool = lock.withSync {
            let owner = readOwnerLocked() ?? accountKey ?? "unclaimed-\(Int64(Date().timeIntervalSince1970 * 1000))"
            if fileManager.fileExists(atPath: directories.listenHistoryFile.path) {
                guard moveOrAppendLocked(from: directories.listenHistoryFile, to: parkedFile(for: owner)) else {
                    return false
                }
            }
            try? fileManager.removeItem(at: directories.listenHistoryOwnerFile)
            try? fileManager.removeItem(at: directories.listenStatsFile)
            cachedHistory = nil
            cachedStats = nil
            return true
        }
        if didPark {
            notifyChange()
        }
    }

    public func claim(accountKey: String) {
        let trimmed = accountKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let didChange: Bool = lock.withSync {
            let owner = readOwnerLocked()
            if owner == trimmed { return false }
            if let owner, fileManager.fileExists(atPath: directories.listenHistoryFile.path) {
                guard moveOrAppendLocked(from: directories.listenHistoryFile, to: parkedFile(for: owner)) else {
                    return false
                }
            }
            let parked = parkedFile(for: trimmed)
            if fileManager.fileExists(atPath: parked.path) {
                guard moveOrAppendLocked(from: parked, to: directories.listenHistoryFile) else {
                    return false
                }
            }
            try? SafeFileStore.writeTextSafely(trimmed, to: directories.listenHistoryOwnerFile, fileManager: fileManager)
            try? fileManager.removeItem(at: directories.listenStatsFile)
            cachedHistory = nil
            cachedStats = nil
            return true
        }
        if didChange {
            notifyChange()
        }
    }

    public func forget(accountKey: String) {
        let trimmed = accountKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lock.withSync {
            try? fileManager.removeItem(at: parkedFile(for: trimmed))
        }
    }

    // MARK: - Queries & summaries

    public func recap(sinceMs: Int64) -> ListenRecap {
        let filtered = all().filter { $0.atMs >= sinceMs }
        let minutes = filtered.reduce(Int64(0)) { $0 + $1.playedMs } / 60_000

        var bySourceMs: [ListenSource: Int64] = [:]
        for item in filtered {
            bySourceMs[item.source, default: 0] += item.playedMs
        }
        let bySource = bySourceMs.mapValues { $0 / 60_000 }

        let topTracks = rank(
            filtered,
            key: { "\($0.title)\u{0000}\($0.artist)" },
            displayName: { $0.title },
            subtitle: { $0.artist }
        )
        let topArtists = rankArtists(filtered)
        let topAlbums = rank(
            filtered,
            key: { $0.album },
            displayName: { $0.album },
            subtitle: { $0.artist }
        )

        return ListenRecap(
            listens: filtered.count,
            minutes: minutes,
            bySource: bySource,
            topTracks: topTracks,
            topArtists: topArtists,
            topAlbums: topAlbums
        )
    }

    public func weekly(
        weeks: Int = 8,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        calendar: Calendar = .current
    ) -> [WeeklyListenBucket] {
        guard weeks > 0 else { return [] }
        let listens = all()
        let nowDate = Date(timeIntervalSince1970: TimeInterval(nowMs) / 1000.0)
        var startOfWeek = calendar.startOfDay(for: nowDate)
        var stepCount = 0
        while calendar.component(.weekday, from: startOfWeek) != calendar.firstWeekday && stepCount < 7 {
            guard let prev = calendar.date(byAdding: .day, value: -1, to: startOfWeek) else { break }
            startOfWeek = prev
            stepCount += 1
        }

        var starts: [Int64] = []
        var cursor = startOfWeek
        for idx in 0..<weeks {
            if idx > 0, let prevWeek = calendar.date(byAdding: .weekOfYear, value: -1, to: cursor) {
                cursor = prevWeek
            }
            starts.append(Int64(cursor.timeIntervalSince1970 * 1000))
        }
        starts.reverse()
        let ends = Array(starts.dropFirst()) + [Int64.max]

        return starts.indices.map { i in
            let ms = listens
                .filter { $0.atMs >= starts[i] && $0.atMs < ends[i] && $0.atMs <= nowMs }
                .reduce(Int64(0)) { $0 + $1.playedMs }
            return WeeklyListenBucket(startMs: starts[i], minutes: ms / 60_000)
        }
    }

    public func totalMinutesListened(timeZone: TimeZone = .current) -> Int64 {
        lock.withSync { loadOrBuildStatsLocked(timeZone: timeZone).totalMs / 60_000 }
    }

    public func dailySeconds(dateKey: String, timeZone: TimeZone = .current) -> Int64 {
        lock.withSync { loadOrBuildStatsLocked(timeZone: timeZone).daily[dateKey] ?? 0 }
    }

    public func monthlyMinutes(monthKey: String, timeZone: TimeZone = .current) -> Int64 {
        lock.withSync { (loadOrBuildStatsLocked(timeZone: timeZone).monthly[monthKey] ?? 0) / 60 }
    }

    public func listeningStreak(
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        calendar: Calendar = .current
    ) -> Int {
        let daily = lock.withSync { loadOrBuildStatsLocked(timeZone: calendar.timeZone).daily }
        var day = calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(nowMs) / 1000.0))
        let todayKey = Self.dateKey(for: day, timeZone: calendar.timeZone)
        if (daily[todayKey] ?? 0) <= 0 {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day) else { return 0 }
            day = yesterday
        }

        var streak = 0
        while true {
            let key = Self.dateKey(for: day, timeZone: calendar.timeZone)
            guard (daily[key] ?? 0) > 0 else { break }
            streak += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = prev
        }
        return streak
    }

    public func timeListenedSummary(
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> TimeListenedSummary {
        let stats = lock.withSync { loadOrBuildStatsLocked(timeZone: calendar.timeZone) }
        let nowDate = Date(timeIntervalSince1970: TimeInterval(nowMs) / 1000.0)
        let todayKey = Self.dateKey(for: nowDate, timeZone: calendar.timeZone)
        let todaySec = stats.daily[todayKey] ?? 0

        let dayFormatter = DateFormatter()
        dayFormatter.calendar = calendar
        dayFormatter.timeZone = calendar.timeZone
        dayFormatter.locale = locale
        dayFormatter.dateFormat = "EEE"

        var last7: [DayListenStat] = []
        for offset in stride(from: 6, through: 0, by: -1) {
            let date = calendar.date(byAdding: .day, value: -offset, to: nowDate) ?? nowDate
            let key = Self.dateKey(for: date, timeZone: calendar.timeZone)
            let sec = stats.daily[key] ?? 0
            last7.append(DayListenStat(
                date: key,
                label: dayFormatter.string(from: date),
                minutes: sec / 60,
                seconds: sec
            ))
        }

        let monthComponents = calendar.dateComponents([.year, .month], from: nowDate)
        let monthStart = calendar.date(from: monthComponents) ?? nowDate
        let monthStartMs = Int64(monthStart.timeIntervalSince1970 * 1000)
        let monthKey = String(todayKey.prefix(7))

        let monthFormatter = DateFormatter()
        monthFormatter.calendar = calendar
        monthFormatter.timeZone = calendar.timeZone
        monthFormatter.locale = locale
        monthFormatter.dateFormat = "MMMM yyyy"

        let monthRecap = recap(sinceMs: monthStartMs)
        let monthMinutes = max(monthRecap.minutes, (stats.monthly[monthKey] ?? 0) / 60)
        let streak = listeningStreak(nowMs: nowMs, calendar: calendar)

        return TimeListenedSummary(
            todayMinutes: todaySec / 60,
            todaySeconds: todaySec,
            totalMinutes: stats.totalMs / 60_000,
            last7Days: last7,
            streakDays: streak,
            monthlyRecap: MonthlyListenRecap(
                month: monthKey,
                monthLabel: monthFormatter.string(from: monthStart),
                totalMinutes: monthMinutes,
                listens: monthRecap.listens,
                streakDays: streak,
                topTrack: monthRecap.topTracks.first,
                topArtist: monthRecap.topArtists.first
            )
        )
    }

    // MARK: - Private helpers

    private func allLocked() -> [ListenRecord] {
        if let cachedHistory { return cachedHistory }
        guard fileManager.fileExists(atPath: directories.listenHistoryFile.path),
              let text = try? SafeFileStore.readText(from: directories.listenHistoryFile) else {
            return []
        }
        let decoder = JSONDecoder()
        let parsed: [ListenRecord] = text.split(whereSeparator: \.isNewline).compactMap { line in
            guard let data = String(line).data(using: .utf8) else { return nil }
            return try? decoder.decode(ListenRecord.self, from: data)
        }
        cachedHistory = parsed
        return parsed
    }

    private func loadOrBuildStatsLocked(timeZone: TimeZone) -> StatsSnapshot {
        if let cachedStats { return cachedStats }
        if fileManager.fileExists(atPath: directories.listenStatsFile.path),
           let data = try? Data(contentsOf: directories.listenStatsFile),
           let decoded = try? JSONDecoder().decode(StatsSnapshot.self, from: data) {
            cachedStats = decoded
            return decoded
        }
        var rebuilt = StatsSnapshot()
        let history = allLocked()
        for item in history {
            rebuilt.add(item, dateKey: Self.dateKey(forMs: item.atMs, timeZone: timeZone))
        }
        cachedStats = rebuilt
        if !history.isEmpty {
            saveStatsLocked(rebuilt)
        }
        return rebuilt
    }

    private func saveStatsLocked(_ snapshot: StatsSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? SafeFileStore.writeDataSafely(data, to: directories.listenStatsFile, fileManager: fileManager)
    }

    private func parkedFile(for key: String) -> URL {
        // Use a collision-free SHA-256 hex digest so keys like "a:b" and "a_b" never collide.
        let digest = SHA256.hash(data: Data(key.utf8))
        let hex = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        return directories.listenHistoryParkedRoot.appendingPathComponent("\(hex).jsonl")
    }

    private func readOwnerLocked() -> String? {
        guard let text = try? SafeFileStore.readText(from: directories.listenHistoryOwnerFile) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Moves or appends `source` into `destination`, returning `true` only if `destination`
    /// committed safely. Never deletes `source` if reading or appending fails.
    @discardableResult
    private func moveOrAppendLocked(from source: URL, to destination: URL) -> Bool {
        do {
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !fileManager.fileExists(atPath: destination.path) {
                do {
                    try fileManager.moveItem(at: source, to: destination)
                    return true
                } catch {
                    // Fall through to read+append when cross-volume or race created destination.
                }
            }
            let text = try SafeFileStore.readText(from: source)
            if !text.isEmpty {
                let trimmed = text.hasSuffix("\n") ? String(text.dropLast()) : text
                try SafeFileStore.appendLine(trimmed, to: destination, fileManager: fileManager)
            }
            try fileManager.removeItem(at: source)
            return true
        } catch {
            return false
        }
    }

    private func rank(
        _ list: [ListenRecord],
        key: (ListenRecord) -> String,
        displayName: (ListenRecord) -> String,
        subtitle: (ListenRecord) -> String
    ) -> [RankedListenItem] {
        var groups: [String: [ListenRecord]] = [:]
        for item in list {
            let k = key(item)
            guard !k.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            groups[k, default: []].append(item)
        }
        return groups.values.compactMap { bucket -> RankedListenItem? in
            guard let first = bucket.first else { return nil }
            let name = displayName(first)
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let minutes = bucket.reduce(Int64(0)) { $0 + $1.playedMs } / 60_000
            return RankedListenItem(
                name: name,
                subtitle: subtitle(first),
                cover: first.cover,
                count: bucket.count,
                minutes: minutes
            )
        }
        .sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs.minutes > rhs.minutes
        }
        .prefix(10)
        .map { $0 }
    }

    private func rankArtists(_ list: [ListenRecord]) -> [RankedListenItem] {
        var groups: [String: [ListenRecord]] = [:]
        for listen in list {
            for artist in listen.artists {
                let trimmed = artist.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                groups[trimmed, default: []].append(listen)
            }
        }
        return groups.map { name, bucket in
            let minutes = bucket.reduce(Int64(0)) { $0 + $1.playedMs } / 60_000
            return RankedListenItem(
                name: name,
                subtitle: "",
                cover: bucket.first?.cover ?? "",
                count: bucket.count,
                minutes: minutes
            )
        }
        .sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs.minutes > rhs.minutes
        }
        .prefix(10)
        .map { $0 }
    }

    private static func dateKey(forMs ms: Int64, timeZone: TimeZone) -> String {
        dateKey(for: Date(timeIntervalSince1970: TimeInterval(ms) / 1000.0), timeZone: timeZone)
    }

    private static func dateKey(for date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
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

// MARK: - Playback Listen Session Tracker

/// Accumulates active playback time for the currently playing track and emits a `ListenRecord`
/// at most once per play session once `ListenHistoryStore.minPlayedMs` (30 seconds) is reached.
public final class ListenSessionTracker: @unchecked Sendable {
    public struct TrackMetadata: Equatable, Sendable {
        public let key: String
        public let title: String
        public let artist: String
        public let album: String
        public let cover: String
        public let source: ListenSource
        public let artists: [String]?

        public init(
            key: String,
            title: String,
            artist: String,
            album: String = "",
            cover: String = "",
            source: ListenSource,
            artists: [String]? = nil
        ) {
            self.key = key
            self.title = title
            self.artist = artist
            self.album = album
            self.cover = cover
            self.source = source
            self.artists = artists
        }
    }

    private let lock = NSLock()
    private let minPlayedMs: Int64
    private let maxTickDeltaMs: Int64
    private weak var historyStore: ListenHistoryStore?

    private var currentTrack: TrackMetadata?
    private var accumulatedMs: Int64 = 0
    private var lastTickMs: Int64?
    private var wasPlaying = false
    private var hasRecordedCurrent = false

    public init(
        historyStore: ListenHistoryStore? = nil,
        minPlayedMs: Int64 = ListenHistoryStore.minPlayedMs,
        maxTickDeltaMs: Int64 = 60_000
    ) {
        self.historyStore = historyStore
        self.minPlayedMs = max(1, minPlayedMs)
        self.maxTickDeltaMs = max(1_000, maxTickDeltaMs)
    }

    /// Starts tracking a new track play session. If a previous track reached the threshold and
    /// had not yet been recorded, it is finalized and returned.
    @discardableResult
    public func beginTrack(
        _ metadata: TrackMetadata,
        isPlaying: Bool = true,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> ListenRecord? {
        let finalized: ListenRecord? = lock.withSync {
            let record = finalizeCurrentLocked(nowMs: nowMs)
            currentTrack = metadata
            accumulatedMs = 0
            lastTickMs = nowMs
            wasPlaying = isPlaying
            hasRecordedCurrent = false
            return record
        }
        if let finalized {
            historyStore?.record(finalized)
        }
        return finalized
    }

    /// Updates play/pause state at `nowMs`. Returns a `ListenRecord` (and writes to `historyStore`
    /// if attached) the first time this session crosses `minPlayedMs`.
    @discardableResult
    public func updatePlayback(
        isPlaying: Bool,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> ListenRecord? {
        let emitted: ListenRecord? = lock.withSync {
            advanceClockLocked(nowMs: nowMs)
            wasPlaying = isPlaying
            return emitIfQualifiedLocked(nowMs: nowMs)
        }
        if let emitted {
            historyStore?.record(emitted)
        }
        return emitted
    }

    /// Ends the current track session, emitting a `ListenRecord` if it qualified and wasn't recorded yet.
    @discardableResult
    public func endTrack(
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> ListenRecord? {
        let finalized: ListenRecord? = lock.withSync {
            let record = finalizeCurrentLocked(nowMs: nowMs)
            clearCurrentLocked()
            return record
        }
        if let finalized {
            historyStore?.record(finalized)
        }
        return finalized
    }

    /// Discards the current in-progress session without recording (e.g. on sign-out or ad break).
    public func reset() {
        lock.withSync {
            clearCurrentLocked()
        }
    }

    private func advanceClockLocked(nowMs: Int64) {
        defer { lastTickMs = nowMs }
        guard currentTrack != nil, wasPlaying, let last = lastTickMs else { return }
        let delta = nowMs - last
        if delta > 0 {
            accumulatedMs += min(delta, maxTickDeltaMs)
        }
    }

    private func emitIfQualifiedLocked(nowMs: Int64) -> ListenRecord? {
        guard !hasRecordedCurrent,
              let track = currentTrack,
              accumulatedMs >= minPlayedMs,
              !track.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        hasRecordedCurrent = true
        return ListenRecord(
            atMs: nowMs,
            key: track.key,
            title: track.title,
            artist: track.artist,
            album: track.album,
            cover: track.cover,
            playedMs: accumulatedMs,
            source: track.source,
            artists: track.artists
        )
    }

    private func finalizeCurrentLocked(nowMs: Int64) -> ListenRecord? {
        advanceClockLocked(nowMs: nowMs)
        return emitIfQualifiedLocked(nowMs: nowMs)
    }

    private func clearCurrentLocked() {
        currentTrack = nil
        accumulatedMs = 0
        lastTickMs = nil
        wasPlaying = false
        hasRecordedCurrent = false
    }
}

// MARK: - Offline Library Outbox Persistence (LibraryOutbox.Book)

/// Ordered per-account queue of offline library mutations (like/unlike, save/unsave, follow/unfollow).
/// Mirrors Android `LibraryOutbox.Book` JSON format (`{"account": "...", "lists": { ... }}`) while
/// preserving tap order so the newest tap on a URI moves to the end.
public struct LibraryOutboxEntry: Equatable, Sendable {
    public let uri: String
    public let saved: Bool

    public init(uri: String, saved: Bool) {
        self.uri = uri
        self.saved = saved
    }
}

public struct LibraryOutboxBook: Equatable, Sendable {
    public static let sessionBucket = "~session"
    public static let asideBucket = "~aside"

    public private(set) var account: String?
    private var lists: [String: [LibraryOutboxEntry]]

    public var activeBucketKey: String { account ?? Self.sessionBucket }

    public var activePendingCount: Int {
        lists[activeBucketKey]?.count ?? 0
    }

    public var totalPendingCount: Int {
        lists.values.reduce(0) { $0 + $1.count }
    }

    public var keptForOtherAccountsCount: Int {
        lists.filter { $0.key != activeBucketKey }.values.reduce(0) { $0 + $1.count }
    }

    public init(account: String? = nil, lists: [String: [LibraryOutboxEntry]] = [:]) {
        self.account = account
        self.lists = lists
    }

    public func due(for bucketKey: String? = nil) -> [LibraryOutboxEntry] {
        lists[bucketKey ?? activeBucketKey] ?? []
    }

    /// Returns the queued desired saved state (`true` = save/like, `false` = remove/unlike) for
    /// `uri` in the active (or specified) bucket, or `nil` if no mutation is pending for it.
    public func pendingState(forURI uri: String, in bucketKey: String? = nil) -> Bool? {
        due(for: bucketKey).last(where: { $0.uri == uri })?.saved
    }

    public mutating func put(uri: String, saved: Bool) {
        var bucket = lists[activeBucketKey] ?? []
        bucket.removeAll { $0.uri == uri }
        bucket.append(LibraryOutboxEntry(uri: uri, saved: saved))
        lists[activeBucketKey] = bucket
    }

    public mutating func markSent(bucketKey: String, uri: String, saved: Bool) {
        guard var bucket = lists[bucketKey] else { return }
        bucket.removeAll { $0.uri == uri && $0.saved == saved }
        if bucket.isEmpty {
            lists.removeValue(forKey: bucketKey)
        } else {
            lists[bucketKey] = bucket
        }
    }

    public mutating func signedIn(accountId: String) {
        let trimmed = accountId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed != account,
              trimmed != Self.sessionBucket,
              trimmed != Self.asideBucket else {
            return
        }
        account = trimmed
        moveBucket(from: Self.sessionBucket, to: trimmed)
    }

    public mutating func signedOut() {
        moveBucket(from: Self.sessionBucket, to: Self.asideBucket)
        account = nil
    }

    /// Removes all queued edits stored for `accountId`. If `accountId` is currently active,
    /// clears `account` to `nil`.
    public mutating func forgetAccount(_ accountId: String) {
        let trimmed = accountId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != Self.sessionBucket, trimmed != Self.asideBucket else { return }
        lists.removeValue(forKey: trimmed)
        if account == trimmed {
            account = nil
        }
    }

    /// Migrates a legacy unscoped `"pending"` JSON payload (`{"uri": true, ...}` or array of
    /// `{"uri": ..., "saved": ...}`) into the book.
    /// - If `signedIn` is `true`, legacy entries are treated as older than existing entries in
    ///   `activeBucketKey` (so newer taps in the current bucket win).
    /// - If `signedIn` is `false`, legacy entries are moved to `~aside` so another account never
    ///   inherits them.
    public mutating func adoptLegacy(_ legacyJSON: String?, signedIn: Bool) {
        guard let legacyJSON,
              let data = legacyJSON.data(using: .utf8) else { return }

        var legacyEntries: [LibraryOutboxEntry] = []
        if let decodedArray = try? JSONDecoder().decode([SerializedEntry].self, from: data) {
            legacyEntries = decodedArray.map { LibraryOutboxEntry(uri: $0.uri, saved: $0.saved) }
        } else if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for uri in obj.keys.sorted() {
                if let saved = obj[uri] as? Bool {
                    legacyEntries.append(LibraryOutboxEntry(uri: uri, saved: saved))
                }
            }
        }
        guard !legacyEntries.isEmpty else { return }

        let targetKey = signedIn ? activeBucketKey : Self.asideBucket
        let existing = lists[targetKey] ?? []
        var merged: [LibraryOutboxEntry] = []
        for entry in legacyEntries {
            merged.removeAll { $0.uri == entry.uri }
            merged.append(entry)
        }
        for entry in existing {
            merged.removeAll { $0.uri == entry.uri }
            merged.append(entry)
        }
        lists[targetKey] = merged
    }

    private mutating func moveBucket(from source: String, to destination: String) {
        guard let moved = lists.removeValue(forKey: source), !moved.isEmpty else { return }
        var target = lists[destination] ?? []
        for entry in moved {
            target.removeAll { $0.uri == entry.uri }
            target.append(entry)
        }
        lists[destination] = target
    }

    // MARK: - JSON persistence (ordered JSON compatible with Android LibraryOutbox.Book)

    private struct SerializedEntry: Codable {
        let uri: String
        let saved: Bool
    }

    private struct SerializedBook: Codable {
        let account: String?
        let orderedLists: [String: [SerializedEntry]]
    }

    public func encodeJSON() -> String {
        let mapped = lists.mapValues { entries in
            entries.map { SerializedEntry(uri: $0.uri, saved: $0.saved) }
        }
        let payload = SerializedBook(account: account, orderedLists: mapped)
        guard let data = try? JSONEncoder().encode(payload),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    public static func decodeJSON(_ raw: String?) -> LibraryOutboxBook {
        guard let raw, let data = raw.data(using: .utf8) else {
            return LibraryOutboxBook()
        }
        if let decoded = try? JSONDecoder().decode(SerializedBook.self, from: data) {
            let mapped = decoded.orderedLists.mapValues { entries in
                entries.map { LibraryOutboxEntry(uri: $0.uri, saved: $0.saved) }
            }
            return LibraryOutboxBook(account: decoded.account, lists: mapped)
        }
        // Fallback: accept Android's `{"account": "...", "lists": {"bucket": {"uri": true}}}` format.
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let acc = (obj["account"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            var parsedLists: [String: [LibraryOutboxEntry]] = [:]
            if let rawLists = obj["lists"] as? [String: [String: Any]] {
                for (bucket, entries) in rawLists {
                    parsedLists[bucket] = entries.compactMap { uri, value in
                        guard let saved = value as? Bool else { return nil }
                        return LibraryOutboxEntry(uri: uri, saved: saved)
                    }
                }
            }
            return LibraryOutboxBook(account: acc, lists: parsedLists)
        }
        return LibraryOutboxBook()
    }
}
