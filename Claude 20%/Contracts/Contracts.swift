// SPDX-License-Identifier: GPL-3.0-only
// Astral iOS port: shared contracts between the UI (Agy1), the core (Codex) and storage (Agy2).
// Status: unbuilt. The flat app target includes the sibling modules and these adapters.
import Foundation

// MARK: - App storage (flat app target only)

extension AppStorageStore {
    /// Round3Stores uses these names for its fallback account switch. Keep them
    /// local to that store, with the session's AccountProvider at the app boundary.
    enum MusicProvider: String {
        case spotify, youtubeMusic, offline

        init(_ provider: AccountProvider) {
            switch provider {
            case .spotify: self = .spotify
            case .ytMusic: self = .youtubeMusic
            case .none: self = .offline
            }
        }
    }

    func activateAccount(provider: AccountProvider, accountId: String?,
                         outboxSender: LibraryOutboxSender? = nil) {
        activateAccount(provider: MusicProvider(provider), accountId: accountId, outboxSender: outboxSender)
    }

    /// AstralApp calls this exact overload at launch. Bootstrap the one disk-backed
    /// manager even before a provider page exists. attach(core:) swaps in that same
    /// coordinator. The UI signs out its fallback again after Core has detached,
    /// so the fallback and debug guest must never point at the production folders.
    convenience init() {
        _ = AstralCoreService.sharedStorageCoordinator
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let fallback = (try? AstralStorageCoordinator.makeInMemory(rootDirectory: root))
            ?? AstralStorageCoordinator(
                directories: StorageDirectories(applicationSupportRoot: root.appendingPathComponent("support"),
                                                cachesRoot: root.appendingPathComponent("caches")),
                preferences: InMemoryPreferenceStore(), autoSyncOutbox: false)
        self.init(coordinator: fallback)
    }
}

/// Agy1's Files picker already copied these files into its own Application Support
/// directory. Reopen only an indexed ID, never a path supplied in a queue URI.
@MainActor
enum LocalFilesHandoff {
    private static var directory: URL? {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        return support?.appendingPathComponent("Astral/local-files", isDirectory: true)
    }

    // A provider playlist can have hundreds of local rows. Reuse the metadata
    // between rows, but revalidate the selected file on every handoff.
    private static var modified: Date?
    private static var tracks: [String: ImportedAudioTrack] = [:]

    private static func refresh(in directory: URL) {
        let index = directory.appendingPathComponent("index.json")
        guard let date = try? index.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else {
            modified = nil
            tracks.removeAll()
            return
        }
        guard modified != date else { return }
        modified = date
        tracks.removeAll()
        for item in LocalFilesStore(baseDirectory: directory).items {
            let ext = (item.fileName as NSString).pathExtension
            guard MediaAddress.bareID("local:file:" + item.id) == item.id,
                  LocalAudioFilesLogic.isSupportedAudioExtension(ext),
                  item.fileName == item.id + "." + ext else { continue }
            let seconds = min(max(0, item.durationSeconds), Int(Int32.max))
            tracks[item.id] = ImportedAudioTrack(id: item.id, storedFilename: item.fileName,
                originalFilename: item.fileName, title: item.title, artist: item.artist, album: item.album,
                durationMs: Int64(seconds) * 1_000, fileSizeBytes: item.fileSizeBytes, fileExtension: ext,
                importedAtMs: item.addedAtMs)
        }
    }

    static func url(for uri: String) -> URL? {
        guard uri.hasPrefix("local:file:"), let id = MediaAddress.bareID(uri), let directory else { return nil }
        refresh(in: directory)
        guard let item = tracks[id] else { return nil }
        let file = directory.appendingPathComponent(item.storedFilename)
        return MediaAddress.managedFile(file, in: directory, id: id)
    }

    static func match(spotifyLocalURI uri: String, uid: String?) -> CatalogSong? {
        guard let directory else { return nil }
        refresh(in: directory)
        guard let match = LocalFileMatcher.findMatch(forSpotifyLocalURI: uri, in: Array(tracks.values)) else {
            return nil
        }
        let key = "local:file:" + match.id
        guard url(for: key) != nil else { return nil }
        return CatalogSong(uri: key, title: match.title, artists: [match.artist], milliseconds: match.durationMs,
                           playable: true, albumTitle: match.album, playlistItemID: uid)
    }
}

// MARK: - Catalog

/// What the UI needs from any signed-in provider. Both Codex sessions already have these two methods
/// and are themselves @MainActor, so the protocol says so too.
@MainActor
protocol CatalogService {
    func search(_ term: String) async throws -> [CatalogSong]
    func browse(_ collection: CatalogCollection) async throws -> [CatalogSong]
}

