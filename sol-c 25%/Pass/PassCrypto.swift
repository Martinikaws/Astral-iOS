// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: base/pass/src/main/kotlin/app/myspoti/pass/PassCrypto.kt.
// Verified against Apple CryptoKit & Security documentation (iOS 14+ / iOS 15+ / iOS 16+ / macOS 11+).
// Wire-compatible with Android PassCrypto:
//   - Ephemeral ECDH on NIST P-256 (secp256r1), X.509 SPKI DER public key (`derRepresentation`)
//   - RFC 5869 HKDF-SHA256 with salt = one-time token, info = "orpheon-pass-v1", L = 32 bytes
//   - AES-256-GCM with 12-byte nonce, AAD = token, box = ciphertext || 16-byte tag

import CryptoKit
import Foundation
import Security

/// Errors thrown by `PassCrypto`.
public enum PassCryptoError: Error, Equatable, Sendable {
    case randomGenerationFailed(OSStatus)
    case invalidPublicKey
    case invalidNonceLength(Int)
    case ciphertextTooShort
    case sealingFailed
    case authenticationFailed
}

/// An ECDH P-256 key pair for `:pass` device-to-device transfers.
public struct PassKeyPair: @unchecked Sendable {
    public let privateKey: P256.KeyAgreement.PrivateKey

    /// X.509 SubjectPublicKeyInfo (DER) public key bytes, matching Java `PublicKey.encoded`.
    public var publicKeyDER: Data {
        privateKey.publicKey.derRepresentation
    }

    public init(privateKey: P256.KeyAgreement.PrivateKey = P256.KeyAgreement.PrivateKey()) {
        self.privateKey = privateKey
    }
}

/// Encrypted `:pass` envelope posted from sender to receiver (mirrors Android `PassCrypto.Sealed`).
public struct PassSealedEnvelope: Codable, Equatable, Sendable {
    /// Sender's ephemeral P-256 public key in X.509 SPKI DER format.
    public let senderKey: Data
    /// 12-byte AES-GCM nonce.
    public let nonce: Data
    /// AES-256-GCM `ciphertext || 16-byte authentication tag` (no nonce prefix; matches Java `Cipher.doFinal`).
    public let box: Data

    public init(senderKey: Data, nonce: Data, box: Data) {
        self.senderKey = senderKey
        self.nonce = nonce
        self.box = box
    }
}

/// Cross-device `:pass` end-to-end encryption compatible with Android `app.myspoti.pass.PassCrypto`.
public enum PassCrypto {
    public static let hkdfInfo = Data("orpheon-pass-v1".utf8)
    public static let nonceBytes = 12
    public static let gcmTagBytes = 16
    public static let defaultTokenBytes = 16

    /// Generates a fresh NIST P-256 (`secp256r1`) key agreement key pair.
    public static func generateKeyPair() -> PassKeyPair {
        PassKeyPair()
    }

