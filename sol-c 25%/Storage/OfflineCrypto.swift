// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: base/app/.../data/offline/OfflineCrypto.kt.
// Uses CommonCrypto AES-256-CTR (kCCModeCTR + kCCModeOptionCTR_BE) for exact binary & seek parity
// with Android's "MSE1" + 16-byte IV layout, and Apple Keychain (`SecretStore`) for device-bound keys.

import CommonCrypto
import Foundation

/// Errors thrown by `OfflineCrypto` and `OfflineEncryptedFileReader`.
public enum OfflineCryptoError: Error, Equatable, Sendable {
    case invalidKeyLength(Int)
    case invalidIVLength(Int)
    case missingFileKey
    case notEncryptedFile
    case seekOutOfBounds(offset: UInt64, plaintextLength: UInt64)
    case commonCryptoStatus(CCCryptorStatus)
    case ioFailure(String)
}

/// Encrypts and decrypts downloaded offline audio files using AES-256-CTR with a device-bound key
/// stored in the iOS Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`).
///
/// Binary layout (identical to Android `OfflineCrypto`):
/// - Bytes `0..<4`: ASCII magic `"MSE1"`
/// - Bytes `4..<20`: 16-byte random big-endian CTR initial counter (IV)
/// - Bytes `20...`: AES-256-CTR encrypted audio payload (seekable to any byte offset)
public final class OfflineCrypto: @unchecked Sendable {
    public static let magic = Data("MSE1".utf8)
    public static let ivBytes = 16
    public static let headerBytes = 4 + ivBytes
    public static let keyBytes = 32
    public static let defaultKeyAccount = "myspoti_offline_file_key"
    public static let defaultChunkSize = 256 * 1024

    private let secretStore: any SecretStore
    private let keyAccount: String
    private let lock = NSLock()
    private var cachedKey: Data?

    public init(
        secretStore: any SecretStore = KeychainSecretStore(),
        keyAccount: String = OfflineCrypto.defaultKeyAccount
    ) {
        self.secretStore = secretStore
        self.keyAccount = keyAccount
    }

    /// Loads the 32-byte AES-256 file key from `secretStore`, generating and atomically storing
    /// a new random key on first use. Serialized under `lock` and uses create-if-absent so
    /// concurrent first callers across instances always converge on the exact same winning key.
    public func loadOrCreateFileKey() throws -> Data {
        lock.lock()
        defer { lock.unlock() }

        if let cachedKey {
            return cachedKey
        }

        if let existing = try secretStore.loadData(account: keyAccount),
           existing.count == Self.keyBytes {
            cachedKey = existing
            return existing
        }

        let fresh = try SecureRandom.bytes(count: Self.keyBytes)
        let created = try secretStore.saveDataIfAbsent(fresh, account: keyAccount)
        if created {
            cachedKey = fresh
            return fresh
        }

        if let winner = try secretStore.loadData(account: keyAccount),
           winner.count == Self.keyBytes {
            cachedKey = winner
            return winner
        }

        // Existing entry had invalid length; replace it atomically under lock.
        try secretStore.saveData(fresh, account: keyAccount)
        cachedKey = fresh
        return fresh
    }

    /// Loads an existing 32-byte AES-256 file key without creating a new one (for decryption).
    public func loadExistingFileKey() throws -> Data {
        lock.lock()
        defer { lock.unlock() }

        if let cachedKey {
            return cachedKey
        }

        guard let existing = try secretStore.loadData(account: keyAccount) else {
            throw OfflineCryptoError.missingFileKey
        }
        guard existing.count == Self.keyBytes else {
            throw OfflineCryptoError.invalidKeyLength(existing.count)
        }
        cachedKey = existing
        return existing
    }

    /// Clears the in-memory cached key (the Keychain entry remains intact).
    public func clearCachedKey() {
        lock.lock()
        cachedKey = nil
        lock.unlock()
    }

