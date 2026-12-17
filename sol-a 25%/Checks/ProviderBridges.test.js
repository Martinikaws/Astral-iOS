// SPDX-License-Identifier: GPL-3.0-only
// Run with node Checks/ProviderBridges.test.js. No network or provider account.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

function install(file, document, globals = {}) {
    const source = fs.readFileSync(path.join(__dirname, "../Core", file), "utf8");
    const bridge = source.match(/(?:bridge = |bridgeScript: )"""([\s\S]*?)"""/)[1];
    const messages = [];
    const listeners = {};
    document.addEventListener = (name, handler) => { listeners[name] = handler; };
    const window = {
        ...globals,
        __mspHostPost: json => messages.push(JSON.parse(json))
    };
    vm.runInNewContext(bridge, { window, document, Date: { now: () => 10_000 } });
    assert.equal(messages.shift().type, "ready");
    let id = 0;
    return {
        async call(method, args = {}) {
            const requestID = ++id;
            await window.MyspotiPage.call(requestID, method, args);
            const index = messages.findIndex(message => message.id === requestID);
            assert.notEqual(index, -1);
            const [reply] = messages.splice(index, 1);
            return reply;
        },
        end(target) {
            listeners.ended({target});
            return messages.shift();
        },
        playing(target) {
            listeners.playing({target});
            return messages.shift();
        }
    };
}

function spotify(saved = new Set()) {
    const uri = "spotify:track:0123456789012345678901";
    const state = {
        item: {uri}, duration: 180_000, positionAsOfTimestamp: 4_000,
        timestamp: 9_000, speed: 1, isPaused: false
    };
    const token = { accessToken: "fixture-value", accessTokenExpirationTimestampMs: 20_000 };
    const calls = [];
    const libraryCalls = [];
    const library = {
        contains: (...uris) => {
            libraryCalls.push(["contains", ...uris]);
            return uris.map(uri => saved.has(uri));
        },
        add: ({uris}) => {
            libraryCalls.push(["add", ...uris]);
            uris.forEach(uri => saved.add(uri));
        },
        remove: ({uris}) => {
            libraryCalls.push(["remove", ...uris]);
            uris.forEach(uri => saved.delete(uri));
        }
    };
    const player = {
        getState: () => state,
        play: context => calls.push(context.uri),
        pause: () => calls.push("pause"),
        resume: () => calls.push("resume"),
        seekTo: ms => calls.push(ms)
    };
    const playerKey = Symbol("PlayerAPI");
    const libraryKey = Symbol("LibraryAPI");
    const registry = new Map([
        [Symbol("TokenProvider"), { getToken: () => token }],
        [playerKey, player],
        [libraryKey, library]
    ]);
    const platform = {
        getRegistry: () => ({_map: registry, resolve: key => registry.get(key)}),
        getGraphQLLoader: () => (operation, variables) => {
            if (variables.expired) throw { response: {status: 401}, message: "private" };
            return {operation, variables};
        }
    };
    const host = {
        "__reactContainer$fixture": {memoizedProps: {value: platform}},
        querySelectorAll: () => []
    };
    const bridge = install("SpotifyWebSession.swift", {getElementById: () => host});
    return {bridge, token, calls, state, uri, registry, playerKey, libraryKey, library, libraryCalls};
}

// Android api-spotify/src/main/resources/spotify/gql-ops.json:648,584,628,272,260.
const catalogQueries = [
    ["searchTracks", "b02683192a98dde7966b5e6655a79eeb62713eab703eda9902c932818dd52751"],
    ["searchAlbums", "202cb3305e31e5a0767ba7925f28bd728cf8f8b0217e6da43909056071cd70e9"],
    ["searchPlaylists", "d520014e748f9ea44f7707d8df1819867ac1205e8b7f3e28f22fe5fc858921b1"],
    ["getAlbum", "11c9cad9cb24c4f9e25ef9456f68621cfd6006a90f679e729c1d2f2fd70dfe16"],
    ["fetchPlaylistContents", "21ea11a6ac75a5f3e01fd365d29c18e0a4a8b7dc09f89bbb5d73910190c6acaf"]
];
// Android api-spotify/src/main/resources/spotify/gql-ops.json:384,252.
const libraryQueries = [
    ["libraryV3", "390c78e5b951029bad359785e69b07b536a509c581cbcd0aded5e5067f187455"],
    ["fetchLibraryTracks", "087278b20b743578a6262c2b0b4bcd20d879c503cc359a2285baf083ef944240"]
];

