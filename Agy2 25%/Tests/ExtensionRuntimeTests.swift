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
        let seenURLs = LockedBox<[String]>([])
        host.httpHandler = { _, req in
            seenURLs.mutate { $0.append(req.url) }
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
        // Asserted here (test thread), not inside the handler, which runs on the runtime queue.
        XCTAssertEqual(seenURLs.value, ["https://api.example.com/lyrics?t=Starlight"])
    }

    // MARK: Sandbox + budgets (deterministic: no test depends on how fast the machine is)

    private func guardManifest(extra: [ExtensionActionRequest] = []) -> ExtensionManifest {
        ExtensionManifest(
            id: "io.github.astral.guard",
            name: "Guard Test",
            version: "1.0.0",
            author: "Astral",
            actions: [
                ExtensionActionRequest(name: "lyrics.provide", why: "Test"),
                ExtensionActionRequest(name: "network", why: "Test", hosts: ["allowed.example.com"]),
            ] + extra
        )
    }

    private func track(_ id: String) -> ExtensionTrackInfo {
        ExtensionTrackInfo(id: id, uri: "u", title: "T", artist: "A")
    }

    func testSandboxBlocksEvalAndDisallowedHost() throws {
        let host = DefaultExtensionHost()
        host.httpHandler = { _, _ in ExtensionHTTPResponse(status: 200, body: "{}") }

        // eval() is blocked at load time.
        XCTAssertThrowsError(try ExtensionRuntime(manifest: guardManifest(), sourceCode: "eval('1+1');", host: host))

        let script = """
        myspoti.provide('lyrics', function(track) {
          if (track.id === 'bad-host') { myspoti.http.get('https://blocked.example.com/data'); }
          return null;
        });
        """
        let runtime = try ExtensionRuntime(manifest: guardManifest(), sourceCode: script, host: host)
        defer { runtime.close() }

        do {
            _ = try runtime.callLyricsHook(track: track("bad-host"))
            XCTFail("expected the disallowed host to be rejected")
        } catch ExtensionRuntimeError.scriptException {
            // expected
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }

    /// Deterministic budget trigger #1: a call-count budget (max 1 HTTP call). No clock involved.
    func testHttpCallCountBudgetIsEnforced() throws {
        let host = DefaultExtensionHost()
        host.httpHandler = { _, _ in ExtensionHTTPResponse(status: 200, body: "{}") }
        let script = """
        myspoti.provide('lyrics', function(track) {
          myspoti.http.get('https://allowed.example.com/1');
          myspoti.http.get('https://allowed.example.com/2');
          return null;
        });
        """
        let runtime = try ExtensionRuntime(manifest: guardManifest(), sourceCode: script, host: host)
        defer { runtime.close() }

        let oneCall = ExtensionExecutionBudget(timeoutMs: 60_000, maxHttpCalls: 1)
        do {
            _ = try runtime.callHook(.lyrics, inputJSON: try track("t").toJSONString(), budget: oneCall)
            XCTFail("second HTTP call should exceed the call-count budget")
        } catch ExtensionRuntimeError.scriptException(let message) {
            XCTAssertTrue(message.contains("Exceeded max 1 HTTP calls"), message)
        } catch {
            XCTFail("unexpected error \(error)")
        }

        // Budget is per call: a generous one lets the same hook finish.
        let twoCalls = ExtensionExecutionBudget(timeoutMs: 60_000, maxHttpCalls: 2)
        XCTAssertNoThrow(try runtime.callHook(.lyrics, inputJSON: try track("t").toJSONString(), budget: twoCalls))
    }

    /// Deterministic budget trigger #2: an injected monotonic clock that the (simulated slow) HTTP handler
    /// jumps forward, so the cooperative deadline trips on the next bridge call regardless of CPU load.
    func testCooperativeDeadlineUsesInjectedClock() throws {
        let clock = TestClock()
        let host = DefaultExtensionHost()
        host.httpHandler = { _, _ in
            clock.advance(milliseconds: 60_000) // pretend the network call took a minute
            return ExtensionHTTPResponse(status: 200, body: "{}")
        }
        let script = """
        myspoti.provide('lyrics', function(track) {
          myspoti.http.get('https://allowed.example.com/slow');
          myspoti.log('after slow call');
          return null;
        });
        """
        let runtime = try ExtensionRuntime(
            manifest: guardManifest(),
            sourceCode: script,
            host: host,
            clock: { clock.now() }
        )
        defer { runtime.close() }

        let budget = ExtensionExecutionBudget(timeoutMs: 2_000)
        do {
            _ = try runtime.callHook(.lyrics, inputJSON: try track("t").toJSONString(), budget: budget)
            XCTFail("deadline should have been exceeded")
        } catch ExtensionRuntimeError.scriptException(let message) {
            XCTAssertTrue(message.contains("Execution exceeded 2000 ms budget"), message)
        } catch {
            XCTFail("unexpected error \(error)")
        }

        // The deadline belongs to one call; the next call gets a fresh tracker and succeeds
        // (this one makes no HTTP call, so the clock is not advanced again).
        let plain = """
        myspoti.provide('lyrics', function(track) { return null; });
        """
        let runtime2 = try ExtensionRuntime(manifest: guardManifest(), sourceCode: plain, host: host, clock: { clock.now() })
        defer { runtime2.close() }
        XCTAssertNoThrow(try runtime2.callHook(.lyrics, inputJSON: try track("t").toJSONString(), budget: budget))
    }

    /// A host callback that never returns cannot be interrupted. The caller must still get control back, and
    /// the runtime must then fail fast instead of queueing new work behind the stuck block. The stuck block is
    /// held open by a semaphore (not by timing), so the outcome does not depend on machine speed.
    func testStuckHostCallbackTimesOutAndPoisonsRuntime() throws {
        let gate = DispatchSemaphore(value: 0)
        let host = DefaultExtensionHost()
        host.httpHandler = { _, _ in
            gate.wait()
            return ExtensionHTTPResponse(status: 200, body: "{}")
        }
        let script = """
        myspoti.provide('lyrics', function(track) {
          myspoti.http.get('https://allowed.example.com/hang');
          return null;
        });
        """
        let runtime = try ExtensionRuntime(manifest: guardManifest(), sourceCode: script, host: host)
        defer {
            gate.signal() // release the worker so the test process does not keep a blocked thread
            runtime.close()
        }

        let shortBudget = ExtensionExecutionBudget(timeoutMs: 100)
        XCTAssertThrowsError(try runtime.callHook(.lyrics, inputJSON: try track("t").toJSONString(), budget: shortBudget)) { error in
            guard case ExtensionRuntimeError.budgetExceeded = error else {
                return XCTFail("expected budgetExceeded, got \(error)")
            }
        }
        // Poisoned: immediate budgetExceeded, no waiting behind the stuck block.
        XCTAssertThrowsError(try runtime.callHook(.lyrics, inputJSON: try track("t").toJSONString(), budget: shortBudget)) { error in
            guard case ExtensionRuntimeError.budgetExceeded(let message) = error else {
                return XCTFail("expected budgetExceeded, got \(error)")
            }
            XCTAssertTrue(message.contains("disabled"), message)
        }
    }

    /// A host callback that re-enters the runtime would wait on the runtime's own serial queue forever.
    func testReentrantCallFromHostCallbackIsRejectedInsteadOfDeadlocking() throws {
        let box = LockedBox<ExtensionRuntime?>(nil)
        let reentrantError = LockedBox<Error?>(nil)
        let host = DefaultExtensionHost()
        host.nowPlayingProvider = {
            do {
                _ = try box.value?.callHook(.lyrics, inputJSON: "null")
            } catch {
                reentrantError.mutate { $0 = error }
            }
            return nil
        }
        let script = """
        myspoti.provide('lyrics', function(track) {
          myspoti.player.current();
          return null;
        });
        """
        let manifest = guardManifest(extra: [ExtensionActionRequest(name: "playback.events", why: "Test")])
        let runtime = try ExtensionRuntime(manifest: manifest, sourceCode: script, host: host)
        box.mutate { $0 = runtime }
        defer {
            box.mutate { $0 = nil }
            runtime.close()
        }

        XCTAssertNoThrow(try runtime.callHook(.lyrics, inputJSON: try track("t").toJSONString()))
        let captured = reentrantError.value
        guard let captured, case ExtensionRuntimeError.hostError = captured else {
            return XCTFail("expected hostError from the re-entrant call, got \(String(describing: captured))")
        }
    }
}

// MARK: - Test helpers

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ initial: Value) { stored = initial }

    var value: Value {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func mutate(_ body: (inout Value) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        body(&stored)
    }
}

/// Manually driven monotonic clock for the runtime's cooperative deadline.
private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var nanos: UInt64 = 1_000_000_000

    func now() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return nanos
    }

    func advance(milliseconds: UInt64) {
        lock.lock()
        nanos += milliseconds * 1_000_000
        lock.unlock()
    }
}