// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android v1.1.13:
//   base/app/src/main/java/com/music/spotui/connect/nearby/NearbyJamPayload.kt
//   base/app/src/main/java/com/music/spotui/connect/nearby/NearbyJam.kt
//
// Wire-compatible with Android NearbyJamPayload:
//   - Service UUID:        153a8725-aee0-4b6c-9dde-7caea612f282
//   - Characteristic UUID: 782784d6-c67b-4bb6-8a79-111ad5aadbef
//   - Inline record:       [0x01, tokenLen (UInt8), nameLen (UInt8)] + tokenUTF8 + nameUTF8
//   - Reference record:    [0x02] + big-endian 8-byte Int64 id
//   - GATT read record:    Reference(id) + Inline(invitation)

import Foundation

/// Shared BLE constants matching Android `NearbyJam.kt` and `NearbyJamPayload.kt`.
public enum NearbyJamConstants {
    public static let serviceUUIDString = "153a8725-aee0-4b6c-9dde-7caea612f282"
    public static let characteristicUUIDString = "782784d6-c67b-4bb6-8a79-111ad5aadbef"

    public static let inlineTag: UInt8 = 1
    public static let referenceTag: UInt8 = 2
    public static let idBytes = 8
    public static let maxTokenBytes = 128
    /// Legacy BLE scan response capacity: 31 bytes minus AD length, type, and 128-bit service UUID.
    public static let scanResponseBytes = 13
    public static let maxNameCodePoints = 24
    public static let maxNameBytes = 96
    public static let maxReadBytes = 1 + idBytes + 3 + maxTokenBytes + maxNameBytes

    public static let hostExpirySeconds: TimeInterval = 12.0
    public static let maxTrackedHosts = 16
    public static let gattReadTimeoutSeconds: TimeInterval = 8.0
}

/// A decoded Jam invitation carrying a join token and optional host display name.
public struct JamInvitation: Equatable, Hashable, Sendable {
    public let token: String
    public let hostName: String?

    public init(token: String, hostName: String? = nil) {
        self.token = token
        self.hostName = hostName
    }
}

/// A discovered nearby Jam host surfaced to the UI (mirrors Android `NearbyHost`).
public struct NearbyHost: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { token }
    public let name: String?
    public let token: String

    public init(name: String?, token: String) {
        self.name = name
        self.token = token
    }
}

/// Decoded BLE advertisement payload (either inline invitation or 8-byte GATT reference ID).
public enum NearbyJamAdvertisement: Equatable, Hashable, Sendable {
    case inline(JamInvitation)
    case reference(Int64)
}

/// Wire-compatible encoder/decoder for Astral's Nearby Jam BLE invitations.
public enum NearbyJamPayload {
    /// Extracts a validated join token from a Spotify Jam URL, URI (`socialsession:...`),
    /// or raw token string. Matches Android `NearbyJamPayload.token(linkOrToken)`.
    public static func token(from linkOrToken: String) -> String? {
        let input = linkOrToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return nil }

