// SPDX-License-Identifier: GPL-3.0-only
// Session authentication adapted from Astral YtmSession.kt and InnerTune (GPL-3.0).
// Player commands adapted from Myspoti ytm-page.js (GPL-3.0).
import CryptoKit
import Foundation
import WebKit

@MainActor
final class YouTubeMusicSession {
    struct PlaybackState: Equatable, Sendable {
        let videoID: String?
        let paused: Bool
        let buffering: Bool
        let ad: Bool
        let position: TimeInterval
        let duration: TimeInterval
    }

    private var requestedVideoID: String?
    let page: ProviderPage
    private var metadata: (generation: Int, version: String, language: String, country: String)?

    let anonymous: Bool
    private(set) var accountID: String?

    init(dataStore: WKWebsiteDataStore, anonymous: Bool = false) {
        self.anonymous = anonymous
        page = ProviderPage(site: .youtubeMusic, dataStore: dataStore, bridgeScript: """
        (() => {
            const post = message => window.__mspHostPost(JSON.stringify(message));
            const state = player => {
                if (typeof player?.getPlayerState !== "function") return null;
                const current = player.getPlayerState();
                const seconds = value => Number.isFinite(value) && value >= 0 ? value : 0;
                return {
                    videoID: player.getVideoData?.()?.video_id || null,
                    paused: current !== 1 && current !== 3,
                    buffering: current === 3,
                    ad: !!player.classList?.contains?.("ad-showing"),
                    position: seconds(player.getCurrentTime?.()),
                    duration: seconds(player.getDuration?.())
                };
            };
            document.addEventListener("playing", event => {
                if (document.querySelector("#movie_player")?.contains?.(event.target)) {
                    post({type: "mediaChanged"});
                }
            }, true);
            document.addEventListener("ended", event => {
                if (!event.target?.ended) return;
                try {
                    const player = document.querySelector("#movie_player");
                    const playback = state(player);
                    if (playback?.videoID && !playback.ad && player.contains?.(event.target)) {
                        post({type: "ended", uri: "ytmusic:track:" + playback.videoID});
                    }
                } catch (_) {}
            }, true);
            window.MyspotiPage = {
                call: async (id, method, args) => {
                    try {
                        const player = document.querySelector("#movie_player");
                        const playback = state(player);
                        let value = playback;
                        if (method === "pause" || method === "resume" || method === "seek") {
                            if (!playback || playback.ad || playback.videoID !== args.videoID) throw new Error("Track changed");
                            if (method === "pause") await player.pauseVideo();
                            else if (method === "resume") await player.playVideo();
                            else {
                                if (!Number.isFinite(args.seconds) || args.seconds < 0) throw new Error();
                                await player.seekTo(args.seconds, true);
                            }
                            value = true;
                        } else if (method !== "state") {
                            throw new Error("Unknown command");
                        }
                        post({type: "result", id, ok: true, value});
                    } catch (_) {
                        post({type: "result", id, ok: false});
                    }
                }
            };
            const publish = () => {
                const config = window.ytcfg;
                const version = config?.get?.("INNERTUBE_CLIENT_VERSION");
                if (!version) return false;
                post({
                    type: "ready", signedIn: config.get("LOGGED_IN") === true,
                    clientVersion: version, hl: config.get("HL"), gl: config.get("GL"),
                    accountID: config.get("LOGGED_IN") === true ? config.get("DATASYNC_ID") : null
                });
                return true;
            };
            if (publish()) return;
            let attempts = 0;
            const timer = setInterval(() => {
                if (publish() || ++attempts >= 60) clearInterval(timer);
            }, 250);
        })();
        """)
        page.channel.event = { [weak self] message in
            guard let self, message["type"] as? String == "ready" else { return }
            self.accountID = self.anonymous ? nil : message["accountID"] as? String
            if self.anonymous || message["signedIn"] as? Bool == true,
               let version = message["clientVersion"] as? String, !version.isEmpty {
                self.metadata = (self.page.channel.generation, version,
                    message["hl"] as? String ?? "en", message["gl"] as? String ?? "US")
            } else {
                self.metadata = nil
            }
        }
    }

    var isSignedIn: Bool {
        !anonymous && canUsePlayer
    }

    var canUsePlayer: Bool { page.channel.ready && metadata?.generation == page.channel.generation }

    func search(_ term: String) async throws -> [CatalogSong] {
        CatalogRead.youtubeRows(try await searchResponse(term))
    }

    func searchCollections(_ term: String) async throws -> [CatalogCollection] {
        CatalogRead.youtubeCollections(try await searchResponse(term))
    }

    func searchCatalog(_ term: String) async throws -> (songs: [CatalogSong], collections: [CatalogCollection]) {
        let response = try await searchResponse(term)
        return (CatalogRead.youtubeRows(response), CatalogRead.youtubeCollections(response))
    }

