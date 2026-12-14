// SPDX-License-Identifier: GPL-3.0-only
// Web Player service lookup adapted from Myspoti player-bridge.js (GPL-3.0).
// Myspoti: https://github.com/kota-zo/myspoti
import Foundation
import WebKit

@MainActor
final class SpotifyWebSession {
    struct PlaybackState: Equatable, Sendable {
        let uri: String?
        let paused: Bool
        let buffering: Bool
        let position: TimeInterval
        let duration: TimeInterval
        var ad = false
    }

    private var requestedTrack: (uri: String, generation: Int)?
    private var selectionRevision = 0
    let page: ProviderPage
    private let searchHash: String

    init(dataStore: WKWebsiteDataStore, searchHash: String = SpotifySession.bundledSearchHash) {
        self.searchHash = searchHash
        page = ProviderPage(site: .spotify, dataStore: dataStore, bridgeScript: Self.bridge)
    }

    func isSignedIn() async throws -> Bool {
        // A ready event already follows a fresh page load. Avoid reloading again
        // inside that event when the account still needs interactive sign-in.
        do { return try await checkToken() }
        catch CatalogFailure.expiredSession { return false }
    }

    private func checkToken() async throws -> Bool {
        guard let signedIn = try await page.request("signedIn") as? Bool else {
            throw CatalogFailure.malformed
        }
        return signedIn
    }

    private func read<Value>(_ operation: @MainActor () async throws -> Value) async throws -> Value {
        let generation = page.channel.generation
        return try await authenticatedRead(refresh: {
            // While a track is active, ask the page's token provider again without
            // tearing down the player. Otherwise a reload replaces its stale session.
            if self.requestedTrack?.generation != generation {
                try await self.page.renewSession(from: generation)
            } else if self.page.channel.generation != generation {
                throw PageChannel.Failure.reloaded
            }
        }, operation: operation)
    }

    func search(_ term: String) async throws -> [CatalogSong] {
        let term = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        let answer = try await catalog("searchTracks", hash: searchHash,
            variables: CatalogRead.spotifySearchVariables(term))
        return try CatalogRead.spotifyRows(answer)
    }

    func searchCollections(_ term: String, kind: CatalogCollection.Kind) async throws -> [CatalogCollection] {
        let term = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        let operation: (name: String, hash: String)
        switch kind {
        case .album:
            operation = ("searchAlbums", "202cb3305e31e5a0767ba7925f28bd728cf8f8b0217e6da43909056071cd70e9")
        case .playlist:
            operation = ("searchPlaylists", "d520014e748f9ea44f7707d8df1819867ac1205e8b7f3e28f22fe5fc858921b1")
        }
        let answer = try await catalog(operation.name, hash: operation.hash,
            variables: CatalogRead.spotifySearchVariables(term))
        return try CatalogRead.spotifyCollections(answer, kind: kind)
    }

    /// Fetch songs by collection URI. Offsets count provider rows, including items
    /// the song mapper skips, such as episodes and local tracks.
    func browse(uri: String, offset: Int = 0, limit: Int = 30) async throws -> [CatalogSong] {
        let parts = uri.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "spotify",
              SpotifySession.validID(String(parts[2])), offset >= 0, (1...50).contains(limit) else {
            throw CatalogFailure.malformed
        }
        let variables: [String: Any] = ["uri": uri, "offset": offset, "limit": limit]
        switch parts[1] {
        case "album":
            var albumVariables = variables
            albumVariables["locale"] = ""
            let answer = try await catalog("getAlbum",
                hash: "11c9cad9cb24c4f9e25ef9456f68621cfd6006a90f679e729c1d2f2fd70dfe16",
                variables: albumVariables)
            return try CatalogRead.spotifyCollectionRows(answer, playlist: false)
        case "playlist":
            var playlistVariables = variables
            playlistVariables["includeEpisodeContentRatingsV2"] = true
            let answer = try await catalog("fetchPlaylistContents",
                hash: "21ea11a6ac75a5f3e01fd365d29c18e0a4a8b7dc09f89bbb5d73910190c6acaf",
                variables: playlistVariables)
            return try CatalogRead.spotifyCollectionRows(answer, playlist: true)
        default:
            throw CatalogFailure.malformed
        }
    }