    /// Returns `true` if `fileURL` starts with the 4-byte `"MSE1"` magic and is at least `headerBytes` long.
    public static func isEncrypted(fileURL: URL) -> Bool {
        guard let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize,
              size >= headerBytes else {
            return false
        }
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            return false
        }
        defer { try? handle.close() }
        guard let prefix = try? handle.read(upToCount: magic.count) else {
            return false
        }
        return prefix == magic
    }

    /// Encrypts `plaintext` in memory and returns `"MSE1" + iv + ciphertext`.
    public func encryptData(_ plaintext: Data, iv: Data? = nil) throws -> Data {
        let key = try loadOrCreateFileKey()
        let actualIV: Data
        if let iv {
            guard iv.count == Self.ivBytes else {
                throw OfflineCryptoError.invalidIVLength(iv.count)
            }
            actualIV = iv
        } else {
            actualIV = try SecureRandom.bytes(count: Self.ivBytes)
        }

        let ciphertext = try Self.aesCTRTransform(
            input: plaintext,
            key: key,
            iv: actualIV,
            byteOffset: 0
        )
        var output = Data(capacity: Self.headerBytes + ciphertext.count)
        output.append(Self.magic)
        output.append(actualIV)
        output.append(ciphertext)
        return output
    }

    /// Decrypts a `"MSE1"`-framed blob in memory.
    public func decryptData(_ encrypted: Data) throws -> Data {
        guard encrypted.count >= Self.headerBytes,
              encrypted.prefix(Self.magic.count) == Self.magic else {
            throw OfflineCryptoError.notEncryptedFile
        }
        let key = try loadExistingFileKey()
        let ivStart = encrypted.index(encrypted.startIndex, offsetBy: Self.magic.count)
        let bodyStart = encrypted.index(encrypted.startIndex, offsetBy: Self.headerBytes)
        let iv = Data(encrypted[ivStart..<bodyStart])
        let ciphertext = Data(encrypted[bodyStart...])
        return try Self.aesCTRTransform(input: ciphertext, key: key, iv: iv, byteOffset: 0)
    }

    /// Streams encryption from `plainURL` to `outputURL` in 256 KiB chunks.
    public func encrypt(
        plainURL: URL,
        outputURL: URL,
        chunkSize: Int = OfflineCrypto.defaultChunkSize
    ) throws {
        let key = try loadOrCreateFileKey()
        let iv = try SecureRandom.bytes(count: Self.ivBytes)
        let cryptor = try Self.makeCTRCryptor(key: key, iv: iv, byteOffset: 0)
        defer { CCCryptorRelease(cryptor) }

        let parent = outputURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: outputURL.path, contents: nil)

        let reader = try FileHandle(forReadingFrom: plainURL)
        defer { try? reader.close() }
        let writer = try FileHandle(forWritingTo: outputURL)
        defer { try? writer.close() }

        try writer.write(contentsOf: Self.magic)
        try writer.write(contentsOf: iv)

        let step = max(4096, chunkSize)
        while true {
            guard let chunk = try reader.read(upToCount: step), !chunk.isEmpty else {
                break
            }
            let transformed = try Self.updateCryptor(cryptor, input: chunk)
            try writer.write(contentsOf: transformed)
        }
    }

    /// Encrypts `fileURL` in place via a sibling `.enc` temporary file; no-op if already encrypted.
    public func encryptInPlace(fileURL: URL) throws {
        if Self.isEncrypted(fileURL: fileURL) { return }
        let tmpURL = fileURL.deletingLastPathComponent()
            .appendingPathComponent(fileURL.lastPathComponent + ".enc")
        defer {
            if FileManager.default.fileExists(atPath: tmpURL.path) {
                try? FileManager.default.removeItem(at: tmpURL)
            }
        }
        try encrypt(plainURL: fileURL, outputURL: tmpURL)
        _ = try FileManager.default.replaceItemAt(fileURL, withItemAt: tmpURL)
    }

    /// Streams decryption from a `"MSE1"`-encrypted `encryptedURL` to `outputURL`.
    public func decrypt(
        encryptedURL: URL,
        outputURL: URL,
        chunkSize: Int = OfflineCrypto.defaultChunkSize
    ) throws {
        let key = try loadExistingFileKey()
        let reader = try FileHandle(forReadingFrom: encryptedURL)
        defer { try? reader.close() }

        guard let header = try reader.read(upToCount: Self.headerBytes),
              header.count == Self.headerBytes,
              header.prefix(Self.magic.count) == Self.magic else {
            throw OfflineCryptoError.notEncryptedFile
        }
        let iv = Data(header.dropFirst(Self.magic.count))
        let cryptor = try Self.makeCTRCryptor(key: key, iv: iv, byteOffset: 0)
        defer { CCCryptorRelease(cryptor) }

        let parent = outputURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: outputURL.path, contents: nil)

        let writer = try FileHandle(forWritingTo: outputURL)
        defer { try? writer.close() }

        let step = max(4096, chunkSize)
        while true {
            guard let chunk = try reader.read(upToCount: step), !chunk.isEmpty else {
                break
            }
            let transformed = try Self.updateCryptor(cryptor, input: chunk)
            try writer.write(contentsOf: transformed)
        }
    }

    /// Opens a seekable random-access reader for an encrypted offline file.
    public func openReader(fileURL: URL) throws -> OfflineEncryptedFileReader {
        let key = try loadExistingFileKey()
        return try OfflineEncryptedFileReader(fileURL: fileURL, key: key)
    }

    // MARK: - Big-Endian 128-bit Counter & CommonCrypto AES-CTR Primitives

    /// Adds `blocks` (`offset / 16`) to a 16-byte big-endian AES-CTR IV modulo 2^128,
    /// matching Android's `BigInteger(1, iv).add(BigInteger.valueOf(offset / 16))`.
    public static func addBlockCounter(iv: Data, blocks: UInt64) throws -> Data {
        guard iv.count == ivBytes else {
            throw OfflineCryptoError.invalidIVLength(iv.count)
        }
        var bytes = [UInt8](iv)
        var carry: UInt64 = blocks
        var idx = bytes.count - 1
        while idx >= 0 && carry > 0 {
            let sum = UInt64(bytes[idx]) + (carry & 0xFF)
            bytes[idx] = UInt8(sum & 0xFF)
            carry = (carry >> 8) + (sum >> 8)
            idx -= 1
        }
        return Data(bytes)
    }

    /// Transforms `input` with AES-256-CTR starting at `byteOffset` in the plaintext stream.
    public static func aesCTRTransform(
        input: Data,
        key: Data,
        iv: Data,
        byteOffset: UInt64
    ) throws -> Data {
        guard !input.isEmpty else { return Data() }
        let cryptor = try makeCTRCryptor(key: key, iv: iv, byteOffset: byteOffset)
        defer { CCCryptorRelease(cryptor) }
        return try updateCryptor(cryptor, input: input)
    }

    fileprivate static func makeCTRCryptor(
        key: Data,
        iv: Data,
        byteOffset: UInt64
    ) throws -> CCCryptorRef {
        guard key.count == keyBytes else {
            throw OfflineCryptoError.invalidKeyLength(key.count)
        }
        guard iv.count == ivBytes else {
            throw OfflineCryptoError.invalidIVLength(iv.count)
        }

        let blockIndex = byteOffset / 16
        let intraBlockSkip = Int(byteOffset % 16)
        let counterIV = try addBlockCounter(iv: iv, blocks: blockIndex)

        var cryptor: CCCryptorRef?
        let status: CCCryptorStatus = counterIV.withUnsafeBytes { ivBuf in
            key.withUnsafeBytes { keyBuf in
                CCCryptorCreateWithMode(
                    CCOperation(kCCEncrypt),
                    CCMode(kCCModeCTR),
                    CCAlgorithm(kCCAlgorithmAES),
                    CCPadding(ccNoPadding),
                    ivBuf.baseAddress,
                    keyBuf.baseAddress,
                    key.count,
                    nil,
                    0,
                    0,
                    CCModeOptions(kCCModeOptionCTR_BE),
                    &cryptor
                )
            }
        }
        guard status == CCCryptorStatus(kCCSuccess), let cryptorRef = cryptor else {
            throw OfflineCryptoError.commonCryptoStatus(status)
        }

        if intraBlockSkip > 0 {
            do {
                _ = try updateCryptor(cryptorRef, input: Data(count: intraBlockSkip))
            } catch {
                CCCryptorRelease(cryptorRef)
                throw error
            }
        }
        return cryptorRef
    }

    fileprivate static func updateCryptor(_ cryptor: CCCryptorRef, input: Data) throws -> Data {
        guard !input.isEmpty else { return Data() }
        var output = Data(count: input.count)
        var moved = 0
        let outCount = output.count
        let status: CCCryptorStatus = output.withUnsafeMutableBytes { outBuf in
            input.withUnsafeBytes { inBuf in
                CCCryptorUpdate(
                    cryptor,
                    inBuf.baseAddress,
                    input.count,
                    outBuf.baseAddress,
                    outCount,
                    &moved
                )
            }
        }
        guard status == CCCryptorStatus(kCCSuccess) else {
            throw OfflineCryptoError.commonCryptoStatus(status)
        }
        if moved != output.count {
            output.count = moved
        }
        return output
    }
}