    func searchResponse(_ term: String) async throws -> CatalogRead.Object {
        let term = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [:] }
        return try await read(endpoint: "search") { session in
            try await CatalogRead.youtubeSearch(term, version: session.version,
                cookie: session.cookie, authorization: session.authorization, userAgent: session.userAgent,
                language: session.language, country: session.country)
        }
    }

    func browse(_ collection: CatalogCollection) async throws -> [CatalogSong] {
        let scope = page.requestScope
        var songs: [CatalogSong] = []
        var cursor: CollectionCursor?
        repeat {
            try page.checkRequestScope(scope)
            let batch = try await collectionPage(collection, cursor: cursor)
            songs.append(contentsOf: batch.items)
            cursor = batch.next
        } while cursor != nil
        return songs
    }

    func browseResponse(_ id: String, continuation: String? = nil) async throws -> CatalogRead.Object {
        guard !id.isEmpty, id.utf8.count <= 512 else { throw CatalogFailure.malformed }
        return try await read(endpoint: "browse") { session in
            try await CatalogRead.youtubeRequest("browse", version: session.version,
                cookie: session.cookie, authorization: session.authorization, userAgent: session.userAgent,
                language: session.language, country: session.country,
                payload: continuation.map { ["continuation": $0] } ?? ["browseId": id])
        }
    }

    func browse(id: String) async throws -> [CatalogSong] {
        CatalogRead.youtubeRows(try await browseResponse(id), deduplicate: false)
    }

    func track(id: String) async throws -> CatalogSong? {
        guard CatalogRead.validYouTubeID(id) else { throw CatalogFailure.malformed }
        return try await read(endpoint: "next") { session in
            try await CatalogRead.youtubeNext(videoID: id, version: session.version,
                cookie: session.cookie, authorization: session.authorization, userAgent: session.userAgent,
                language: session.language, country: session.country)
        }
    }

    private typealias Credentials = (generation: Int, version: String, cookie: String, authorization: String,
                                     userAgent: String, language: String, country: String)

    private func read<Value>(endpoint: String,
                             operation: @MainActor (Credentials) async throws -> Value) async throws -> Value {
        let generation = page.channel.generation
        return try await authenticatedRead(refresh: {
            // The retry always re-reads WebKit cookies and computes a fresh signature.
            // Avoid reloading the active player's page while audio is playing.
            if self.requestedVideoID == nil {
                try await self.page.renewSession(from: generation)
            } else if self.page.channel.generation != generation {
                throw PageChannel.Failure.reloaded
            }
        }, operation: {
            let session = try await self.credentials(endpoint: endpoint)
            let result = try await operation(session)
            guard self.page.channel.generation == session.generation else { throw PageChannel.Failure.reloaded }
            return result
        })
    }

    private func credentials(endpoint: String) async throws -> Credentials {
        guard let metadata, page.channel.ready, metadata.generation == page.channel.generation else {
            throw CatalogFailure.signedOut
        }
        try Task.checkCancellation()
        let agent: String = try await withCheckedThrowingContinuation { continuation in
            page.view.evaluateJavaScript("navigator.userAgent") { value, error in
                if let error { continuation.resume(throwing: error) }
                else if let value = value as? String { continuation.resume(returning: value) }
                else { continuation.resume(throwing: CatalogFailure.malformed) }
            }
        }
        guard page.channel.generation == metadata.generation else { throw PageChannel.Failure.reloaded }
        if anonymous {
            return (metadata.generation, metadata.version, "", "", agent, metadata.language, metadata.country)
        }
        let store = page.view.configuration.websiteDataStore.httpCookieStore
        let all: [HTTPCookie] = await withCheckedContinuation { continuation in
            store.getAllCookies { continuation.resume(returning: $0) }
        }
        try Task.checkCancellation()
        guard page.channel.generation == metadata.generation else { throw PageChannel.Failure.reloaded }
        let now = Date()
        let path = "/youtubei/v1/" + endpoint
        let matching = all.filter { cookie in
            let domain = cookie.domain.lowercased()
            let host = "music.youtube.com"
            let pathMatches = path == cookie.path ||
                path.hasPrefix(cookie.path.hasSuffix("/") ? cookie.path : cookie.path + "/")
            let domainMatches = host == domain || (domain.hasPrefix(".") && host.hasSuffix(domain))
            return domainMatches && pathMatches && (cookie.expiresDate.map { $0 > now } ?? true)
        }.sorted { $0.path.count > $1.path.count }
        let sid = matching.first { $0.name == "SAPISID" } ??
            matching.first { $0.name == "__Secure-3PAPISID" }
        guard let sid, !sid.value.isEmpty,
              let header = HTTPCookie.requestHeaderFields(with: matching)["Cookie"] else {
            throw CatalogFailure.signedOut
        }
        let seconds = Int64(now.timeIntervalSince1970)
        let input = "\(seconds) \(sid.value) https://music.youtube.com"
        let digest = Insecure.SHA1.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
        return (metadata.generation, metadata.version, header, "SAPISIDHASH \(seconds)_\(digest)",
                agent, metadata.language, metadata.country)
    }

    func youtubePlaylists(editableOnly: Bool) async throws -> [CatalogCollection] {
        guard !anonymous else { throw CoreProviderFailure.libraryUnavailable }
        let scope = page.requestScope
        var result: [CatalogCollection] = []
        var seen = Set<String>()
        var cursors = Set<String>()
        var token: String?
        repeat {
            try page.checkRequestScope(scope)
            let root = try await browseResponse("FEmusic_liked_playlists", continuation: token)
            guard root["contents"] != nil || root["continuationContents"] != nil ||
                    root["onResponseReceivedActions"] != nil else { throw CatalogFailure.malformed }
            for playlist in CatalogRead.youtubeLibraryLists(root, editableOnly: editableOnly) {
                if seen.insert(playlist.uri).inserted { result.append(playlist) }
            }
            token = CatalogRead.continuation(root)
            if let token, !cursors.insert(token).inserted { throw CatalogFailure.malformed }
        } while token != nil
        return result
    }

    func addVideos(_ videos: [String], playlistID: String, scope: Int) async throws {
        guard !anonymous else { throw CoreProviderFailure.libraryUnavailable }
        let endpoint = "browse/edit_playlist"
        let generation = page.channel.generation
        for (index, video) in videos.enumerated() {
            do {
                try page.checkRequestScope(scope)
                let auth = try await credentials(endpoint: endpoint)
                try page.checkRequestScope(scope)
                guard auth.generation == generation else { throw PageChannel.Failure.reloaded }
                let action = ["action": "ACTION_ADD_VIDEO", "addedVideoId": video]
                let answer = try await CatalogRead.youtubeRequest(endpoint, version: auth.version,
                    cookie: auth.cookie, authorization: auth.authorization, userAgent: auth.userAgent,
                    language: auth.language, country: auth.country,
                    payload: ["playlistId": playlistID, "actions": [action]])
                try page.checkRequestScope(scope)
                guard page.channel.generation == generation, CatalogRead.youtubeAdded(answer, video: video) else {
                    throw CoreProviderFailure.libraryChangeUnconfirmed
                }
            } catch {
                try Task.checkCancellation()
                if index > 0 || page.requestScope != scope || CoreProviderFailure.from(error) == .timedOut {
                    throw CoreProviderFailure.libraryChangeUnconfirmed
                }
                throw error
            }
        }
    }

    func playbackState() async throws -> PlaybackState? {
        let value = try await page.request("state")
        if value is NSNull { return nil }
        guard let answer = value as? [String: Any],
              let paused = answer["paused"] as? Bool,
              let buffering = answer["buffering"] as? Bool,
              let ad = answer["ad"] as? Bool,
              let position = (answer["position"] as? Double) ?? (answer["position"] as? Int).map(Double.init),
              let duration = (answer["duration"] as? Double) ?? (answer["duration"] as? Int).map(Double.init) else {
            throw CatalogFailure.malformed
        }
        return PlaybackState(videoID: answer["videoID"] as? String, paused: paused,
            buffering: buffering, ad: ad, position: position, duration: duration)
    }

    /// Opening a watch URL can leave the official player cued on iOS. Start it
    /// once, only for the item selected by the user, after the player is ready.
    func startSelectedTrack() async throws {
        guard let id = requestedVideoID else { throw CancellationError() }
        let generation = page.channel.generation
        for _ in 0..<32 {
            try Task.checkCancellation()
            guard generation == page.channel.generation, requestedVideoID == id else {
                throw CancellationError()
            }
            let current = try await playbackState()
            try Task.checkCancellation()
            guard generation == page.channel.generation, requestedVideoID == id else {
                throw CancellationError()
            }
            if let state = current {
                if state.ad { return }
                if state.videoID == id {
                    if state.paused { try await resumeTrack() }
                    return
                }
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        throw PlaybackFailure.playerUnavailable
    }

    func pauseTrack() async throws { try await transport("pause") }

    func resumeTrack() async throws { try await transport("resume") }

    func seek(to seconds: TimeInterval) async throws {
        guard seconds.isFinite, seconds >= 0 else { throw PlaybackFailure.unavailable }
        try await transport("seek", position: seconds)
    }

    func clearSelection() { requestedVideoID = nil }

    private func transport(_ command: String, position: TimeInterval? = nil) async throws {
        guard let id = requestedVideoID else { throw PageChannel.Failure.unavailable }
        var args: [String: Any] = ["videoID": id]
        if let position { args["seconds"] = position }
        _ = try await page.request(command, args: args)
    }

    func openTrack(_ song: CatalogSong) throws {
        let prefix = "ytmusic:track:"
        guard song.playable, song.uri.hasPrefix(prefix) else { throw CatalogFailure.malformed }
        let id = String(song.uri.dropFirst(prefix.count))
        guard CatalogRead.validYouTubeID(id),
              let url = URL(string: "https://music.youtube.com/watch?v=" + id) else {
            throw CatalogFailure.malformed
        }
        requestedVideoID = id
        page.load(url)
    }
}
