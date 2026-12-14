// SPDX-License-Identifier: GPL-3.0-only
// Run with node --test Checks/ProviderBridges.test.js. No network or provider account.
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
            await window.MyspotiPage.call(++id, method, args);
            const reply = messages.shift();
            assert.equal(reply.id, id);
            return reply;
        },
        end(target) {
            listeners.ended({target});
            return messages.shift();
        }
    };
}

function spotify() {
    const uri = "spotify:track:0123456789012345678901";
    const state = {
        item: {uri}, duration: 180_000, positionAsOfTimestamp: 4_000,
        timestamp: 9_000, speed: 1, isPaused: false
    };
    const token = { accessToken: "fixture-value", accessTokenExpirationTimestampMs: 20_000 };
    const calls = [];
    const player = {
        getState: () => state,
        play: context => calls.push(context.uri),
        pause: () => calls.push("pause"),
        resume: () => calls.push("resume"),
        seekTo: ms => calls.push(ms)
    };
    const registry = new Map([
        [Symbol("TokenProvider"), { getToken: () => token }],
        [Symbol("PlayerAPI"), player]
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
    return {bridge, token, calls, state, uri};
}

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
    const query = {name: "searchTracks", hash: "a".repeat(64), variables: {expired: true}};
    const response = await bridge.call("catalog", query);
    assert.equal(response.status, 401);
    assert.ok(!JSON.stringify(response).includes("private"));
    for (const name of ["searchTracks", "searchAlbums", "searchPlaylists", "getAlbum", "fetchPlaylistContents"]) {
        const {value} = await bridge.call("catalog", {...query, name, variables: {offset: 10}});
        assert.equal(value.operation.name, name);
        assert.equal(value.operation.operation, "query");
        assert.equal(value.variables.offset, 10);
    }
    assert.equal((await bridge.call("catalog", {...query, name: "unknown"})).ok, false);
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
