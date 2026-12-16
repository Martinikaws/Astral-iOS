// SPDX-License-Identifier: GPL-3.0-only
// Exercise the actual embedded WebKit command table without a web session or network.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const test = require("node:test");
const source = fs.readFileSync(path.resolve(__dirname, "../../Core/SpotifyWebSession.swift"), "utf8");
const script = source.match(/bridge = """([\s\S]*?)"""/)[1];
const uri = "spotify:episode:" + "e".repeat(22);

function install() {
    const calls = [];
    const state = {item: {uri}, isPaused: false, speed: 1, duration: 720000, positionAsOfTimestamp: 42000};
    const player = {
        getState: () => state,
        play: item => calls.push(item.uri),
        setSpeed: speed => { state.speed = speed; },
        seekTo: ms => { state.positionAsOfTimestamp = ms; }
    };
    const harmony = { setMediaPlaybackQuality: ({audio}) => { calls.push(audio); return true; } };
    const saved = new Set([uri]);
    const collection = {
        get: key => { assert.equal(key, "listenlater"); return Array.from(saved, uri => ({uri})); },
        add: (key, ids) => { assert.equal(key, "listenlater"); saved.add(ids[0]); },
        remove: (key, ids) => { assert.equal(key, "listenlater"); saved.delete(ids[0]); }
    };
    const services = new Map([
        [Symbol("PlayerAPI"), player],
        [Symbol("CollectionPlatformAPI"), collection],
        [Symbol("PlayerSDK"), {harmony}],
        [Symbol("LibraryAPI"), {contains: id => [id === uri]}]
    ]);
    const platform = {
        getRegistry: () => ({_map: services, resolve: key => services.get(key)}),
        getGraphQLLoader: () => ({name}, {uri}) => ({name, uri})
    };
    const host = {querySelectorAll: () => [], __reactContainer$mock: {memoizedProps: {value: platform}}};
    const document = {getElementById: () => host, addEventListener() {}};
    let message;
    const window = {__mspHostPost: json => { message = JSON.parse(json); }};
    vm.runInNewContext(script, {document, window});
    assert.equal(message.type, "ready");
    return {state, calls, harmony, player, collection, async request(method, args = {}) {
        await window.MyspotiPage.call(1, method, args);
        return message;
    }};
}

test("Spotify episode play, progress, membership and ad-safe speed/seek", async () => {
    const {state, calls, request} = install();
    assert.equal((await request("play", {uri})).ok, true);
    for (const bad of [uri + "1", uri.replace("episode", "show"), uri + "/other"]) {
        assert.equal((await request("play", {uri: bad})).ok, false);
    }
    assert.deepEqual(calls, [uri]);
    assert.equal((await request("membership", {uri})).value, true);
    assert.equal((await request("membership", {uri, saved: false})).value, true);
    assert.equal((await request("membership", {uri})).value, false);
    assert.equal((await request("membership", {uri, saved: true})).value, true);
    assert.deepEqual((await request("savedEpisodes")).value, [uri]);
    assert.equal((await request("library.contains", {uri})).ok, false);
    assert.equal((await request("episodeSpeed", {uri, speed: 1.5})).ok, true);
    assert.equal((await request("episodeSpeed", {uri, speed: 30})).ok, false);
    assert.equal((await request("state")).value.speed, 1.5);
    assert.equal((await request("seek", {uri, milliseconds: 55000})).ok, true);
    assert.equal((await request("state")).value.position, 55);
    state.item.type = "ad";
    assert.equal((await request("episodeSpeed", {uri, speed: 2})).ok, false);
    assert.equal((await request("seek", {uri, milliseconds: 66000})).ok, false);
    state.item = {uri: uri.replaceAll("e".repeat(22), "f".repeat(22))};
    assert.equal((await request("episodeSpeed", {uri, speed: 2})).ok, false);
    assert.equal(state.speed, 1.5);
});

test("A rejected play, sponsor seek or speed change is never acknowledged", async () => {
    const {player, request} = install();
    player.play = () => ({success: false});
    player.seekTo = () => false;
    player.setSpeed = () => ({success: false});
    assert.equal((await request("play", {uri})).ok, false);
    assert.equal((await request("seek", {uri, milliseconds: 61000})).ok, false);
    assert.equal((await request("episodeSpeed", {uri, speed: 1.75})).ok, false);
    const state = (await request("state")).value;
    assert.equal(state.position, 42);
    assert.equal(state.speed, 1);
});

test("Saved episode ordering, missing rows and expired sessions stay distinguishable", async () => {
    const {collection, request} = install();
    const newer = "spotify:episode:" + "f".repeat(22);
    collection.get = () => [{uri, addTime: 1}, null, {uri: "spotify:track:bad"}, {uri: newer, addTime: 3}];
    assert.deepEqual((await request("savedEpisodes")).value, [newer, uri]);
    collection.get = () => [];
    assert.deepEqual((await request("savedEpisodes")).value, []);
    for (const status of [401, 403, 404, 410, 429]) {
        collection.get = () => { throw {status}; };
        const reply = await request("savedEpisodes");
        assert.equal(reply.ok, false);
        assert.equal(reply.status, status);
        assert.equal((await request("membership", {uri})).status, status);
    }
});

test("Quality failures leave episode commands usable", async () => {
    const {calls, harmony, request} = install();
    assert.equal((await request("quality", {level: "very_high"})).value, true);
    assert.equal((await request("quality", {level: "bogus"})).value, false);
    assert.deepEqual(calls, ["very_high"]);
    harmony.setMediaPlaybackQuality = () => { throw Error("not supported"); };
    assert.equal((await request("quality", {level: "low"})).ok, false);
    delete harmony.setMediaPlaybackQuality;
    assert.equal((await request("quality", {level: "auto"})).value, false);
    assert.equal((await request("seek", {uri, milliseconds: 12000})).ok, true);
    assert.equal((await request("state")).value.position, 12);
});