extension YouTubeMusicSession: CatalogService {}

extension SpotifyWebSession: CatalogService {
    func browse(_ collection: CatalogCollection) async throws -> [CatalogSong] {
        try await browse(uri: collection.uri)
    }
}

// MARK: - UI models from core models

extension TrackItem {
    init(_ song: CatalogSong) {
        self.init(
            id: song.uri,
            title: song.title,
            artistName: song.artists.joined(separator: ", "),
            albumTitle: song.albumTitle,
            durationSeconds: song.durationSeconds,
            isExplicit: song.isExplicit,
            accentHex: Self.stableAccent(for: song.uri),
            artworkURL: song.artworkURL
        )
    }

    /// Same song, same colour on every launch (FNV-1a over the URI), so placeholder art does not flicker.
    private static func stableAccent(for key: String) -> UInt32 {
        var hash: UInt32 = 2166136261
        for byte in key.utf8 { hash = (hash ^ UInt32(byte)) &* 16777619 }
        return hash & 0x00FF_FFFF
    }
}

extension MediaCardItem {
    init(_ collection: CatalogCollection) {
        let isAlbum = collection.kind == .album
        self.init(
            id: collection.uri,
            kind: isAlbum ? .album : .playlist,
            title: collection.title,
            subtitle: isAlbum ? "Album" : "Playlist",
            systemImage: isAlbum ? "square.stack" : "music.note.list",
            accentHex: 0x3A4A6B,
            artworkURL: collection.artworkURL
        )
    }
}

// MARK: - Playback

/// One shape for both providers' page-reported playback, so the UI store has a single thing to bind to.
struct PlaybackSnapshot: Equatable, Sendable {
    var trackID: String?
    var isPaused: Bool
    var isBuffering: Bool
    var isAd: Bool
    var position: TimeInterval
    var duration: TimeInterval
}

extension PlaybackSnapshot {
    init(_ state: SpotifyWebSession.PlaybackState) {
        self.init(trackID: state.uri, isPaused: state.paused, isBuffering: state.buffering,
                  isAd: state.ad, position: state.position, duration: state.duration)
    }

    init(_ state: YouTubeMusicSession.PlaybackState) {
        // YouTube Music song URIs are "ytmusic:track:<videoID>" (see Catalog.swift), so rebuild the same ID here.
        self.init(trackID: state.videoID.map { "ytmusic:track:" + $0 }, isPaused: state.paused,
                  isBuffering: state.buffering, isAd: state.ad,
                  position: state.position, duration: state.duration)
    }
}

// MARK: - Provider-backed storage outbox (app target)

extension CoreProviderFailure: LibraryOutboxErrorClassifiable {
    public var outboxFailureCategory: LibraryOutboxFailure {
        switch self {
        case .offline, .timedOut, .rateLimited, .pageChanged, .bridgeUnavailable,
             .pageLoadTimedOut, .pageLoadFailed, .http(408), .http(429): return .network
        case .signInRequired, .permissionDenied, .http(401), .http(403): return .session
        case .invalidRequest, .providerRejected, .http(400), .http(404), .http(410): return .refused
        default: return .server
        }
    }
}

extension AstralCoreService {
    /// Capture the outbox partition once. Validate the live account again before each write.
    public var libraryOutboxSender: ClosureLibraryOutboxSender? {
        guard provider == .spotify, signInState == .signedIn, let id = accountIdentifier,
              let scope = AstralAccountScope(provider: .spotify, accountId: id) else { return nil }
        return ClosureLibraryOutboxSender(send: { [weak self] uri, saved in
            guard let self else { throw CoreProviderFailure.signInRequired }
            try await self.sendOutboxItem(uri: uri, saved: saved, account: id)
        }, accountId: { scope.storageKey })
    }

    private func sendOutboxItem(uri: String, saved: Bool, account: String) async throws {
        guard accountIdentifier == account, signInState == .signedIn else { throw CoreProviderFailure.signInRequired }
        do {
            // A previous attempt may already have reached the account.
            let current = try await isLibraryItemSaved(uri: uri)
            guard accountIdentifier == account, signInState == .signedIn else { throw CoreProviderFailure.signInRequired }
            if current != saved { try await setLibraryItemSaved(saved, uri: uri) }
        } catch {
            guard let failure = CoreProviderFailure.from(error) else { throw CancellationError() }
            throw failure
        }
    }
}
