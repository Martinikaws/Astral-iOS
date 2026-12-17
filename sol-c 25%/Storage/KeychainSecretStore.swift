// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Verified against Apple Security framework & CryptoKit docs (iOS 15+ / iOS 16+ / macOS 12+).

import CryptoKit
import Foundation
import Security

/// Errors returned by `SecretStore` implementations and symmetric sealing helpers.
public enum SecretStoreError: Error, Equatable, Sendable {
    case keychainStatus(OSStatus)
    case interactionNotAllowed
    case randomGenerationFailed(OSStatus)
    case invalidUTF8
    case invalidKeyLength(expected: Int, actual: Int)
    case sealingFailed
    case openingFailed
}

/// Cryptographically secure random byte generator backed by `SecRandomCopyBytes`.
public enum SecureRandom {
    /// Returns `count` cryptographically secure random bytes.
    public static func bytes(count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        var data = Data(count: count)
        let status: OSStatus = data.withUnsafeMutableBytes { buffer in
            guard let baseAddress = buffer.baseAddress else {
                return errSecParam
            }
            return SecRandomCopyBytes(kSecRandomDefault, count, baseAddress)
        }
        guard status == errSecSuccess else {
            throw SecretStoreError.randomGenerationFailed(status)
        }
        return data
    }
}

/// Abstract secret storage protocol so production uses Apple Keychain Services while unit tests
/// can run deterministically without Keychain entitlements.
public protocol SecretStore: Sendable {
    func loadData(account: String) throws -> Data?
    func saveData(_ data: Data, account: String) throws
    /// Atomically saves `data` only if no entry currently exists for `account`.
    /// Returns `true` if `data` was stored, or `false` if an existing entry won the race.
    func saveDataIfAbsent(_ data: Data, account: String) throws -> Bool
    func delete(account: String) throws
}

extension SecretStore {
    public func saveDataIfAbsent(_ data: Data, account: String) throws -> Bool {
        if try loadData(account: account) != nil {
            return false
        }
        try saveData(data, account: account)
        return true
    }

    public func loadString(account: String) throws -> String? {
        guard let data = try loadData(account: account) else { return nil }
        guard let string = String(data: data, encoding: .utf8) else {
            throw SecretStoreError.invalidUTF8
        }
        return string
    }

    public func saveString(_ value: String, account: String) throws {
        try saveData(Data(value.utf8), account: account)
    }
}

/// Keychain Services generic-password store using `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`
/// so secrets stay device-local (matching Android Keystore / `SpotiflacSession_*` / `offline_crypto`
/// non-exportability) while remaining readable during background audio playback.
public final class KeychainSecretStore: SecretStore, @unchecked Sendable {
    public static let defaultService = "app.astral.secrets"

    public let service: String
    public let accessGroup: String?
    public let accessibility: CFString

    public init(
        service: String = KeychainSecretStore.defaultService,
        accessGroup: String? = nil,
        accessibility: CFString = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    ) {
        self.service = service
        self.accessGroup = accessGroup
        self.accessibility = accessibility
    }

    public func loadData(account: String) throws -> Data? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        if status == errSecInteractionNotAllowed {
            throw SecretStoreError.interactionNotAllowed
        }
        guard status == errSecSuccess else {
            throw SecretStoreError.keychainStatus(status)
        }
        return result as? Data
    }

    public func saveData(_ data: Data, account: String) throws {
        var addQuery = baseQuery(account: account)
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = accessibility

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        if addStatus == errSecSuccess {
            return
        }
        if addStatus == errSecDuplicateItem {
            let updateQuery = baseQuery(account: account)
            let attributesToUpdate: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: accessibility,
            ]
            let updateStatus = SecItemUpdate(updateQuery as CFDictionary, attributesToUpdate as CFDictionary)
            if updateStatus == errSecInteractionNotAllowed {
                throw SecretStoreError.interactionNotAllowed
            }
            guard updateStatus == errSecSuccess else {
                throw SecretStoreError.keychainStatus(updateStatus)
            }
            return
        }
        if addStatus == errSecInteractionNotAllowed {
            throw SecretStoreError.interactionNotAllowed
        }
        throw SecretStoreError.keychainStatus(addStatus)
    }

    public func saveDataIfAbsent(_ data: Data, account: String) throws -> Bool {
        var addQuery = baseQuery(account: account)
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = accessibility

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        if addStatus == errSecSuccess {
            return true
        }
        if addStatus == errSecDuplicateItem {
            return false
        }
        if addStatus == errSecInteractionNotAllowed {
            throw SecretStoreError.interactionNotAllowed
        }
        throw SecretStoreError.keychainStatus(addStatus)
    }

    public func delete(account: String) throws {
        let query = baseQuery(account: account)
        let status = SecItemDelete(query as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound {
            return
        }
        if status == errSecInteractionNotAllowed {
            throw SecretStoreError.interactionNotAllowed
        }
        throw SecretStoreError.keychainStatus(status)
    }

    private func baseQuery(account: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if let accessGroup, !accessGroup.isEmpty {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        return query
    }
}

/// Thread-safe in-memory `SecretStore` for unit tests and ephemeral contexts.
public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: Data] = [:]

    public init(initial: [String: Data] = [:]) {
        self.entries = initial
    }

    public func loadData(account: String) throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return entries[account]
    }

    public func saveData(_ data: Data, account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        entries[account] = data
    }

    public func saveDataIfAbsent(_ data: Data, account: String) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if entries[account] != nil {
            return false
        }
        entries[account] = data
        return true
    }

    public func delete(account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        entries.removeValue(forKey: account)
    }
}

/// CryptoKit `AES.GCM` authenticated sealing helper for small secrets / wrapped keys
/// (`12-byte nonce || ciphertext || 16-byte tag`, matching Android AES/GCM/NoPadding combined format).
public enum SealedSecretBox {
    public static let keySizeBytes = 32

    public static func generateKeyData() -> Data {
        let key = SymmetricKey(size: .bits256)
        return key.withUnsafeBytes { Data($0) }
    }

    public static func seal(
        _ plaintext: Data,
        keyData: Data,
        authenticating aad: Data? = nil
    ) throws -> Data {
        guard keyData.count == keySizeBytes else {
            throw SecretStoreError.invalidKeyLength(expected: keySizeBytes, actual: keyData.count)
        }
        let key = SymmetricKey(data: keyData)
        do {
            let box: AES.GCM.SealedBox
            if let aad {
                box = try AES.GCM.seal(plaintext, using: key, authenticating: aad)
            } else {
                box = try AES.GCM.seal(plaintext, using: key)
            }
            guard let combined = box.combined else {
                throw SecretStoreError.sealingFailed
            }
            return combined
        } catch let error as SecretStoreError {
            throw error
        } catch {
            throw SecretStoreError.sealingFailed
        }
    }

    public static func open(
        _ combined: Data,
        keyData: Data,
        authenticating aad: Data? = nil
    ) throws -> Data {
        guard keyData.count == keySizeBytes else {
            throw SecretStoreError.invalidKeyLength(expected: keySizeBytes, actual: keyData.count)
        }
        let key = SymmetricKey(data: keyData)
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            if let aad {
                return try AES.GCM.open(box, using: key, authenticating: aad)
            } else {
                return try AES.GCM.open(box, using: key)
            }
        } catch {
            throw SecretStoreError.openingFailed
        }
    }
}
