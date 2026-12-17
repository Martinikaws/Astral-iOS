// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)

import XCTest
@testable import AstralPass
@testable import AstralStorage

final class PassTransferTests: XCTestCase {
    func testPassInviteRoundTripAndLegacyScheme() throws {
        let kp = PassCrypto.generateKeyPair()
        let token = try PassCrypto.randomBytes(16)
        let invite = PassInvite(
            host: "192.168.1.42",
            port: 41234,
            key: kp.publicKeyDER,
            token: token,
            name: "Living Room iPad"
        )

        let text = invite.toText()
        XCTAssertTrue(text.hasPrefix("orpheon://pass?v=1&a=192.168.1.42:41234&"))
        XCTAssertEqual(PassInvite.parse(text), invite)

        // Case-insensitive scheme/host + optional slash + fragment
        let upper = text.replacingOccurrences(of: "orpheon://pass?", with: "ORPHEON://PASS/?") + "#frag"
        XCTAssertEqual(PassInvite.parse(upper), invite)

        // Legacy desktop format (`orpheon-pass:1?a=...`)
        let legacy = "orpheon-pass:1?a=10.0.0.5:9000&k=\(PassBase64URL.encode(kp.publicKeyDER))&t=\(PassBase64URL.encode(token))&n=Desktop"
        let parsedLegacy = PassInvite.parse(legacy)
        XCTAssertEqual(parsedLegacy?.host, "10.0.0.5")
        XCTAssertEqual(parsedLegacy?.port, 9000)
        XCTAssertEqual(parsedLegacy?.name, "Desktop")
    }

    func testPassInviteRejectsUnsafeHostsVersionsKeysAndTokens() throws {
        let kp = PassCrypto.generateKeyPair()
        let token = try PassCrypto.randomBytes(16)
        let k = PassBase64URL.encode(kp.publicKeyDER)
        let t = PassBase64URL.encode(token)

        // Public IP and loopback rejected on QR parse
        XCTAssertNil(PassInvite.parse("orpheon://pass?v=1&a=8.8.8.8:41234&k=\(k)&t=\(t)&n=Public"))
        XCTAssertNil(PassInvite.parse("orpheon://pass?v=1&a=127.0.0.1:41234&k=\(k)&t=\(t)&n=Loop"))
        XCTAssertNil(PassInvite.parse("orpheon://pass?v=1&a=172.32.0.1:41234&k=\(k)&t=\(t)&n=OutOfRange"))

        // Private ranges accepted
        XCTAssertTrue(PassInvite.isPrivateIPv4("10.1.2.3"))
        XCTAssertTrue(PassInvite.isPrivateIPv4("172.16.0.1"))
        XCTAssertTrue(PassInvite.isPrivateIPv4("172.31.255.254"))
        XCTAssertTrue(PassInvite.isPrivateIPv4("192.168.0.10"))
        XCTAssertTrue(PassInvite.isPrivateIPv4("169.254.1.2"))

        // Spoofed host / path / future version / invalid port / bad key / bad token length
        XCTAssertNil(PassInvite.parse("orpheon://pass.evil?v=1&a=192.168.1.2:41234&k=\(k)&t=\(t)"))
        XCTAssertNil(PassInvite.parse("orpheon://pass/extra?v=1&a=192.168.1.2:41234&k=\(k)&t=\(t)"))
        XCTAssertNil(PassInvite.parse("orpheon://pass?v=2&a=192.168.1.2:41234&k=\(k)&t=\(t)"))
        XCTAssertNil(PassInvite.parse("orpheon://pass?v=1&a=192.168.1.2:0&k=\(k)&t=\(t)"))
        XCTAssertNil(PassInvite.parse("orpheon://pass?v=1&a=192.168.1.2:70000&k=\(k)&t=\(t)"))
        XCTAssertNil(PassInvite.parse("orpheon://pass?v=1&a=192.168.1.2:41234&k=AAAA&t=\(t)"))
        XCTAssertNil(PassInvite.parse("orpheon://pass?v=1&a=192.168.1.2:41234&k=\(k)&t=\(PassBase64URL.encode(Data([1, 2, 3])))"))
    }

    func testPassInviteSanitizesControlAndBidiCharacters() {
        let dirty = "  \u{202E}Evil\u{0007}Phone\n" + String(repeating: "x", count: 60)
        let clean = PassInvite.sanitizeName(dirty)
        XCTAssertEqual(clean.count, PassInvite.maxNameLength)
        XCTAssertTrue(clean.hasPrefix("EvilPhone"))
        XCTAssertFalse(clean.contains("\u{202E}"))
        XCTAssertFalse(clean.contains("\u{0007}"))
    }