    private func catalog(_ name: String, hash: String, variables: [String: Any]) async throws -> CatalogRead.Object {
        try await read {
            let generation = self.page.channel.generation
            guard try await self.checkToken() else { throw CatalogFailure.signedOut }
            guard self.page.channel.generation == generation else { throw PageChannel.Failure.reloaded }
            let value = try await self.page.request("catalog", args: [
                "name": name, "hash": hash, "variables": variables
            ])
            guard let object = value as? CatalogRead.Object else { throw CatalogFailure.malformed }
            return try CatalogRead.checked(object)
        }
    }

    func play(_ song: CatalogSong) async throws {
        _ = try SpotifySession.webTrackURL(for: song)
        selectionRevision += 1
        let request = selectionRevision
        let signedIn = try await read { try await self.checkToken() }
        guard request == selectionRevision else { throw CancellationError() }
        guard signedIn else { throw CatalogFailure.signedOut }
        let generation = page.channel.generation
        _ = try await page.request("play", args: ["uri": song.uri])
        try Task.checkCancellation()
        guard page.channel.generation == generation else { throw PageChannel.Failure.reloaded }
        guard request == selectionRevision else { throw CancellationError() }
        requestedTrack = (song.uri, generation)
    }

    func playbackState() async throws -> PlaybackState? {
        let value = try await page.request("state")
        if value is NSNull { return nil }
        guard let answer = value as? [String: Any],
              let paused = answer["paused"] as? Bool,
              let buffering = answer["buffering"] as? Bool,
              let position = (answer["position"] as? Double) ?? (answer["position"] as? Int).map(Double.init),
              let duration = (answer["duration"] as? Double) ?? (answer["duration"] as? Int).map(Double.init) else {
            throw CatalogFailure.malformed
        }
        return PlaybackState(uri: answer["uri"] as? String, paused: paused,
            buffering: buffering, position: position, duration: duration, ad: answer["ad"] as? Bool ?? false)
    }

    func pause() async throws { try await transport("pause") }

    func resume() async throws { try await transport("resume") }

    func seek(to seconds: TimeInterval) async throws {
        guard seconds.isFinite, seconds >= 0, seconds <= Double(Int32.max) else {
            throw PlaybackFailure.unavailable
        }
        try await transport("seek", position: seconds)
    }

    func clearSelection() {
        selectionRevision += 1
        requestedTrack = nil
    }

    private func transport(_ command: String, position: TimeInterval? = nil) async throws {
        guard let requestedTrack, requestedTrack.generation == page.channel.generation else {
            throw PageChannel.Failure.unavailable
        }
        var args: [String: Any] = ["uri": requestedTrack.uri]
        if let position { args["milliseconds"] = Int64(position * 1000) }
        _ = try await page.request(command, args: args)
    }