test("Spotify keeps token values in the page and reports expired reads", async () => {
    const {bridge, token} = spotify();
    const signedIn = await bridge.call("signedIn");
    assert.equal(signedIn.value, true);
    assert.ok(!JSON.stringify(signedIn).includes(token.accessToken));
    token.isAnonymous = true;
    assert.equal((await bridge.call("signedIn")).value, false);
    token.isAnonymous = false;
    token.accessTokenExpirationTimestampMs = 5_000;
    assert.equal((await bridge.call("signedIn")).status, 401);
    const [name, hash] = catalogQueries[0];
    const query = {name, hash, variables: {expired: true}};
    const response = await bridge.call("catalog", query);
    assert.equal(response.status, 401);
    assert.ok(!JSON.stringify(response).includes("private"));
    for (const [name, hash] of catalogQueries) {
        const {value} = await bridge.call("catalog", {name, hash, variables: {offset: 10}});
        assert.equal(value.operation.name, name);
        assert.equal(value.operation.operation, "query");
        assert.equal(value.variables.offset, 10);
    }
    assert.equal((await bridge.call("catalog", {...query, name: "unknown"})).ok, false);
});

test("Spotify routes authenticated library queries as reads", async () => {
    const {bridge} = spotify();
    for (const [name, hash] of libraryQueries) {
        const variables = {offset: 30, limit: 30};
        const {value} = await bridge.call("catalog", {name, hash, variables});
        assert.deepEqual(value.operation, {name, operation: "query", sha256Hash: hash, value: null});
        assert.deepEqual(value.variables, variables);
    }
});

test("Spotify adds and removes provider likes with the Android LibraryAPI arguments", async () => {
    const saved = new Set();
    const {bridge, uri, libraryCalls} = spotify(saved);
    assert.deepEqual((await bridge.call("library.contains", {uri})).value, [false]);
    assert.equal((await bridge.call("library.add", {uri})).value, true);
    const restored = spotify(saved).bridge;
    assert.deepEqual((await restored.call("library.contains", {uri})).value, [true]);
    assert.equal((await bridge.call("library.remove", {uri})).value, true);
    assert.deepEqual((await restored.call("library.contains", {uri})).value, [false]);
    assert.deepEqual(libraryCalls, [["contains", uri], ["add", uri], ["remove", uri]]);
});

test("Spotify surfaces denied writes, rejects non-track URIs, and resolves missing services", async () => {
    const {bridge, uri, library, libraryCalls, registry, libraryKey, playerKey} = spotify();
    library.add = () => Promise.reject({status: 403, message: "private"});
    const denied = await bridge.call("library.add", {uri});
    assert.equal(denied.ok, false);
    assert.equal(denied.status, 403);
    assert.ok(!JSON.stringify(denied).includes("private"));
    assert.deepEqual((await bridge.call("library.contains", {uri})).value, [false]);
    assert.equal((await bridge.call("library.remove", {uri: uri.replace(":track:", ":album:")})).ok, false);
    assert.deepEqual(libraryCalls, [["contains", uri]]);
    registry.delete(libraryKey);
    assert.equal((await bridge.call("library.contains", {uri})).reason, "libraryUnavailable");
    registry.delete(playerKey);
    assert.equal((await bridge.call("play", {uri})).reason, "playerUnavailable");
    assert.equal((await bridge.call("signedIn")).value, true);
});

test("Spotify rejects overlapping writes to the same track while the first is pending", async () => {
    const {bridge, uri, library} = spotify();
    let finish;
    library.add = () => new Promise(resolve => { finish = resolve; });
    const first = bridge.call("library.add", {uri});
    assert.equal((await bridge.call("library.remove", {uri})).reason, "libraryBusy");
    finish();
    assert.equal((await first).value, true);
    assert.equal((await bridge.call("library.remove", {uri})).value, true);
});

