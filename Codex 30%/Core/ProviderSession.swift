// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import WebKit

/// Only one account is active in a service. Its UI and catalog share the same page.
@MainActor
enum ProviderSession: Sendable {
    case spotify(SpotifyWebSession)
    case youtubeMusic(YouTubeMusicSession)

    init(site: ProviderPage.Site, store: WKWebsiteDataStore) {
        switch site {
        case .spotify: self = .spotify(SpotifyWebSession(dataStore: store))
        case .youtubeMusic: self = .youtubeMusic(YouTubeMusicSession(dataStore: store))
        }
    }

    var page: ProviderPage {
        switch self {
        case .spotify(let session): return session.page
        case .youtubeMusic(let session): return session.page
        }
    }

    func signedIn() async throws -> Bool {
        switch self {
        case .spotify(let session): return try await session.isSignedIn()
        case .youtubeMusic(let session): return session.isSignedIn
        }
    }

    var libraryCapabilities: LibraryCapabilities {
        switch self {
        case .spotify: return LibraryCapabilities(canRead: true, canWriteTrackLikes: true)
        case .youtubeMusic: return LibraryCapabilities(canRead: true, canWriteTrackLikes: false)
        }
    }

    func spotifyLibrary() throws -> SpotifyWebSession {
        guard case .spotify(let account) = self else { throw CoreProviderFailure.libraryUnavailable }
        return account
    }

    func validate(_ entry: AstralPlaybackQueue.Entry) throws {
        if let url = entry.authorizedURL {
            let host: String?
            if #available(iOS 16.0, *) { host = url.host(percentEncoded: false) }
            else { host = url.host }
            guard url.isFileURL || (url.scheme?.lowercased() == "https" && host != nil) else {
                throw URLError(.unsupportedURL)
            }
            return
        }
        let uri = entry.song.uri
        switch self {
        case .spotify:
            guard uri.hasPrefix("spotify:track:") else { throw PlaybackFailure.wrongProvider }
            _ = try SpotifySession.webTrackURL(for: entry.song)
        case .youtubeMusic:
            let prefix = "ytmusic:track:"
            guard uri.hasPrefix(prefix) else { throw PlaybackFailure.wrongProvider }
            guard CatalogRead.validYouTubeID(String(uri.dropFirst(prefix.count))) else {
                throw CatalogFailure.malformed
            }
        }
    }

    func play(_ song: CatalogSong) async throws {
        let scope = page.requestScope
        try await page.waitForMediaPause()
        try page.checkRequestScope(scope)
        switch self {
        case .spotify(let session):
            try await session.play(song)
        case .youtubeMusic(let session):
            guard session.canUsePlayer else { throw CatalogFailure.signedOut }
            try session.openTrack(song)
            try await session.page.waitUntilReady()
            guard session.canUsePlayer else { throw CatalogFailure.signedOut }
            try await session.startSelectedTrack()
        }
    }

    func transport(_ action: NowPlayingControls.Action) async throws {
        switch (self, action) {
        case (.spotify(let session), .play): try await session.resume()
        case (.spotify(let session), .pause): try await session.pause()
        case (.spotify(let session), .seek(let seconds)): try await session.seek(to: seconds)
        case (.youtubeMusic(let session), .play): try await session.resumeTrack()
        case (.youtubeMusic(let session), .pause): try await session.pauseTrack()
        case (.youtubeMusic(let session), .seek(let seconds)): try await session.seek(to: seconds)
        default: throw PlaybackFailure.unavailable
        }
    }

    func clearSelection() {
        switch self {
        case .spotify(let session): session.clearSelection()
        case .youtubeMusic(let session): session.clearSelection()
        }
    }

    func stop(discardPendingPlay: Bool = false) {
        page.stopMedia(discardPendingPlay: discardPendingPlay)
        clearSelection()
    }
}
