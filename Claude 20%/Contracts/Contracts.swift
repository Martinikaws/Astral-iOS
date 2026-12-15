// SPDX-License-Identifier: GPL-3.0-only
// Astral iOS port: shared contracts between the UI (Agy1), the core (Codex) and storage (Agy2).
// Status: unbuilt. Written without Xcode; every name below was read from the sibling folders,
// none invented. If a sibling renames something, the compiler in CI will flag it here first.
import Foundation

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
    /// shortcut: album title and artwork are not in CatalogSong yet; the UI shows its fallback until Codex adds them.
    init(_ song: CatalogSong) {
        self.init(
            id: song.uri,
            title: song.title,
            artistName: song.artists.joined(separator: ", "),
            albumTitle: "",
            durationSeconds: song.durationSeconds,
            isExplicit: false,
            accentHex: Self.stableAccent(for: song.uri),
            artworkURL: nil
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
            artworkURL: nil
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
