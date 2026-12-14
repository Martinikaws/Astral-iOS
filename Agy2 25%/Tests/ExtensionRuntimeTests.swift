// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)

import XCTest
@testable import AstralExtensions

final class ExtensionRuntimeTests: XCTestCase {
    func testManifestValidationAndHostMatching() {
        let valid = ExtensionManifest(
            id: "io.github.astral.lyrics",
            name: "Demo Lyrics",
            version: "1.0.0",
            author: "Astral",
            actions: [
                ExtensionActionRequest(name: "lyrics.provide", why: "Fetch lyrics"),
                ExtensionActionRequest(name: "network", why: "Call API", hosts: ["api.example.com", "*.cdn.example.com"]),
                ExtensionActionRequest(name: "storage", why: "Cache responses"),
            ]
        )
        XCTAssertTrue(valid.problems().isEmpty)
        XCTAssertFalse(valid.isCritical)
        XCTAssertTrue(valid.allowsNetworkHost("api.example.com"))
        XCTAssertTrue(valid.allowsNetworkHost("eu.cdn.example.com"))
        XCTAssertFalse(valid.allowsNetworkHost("evil.com"))
        XCTAssertFalse(valid.allowsNetworkHost("127.0.0.1"))
        XCTAssertFalse(valid.allowsNetworkHost("192.168.1.5"))

        let invalid = ExtensionManifest(id: "BadId", name: "", version: "", versionCode: 0, author: "", main: "../escape.js")
        XCTAssertGreaterThanOrEqual(invalid.problems().count, 5)
    }

    func testJavaScriptCoreLyricsHookStorageHttpAndSandbox() throws {
        let manifest = ExtensionManifest(
            id: "io.github.astral.test",
            name: "Test Ext",
            version: "1.0.0",
            author: "Astral",
            actions: [
                ExtensionActionRequest(name: "lyrics.provide", why: "Provide lyrics"),
                ExtensionActionRequest(name: "network", why: "Fetch", hosts: ["api.example.com"]),
                ExtensionActionRequest(name: "storage", why: "Cache"),
            ]
        )
        let host = DefaultExtensionHost(locale: "en-US")
        host.httpHandler = { _, req in
            XCTAssertEqual(req.url, "https://api.example.com/lyrics?t=Starlight")
            return ExtensionHTTPResponse(status: 200, body: #"{"line":"Shine bright"}"#)
        }

        let script = """
        myspoti.provide('lyrics', function(track) {
          var resp = myspoti.http.get('https://api.example.com/lyrics?' + myspoti.query({ t: track.title }));
          var data = resp.json();
          myspoti.storage.set('last_title', track.title);
          var hash = myspoti.util.sha256(track.title);
          myspoti.log('fetched', hash.slice(0, 8));
          return {
            provider: 'Test Ext',
            synced: true,
            lines: [{ time: 1000, end: 2500, text: data.line }]
          };
        });
        """

        let runtime = try ExtensionRuntime(manifest: manifest, sourceCode: script, host: host)
        defer { runtime.close() }

        let track = ExtensionTrackInfo(id: "t1", uri: "spotify:track:t1", title: "Starlight", artist: "Astral")
        let lyrics = try runtime.callLyricsHook(track: track)
        XCTAssertNotNil(lyrics)
        XCTAssertEqual(lyrics?.provider, "Test Ext")
        XCTAssertEqual(lyrics?.lines.first?.text, "Shine bright")
        XCTAssertEqual(host.storage(extensionId: manifest.id).get(key: "last_title"), "\"Starlight\"")
    }

    func testSandboxBlocksEvalDisallowedHostAndOverBudgetHttp() throws {
        let manifest = ExtensionManifest(
            id: "io.github.astral.guard",
            name: "Guard Test",
            version: "1.0.0",
            author: "Astral",
            actions: [
                ExtensionActionRequest(name: "lyrics.provide", why: "Test"),
                ExtensionActionRequest(name: "network", why: "Test", hosts: ["allowed.example.com"]),
            ]
        )
        let host = DefaultExtensionHost()
        host.httpHandler = { _, _ in ExtensionHTTPResponse(status: 200, body: "{}") }

        // eval() is blocked at load time.
        XCTAssertThrowsError(try ExtensionRuntime(manifest: manifest, sourceCode: "eval('1+1');", host: host))

        // Disallowed host & HTTP budget cap both throw scriptException.
        let script = """
        myspoti.provide('lyrics', function(track) {
          if (track.id === 'bad-host') {
            myspoti.http.get('https://blocked.example.com/data');
          }
          if (track.id === 'too-many') {
            myspoti.http.get('https://allowed.example.com/1');
            myspoti.http.get('https://allowed.example.com/2');
          }
          return null;
        });
        """
        let runtime = try ExtensionRuntime(manifest: manifest, sourceCode: script, host: host)
        defer { runtime.close() }

        let badTrack = ExtensionTrackInfo(id: "bad-host", uri: "u", title: "T", artist: "A")
        XCTAssertThrowsError(try runtime.callLyricsHook(track: badTrack))

        let quotaTrack = ExtensionTrackInfo(id: "too-many", uri: "u", title: "T", artist: "A")
        let tinyBudget = ExtensionExecutionBudget(timeoutMs: 2_000, maxHttpCalls: 1)
        XCTAssertThrowsError(try runtime.callHook(.lyrics, inputJSON: try quotaTrack.toJSONString(), budget: tinyBudget))
    }
}
