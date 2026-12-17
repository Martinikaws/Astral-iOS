// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android v1.1.13:
//   base/pass/src/main/kotlin/app/myspoti/pass/PassInvite.kt
//
// Wire-compatible QR / deep-link format:
//   orpheon://pass?v=1&a=192.168.1.20:41234&k=<b64url-spki-der>&t=<b64url-16b-token>&n=<url-encoded-name>
// Legacy desktop/older QR format also accepted on parse:
//   orpheon-pass:1?a=192.168.1.20:41234&k=<b64url>&t=<b64url>&n=<url-encoded>

import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Receiver invitation encoded in a `:pass` QR code or `orpheon://pass` deep link.
public struct PassInvite: Equatable, Hashable, Sendable {
    public static let linkScheme = "orpheon"
    public static let linkHost = "pass"
    public static let linkPrefix = "\(linkScheme)://\(linkHost)"
    public static let legacyScheme = "orpheon-pass"
    public static let expectedTokenLength = 16
    public static let maxNameLength = 40

    public let host: String
    public let port: Int
    /// Receiver's P-256 public key in X.509 SPKI DER format.
    public let key: Data
    /// 16-byte one-time authentication token.
    public let token: Data
    /// Sanitized receiver display name (at most 40 characters).
    public let name: String

    public init(host: String, port: Int, key: Data, token: Data, name: String) {
        self.host = host
        self.port = port
        self.key = key
        self.token = token
        self.name = Self.sanitizeName(name)
    }

    /// Encodes this invitation as an `orpheon://pass?v=1&...` URL string suitable for QR generation.
    public func toText() -> String {
        let encodedKey = PassBase64URL.encode(key)
        let encodedToken = PassBase64URL.encode(token)
        let encodedName = Self.formURLEncode(Self.sanitizeName(name))
        return "\(Self.linkPrefix)?v=1&a=\(host):\(port)&k=\(encodedKey)&t=\(encodedToken)&n=\(encodedName)"
    }

    /// Parses a scanned QR string or opened `orpheon://pass` / `orpheon-pass:1` link.
    /// Returns `nil` for non-private IPv4 addresses, unsupported versions, invalid P-256 keys,
    /// wrong token lengths, or malformed URLs.
    public static func parse(_ text: String) -> PassInvite? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let query = extractQuery(from: trimmed) else {
            return nil
        }

        let params = parseQueryParameters(query)
        if let version = params["v"], version != "1" {
            return nil
        }

        guard let address = params["a"],
              let colonIdx = address.lastIndex(of: ":") else {
            return nil
        }
        let host = String(address[..<colonIdx])
        guard isPrivateIPv4(host) else {
            return nil
        }
        let portString = String(address[address.index(after: colonIdx)...])
        guard let port = Int(portString), port >= 1, port <= 65535 else {
            return nil
        }

        guard let keyParam = params["k"],
              let tokenParam = params["t"],
              let keyData = PassBase64URL.decode(keyParam),
              let tokenData = PassBase64URL.decode(tokenParam) else {
            return nil
        }

        guard tokenData.count == expectedTokenLength else {
            return nil
        }
        guard (try? PassCrypto.publicKey(fromDER: keyData)) != nil else {
            return nil
        }

