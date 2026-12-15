// SPDX-License-Identifier: GPL-3.0-only
// Offline WebKit bridge checks. Pass the optional reference gql-ops.json as the first argument.
const fs = require('node:fs'), vm = require('node:vm'), assert = require('node:assert/strict');
const path = require("node:path");
const core = path.resolve(__dirname, "../../Core");
const script = fs.readFileSync(path.join(core, "SpotifyWebSession.swift"), "utf8").match(/bridge = """([\s\S]*?)"""/)[1];
const uri = "spotify:playlist:" + "1".repeat(22), track = "spotify:track:" + "2".repeat(22);
let owner = true, canAdd = false, saved = true, level = "VIEWER", published = true, metadata = {}, mutations = [], response;

const root = {
    getContents: async () => ({ items: [{ type: 'folder', items: saved ? [{ uri, name: "X", isOwnedBySelf: owner, canAdd }] : [] }] }),
    createPlaylist: async () => ({ uri }), add: async () => { saved = true; }, remove: async () => { saved = false; },
    getPublishedState: async () => published, setPublishedState: async (_, v) => { published = v; }
};
const playlist = { updateDetails: async (_, v) => { Object.assign(metadata, v); }, getMetadata: async () => metadata, uploadImage: async () => "fixture" };
const permissions = { getBasePermission: async () => level, setBasePermission: async (_, v) => { level = v; } };

const services = new Map(Object.entries({ RootlistAPI: root, PlaylistAPI: playlist, PlaylistPermissionsAPI: permissions,
    UserAPI: { getUser: () => ({ username: "fixture" }) }, LibraryAPI: { contains: () => [saved], add: () => { saved = true; }, remove: () => { saved = false; } },
    TokenProvider: { getToken: () => ({ accessToken: "fixture" }) } }).map(([k, v]) => [Symbol(k), v]));

const platform = {
    getRegistry: () => ({ _map: services, resolve: k => services.get(k) }),
    getGraphQLLoader: () => (op, vars) => {
        if (op.operation === 'mutation') mutations.push(vars);
        return { data: { success: true } };
    }
};
const host = { querySelectorAll: () => [], __reactContainer$mock: { memoizedProps: { value: platform } } };
const window = { __mspHostPost: m => { response = JSON.parse(m); } };

vm.runInNewContext(script, { window, document: { getElementById: () => host, addEventListener: () => { } }, atob, Blob, setTimeout,
    fetch: async (url, options) => { assert.equal(options.redirect, "error"); assert.match(url, /^https:\/\/spclient\.wg\.spotify\.com\//); return { ok: true, json: async () => ({ mediaItems: [{ uri }] }) }; } });

async function call(method, args = {}) {
    response = null;
    await window.MyspotiPage.call(1, method, args);
    assert.equal(response?.id, 1);
    return response;
}

(async () => {
    assert.equal((await call("accountID")).value, "fixture");
    assert.equal((await call("radio", { seed: track })).value, uri);
    assert.equal((await call("radio", { seed: "http://example.invalid" })).ok, false);
    assert.equal((await call("playlist.create", { name: "x", visible: false, description: "D" })).value, uri);
    assert.equal(level, "BLOCKED");
    assert.equal(published, false);
    assert.equal(metadata.description, "D");
    assert.equal((await call("playlist.details", { uri, name: "renamed" })).value, true);
    assert.equal(metadata.name, "renamed");
    assert.equal((await call("playlist.cover", { uri, jpeg: "/9j/" })).value, true);
    assert.equal(metadata.imageUploadToken, "fixture");
    assert.equal((await call("playlist.cover", { uri, jpeg: "" })).value, true);
    assert.equal(metadata.imageUploadToken, null);
    assert.equal((await call("playlist.privacy", { uri, visible: true })).value, true);
    assert.equal(level, "VIEWER");
    assert.equal((await call("playlist.lists")).value[0].owner, true);
    assert.equal((await call("playlist.access", { uri })).value.visible, true);

    const args = { name: "addToPlaylist", hash: "a".repeat(64), variables: { playlistUri: uri, playlistItemUris: [track, track] } };
    assert.equal((await call("playlist.items", args)).ok, true);
    assert.equal(mutations.length, 1);
    assert.equal(mutations[0].playlistItemUris.length, 2);

    owner = false;
    assert.equal((await call("playlist.access", { uri })).value.visible, null);
    assert.equal((await call("playlist.items", args)).status, 403);
    canAdd = true;
    assert.equal((await call("playlist.items", args)).ok, true);
    assert.equal((await call("playlist.items", { ...args, name: "removeFromPlaylist" })).status, 403);
    assert.equal((await call("playlist.details", { uri, name: "not allowed" })).status, 403);
    assert.equal((await call("playlist.items", { ...args, name: "unknown" })).ok, false);
    assert.equal((await call("membership", { uri, saved: false })).value, true);
    assert.equal((await call("membership", { uri })).value, false);
    assert.equal((await call("membership", { uri, saved: true })).value, true);
    assert.equal((await call("membership", { uri })).value, true);
    assert.equal((await call("membership", { uri: uri.replace("playlist", "artist"), saved: false })).value, true);
    assert.equal((await call("membership", { uri: uri.replace("playlist", "album") })).value, false);
    assert.equal((await call("membership", { uri: track, saved: true })).ok, false);

    const catalog = fs.readFileSync(path.join(core, "Discovery.swift"), "utf8");
    const ref = process.argv[2] ? JSON.parse(fs.readFileSync(process.argv[2], "utf8")).operations : null;
    for (const [, name, hash] of catalog.matchAll(/case \.(\w+): return "([a-f0-9]+)"/g)) {
        if (ref) {
            assert.equal(ref[name].hash, hash, name);
            assert.equal(ref[name].kind, 'query');
        }
        assert.equal((await call('catalog', { name, hash, variables: {} })).ok, true, name);
    }
    if (ref)
        for (const name of ["addToPlaylist", "removeFromPlaylist", "moveItemsInPlaylist"]) {
            assert.equal(ref[name].kind, "mutation");
            assert.ok(fs.readFileSync(path.join(core, "LibraryEdits.swift"), "utf8").includes(ref[name].hash));
        }
    if (ref)
        console.log("Spotify registry checks passed.");
    console.log("Offline checks passed: allowlists, account, radio, membership, create, cover, privacy, ownership, collaborators and duplicate additions.");
})().catch(err => { console.error(err); process.exitCode = 1; });
