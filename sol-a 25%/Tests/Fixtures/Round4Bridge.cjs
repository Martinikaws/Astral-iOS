// SPDX-License-Identifier: GPL-3.0-only
// Offline checks of the Round 4 Spotify bridge commands (Jam, Connect, social). No network or account.
// Run: node Tests/Fixtures/Round4Bridge.cjs
const fs = require("node:fs"), vm = require("node:vm"), assert = require("node:assert/strict"), path = require("node:path");
const source = fs.readFileSync(path.resolve(__dirname, "../../Core/SpotifyWebSession.swift"), "utf8");
const script = source.match(/bridge = """([\s\S]*?)"""/)[1];
const secret = "fixture-token";
const session = { session_id: "abc123", join_session_token: "joinTok_1", is_session_owner: true, session_members: [] };
let requests = [], routes = {}, removed = [], transfers = [], queued = [];
let devices = [
    { id: "local01", name: "Web Player", type: "Computer", isActive: true, isLocal: true, volume: 0.5 },
    { id: "speaker01", name: "Kitchen", type: "Speaker", isActive: false, isLocal: false, volume: 0.25 },
    { id: "bad id", name: "x" }
];
const social = {
    getEnabled: async () => "ENABLED",
    createSession: async () => ({ sessionId: "abc123" }),
    removeSessionMember: async id => { removed.push(id); },
    getShortInviteLink: async token => ({ shareableUrl: "https://spotify.link/" + token })
};
const services = new Map(Object.entries({
    TokenProvider: { getToken: () => ({ accessToken: secret }) },
    SocialConnectAPI: social,
    ConnectDevicesAPI: { getDevices: async () => devices },
    ConnectTransferAPI: { transferPlayback: async (id, options) => { transfers.push([id, options]); } },
    PlayerAPI: { getState: () => ({}), getQueue: () => ({ queued: queued.map(uri => ({ uri })), nextUp: [] }),
        addToQueue: async rows => { queued.push(...rows.map(row => row.uri)); } }
}).map(([k, v]) => [Symbol(k), v]));
const platform = { getRegistry: () => ({ _map: services, resolve: k => services.get(k) }), getGraphQLLoader: () => () => ({}) };
const host = { querySelectorAll: () => [], __reactContainer$mock: { memoizedProps: { value: platform } } };
let response;
const window = { __mspHostPost: m => { response = JSON.parse(m); } };
vm.runInNewContext(script, {
    window, document: { getElementById: () => host, addEventListener: () => {} }, setTimeout: fn => fn(),
    fetch: async (url, options) => {
        assert.equal(options.redirect, "error");
        assert.equal(options.credentials, "omit");
        assert.match(url, /^https:\/\/(guc-spclient\.spotify\.com|spclient\.wg\.spotify\.com)\//);
        requests.push({ url, method: options.method, body: options.body && JSON.parse(options.body) });
        const route = routes[options.method + " " + url] || { status: 404, body: null };
        const answer = typeof route === "function" ? route(options) : route;
        return { ok: answer.status >= 200 && answer.status < 300, status: answer.status, json: async () => answer.body };
    }
});

async function call(method, args = {}) {
    response = null;
    await window.MyspotiPage.call(1, method, args);
    assert.equal(response?.id, 1);
    assert.ok(!JSON.stringify(response).includes(secret), "token leaked in " + method);
    return response;
}
const SOCIAL = "https://spclient.wg.spotify.com/social-connect";
const UUIDS = ["11111111-2222-3333-4444-555555555555", "66666666-7777-8888-9999-AAAAAAAAAAAA"];

(async () => {
    // Jam status and "no Jam" (404) is a null answer, not a failure.
    assert.deepEqual((await call("jam.status")).value, { supported: true, enabled: "ENABLED" });
    assert.deepEqual(await call("jam.current"), { type: "result", id: 1, ok: true, value: null });
    routes["GET " + SOCIAL + "/v2/sessions/current"] = { status: 500, body: null };
    assert.equal((await call("jam.current")).ok, false);

    // Start reads the session again in full.
    routes["GET " + SOCIAL + "/v2/sessions/current"] = { status: 200, body: session };
    assert.deepEqual((await call("jam.start")).value, session);

    // Join: LISTEN_AND_CONTROL refused (403), then CONTROL with the page's own device.
    requests = [];
    routes["POST " + SOCIAL + "/v3/sessions/join"] = options => JSON.parse(options.body).playback_control === "CONTROL"
        ? { status: 200, body: session } : { status: 403, body: null };
    devices[1].isActive = true;
    const joined = await call("jam.join", { token: "joinTok_1", attempts: UUIDS });
    assert.deepEqual(joined.value, { listening: false, session });
    const joins = requests.filter(r => r.url.endsWith("/v3/sessions/join"));
    assert.deepEqual(joins.map(r => r.body.playback_control), ["LISTEN_AND_CONTROL", "CONTROL"]);
    assert.deepEqual(joins.map(r => r.body.join_attempt_id), UUIDS);
    assert.ok(joins.every(r => r.body.local_device_id === "local01" && r.body.join_token === "joinTok_1"));
    routes["POST " + SOCIAL + "/v3/sessions/join"] = { status: 403, body: null };
    assert.equal((await call("jam.join", { token: "joinTok_1", attempts: UUIDS })).status, 403);
    assert.equal((await call("jam.join", { token: "../x", attempts: UUIDS })).ok, false);
    assert.equal((await call("jam.join", { token: "joinTok_1", attempts: ["x", "y"] })).ok, false);

    // Leave, end and remove use validated ids only.
    routes["POST " + SOCIAL + "/v3/sessions/abc123/leave"] = { status: 200, body: {} };
    routes["DELETE " + SOCIAL + "/v3/sessions/abc123"] = { status: 204, body: null };
    assert.equal((await call("jam.leave", { id: "abc123" })).value, true);
    assert.equal((await call("jam.end", { id: "abc123" })).value, true);
    assert.equal((await call("jam.leave", { id: "abc/../x" })).ok, false);
    assert.equal((await call("jam.remove", { id: "john.doe" })).value, true);
    assert.deepEqual(removed, ["john.doe"]);
    assert.equal((await call("jam.remove", { id: "a/b" })).ok, false);
    assert.equal((await call("jam.invite", { token: "joinTok_1" })).value, "https://spotify.link/joinTok_1");

    // Shared queue.
    const track = "spotify:track:" + "2".repeat(22);
    assert.deepEqual((await call("jam.queue")).value, []);
    assert.equal((await call("jam.queueAdd", { uri: track })).value, true);
    assert.deepEqual((await call("jam.queue")).value, [track]);
    assert.equal((await call("jam.queueAdd", { uri: "spotify:ad:1" })).ok, false);

    // Connect: invalid ids are dropped; volume goes from the page's device to another one.
    const listed = (await call("connect.devices")).value;
    assert.deepEqual(listed.map(d => d.id), ["local01", "speaker01"]);
    assert.equal((await call("connect.transfer", { id: "speaker01", play: true })).value, true);
    assert.equal(JSON.stringify(transfers), JSON.stringify([["speaker01", { playOnTransfer: true }]]));
    assert.equal((await call("connect.transfer", { id: "speaker01" })).ok, false);
    routes["PUT https://spclient.wg.spotify.com/connect-state/v1/connect/volume/from/local01/to/speaker01"] = { status: 200, body: {} };
    assert.equal((await call("connect.volume", { id: "speaker01", volume: 0.5 })).value, true);
    assert.equal(requests.at(-1).body.volume, 32768);
    assert.equal((await call("connect.volume", { id: "local01", volume: 0.5 })).value, null);
    assert.equal((await call("connect.volume", { id: "speaker01", volume: 2 })).ok, false);

    // An endpoint 401 after a valid token is a refusal, never a sign-out.
    routes["GET https://spclient.wg.spotify.com/user-profile-view/v3/profile/locked?playlist_limit=50&artist_limit=10&episode_limit=10&market=from_token"] = { status: 401, body: null };
    const refused = await call("social.profile", { id: "locked" });
    assert.equal(refused.ok, false);
    assert.equal(refused.status, 0);

    // Friend Activity: guc-spclient first, then the generic host.
    const friends = { friends: [] };
    routes["GET https://spclient.wg.spotify.com/presence-view/v1/buddylist"] = { status: 200, body: friends };
    requests = [];
    assert.deepEqual((await call("social.buddylist")).value, friends);
    assert.deepEqual(requests.map(r => new URL(r.url).host), ["guc-spclient.spotify.com", "spclient.wg.spotify.com"]);
    delete routes["GET https://spclient.wg.spotify.com/presence-view/v1/buddylist"];
    assert.equal((await call("social.buddylist")).status, 404);

    // Profiles: usernames are percent-encoded; path characters are refused.
    routes["GET https://spclient.wg.spotify.com/user-profile-view/v3/profile/john.doe%20x?playlist_limit=50&artist_limit=10&episode_limit=10&market=from_token"] =
        { status: 200, body: { name: "John" } };
    assert.deepEqual((await call("social.profile", { id: "john.doe x" })).value, { name: "John" });
    assert.equal((await call("social.profile", { id: "../me" })).ok, false);

    // Missing page services answer null so Core reports the feature unavailable.
    for (const name of ["SocialConnectAPI", "ConnectDevicesAPI", "ConnectTransferAPI"]) {
        for (const key of services.keys()) if (key.description === name) services.delete(key);
    }
    assert.deepEqual((await call("jam.status")).value, { supported: false, enabled: null });
    assert.equal((await call("connect.devices")).value, null);
    assert.equal((await call("connect.transfer", { id: "speaker01", play: false })).value, null);
    assert.equal((await call("jam.invite", { token: "joinTok_1" })).value, null);
    console.log("Round4Bridge: ok");
})().catch(error => { console.error(error); process.exit(1); });