/// Random-access decrypted reader for `"MSE1"` offline audio files.
/// Designed to feed `AVAssetResourceLoaderDelegate` or chunked audio decoders without decrypting
/// the entire file to disk.
public final class OfflineEncryptedFileReader {
    public let fileURL: URL
    public let plaintextLength: UInt64

    private let key: Data
    private let iv: Data
    private let handle: FileHandle
    private var isClosed = false

    public init(fileURL: URL, key: Data) throws {
        guard key.count == OfflineCrypto.keyBytes else {
            throw OfflineCryptoError.invalidKeyLength(key.count)
        }
        let values = try fileURL.resourceValues(forKeys: [.fileSizeKey])
        let fileSize = UInt64(max(0, values.fileSize ?? 0))
        guard fileSize >= UInt64(OfflineCrypto.headerBytes) else {
            throw OfflineCryptoError.notEncryptedFile
        }

        let handle = try FileHandle(forReadingFrom: fileURL)
        do {
            guard let header = try handle.read(upToCount: OfflineCrypto.headerBytes),
                  header.count == OfflineCrypto.headerBytes,
                  header.prefix(OfflineCrypto.magic.count) == OfflineCrypto.magic else {
                throw OfflineCryptoError.notEncryptedFile
            }
            self.fileURL = fileURL
            self.key = key
            self.iv = Data(header.dropFirst(OfflineCrypto.magic.count))
            self.plaintextLength = fileSize - UInt64(OfflineCrypto.headerBytes)
            self.handle = handle
        } catch {
            try? handle.close()
            throw error
        }
    }

    deinit {
        close()
    }

    /// Reads and decrypts up to `length` plaintext bytes starting at `offset` (0-based in plaintext).
    public func read(atOffset offset: UInt64, length: Int) throws -> Data {
        guard !isClosed else {
            throw OfflineCryptoError.ioFailure("Reader is closed")
        }
        guard offset <= plaintextLength else {
            throw OfflineCryptoError.seekOutOfBounds(offset: offset, plaintextLength: plaintextLength)
        }
        guard length > 0, offset < plaintextLength else {
            return Data()
        }

        let available = plaintextLength - offset
        let toRead = Int(min(UInt64(length), available))
        try handle.seek(toOffset: UInt64(OfflineCrypto.headerBytes) + offset)
        guard let ciphertext = try handle.read(upToCount: toRead), !ciphertext.isEmpty else {
            return Data()
        }
        return try OfflineCrypto.aesCTRTransform(
            input: ciphertext,
            key: key,
            iv: iv,
            byteOffset: offset
        )
    }

    public func close() {
        guard !isClosed else { return }
        isClosed = true
        try? handle.close()
    }
}