    func testWireFramingEnvelopeAndHTTPParsing() throws {
        let kp = PassCrypto.generateKeyPair()
        let token = try PassCrypto.randomBytes(16)
        let payload = PassPayload(from: "iPhone", cookies: [PassCookie(name: "sp_dc", value: "tok")])
        let sealed = try PassCrypto.seal(payload: payload, receiverPublicKeyDER: kp.publicKeyDER, token: token)

        let body = PassWireFraming.encodeEnvelope(sealed)
        let decoded = try PassWireFraming.decodeEnvelope(body)
        XCTAssertEqual(decoded, sealed)

        let request = PassWireFraming.buildHTTPPostRequest(host: "192.168.1.20", port: 41234, body: body)
        // Incremental: partial header and partial body both report .incomplete
        XCTAssertEqual(PassWireFraming.parseHTTPRequest(Data(request.prefix(12))), .incomplete)
        XCTAssertEqual(PassWireFraming.parseHTTPRequest(Data(request.dropLast(5))), .incomplete)
        XCTAssertEqual(PassWireFraming.parseHTTPRequest(request), .ready(body: body))

        // Wrong path -> 404
        let badPath = Data("GET /other HTTP/1.1\r\nContent-Length: 4\r\n\r\ntest".utf8)
        XCTAssertEqual(PassWireFraming.parseHTTPRequest(badPath), .rejected(statusCode: 404, message: "not here"))

        // Body over limit -> 413
        let tooBig = Data("POST /pass HTTP/1.1\r\nContent-Length: 999\r\n\r\n".utf8)
        XCTAssertEqual(
            PassWireFraming.parseHTTPRequest(tooBig, maxBodyBytes: 100),
            .rejected(statusCode: 413, message: "too large")
        )

        // Response status parsing
        let okResp = PassWireFraming.buildHTTPResponse(statusCode: 200, message: "ok")
        XCTAssertEqual(PassWireFraming.parseHTTPResponseStatusCode(okResp), 200)
        let errResp = PassWireFraming.buildHTTPResponse(statusCode: 403, message: "refused")
        XCTAssertEqual(PassWireFraming.parseHTTPResponseStatusCode(errResp), 403)
    }

    @MainActor
    func testCoordinatorCollectAndApplyRoundTrip() async throws {
        let sourcePrefs = InMemoryPreferenceStore()
        sourcePrefs.setBool(true, forKey: "autoplay_similar", in: .settingsPrefs)
        sourcePrefs.setBool(true, forKey: "SetupDone", in: .myspotiPrefs) // device-local, must not transfer

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("PassCoordTests-\(UUID().uuidString)", isDirectory: true)
        let srcExt = tempRoot.appendingPathComponent("srcExt", isDirectory: true)
        let dstExt = tempRoot.appendingPathComponent("dstExt", isDirectory: true)
        try FileManager.default.createDirectory(at: srcExt, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        try Data("{\"id\":\"demo\"}".utf8).write(to: srcExt.appendingPathComponent("registry.json"))

        let exported = PassTransferCoordinator.collectPayload(
            deviceName: "Test iPhone",
            preferenceStore: sourcePrefs,
            extensionsDirectory: srcExt,
            cookies: [PassCookie(name: "sp_dc", value: "session_val")]
        )

        let targetPrefs = InMemoryPreferenceStore()
        var appliedCookies: [PassCookie] = []
        let ok = await PassTransferCoordinator.applyPayload(
            exported,
            preferenceStore: targetPrefs,
            extensionsDirectory: dstExt,
            applyCookies: { cookies in
                appliedCookies = cookies
            }
        )

        XCTAssertTrue(ok)
        XCTAssertTrue(targetPrefs.bool(forKey: "autoplay_similar", in: .settingsPrefs, default: false))
        XCTAssertFalse(targetPrefs.bool(forKey: "SetupDone", in: .myspotiPrefs, default: false))
        XCTAssertEqual(appliedCookies, [PassCookie(name: "sp_dc", value: "session_val")])
        XCTAssertTrue(FileManager.default.fileExists(atPath: dstExt.appendingPathComponent("registry.json").path))
    }

    #if canImport(Network)
    func testLoopbackServerAndClientTransferAndWrongTokenRefusal() async throws {
        let receivedBox = ReceivedPayloadBox()
        let server = try PassTransferServer(
            deviceName: "Receiver",
            host: "127.0.0.1",
            lifetimeSeconds: 15.0,
            onPayload: { payload in
                receivedBox.store(payload)
                return true
            }
        )
        defer { server.stop() }

        let invite = try await server.start()
        let sent = PassPayload(
            from: "Sender iPhone",
            prefs: ["settings_prefs": ["autoplay_similar": .bool(true)]],
            cookies: [PassCookie(name: "sp_dc", value: "abc123")]
        )

        // Wrong token must be refused with 403 and leave server running for the real sender
        let wrongTokenInvite = PassInvite(
            host: invite.host,
            port: invite.port,
            key: invite.key,
            token: try PassCrypto.randomBytes(16),
            name: invite.name
        )
        do {
            try await PassTransferClient.send(invite: wrongTokenInvite, payload: sent)
            XCTFail("Expected wrong token to be refused")
        } catch let error as PassTransferError {
            XCTAssertEqual(error, .refusedByReceiver)
        }

        // Valid invite succeeds and delivers decrypted payload
        try await PassTransferClient.send(invite: invite, payload: sent)
        XCTAssertEqual(receivedBox.load(), sent)
    }
    #endif
}

private final class ReceivedPayloadBox: @unchecked Sendable {
    private let lock = NSLock()
    private var payload: PassPayload?

    func store(_ value: PassPayload) {
        lock.lock()
        payload = value
        lock.unlock()
    }

    func load() -> PassPayload? {
        lock.lock()
        defer { lock.unlock() }
        return payload
    }
}
