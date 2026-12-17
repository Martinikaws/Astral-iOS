// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)

import XCTest
@testable import AstralPass
@testable import AstralStorage

final class PassCryptoTests: XCTestCase {
    func testPassCryptoSealAndOpenPayload() throws {
        let receiver = PassCrypto.generateKeyPair()
        let token = try PassCrypto.randomBytes(PassCrypto.defaultTokenBytes)
        let payload = PassPayload(
            from: "iPhone 15",
            prefs: [
                "settings_prefs": ["look": .string("STARRY_NIGHT")],
            ],
            cookies: [PassCookie(name: "sp_dc", value: "session-cookie")]
        )

        let sealed = try PassCrypto.seal(
            payload: payload,
            receiverPublicKeyDER: receiver.publicKeyDER,
            token: token
        )
        // P-256 uncompressed X.509 SPKI DER is 91 bytes; GCM nonce is 12 bytes.
        XCTAssertEqual(sealed.senderKey.count, 91)
        XCTAssertEqual(sealed.nonce.count, 12)
        XCTAssertGreaterThan(sealed.box.count, PassCrypto.gcmTagBytes)

        let opened = try PassCrypto.openPayload(keyPair: receiver, token: token, sealed: sealed)
        XCTAssertEqual(opened, payload)
    }

    func testPassCryptoRejectsWrongTokenWrongKeyAndTamperedCiphertext() throws {
        let receiver = PassCrypto.generateKeyPair()
        let wrongReceiver = PassCrypto.generateKeyPair()
        let token = try PassCrypto.randomBytes(16)
        let wrongToken = try PassCrypto.randomBytes(16)
        let plaintext = Data("hello astral pass".utf8)

        let sealed = try PassCrypto.seal(
            receiverPublicKeyDER: receiver.publicKeyDER,
            token: token,
            plaintext: plaintext
        )

        XCTAssertThrowsError(try PassCrypto.open(keyPair: receiver, token: wrongToken, sealed: sealed))
        XCTAssertThrowsError(try PassCrypto.open(keyPair: wrongReceiver, token: token, sealed: sealed))

        var tamperedBox = sealed.box
        tamperedBox[0] ^= 0xFF
        let tampered = PassSealedEnvelope(senderKey: sealed.senderKey, nonce: sealed.nonce, box: tamperedBox)
        XCTAssertThrowsError(try PassCrypto.open(keyPair: receiver, token: token, sealed: tampered))
    }
}