    private static let bridge = """
    (() => {
        function findPlatform() {
            const host = document.getElementById("main") || document.body;
            if (!host) return null;
            for (const element of [host, ...host.querySelectorAll("*")]) {
                const key = Object.keys(element).find(key => key.startsWith("__reactContainer$"));
                if (!key) continue;
                const stack = [element[key]];
                while (stack.length) {
                    const fiber = stack.pop();
                    const value = fiber?.memoizedProps?.value;
                    if (typeof value?.getRegistry === "function" &&
                        typeof value?.getGraphQLLoader === "function") return value;
                    if (fiber?.sibling) stack.push(fiber.sibling);
                    if (fiber?.child) stack.push(fiber.child);
                }
            }
            return null;
        }

        function install() {
            const platform = findPlatform();
            if (!platform) return false;
            const registry = platform.getRegistry();
            if (!registry?._map || typeof registry.resolve !== "function") return false;
            const service = name => {
                const key = Array.from(registry._map.keys()).find(key => key?.description === name);
                if (!key) throw new Error("Service unavailable");
                return registry.resolve(key);
            };
            const post = message => window.__mspHostPost(JSON.stringify(message));
            const isAd = item => item?.type === "ad" || item?.uri?.startsWith("spotify:ad:") === true ||
                item?.provider === "ad" || !!item?.advertiser || item?.metadata?.is_advertisement === true ||
                item?.metadata?.is_advertisement === "true" || !!item?.metadata?.ad_id;
            const selectedPlayer = args => {
                const player = service("PlayerAPI");
                const item = player.getState()?.item;
                if (!item || isAd(item) || item.uri !== args.uri) throw new Error("Track changed");
                return player;
            };
            const commands = {
                signedIn: async () => {
                    const token = await service("TokenProvider").getToken();
                    if (!token?.accessToken || token.isAnonymous === true) return false;
                    if (Number.isFinite(token.accessTokenExpirationTimestampMs) &&
                        token.accessTokenExpirationTimestampMs <= Date.now()) throw {status: 401};
                    return true;
                },
                catalog: args => {
                    if (!["searchTracks", "searchAlbums", "searchPlaylists", "getAlbum", "fetchPlaylistContents"].includes(args.name) ||
                        !/^[a-f0-9]{64}$/.test(args.hash)) throw new Error("Invalid operation");
                    return platform.getGraphQLLoader()({
                        name: args.name, operation: "query", sha256Hash: args.hash, value: null
                    }, args.variables);
                },
                play: async args => {
                    if (!/^spotify:track:[A-Za-z0-9]{22}$/.test(args.uri)) throw new Error("Invalid track");
                    await service("PlayerAPI").play({uri: args.uri}, {}, {});
                    return true;
                },
                state: () => {
                    const state = service("PlayerAPI").getState();
                    if (!state?.item) return null;
                    const seconds = ms => Number.isFinite(ms) && ms >= 0 ? ms / 1000 : 0;
                    const duration = seconds(state.duration);
                    const speed = Number.isFinite(state.speed) && state.speed > 0 ? state.speed : 1;
                    const elapsed = !state.isPaused && !state.isBuffering &&
                        Number.isFinite(state.timestamp) && state.timestamp > 0
                        ? seconds(Date.now() - state.timestamp) * speed : 0;
                    const position = seconds(state.positionAsOfTimestamp) + elapsed;
                    return {
                        uri: state.item.uri || null,
                        ad: isAd(state.item),
                        paused: !!state.isPaused,
                        buffering: !!state.isBuffering,
                        position: duration > 0 ? Math.min(duration, position) : position,
                        duration
                    };
                },
                pause: async args => {
                    await selectedPlayer(args).pause();
                    return true;
                },
                resume: async args => {
                    await selectedPlayer(args).resume();
                    return true;
                },
                seek: async args => {
                    if (!Number.isSafeInteger(args.milliseconds) || args.milliseconds < 0) throw new Error();
                    await selectedPlayer(args).seekTo(args.milliseconds);
                    return true;
                }
            };
            const endedMedia = new WeakSet();
            const playingURIs = new WeakMap();
            document.addEventListener("playing", event => {
                try {
                    endedMedia.delete(event.target);
                    const current = commands.state();
                    if (current?.ad) playingURIs.set(event.target, null);
                    else if (current?.uri) playingURIs.set(event.target, current.uri);
                    else playingURIs.delete(event.target);
                } catch (_) {}
            }, true);
            document.addEventListener("ended", event => {
                if (!event.target?.ended) return;
                try {
                    const current = commands.state();
                    if (endedMedia.has(event.target) ||
                        (playingURIs.has(event.target) && playingURIs.get(event.target) !== current?.uri)) return;
                    if (current?.uri && !current.ad && current.duration > 0 &&
                        event.target.currentTime >= current.duration - 1) {
                        endedMedia.add(event.target);
                        post({type: "ended", uri: current.uri});
                    }
                } catch (_) {}
            }, true);
            window.MyspotiPage = {
                call: async (id, method, args) => {
                    try {
                        if (!Object.prototype.hasOwnProperty.call(commands, method)) throw new Error("Unknown command");
                        post({type: "result", id, ok: true, value: await commands[method](args)});
                    } catch (error) {
                        const status = Number(error?.status || error?.response?.status || error?.statusCode);
                        post({type: "result", id, ok: false, status: [401,403,429].includes(status) ? status : 0});
                    }
                }
            };
            post({type: "ready"});
            return true;
        }

        if (install()) return;
        let attempts = 0;
        const timer = setInterval(() => {
            if (install() || ++attempts >= 80) clearInterval(timer);
        }, 500);
    })();
    """
}