        let cleanName = sanitizeName(params["n"] ?? "")
        return PassInvite(host: host, port: port, key: keyData, token: tokenData, name: cleanName)
    }

    /// Returns `true` if `host` is a private IPv4 address (`10/8`, `172.16/12`, `192.168/16`)
    /// or link-local IPv4 address (`169.254/16`), matching Android `PassInvite.isPrivate`.
    public static func isPrivateIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        var octets: [Int] = []
        octets.reserveCapacity(4)
        for part in parts {
            guard !part.isEmpty, let n = Int(part), n >= 0, n <= 255 else {
                return false
            }
            octets.append(n)
        }
        let a = octets[0]
        let b = octets[1]
        return a == 10
            || (a == 172 && b >= 16 && b <= 31)
            || (a == 192 && b == 168)
            || (a == 169 && b == 254)
    }

    /// Returns this device's private IPv4 address on Wi-Fi or Ethernet, or `nil` if unavailable.
    /// Prefers `192.168.*`, then `10.*`, then other private IPv4 addresses.
    public static func localIPv4Address() -> String? {
        #if canImport(Darwin) || canImport(Glibc)
        var ifaddrPointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPointer) == 0, let firstAddr = ifaddrPointer else {
            return nil
        }
        defer { freeifaddrs(ifaddrPointer) }

        var candidates: [String] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = cursor {
            let interface = current.pointee
            let flags = Int32(interface.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            if isUp && !isLoopback,
               let addr = interface.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_INET),
               let namePtr = interface.ifa_name {
                let name = String(cString: namePtr)
                let ignored = name.hasPrefix("docker")
                    || name.hasPrefix("veth")
                    || name.hasPrefix("br-")
                    || name.hasPrefix("utun")
                    || name.hasPrefix("awdl")
                    || name.hasPrefix("llw")
                    || name.hasPrefix("pdp_ip")
                if !ignored {
                    var sin = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                    var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    if inet_ntop(AF_INET, &sin.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil {
                        let ip = String(cString: buffer)
                        if isPrivateIPv4(ip) {
                            candidates.append(ip)
                        }
                    }
                }
            }
            cursor = interface.ifa_next
        }

        return candidates.min { lhs, rhs in
            priorityRank(lhs) < priorityRank(rhs)
        }
        #else
        return nil
        #endif
    }

    // MARK: - Private Helpers

    private static func priorityRank(_ ip: String) -> Int {
        if ip.hasPrefix("192.168.") { return 0 }
        if ip.hasPrefix("10.") { return 1 }
        return 2
    }

    private static func extractQuery(from text: String) -> String? {
        let legacyPrefix = "\(legacyScheme):1?"
        if text.hasPrefix(legacyPrefix) {
            return String(text.dropFirst(legacyPrefix.count))
        }
        guard text.count > linkPrefix.count else { return nil }
        let prefixEnd = text.index(text.startIndex, offsetBy: linkPrefix.count)
        guard text[..<prefixEnd].caseInsensitiveCompare(linkPrefix) == .orderedSame else {
            return nil
        }
        var rest = Substring(text[prefixEnd...])
        if rest.hasPrefix("/") {
            rest = rest.dropFirst()
        }
        guard rest.hasPrefix("?") else { return nil }
        let afterQ = rest.dropFirst()
        if let hashIdx = afterQ.firstIndex(of: "#") {
            return String(afterQ[..<hashIdx])
        }
        return String(afterQ)
    }

    private static func parseQueryParameters(_ query: String) -> [String: String] {
        var result: [String: String] = [:]
        for pair in query.split(separator: "&", omittingEmptySubsequences: false) {
            if let eq = pair.firstIndex(of: "=") {
                let key = String(pair[..<eq])
                let rawValue = String(pair[pair.index(after: eq)...])
                result[key] = formURLDecode(rawValue)
            } else {
                result[String(pair)] = ""
            }
        }
        return result
    }

    private static func formURLEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._*")
        let percentEncoded = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        return percentEncoded.replacingOccurrences(of: "%20", with: "+")
    }

    private static func formURLDecode(_ value: String) -> String {
        let withSpaces = value.replacingOccurrences(of: "+", with: " ")
        return withSpaces.removingPercentEncoding ?? withSpaces
    }

    /// Strips ISO control characters and Unicode format/bidi characters (e.g. RLO) so a malicious
    /// QR code cannot spoof the confirmation dialog's device name.
    public static func sanitizeName(_ raw: String) -> String {
        let filteredScalars = raw.unicodeScalars.filter { scalar in
            let v = scalar.value
            if v <= 0x1F || (v >= 0x7F && v <= 0x9F) {
                return false
            }
            if scalar.properties.generalCategory == .format {
                return false
            }
            return true
        }
        let cleaned = String(String.UnicodeScalarView(filteredScalars))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.count <= maxNameLength {
            return cleaned
        }
        return String(cleaned.prefix(maxNameLength))
    }
}

/// URL-safe Base64 without padding (RFC 4648 Section 5), matching Java `Base64.getUrlEncoder().withoutPadding()`.
public enum PassBase64URL {
    public static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func decode(_ string: String) -> Data? {
        var standard = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = standard.count % 4
        if remainder == 1 {
            return nil
        }
        if remainder > 0 {
            standard.append(String(repeating: "=", count: 4 - remainder))
        }
        return Data(base64Encoded: standard)
    }
}