test("Spotify interpolates active progress and scopes transport and end events", async () => {
    const {bridge, calls, uri, state} = spotify();
    assert.equal((await bridge.call("state")).value.position, 5);
    state.isPaused = true;
    assert.equal((await bridge.call("state")).value.position, 4);
    for (const method of ["play", "pause", "resume", "seek"]) {
        assert.equal((await bridge.call(method, {uri, milliseconds: 750})).ok, true);
    }
    assert.deepEqual(calls, [uri, "pause", "resume", 750]);
    assert.equal((await bridge.call("pause", {uri: "other"})).ok, false);
    assert.deepEqual(bridge.playing({}), {type: "mediaChanged"});
    assert.deepEqual(bridge.end({ended: true, currentTime: 180}), {type: "ended", uri});
    state.item.metadata = {is_advertisement: "true"};
    assert.equal((await bridge.call("state")).value.ad, true);
    assert.equal(bridge.end({ended: true, currentTime: 180}), undefined);
    assert.equal((await bridge.call("seek", {uri, milliseconds: 900})).ok, false);
});

test("YouTube Music transports affect only the selected track", async () => {
    const videoID = "abcdefghijk";
    const calls = [];
    let ad = false;
    const element = {ended: true};
    const player = {
        getPlayerState: () => 3,
        getVideoData: () => ({video_id: videoID}),
        getCurrentTime: () => 8.5,
        getDuration: () => 180,
        classList: {contains: () => ad},
        contains: item => item === element,
        pauseVideo: () => calls.push("pause"),
        playVideo: () => calls.push("resume"),
        seekTo: seconds => calls.push(seconds)
    };
    const config = {LOGGED_IN: true, INNERTUBE_CLIENT_VERSION: "fixture", HL: "en", GL: "US"};
    const bridge = install("YouTubeMusicSession.swift", {querySelector: () => player},
        {ytcfg: {get: key => config[key]}});
    const {value} = await bridge.call("state");
    assert.equal(value.buffering, true);
    assert.equal(value.position, 8.5);
    for (const method of ["pause", "resume", "seek"]) {
        assert.equal((await bridge.call(method, {videoID, seconds: 1.5})).ok, true);
    }
    assert.deepEqual(calls, ["pause", "resume", 1.5]);
    assert.equal((await bridge.call("resume", {videoID: "other"})).ok, false);
    assert.equal(bridge.playing({}), undefined);
    assert.deepEqual(bridge.playing(element), {type: "mediaChanged"});
    assert.equal(bridge.end({ended: true}), undefined);
    assert.deepEqual(bridge.end(element), {type: "ended", uri: "ytmusic:track:" + videoID});
    ad = true;
    assert.equal(bridge.end(element), undefined);
    assert.equal((await bridge.call("seek", {videoID, seconds: 120})).ok, false);
});

test("Spotify bridge rejects invalid inputs and absorbs ended errors", async () => {
    const {bridge, state, uri} = spotify();
    assert.equal((await bridge.call("play", {uri: "spotify:track:short"})).ok, false);
    assert.equal((await bridge.call("catalog", {name: "searchTracks", hash: "BAD", variables: {}})).ok, false);
    assert.equal((await bridge.call("seek", {uri, milliseconds: -1})).ok, false);
    assert.equal((await bridge.call("seek", {uri, milliseconds: 12.5})).ok, false);
    assert.equal((await bridge.call("unknownCommand")).ok, false);
    state.item = null;
    assert.equal((await bridge.call("state")).value, null);
    assert.equal(bridge.end({ended: true, currentTime: 180}), undefined);
});

test("YouTube Music bridge rejects invalid inputs and handles absent player", async () => {
    const config = {LOGGED_IN: true, INNERTUBE_CLIENT_VERSION: "fixture", HL: "en", GL: "US"};
    const bridge = install("YouTubeMusicSession.swift", {querySelector: () => null},
        {ytcfg: {get: key => config[key]}});
    assert.equal((await bridge.call("state")).value, null);
    assert.equal((await bridge.call("seek", {videoID: "abcdefghijk", seconds: -5})).ok, false);
    assert.equal((await bridge.call("unknownCommand")).ok, false);
    assert.equal(bridge.end({ended: true}), undefined);
});
