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
        var speed: Double = 1
    }

    private var requestedTrack: (uri: String, generation: Int)?
    private var selectionRevision = 0
    private var likeWrites = Set<String>()
    var matchImportedSong: (String, String?) -> CatalogSong? = { _, _ in nil }
    let page: ProviderPage
    private let searchHash: String

    init(dataStore: WKWebsiteDataStore, searchHash: String = SpotifySession.bundledSearchHash) {
        self.searchHash = searchHash
        page = ProviderPage(site: .spotify, dataStore: dataStore, bridgeScript: Self.bridge)
    }

    func isSignedIn() async throws -> Bool {
        // A ready event already follows a fresh page load. Avoid reloading again
        // inside that event when the account still needs interactive sign-in.
        do {
            return try await checkToken()
        } catch CatalogFailure.expiredSession {
            return false
        } catch CatalogFailure.signedOut {
            return false
        }
    }

    func accountID() async -> String? {
        let generation = page.channel.generation
        if let username = (try? await page.request("accountID")) as? String, !username.isEmpty { return username }
        guard !Task.isCancelled, generation == page.channel.generation else { return nil }
        // A missing UserAPI must not trigger authentication renewal inside a ready callback.
        let query = SpotifyQuery.profileAttributes
        let args: CatalogRead.Object = ["name": query.rawValue, "hash": query.hash, "variables": CatalogRead.Object()]
        guard let answer = (try? await page.request("catalog", args: args)) as? CatalogRead.Object,
              let root = try? CatalogRead.checked(answer, allowPartial: false) else { return nil }
        return root.path("data.me.profile.username") as? String
    }

    private func checkToken() async throws -> Bool {
        guard let signedIn = try await page.request("signedIn") as? Bool else {
            throw CatalogFailure.malformed
        }
        return signedIn
    }

    private func read<Value>(_ operation: @MainActor () async throws -> Value) async throws -> Value {
        let generation = page.channel.generation
        let scope = page.requestScope
        do {
            return try await authenticatedRead(refresh: {
                try self.page.checkRequestScope(scope)
                // While a track is active, ask the page's token provider again without
                // tearing down the player. Otherwise a reload replaces its stale session.
                if self.requestedTrack?.generation != generation {
                    try await self.page.renewSession(from: generation)
                } else if self.page.channel.generation != generation {
                    throw PageChannel.Failure.reloaded
                }
            }, operation: {
                try self.page.checkRequestScope(scope)
                let result = try await operation()
                try self.page.checkRequestScope(scope)
                return result
            })
        } catch {
            try page.checkRequestScope(scope)
            throw error
        }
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
            // Android api-spotify/src/main/resources/spotify/gql-ops.json:584.
            operation = ("searchAlbums", "202cb3305e31e5a0767ba7925f28bd728cf8f8b0217e6da43909056071cd70e9")
        case .playlist:
            // Android api-spotify/src/main/resources/spotify/gql-ops.json:628.
            operation = ("searchPlaylists", "d520014e748f9ea44f7707d8df1819867ac1205e8b7f3e28f22fe5fc858921b1")
        }
        let answer = try await catalog(operation.name, hash: operation.hash,
            variables: CatalogRead.spotifySearchVariables(term))
        return try CatalogRead.spotifyCollections(answer, kind: kind)
    }

    /// The detail screen counts and plays the returned array as a whole.
    /// Keep every occurrence and advance by raw rows, even on an all-skipped page.
    func browse(uri: String, offset: Int = 0, limit: Int = 30) async throws -> [CatalogSong] {
        let scope = page.requestScope
        return try await Self.collectionSongs(startingAt: offset) { position in
            try self.page.checkRequestScope(scope)
            return try await self.browsePage(uri: uri, offset: position, limit: limit)
        }
    }

    static func collectionSongs(startingAt offset: Int,
                                fetch: @MainActor (Int) async throws -> LibraryPage<CatalogSong>) async throws -> [CatalogSong] {
        var songs: [CatalogSong] = []
        var position = offset
        while true {
            try Task.checkCancellation()
            let page = try await fetch(position)
            try Task.checkCancellation()
            songs.append(contentsOf: page.items)
            guard let next = page.nextOffset else { return songs }
            guard next > position else { throw CatalogFailure.malformed }
            position = next
        }
    }

    func browsePage(uri: String, offset: Int, limit: Int) async throws -> LibraryPage<CatalogSong> {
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
            // Android api-spotify/src/main/resources/spotify/gql-ops.json:272.
            let answer = try await catalog("getAlbum",
                hash: "11c9cad9cb24c4f9e25ef9456f68621cfd6006a90f679e729c1d2f2fd70dfe16",
                variables: albumVariables)
            return try CatalogRead.spotifyCollectionPage(answer, playlist: false, offset: offset, limit: limit)
        case "playlist":
            var playlistVariables = variables
            playlistVariables["includeEpisodeContentRatingsV2"] = true
            // Android api-spotify/src/main/resources/spotify/gql-ops.json:260.
            let answer = try await catalog("fetchPlaylistContents",
                hash: "21ea11a6ac75a5f3e01fd365d29c18e0a4a8b7dc09f89bbb5d73910190c6acaf",
                variables: playlistVariables)
            return try CatalogRead.spotifyCollectionPage(answer, playlist: true, offset: offset, limit: limit,
                                                          imported: matchImportedSong)
        default:
            throw CatalogFailure.malformed
        }
    }

    func libraryCollections(kind: CatalogCollection.Kind?, offset: Int,
                            limit: Int) async throws -> LibraryPage<LibraryCollection> {
        // Android api-spotify/src/main/resources/spotify/gql-ops.json:384.
        let answer = try await catalog("libraryV3",
            hash: "390c78e5b951029bad359785e69b07b536a509c581cbcd0aded5e5067f187455",
            variables: CatalogRead.spotifyLibraryVariables(kind: kind, offset: offset, limit: limit))
        return try CatalogRead.spotifyLibraryCollections(answer, kind: kind, offset: offset, limit: limit)
    }

    func likedTracks(offset: Int, limit: Int) async throws -> LibraryPage<LibraryTrack> {
        // Android api-spotify/src/main/resources/spotify/gql-ops.json:252.
        let answer = try await catalog("fetchLibraryTracks",
            hash: "087278b20b743578a6262c2b0b4bcd20d879c503cc359a2285baf083ef944240",
            variables: ["offset": offset, "limit": limit])
        return try CatalogRead.spotifyLikedTracks(answer, offset: offset, limit: limit)
    }

    func isTrackLiked(_ uri: String) async throws -> Bool {
        try await read {
            let generation = try await self.authenticatedGeneration()
            return try await Self.trackLiked(uri, request: { method, args in
                guard self.page.channel.generation == generation else { throw PageChannel.Failure.reloaded }
                return try await self.page.request(method, args: args)
            })
        }
    }

    func setTrackLiked(_ liked: Bool, trackURI uri: String, scope: Int) async throws {
        try page.checkRequestScope(scope)
        guard likeWrites.insert(uri).inserted else { throw CoreProviderFailure.libraryBusy }
        defer { likeWrites.remove(uri) }

        // Reconnect before dispatch if needed. The mutation and its confirmation
        // are bound to that page and cannot renew or replay the write.
        let generation = try await read { try await self.authenticatedGeneration() }
        try await Self.writeTrackLike(liked, uri: uri, request: { method, args in
            try self.page.checkRequestScope(scope)
            guard self.page.channel.generation == generation else { throw PageChannel.Failure.reloaded }
            let value = try await self.page.request(method, args: args)
            try self.page.checkRequestScope(scope)
            return value
        })
    }

    static func validateLibraryPage(offset: Int, limit: Int) throws {
        guard (1...50).contains(limit), (0...Int(Int32.max)).contains(offset) else {
            throw CoreProviderFailure.invalidRequest
        }
    }

    static func validateTrackURI(_ uri: String) throws {
        let prefix = "spotify:track:"
        guard uri.hasPrefix(prefix), SpotifySession.validID(String(uri.dropFirst(prefix.count))) else {
            throw CoreProviderFailure.invalidRequest
        }
    }

    func authenticatedGeneration() async throws -> Int {
        let generation = page.channel.generation
        guard try await checkToken() else { throw CatalogFailure.signedOut }
        guard page.channel.generation == generation else { throw PageChannel.Failure.reloaded }
        return generation
    }

    typealias LibraryRequest = @MainActor (String, CatalogRead.Object) async throws -> Any

    private static func trackLiked(_ uri: String, request: LibraryRequest) async throws -> Bool {
        let value = try await request("library.contains", ["uri": uri])
        guard let flags = value as? [Bool], flags.count == 1 else { throw CatalogFailure.malformed }
        return flags[0]
    }

    static func writeTrackLike(_ liked: Bool, uri: String, request: LibraryRequest,
                               wait: @MainActor () async throws -> Void = {
                                   try await Task.sleep(nanoseconds: 400_000_000)
                               }) async throws {
        try Task.checkCancellation()
        do {
            let acknowledgement = try await request(liked ? "library.add" : "library.remove", ["uri": uri])
            guard acknowledgement as? Bool == true else { throw CatalogFailure.provider }
        } catch PageChannel.Failure.timeout {
            throw CoreProviderFailure.libraryChangeUnconfirmed
        }

        // After acknowledgement a failed read cannot establish the old membership.
        // Never invite a second write until a fresh membership check succeeds.
        do {
            for attempt in 0..<4 {
                if attempt > 0 { try await wait() }
                try Task.checkCancellation()
                if try await trackLiked(uri, request: request) == liked { return }
            }
        } catch {
            try Task.checkCancellation()
            if CoreProviderFailure.from(error) == .signInRequired { throw error }
        }
        throw CoreProviderFailure.libraryChangeUnconfirmed
    }

    func catalog(_ name: String, hash: String, variables: [String: Any]) async throws -> CatalogRead.Object {
        try await read {
            let generation = try await self.authenticatedGeneration()
            guard self.page.channel.generation == generation else { throw PageChannel.Failure.reloaded }
            let value = try await self.page.request("catalog", args: [
                "name": name, "hash": hash, "variables": variables
            ])
            guard let object = value as? CatalogRead.Object else { throw CatalogFailure.malformed }
            return try CatalogRead.checked(object, allowPartial: false)
        }
    }

    /// Round 4 page commands (Jam, Connect, social). Reads share catalog's single token renewal;
    /// writes never repeat, so a late answer cannot join, leave or transfer twice.
    func round4(_ command: String, _ args: [String: Any] = [:], write: Bool = false) async throws -> Any {
        let send: @MainActor () async throws -> Any = {
            let generation = try await self.authenticatedGeneration()
            let value = try await self.page.request(command, args: args)
            guard self.page.channel.generation == generation else { throw PageChannel.Failure.reloaded }
            return value
        }
        if write { return try await send() }
        return try await read(send)
    }

    func play(_ song: CatalogSong) async throws {
        _ = try SpotifySession.webTrackURL(for: song)
        let scope = page.requestScope
        selectionRevision += 1
        let request = selectionRevision
        let generation = try await read { try await self.authenticatedGeneration() }
        try page.checkRequestScope(scope)
        guard request == selectionRevision else { throw CancellationError() }
        guard page.channel.generation == generation else { throw PageChannel.Failure.reloaded }
        let acknowledgement: Any
        do {
            acknowledgement = try await page.request("play", args: ["uri": song.uri])
        } catch PageChannel.Failure.rejected {
            throw PlaybackFailure.loadingFailed
        }
        try page.checkRequestScope(scope)
        guard page.channel.generation == generation else { throw PageChannel.Failure.reloaded }
        guard request == selectionRevision else { throw CancellationError() }
        guard acknowledgement as? Bool == true else { throw PlaybackFailure.loadingFailed }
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
            buffering: buffering, position: position, duration: duration, ad: answer["ad"] as? Bool ?? false,
            speed: answer["speed"] as? Double ?? 1)
    }

    func setEpisodeSpeed(_ speed: Double) async throws {
        guard let requestedTrack, requestedTrack.generation == page.channel.generation,
              CatalogRead.spotifyID(requestedTrack.uri, kind: "episode"),
              EpisodePlayback.validSpeed(speed) else { throw PlaybackFailure.unavailable }
        _ = try await page.request("episodeSpeed", args: ["uri": requestedTrack.uri, "speed": speed])
    }

    func setQuality(_ quality: CoreStreamingQuality) async throws -> Bool {
        let result = try await page.request("quality", args: ["level": quality.rawValue])
        return result as? Bool == true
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
        guard let requestedTrack else { throw PlaybackFailure.unavailable }
        guard requestedTrack.generation == page.channel.generation else { throw PageChannel.Failure.reloaded }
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
                return key ? registry.resolve(key) : null;
            };
            const post = message => window.__mspHostPost(JSON.stringify(message));
            const player = method => {
                const api = service("PlayerAPI");
                if (typeof api?.getState !== "function" || typeof api?.[method] !== "function") {
                    throw {reason: "playerUnavailable"};
                }
                return api;
            };
            const validTrack = uri => typeof uri === "string" && /^spotify:track:[A-Za-z0-9]{22}$/.test(uri);
            // Android api-spotify/src/main/resources/bridge/player-bridge.js:95,548-550.
            const library = (method, args) => {
                if (!validTrack(args.uri)) throw new Error("Invalid track");
                const api = service("LibraryAPI");
                if (typeof api?.[method] !== "function") throw {reason: "libraryUnavailable"};
                return api;
            };
            const pendingLikes = new Set();
            const changeLike = async (method, args) => {
                const api = library(method, args);
                if (pendingLikes.has(args.uri)) throw {reason: "libraryBusy"};
                pendingLikes.add(args.uri);
                try {
                    const outcome = await api[method]({uris: [args.uri]});
                    if (outcome === false) throw new Error("Library change rejected");
                    return true;
                } finally {
                    pendingLikes.delete(args.uri);
                }
            };
            const isAd = item => item?.type === "ad" || item?.uri?.startsWith("spotify:ad:") === true ||
                item?.provider === "ad" || !!item?.advertiser || item?.metadata?.is_advertisement === true ||
                item?.metadata?.is_advertisement === "true" || !!item?.metadata?.ad_id;
            const selectedPlayer = (method, args) => {
                const api = player(method);
                const item = api.getState()?.item;
                if (!item || isAd(item) || item.uri !== args.uri) throw new Error("Track changed");
                return api;
            };
            const playlistURI = uri => typeof uri === "string" && /^spotify:playlist:[A-Za-z0-9]{22}$/.test(uri);
            const required = name => {
                const api = service(name);
                if (!api) throw {reason: "libraryUnavailable"};
                return api;
            };
            const accepted = value => {
                if (value === false || value?.success === false) throw new Error("Rejected");
                return true;
            };
            const ownedLists = async () => {
                const root = await required("RootlistAPI").getContents();
                if (!Array.isArray(root?.items)) throw new Error("No root list");
                const lists = [];
                const visit = rows => {
                    for (const row of rows) {
                        if (row?.type === "folder") { visit(row.items || []); continue; }
                        const parts = row?.uri?.split(":") || [];
                        const uri = parts.length === 5 && parts[0] === "spotify" && parts[1] === "user" &&
                            parts[3] === "playlist" ? "spotify:playlist:" + parts[4] : row?.uri;
                        if (playlistURI(uri)) lists.push({uri, name: row.name || "", owner: row.isOwnedBySelf === true,
                            canAdd: row.isOwnedBySelf === true || row.canAdd === true});
                    }
                };
                visit(root.items);
                return lists;
            };
            const permission = async (uri, addOnly = false) => {
                if (!playlistURI(uri)) throw new Error("Invalid playlist");
                const list = (await ownedLists()).find(row => row.uri === uri);
                if (!list?.owner && !(addOnly && list?.canAdd)) throw {status: 403};
            };
            const episodeURI = uri => typeof uri === "string" && /^spotify:episode:[A-Za-z0-9]{22}$/.test(uri);
            const savedEpisodes = async () => {
                const items = await required("CollectionPlatformAPI").get("listenlater");
                if (!Array.isArray(items)) throw new Error("Missing episode list");
                return items.filter(row => episodeURI(row?.uri))
                    .sort((a, b) => Number(b.addTime || 0) - Number(a.addTime || 0))
                    .map(row => row.uri);
            };
            const membership = async ({uri, saved}) => {
                if (episodeURI(uri)) {
                    if (typeof saved === "boolean") {
                        const collection = required("CollectionPlatformAPI");
                        return accepted(await collection[saved ? "add" : "remove"]("listenlater", [uri]));
                    }
                    try { return (await savedEpisodes()).includes(uri); }
                    catch (error) {
                        const status = Number(error?.status || error?.response?.status || error?.statusCode);
                        if (status >= 400) throw error;
                        // Some Web Player versions throw on an empty listen-later set.
                        // Require a Boolean membership result before treating it as empty.
                        const result = await required("LibraryAPI").contains(uri);
                        if (!Array.isArray(result) || typeof result[0] !== "boolean") throw error;
                        return result[0];
                    }
                }
                if (playlistURI(uri)) {
                    if (typeof saved !== "boolean") return (await ownedLists()).some(row => row.uri === uri);
                    const root = required("RootlistAPI");
                    return accepted(saved ? await root.add([uri], {before: "start"}) : await root.remove([{uri}]));
                }
                if (!/^spotify:(artist|album|show):[A-Za-z0-9]{22}$/.test(uri)) throw new Error("Invalid item");
                const api = required("LibraryAPI");
                if (typeof saved !== "boolean") {
                    const flags = await api.contains(uri);
                    if (!Array.isArray(flags) || typeof flags[0] !== "boolean") throw new Error("Invalid answer");
                    return flags[0];
                }
                return accepted(await api[saved ? "add" : "remove"]({uris: [uri]}));
            };
            const privacy = async (uri, visible) => {
                if (typeof visible !== "boolean") throw new Error("Missing access");
                const root = required("RootlistAPI");
                const permissions = required("PlaylistPermissionsAPI");
                if (!visible && String(await root.getPublishedState(uri)) === "true") {
                    accepted(await root.setPublishedState(uri, false));
                }
                const level = visible ? "VIEWER" : "BLOCKED";
                accepted(await permissions.setBasePermission(uri, level));
                return await permissions.getBasePermission(uri) === level;
            };
            const details = async (uri, args) => {
                const api = required("PlaylistAPI");
                const fields = {};
                if (typeof args.name === "string" && args.name.trim()) fields.name = args.name;
                if (typeof args.description === "string") fields.description = args.description;
                if (!Object.keys(fields).length) throw new Error("Missing details");
                accepted(await api.updateDetails(uri, fields));
                for (let i = 0; i < 6; i++) {
                    const actual = await api.getMetadata(uri);
                    if (Object.keys(fields).every(key => (actual?.[key] ?? "") === fields[key])) return true;
                    await new Promise(resolve => setTimeout(resolve, 300));
                }
                return false;
            };
            // Round 4: Jam, Connect and social reads. Android api-spotify SpotifyMore.kt:241-731.
            // The token stays in the page; every path is built here from validated ids only.
            const SPCLIENT = "spclient.wg.spotify.com";
            const plainID = value => typeof value === "string" && /^[A-Za-z0-9_-]{1,256}$/.test(value);
            const userID = value => typeof value === "string" && value.length > 0 && value.length <= 128 &&
                ![...value].some(c => c.charCodeAt(0) < 32 || "/?#%".includes(c));
            const spclient = async (method, path, body, host = SPCLIENT) => {
                if (!["GET", "POST", "PUT", "DELETE"].includes(method) ||
                    ![SPCLIENT, "guc-spclient.spotify.com"].includes(host) || !path.startsWith("/")) {
                    throw new Error("Invalid request");
                }
                const token = await required("TokenProvider").getToken();
                if (!token?.accessToken || token.isAnonymous) throw {status: 401};
                const headers = {Authorization: "Bearer " + token.accessToken, Accept: "application/json"};
                const init = {method, redirect: "error", credentials: "omit", headers};
                if (body !== undefined) {
                    headers["Content-Type"] = "application/json";
                    init.body = JSON.stringify(body);
                }
                const response = await fetch("https://" + host + path, init);
                let json = null;
                try { json = await response.json(); } catch (_) {}
                return {ok: response.ok, status: response.status, json};
            };
            const expect = answer => {
                // The token was checked just before: a 401 here is the endpoint refusing, not a sign-out.
                if (!answer.ok) throw {status: answer.status === 401 ? 0 : answer.status};
                return answer.json;
            };
            const plain = value => value == null ? null : JSON.parse(JSON.stringify(value));
            const devicesOf = async () => {
                const api = service("ConnectDevicesAPI");
                if (typeof api?.getDevices !== "function") return null;
                const rows = await api.getDevices();
                if (!Array.isArray(rows)) throw new Error("Invalid devices");
                return rows.filter(row => plainID(row?.id)).map(row => ({
                    id: row.id, name: typeof row.name === "string" ? row.name : "",
                    type: typeof row.type === "string" ? row.type : "unknown",
                    isActive: row.isActive === true, isLocal: row.isLocal === true,
                    volume: Number.isFinite(row.volume) ? row.volume : null
                }));
            };
            const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
            const round4 = {
                "jam.status": async () => {
                    const api = service("SocialConnectAPI");
                    if (!api) return {supported: false, enabled: null};
                    const enabled = typeof api.getEnabled === "function" ? await api.getEnabled() : null;
                    return {supported: true, enabled: typeof enabled === "string" ? enabled : null};
                },
                // 404: this account is in no Jam. That is an answer, not a failure.
                "jam.current": async () => {
                    const answer = await spclient("GET", "/social-connect/v2/sessions/current");
                    return answer.status === 404 ? null : expect(answer);
                },
                "jam.start": async () => {
                    const api = service("SocialConnectAPI");
                    let created = null;
                    try {
                        if (typeof api?.createSession === "function") created = plain(await api.createSession());
                    } catch (_) {}
                    if (!created?.session_id && !created?.sessionId) {
                        created = expect(await spclient("GET", "/social-connect/v2/sessions/current_or_new?activate=true"));
                    }
                    // The create answer is the short form: read the session again in full.
                    const full = await spclient("GET", "/social-connect/v2/sessions/current");
                    return full.ok && full.json ? full.json : created;
                },
                // Continue on this device first; a free account is refused that (403) and joins as a remote.
                "jam.join": async ({token, attempts}) => {
                    if (!plainID(token) || !Array.isArray(attempts) || attempts.length !== 2 ||
                        !attempts.every(id => typeof id === "string" && /^[A-Fa-f0-9-]{36}$/.test(id))) {
                        throw new Error("Invalid join");
                    }
                    const local = (await devicesOf().catch(() => null))?.find(row => row.isLocal)?.id;
                    let status = 0;
                    for (const [index, control] of ["LISTEN_AND_CONTROL", "CONTROL"].entries()) {
                        const body = {join_token: token, join_type: "deeplinking", playback_control: control,
                            join_attempt_id: attempts[index], permission_mode: "FULL"};
                        if (local) body.local_device_id = local;
                        const answer = await spclient("POST", "/social-connect/v3/sessions/join", body);
                        if (answer.ok && answer.json) {
                            if (index === 1) {
                                // Controlling: commands sent before the page sees the host's device leave the Jam.
                                for (let i = 0; i < 15; i++) {
                                    const rows = await devicesOf().catch(() => null);
                                    if (rows?.some(row => row.isActive && !row.isLocal)) break;
                                    await sleep(400);
                                }
                            }
                            return {listening: index === 0, session: answer.json};
                        }
                        status = answer.status;
                    }
                    throw {status: status === 401 ? 0 : status};
                },
                "jam.leave": async ({id}) => {
                    if (!plainID(id)) throw new Error("Invalid session");
                    expect(await spclient("POST", "/social-connect/v3/sessions/" + id + "/leave"));
                    return true;
                },
                "jam.end": async ({id}) => {
                    if (!plainID(id)) throw new Error("Invalid session");
                    expect(await spclient("DELETE", "/social-connect/v3/sessions/" + id));
                    return true;
                },
                "jam.remove": async ({id}) => {
                    if (!userID(id)) throw new Error("Invalid member");
                    const api = service("SocialConnectAPI");
                    if (typeof api?.removeSessionMember !== "function") return null;
                    await api.removeSessionMember(id);
                    return true;
                },
                "jam.invite": async ({token}) => {
                    if (!plainID(token)) throw new Error("Invalid token");
                    const api = service("SocialConnectAPI");
                    if (typeof api?.getShortInviteLink !== "function") return null;
                    const link = await api.getShortInviteLink(token, "spotify:socialsession:" + token);
                    const url = typeof link === "string" ? link : link?.shareableUrl || link?.shareUrl || link?.url;
                    return typeof url === "string" ? url : null;
                },
                "jam.queue": () => {
                    const api = service("PlayerAPI");
                    if (typeof api?.getQueue !== "function") return null;
                    const queue = api.getQueue();
                    if (!Array.isArray(queue?.queued)) return null;
                    return queue.queued.map(row => row?.uri).filter(uri => typeof uri === "string");
                },
                "jam.queueAdd": async ({uri}) => {
                    if (!validTrack(uri)) throw new Error("Invalid track");
                    const api = service("PlayerAPI");
                    if (typeof api?.addToQueue !== "function") return null;
                    await api.addToQueue([{uri}]);
                    return true;
                },
                "connect.devices": devicesOf,
                "connect.transfer": async ({id, play}) => {
                    if (!plainID(id) || typeof play !== "boolean") throw new Error("Invalid device");
                    const api = service("ConnectTransferAPI");
                    if (typeof api?.transferPlayback !== "function") return null;
                    await api.transferPlayback(id, {playOnTransfer: play});
                    return true;
                },
                // The page's own volume call changes only the page: send connect-state's, as its slider does.
                "connect.volume": async ({id, volume}) => {
                    if (!plainID(id) || !Number.isFinite(volume) || volume < 0 || volume > 1) {
                        throw new Error("Invalid volume");
                    }
                    const from = (await devicesOf())?.find(row => row.isLocal)?.id;
                    if (!from || from === id) return null;
                    expect(await spclient("PUT", "/connect-state/v1/connect/volume/from/" + from + "/to/" + id,
                        {volume: Math.round(volume * 65535)}));
                    return true;
                },
                // The Web Player's own friend feed is a stub: read the desktop client's buddylist.
                "social.buddylist": async () => {
                    let status = 0;
                    for (const host of ["guc-spclient.spotify.com", SPCLIENT]) {
                        const answer = await spclient("GET", "/presence-view/v1/buddylist", undefined, host);
                        if (answer.ok && answer.json) return answer.json;
                        status = answer.status;
                    }
                    throw {status: status === 401 ? 0 : status};
                },
                "social.profile": async ({id}) => {
                    if (!userID(id)) throw new Error("Invalid user");
                    return expect(await spclient("GET", "/user-profile-view/v3/profile/" + encodeURIComponent(id) +
                        "?playlist_limit=50&artist_limit=10&episode_limit=10&market=from_token"));
                }
            };
            const commands = {
                ...round4,
                accountID: async () => {
                    const user = await required("UserAPI").getUser();
                    return typeof user?.username === "string" ? user.username : null;
                },
                radio: async ({seed}) => {
                    if (!/^spotify:(track|artist|album|playlist):[A-Za-z0-9]{22}$/.test(seed)) {
                        throw new Error("Invalid seed");
                    }
                    const token = await required("TokenProvider").getToken();
                    if (!token?.accessToken || token.isAnonymous) throw {status: 401};
                    const url = "https://spclient.wg.spotify.com/inspiredby-mix/v2/seed_to_playlist/" +
                        seed + "?response-format=json";
                    const response = await fetch(url, {redirect: "error", credentials: "omit",
                        headers: {Authorization: "Bearer " + token.accessToken}});
                    if (!response.ok) throw {status: response.status};
                    const body = await response.json();
                    return body?.mediaItems?.find(row => playlistURI(row.uri))?.uri || null;
                },
                membership,
                savedEpisodes,
                "playlist.lists": ownedLists,
                "playlist.access": async ({uri}) => {
                    if (!playlistURI(uri)) throw new Error("Invalid playlist");
                    const row = (await ownedLists()).find(item => item.uri === uri);
                    const level = row?.owner ? await required("PlaylistPermissionsAPI").getBasePermission(uri) : null;
                    return {owner: !!row?.owner, canAdd: !!row?.canAdd,
                        visible: level === "VIEWER" ? true : level === "BLOCKED" ? false : null};
                },
                "playlist.create": async args => {
                    if (!args.name?.trim() || typeof args.visible !== "boolean") throw new Error("Invalid details");
                    const created = await required("RootlistAPI").createPlaylist(args.name, {before: "start"});
                    const uri = created?.uri || created;
                    if (!playlistURI(uri)) return null;
                    try {
                        if (!await privacy(uri, args.visible)) return null;
                        if (args.description && !await details(uri, {description: args.description})) return null;
                        return uri;
                    } catch (_) { return null; }
                },
                "playlist.details": async args => {
                    await permission(args.uri);
                    return details(args.uri, args);
                },
                "playlist.privacy": async args => {
                    await permission(args.uri);
                    return privacy(args.uri, args.visible);
                },
                "playlist.cover": async args => {
                    await permission(args.uri);
                    const api = required("PlaylistAPI");
                    let token = null;
                    if (args.jpeg) {
                        const bytes = Uint8Array.from(atob(args.jpeg), c => c.charCodeAt(0));
                        token = await api.uploadImage(new Blob([bytes], {type: "image/jpeg"}));
                        if (!token) throw new Error("Upload failed");
                    }
                    return accepted(await api.updateDetails(args.uri, {imageUploadToken: token}));
                },
                "playlist.items": async ({name, hash, variables}) => {
                    if (!["addToPlaylist", "removeFromPlaylist", "moveItemsInPlaylist"].includes(name) ||
                        !/^[a-f0-9]{64}$/.test(hash)) throw new Error("Invalid mutation");
                    if (name === "addToPlaylist" && !variables.playlistItemUris?.every(validTrack)) {
                        throw new Error("Invalid tracks");
                    }
                    await permission(variables.playlistUri, name === "addToPlaylist");
                    return platform.getGraphQLLoader()({
                        name, sha256Hash: hash, operation: "mutation", value: null
                    }, variables);
                },
                signedIn: async () => {
                    const provider = service("TokenProvider");
                    if (typeof provider?.getToken !== "function") throw {reason: "bridgeUnavailable"};
                    const token = await provider.getToken();
                    if (!token?.accessToken || token.isAnonymous === true) return false;
                    if (Number.isFinite(token.accessTokenExpirationTimestampMs) &&
                        token.accessTokenExpirationTimestampMs <= Date.now()) throw {status: 401};
                    return true;
                },
                catalog: args => {
                    if (!["searchTracks", "searchAlbums", "searchPlaylists", "getAlbum", "fetchPlaylistContents",
                        "libraryV3", "fetchLibraryTracks", "home", "browseAll", "browsePage", "queryWhatsNewFeed",
                        "searchArtists", "searchPodcasts", "searchFullEpisodes", "searchUsers", "queryArtistOverview",
                        "queryArtistDiscographyAll", "fetchPlaylist", "profileAttributes", "accountAttributes",
                        "queryShowMetadataV2", "queryPodcastEpisodes", "getEpisodeOrChapter"].includes(args.name) ||
                        !/^[a-f0-9]{64}$/.test(args.hash)) throw new Error("Invalid operation");
                    return platform.getGraphQLLoader()({
                        name: args.name, operation: "query", sha256Hash: args.hash, value: null
                    }, args.variables);
                },
                "library.contains": async args => {
                    const flags = await library("contains", args).contains(args.uri);
                    if (!Array.isArray(flags) || flags.length !== 1 || typeof flags[0] !== "boolean") {
                        throw new Error("Invalid library membership");
                    }
                    return flags;
                },
                "library.add": args => changeLike("add", args),
                "library.remove": args => changeLike("remove", args),
                play: async args => {
                    if (!validTrack(args.uri) && !episodeURI(args.uri)) throw new Error("Invalid item");
                    return accepted(await player("play").play({uri: args.uri}, {}, {}));
                },
                episodeSpeed: async args => {
                    if (!episodeURI(args.uri) ||
                        ![0.75, 1, 1.25, 1.5, 1.75, 2].includes(args.speed)) throw new Error("Invalid speed");
                    return accepted(await selectedPlayer("setSpeed", args).setSpeed(args.speed));
                },
                quality: async ({level}) => {
                    if (!["auto", "low", "normal", "high", "very_high"].includes(level)) return false;
                    const engine = service("PlayerSDK")?.harmony;
                    const output = typeof engine?._streamer?.setMediaPlaybackQuality === "function"
                        ? engine._streamer : engine;
                    if (typeof output?.setMediaPlaybackQuality !== "function") return false;
                    return Boolean(await output.setMediaPlaybackQuality({audio: level}));
                },
                state: () => {
                    const state = player("getState").getState();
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
                        speed,
                        position: duration > 0 ? Math.min(duration, position) : position,
                        duration
                    };
                },
                pause: async args => {
                    await selectedPlayer("pause", args).pause();
                    return true;
                },
                resume: async args => {
                    await selectedPlayer("resume", args).resume();
                    return true;
                },
                seek: async args => {
                    if (!Number.isSafeInteger(args.milliseconds) || args.milliseconds < 0) throw new Error();
                    return accepted(await selectedPlayer("seekTo", args).seekTo(args.milliseconds));
                }
            };
            const endedMedia = new WeakSet();
            const playingURIs = new WeakMap();
            document.addEventListener("playing", event => {
                post({type: "mediaChanged"});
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
                        const reason = ["playerUnavailable", "libraryUnavailable", "libraryBusy", "bridgeUnavailable"]
                            .includes(error?.reason) ? error.reason : null;
                        post({type: "result", id, ok: false, status: [401,403,404,410,429].includes(status) ? status : 0, reason});
                    }
                }
            };
            post({type: "ready"});
            return true;
        }

        const tryInstall = () => {
            try { return install(); } catch (_) { return false; }
        };
        if (tryInstall()) return;
        let attempts = 0;
        const timer = setInterval(() => {
            if (tryInstall()) clearInterval(timer);
            else if (++attempts >= 80) {
                clearInterval(timer);
                window.__mspHostPost(JSON.stringify({type: "bridgeUnavailable"}));
            }
        }, 500);
    })();
    """
}