        let extracted: String
        if let match = extractSocialSessionToken(from: input) {
            extracted = match
        } else {
            extracted = input
        }
        return isValidToken(extracted) ? extracted : nil
    }

    /// Returns `true` if `value` matches `[A-Za-z0-9_-]{1,128}`.
    public static func isValidToken(_ value: String) -> Bool {
        let utf8 = value.utf8
        guard utf8.count >= 1, utf8.count <= NearbyJamConstants.maxTokenBytes else {
            return false
        }
        for byte in utf8 {
            let isUpper = byte >= 65 && byte <= 90   // A-Z
            let isLower = byte >= 97 && byte <= 122  // a-z
            let isDigit = byte >= 48 && byte <= 57   // 0-9
            let isSpecial = byte == 95 || byte == 45 // _ or -
            if !(isUpper || isLower || isDigit || isSpecial) {
                return false
            }
        }
        return true
    }

    /// Encodes an inline advertisement if it fits within `scanResponseBytes` (13 bytes); otherwise `nil`.
    public static func encodeInline(_ invitation: JamInvitation) -> Data? {
        guard let encoded = encode(invitation),
              encoded.count <= NearbyJamConstants.scanResponseBytes else {
            return nil
        }
        return encoded
    }

    /// Encodes an 8-byte big-endian reference advertisement (`[0x02] + Int64.bigEndian`).
    public static func encodeReference(_ id: Int64) -> Data {
        var data = Data(capacity: 1 + NearbyJamConstants.idBytes)
        data.append(NearbyJamConstants.referenceTag)
        var bigEndian = id.bigEndian
        withUnsafeBytes(of: &bigEndian) { data.append(contentsOf: $0) }
        return data
    }

    /// Encodes a full GATT characteristic read payload (`encodeReference(id) + encode(invitation)`).
    public static func encodeRead(id: Int64, invitation: JamInvitation) -> Data? {
        guard let body = encode(invitation) else { return nil }
        var data = encodeReference(id)
        data.append(body)
        return data
    }

    /// Decodes a BLE scan-response service-data payload (`1...13` bytes).
    public static func decodeAdvertisement(_ data: Data) -> NearbyJamAdvertisement? {
        guard !data.isEmpty, data.count <= NearbyJamConstants.scanResponseBytes else {
            return nil
        }
        let tag = data[data.startIndex]
        switch tag {
        case NearbyJamConstants.inlineTag:
            return decodeInlineBody(data).map { .inline($0) }
        case NearbyJamConstants.referenceTag:
            return decodeReferenceId(data).map { .reference($0) }
        default:
            return nil
        }
    }

    /// Decodes a GATT characteristic read payload verifying it matches `expectedId`.
    public static func decodeRead(expectedId: Int64, data: Data) -> JamInvitation? {
        guard let parsed = decodeReadAnyId(data), parsed.id == expectedId else {
            return nil
        }
        return parsed.invitation
    }

    /// Decodes a GATT characteristic read payload without a pre-known reference ID.
    /// Used for iOS-host -> iOS-guest discovery where `CBPeripheralManager` cannot broadcast
    /// `CBAdvertisementDataServiceDataKey` and the guest connects directly on `serviceUUID`.
    public static func decodeReadAnyId(_ data: Data) -> (id: Int64, invitation: JamInvitation)? {
        let minSize = NearbyJamConstants.idBytes + 5
        guard data.count >= minSize, data.count <= NearbyJamConstants.maxReadBytes else {
            return nil
        }
        let split = data.index(data.startIndex, offsetBy: 1 + NearbyJamConstants.idBytes)
        guard let id = decodeReferenceId(data[data.startIndex..<split]),
              let invitation = decodeInlineBody(data[split..<data.endIndex]) else {
            return nil
        }
        return (id: id, invitation: invitation)
    }

    // MARK: - Private Helpers

    private static func extractSocialSessionToken(from input: String) -> String? {
        // Mirrors Android regex: socialsession[:/]([A-Za-z0-9_-]+)(?=$|[/?#&\s])
        let marker = "socialsession"
        var searchStart = input.startIndex
        while let range = input.range(of: marker, range: searchStart..<input.endIndex) {
            let sepIdx = range.upperBound
            guard sepIdx < input.endIndex else { return nil }
            let sep = input[sepIdx]
            if sep == ":" || sep == "/" {
                let tokenStart = input.index(after: sepIdx)
                var cursor = tokenStart
                while cursor < input.endIndex {
                    let scalar = input[cursor]
                    if scalar.isASCII, let ascii = scalar.asciiValue, isTokenByte(ascii) {
                        cursor = input.index(after: cursor)
                    } else {
                        break
                    }
                }
                if cursor > tokenStart {
                    let validEnd: Bool
                    if cursor == input.endIndex {
                        validEnd = true
                    } else {
                        let next = input[cursor]
                        validEnd = next == "/" || next == "?" || next == "#" || next == "&" || next.isWhitespace
                    }
                    if validEnd {
                        return String(input[tokenStart..<cursor])
                    }
                }
            }
            searchStart = range.upperBound
        }
        return nil
    }

    private static func isTokenByte(_ byte: UInt8) -> Bool {
        (byte >= 65 && byte <= 90)
            || (byte >= 97 && byte <= 122)
            || (byte >= 48 && byte <= 57)
            || byte == 95
            || byte == 45
    }

    private static func encode(_ invitation: JamInvitation) -> Data? {
        guard isValidToken(invitation.token) else { return nil }
        let tokenBytes = Data(invitation.token.utf8)
        let truncatedName = truncateUnicodeScalars(
            invitation.hostName ?? "",
            limit: NearbyJamConstants.maxNameCodePoints
        )
        let nameBytes = Data(truncatedName.utf8)
        guard tokenBytes.count <= NearbyJamConstants.maxTokenBytes,
              nameBytes.count <= NearbyJamConstants.maxNameBytes else {
            return nil
        }
        var out = Data(capacity: 3 + tokenBytes.count + nameBytes.count)
        out.append(NearbyJamConstants.inlineTag)
        out.append(UInt8(tokenBytes.count))
        out.append(UInt8(nameBytes.count))
        out.append(tokenBytes)
        out.append(nameBytes)
        return out
    }

    private static func decodeReferenceId(_ slice: Data) -> Int64? {
        guard slice.count == 1 + NearbyJamConstants.idBytes,
              slice[slice.startIndex] == NearbyJamConstants.referenceTag else {
            return nil
        }
        var value: UInt64 = 0
        let idStart = slice.index(after: slice.startIndex)
        for byte in slice[idStart..<slice.endIndex] {
            value = (value << 8) | UInt64(byte)
        }
        return Int64(bitPattern: value)
    }

    private static func decodeInlineBody(_ slice: Data) -> JamInvitation? {
        guard slice.count >= 4, slice[slice.startIndex] == NearbyJamConstants.inlineTag else {
            return nil
        }
        let idx1 = slice.index(after: slice.startIndex)
        let idx2 = slice.index(after: idx1)
        let tokenLength = Int(slice[idx1])
        let nameLength = Int(slice[idx2])

        guard tokenLength >= 1,
              tokenLength <= NearbyJamConstants.maxTokenBytes,
              nameLength <= NearbyJamConstants.maxNameBytes,
              slice.count == 3 + tokenLength + nameLength else {
            return nil
        }

        let tokenStart = slice.index(after: idx2)
        let nameStart = slice.index(tokenStart, offsetBy: tokenLength)
        let tokenSlice = slice[tokenStart..<nameStart]
        let nameSlice = slice[nameStart..<slice.endIndex]

        guard let token = String(bytes: tokenSlice, encoding: .utf8),
              isValidToken(token) else {
            return nil
        }

        let hostName: String?
        if nameSlice.isEmpty {
            hostName = nil
        } else {
            guard let rawName = decodeStrictUTF8(nameSlice) else {
                return nil
            }
            let sanitized = stripISOControlCharacters(rawName)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            hostName = sanitized.isEmpty ? nil : sanitized
        }

        return JamInvitation(token: token, hostName: hostName)
    }

    private static func truncateUnicodeScalars(_ string: String, limit: Int) -> String {
        guard limit > 0 else { return "" }
        let scalars = string.unicodeScalars
        if scalars.count <= limit { return string }
        return String(String.UnicodeScalarView(scalars.prefix(limit)))
    }

    /// Strict UTF-8 decoding that rejects malformed byte sequences (matching Kotlin `throwOnInvalidSequence = true`).
    private static func decodeStrictUTF8(_ data: Data) -> String? {
        var decoder = UTF8()
        var iterator = data.makeIterator()
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(data.count)
        while true {
            switch decoder.decode(&iterator) {
            case .scalarValue(let scalar):
                scalars.append(scalar)
            case .emptyInput:
                return String(scalars)
            case .error:
                return nil
            }
        }
    }

    private static func stripISOControlCharacters(_ string: String) -> String {
        let filtered = string.unicodeScalars.filter { scalar in
            let v = scalar.value
            return !(v <= 0x1F || (v >= 0x7F && v <= 0x9F))
        }
        return String(String.UnicodeScalarView(filtered))
    }
}