    /// Generates `count` cryptographically secure random bytes using `SecRandomCopyBytes`.
    public static func randomBytes(_ count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        var data = Data(count: count)
        let status: OSStatus = data.withUnsafeMutableBytes { buf in
            guard let base = buf.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, count, base)
        }
        guard status == errSecSuccess else {
            throw PassCryptoError.randomGenerationFailed(status)
        }
        return data
    }

    /// Parses an X.509 SPKI DER P-256 public key (compatible with Java `X509EncodedKeySpec`).
    public static func publicKey(fromDER der: Data) throws -> P256.KeyAgreement.PublicKey {
        do {
            return try P256.KeyAgreement.PublicKey(derRepresentation: der)
        } catch {
            throw PassCryptoError.invalidPublicKey
        }
    }

    /// Seals `plaintext` for `receiverPublicKeyDER` bound to the one-time QR `token`.
    public static func seal(
        receiverPublicKeyDER: Data,
        token: Data,
        plaintext: Data
    ) throws -> PassSealedEnvelope {
        let ephemeral = generateKeyPair()
        let receiverKey = try publicKey(fromDER: receiverPublicKeyDER)
        let symmetricKey = try deriveKey(privateKey: ephemeral.privateKey, peerPublicKey: receiverKey, token: token)
        let nonceData = try randomBytes(nonceBytes)
        return try sealWithKey(
            symmetricKey: symmetricKey,
            senderKeyDER: ephemeral.publicKeyDER,
            nonceData: nonceData,
            token: token,
            plaintext: plaintext
        )
    }

    /// Opens `sealed` with the receiver's `keyPair` and one-time QR `token`.
    /// Throws `PassCryptoError.authenticationFailed` if tampered or sealed for another key/token.
    public static func open(
        keyPair: PassKeyPair,
        token: Data,
        sealed: PassSealedEnvelope
    ) throws -> Data {
        guard sealed.nonce.count == nonceBytes else {
            throw PassCryptoError.invalidNonceLength(sealed.nonce.count)
        }
        guard sealed.box.count >= gcmTagBytes else {
            throw PassCryptoError.ciphertextTooShort
        }
        let senderKey = try publicKey(fromDER: sealed.senderKey)
        let symmetricKey = try deriveKey(privateKey: keyPair.privateKey, peerPublicKey: senderKey, token: token)

        let splitIndex = sealed.box.index(sealed.box.endIndex, offsetBy: -gcmTagBytes)
        let ciphertext = Data(sealed.box[..<splitIndex])
        let tag = Data(sealed.box[splitIndex...])

        do {
            let gcmNonce = try AES.GCM.Nonce(data: sealed.nonce)
            let box = try AES.GCM.SealedBox(nonce: gcmNonce, ciphertext: ciphertext, tag: tag)
            return try AES.GCM.open(box, using: symmetricKey, authenticating: token)
        } catch {
            throw PassCryptoError.authenticationFailed
        }
    }

    /// Convenience helper: encodes and seals a `PassPayload` in one step.
    public static func seal(
        payload: PassPayload,
        receiverPublicKeyDER: Data,
        token: Data
    ) throws -> PassSealedEnvelope {
        let bytes = try payload.toJSONBytes()
        return try seal(receiverPublicKeyDER: receiverPublicKeyDER, token: token, plaintext: bytes)
    }

    /// Convenience helper: opens and decodes a `PassPayload` in one step.
    public static func openPayload(
        keyPair: PassKeyPair,
        token: Data,
        sealed: PassSealedEnvelope
    ) throws -> PassPayload {
        let plaintext = try open(keyPair: keyPair, token: token, sealed: sealed)
        return try PassPayload.fromJSONBytes(plaintext)
    }

    // MARK: - Private Derivation & Sealing

    private static func deriveKey(
        privateKey: P256.KeyAgreement.PrivateKey,
        peerPublicKey: P256.KeyAgreement.PublicKey,
        token: Data
    ) throws -> SymmetricKey {
        do {
            let sharedSecret = try privateKey.sharedSecretFromKeyAgreement(with: peerPublicKey)
            return sharedSecret.hkdfDerivedSymmetricKey(
                using: SHA256.self,
                salt: token,
                sharedInfo: hkdfInfo,
                outputByteCount: 32
            )
        } catch {
            throw PassCryptoError.authenticationFailed
        }
    }

    private static func sealWithKey(
        symmetricKey: SymmetricKey,
        senderKeyDER: Data,
        nonceData: Data,
        token: Data,
        plaintext: Data
    ) throws -> PassSealedEnvelope {
        do {
            let gcmNonce = try AES.GCM.Nonce(data: nonceData)
            let sealedBox = try AES.GCM.seal(plaintext, using: symmetricKey, nonce: gcmNonce, authenticating: token)
            var box = Data(capacity: sealedBox.ciphertext.count + sealedBox.tag.count)
            box.append(sealedBox.ciphertext)
            box.append(sealedBox.tag)
            return PassSealedEnvelope(senderKey: senderKeyDER, nonce: nonceData, box: box)
        } catch {
            throw PassCryptoError.sealingFailed
        }
    }
}
