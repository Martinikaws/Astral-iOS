// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)

import XCTest
@testable import AstralStorage

final class OfflineCryptoTests: XCTestCase {
    func testInMemorySecretStoreAndSealedSecretBoxRoundTrip() throws {
        let store = InMemorySecretStore()
        XCTAssertNil(try store.loadString(account: "session_secret"))

        try store.saveString("top-secret-token", account: "session_secret")
        XCTAssertEqual(try store.loadString(account: "session_secret"), "top-secret-token")

        try store.delete(account: "session_secret")
        XCTAssertNil(try store.loadString(account: "session_secret"))

        let key = SealedSecretBox.generateKeyData()
        let plaintext = Data("Astral Keychain wrapped secret".utf8)
        let aad = Data("offline_crypto".utf8)
        let sealed = try SealedSecretBox.seal(plaintext, keyData: key, authenticating: aad)
        XCTAssertNotEqual(sealed, plaintext)

        let opened = try SealedSecretBox.open(sealed, keyData: key, authenticating: aad)
        XCTAssertEqual(opened, plaintext)

        XCTAssertThrowsError(try SealedSecretBox.open(sealed, keyData: key, authenticating: Data("wrong".utf8)))
    }

    func testBigEndianCounterWrapAround() throws {
        let iv = Data([
            0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
            0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFE,
        ])
        let plusOne = try OfflineCrypto.addBlockCounter(iv: iv, blocks: 1)
        XCTAssertEqual(plusOne, Data(repeating: 0xFF, count: 16))

        let wrapped = try OfflineCrypto.addBlockCounter(iv: iv, blocks: 2)
        XCTAssertEqual(wrapped, Data(repeating: 0x00, count: 16))
    }

    func testOfflineCryptoFileRoundTripAndRandomAccessSeek() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("astral-offline-crypto-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let secrets = InMemorySecretStore()
        let crypto = OfflineCrypto(secretStore: secrets)

        // Generate 70 KiB deterministic payload spanning thousands of AES blocks.
        var payload = Data(count: 70_000)
        for i in 0..<payload.count {
            payload[i] = UInt8((i * 31 + 17) & 0xFF)
        }

        let audioURL = tempDir.appendingPathComponent("track.flac")
        try payload.write(to: audioURL)
        XCTAssertFalse(OfflineCrypto.isEncrypted(fileURL: audioURL))

        try crypto.encryptInPlace(fileURL: audioURL)
        XCTAssertTrue(OfflineCrypto.isEncrypted(fileURL: audioURL))

        // Second encryptInPlace must be a no-op (not double-encrypted).
        let encryptedSnapshot = try Data(contentsOf: audioURL)
        try crypto.encryptInPlace(fileURL: audioURL)
        XCTAssertEqual(try Data(contentsOf: audioURL), encryptedSnapshot)

        // Full streaming decryption matches original.
        let decryptedURL = tempDir.appendingPathComponent("track.decrypted.flac")
        try crypto.decrypt(encryptedURL: audioURL, outputURL: decryptedURL, chunkSize: 8192)
        XCTAssertEqual(try Data(contentsOf: decryptedURL), payload)

        // Random-access seeks at non-16-byte-aligned offsets match exact slices of original.
        let reader = try crypto.openReader(fileURL: audioURL)
        defer { reader.close() }
        XCTAssertEqual(reader.plaintextLength, UInt64(payload.count))

        for (offset, len) in [(0, 13), (1, 31), (15, 33), (4099, 512), (69_990, 50)] {
            let slice = try reader.read(atOffset: UInt64(offset), length: len)
            let expectedEnd = min(payload.count, offset + len)
            XCTAssertEqual(slice, payload.subdata(in: offset..<expectedEnd))
        }
    }

    func testConcurrentFirstKeyCreationConvergesAndDecryptRequiresExistingKey() throws {
        let sharedSecrets = InMemorySecretStore()
        let lock = NSLock()
        var keys: [Data] = []
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            let instance = OfflineCrypto(secretStore: sharedSecrets)
            if let key = try? instance.loadOrCreateFileKey() {
                lock.lock()
                keys.append(key)
                lock.unlock()
            }
        }
        XCTAssertEqual(keys.count, 8)
        let first = try XCTUnwrap(keys.first)
        for key in keys {
            XCTAssertEqual(key, first)
        }

        // Decrypting with no key present must throw `.missingFileKey` rather than generating a new key.
        let emptySecrets = InMemorySecretStore()
        let freshCrypto = OfflineCrypto(secretStore: emptySecrets)
        var fakeEncrypted = OfflineCrypto.magic
        fakeEncrypted.append(Data(repeating: 0x01, count: OfflineCrypto.ivBytes + 16))
        XCTAssertThrowsError(try freshCrypto.decryptData(fakeEncrypted)) { error in
            XCTAssertEqual(error as? OfflineCryptoError, .missingFileKey)
        }
        XCTAssertNil(try emptySecrets.loadData(account: OfflineCrypto.defaultKeyAccount))
    }
}
