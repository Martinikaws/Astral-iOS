// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: base/app/.../lossless/LosslessSource.kt & DashFlacRemux.kt.
// Pure Swift (Foundation only, iOS 15+ / iOS 16+ / macOS 12+ compatible).

import Foundation

// MARK: - Domain Models

/// Track metadata supplied to the lossless resolver (matches Android `LosslessSource.TrackInfo`).
public struct LosslessTrackInfo: Codable, Equatable, Sendable {
    public let title: String
    public let artist: String
    public let durationSec: Int
    public let isrc: String

    public init(
        title: String = "",
        artist: String = "",
        durationSec: Int = 0,
        isrc: String = ""
    ) {
        self.title = title
        self.artist = artist
        self.durationSec = durationSec
        self.isrc = isrc
    }
}

/// Resolved lossless or direct audio reference (matches Android `LosslessSource.LosslessFile`).
/// Either `url` (direct file URL) or `dashBase64` (base64-encoded DASH `<MPD>` manifest) is set.
public struct LosslessFile: Codable, Equatable, Sendable {
    public let url: String
    public let dashBase64: String
    public let provider: String
    /// Claimed bit depth (e.g. 16 or 24; STREAMINFO after remux is authoritative).
    public let bitDepth: Int
    /// True when the source returned an AAC file (e.g. Tidal LOW/HIGH) rather than FLAC.
    public let isAAC: Bool

    public var isDashManifest: Bool {
        !dashBase64.isEmpty
    }

    public init(
        url: String,
        dashBase64: String = "",
        provider: String,
        bitDepth: Int = 16,
        isAAC: Bool = false
    ) {
        self.url = url
        self.dashBase64 = dashBase64
        self.provider = provider
        self.bitDepth = bitDepth
        self.isAAC = isAAC
    }
}

/// Outcome of resolving a track through lossless sources (matches Android `LosslessSource.Result`).
public enum LosslessResolveResult: Equatable, Sendable {
    case success(file: LosslessFile, isrcMatched: Bool)
    case notFound
    case error(String)
}

/// Candidate track returned by Tidal search (matches Android `LosslessSource.TidalHit`).
public struct LosslessTidalHit: Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let artist: String
    public let durationSec: Int
    public let isrc: String

    public init(id: String, title: String, artist: String, durationSec: Int, isrc: String = "") {
        self.id = id
        self.title = title
        self.artist = artist
        self.durationSec = durationSec
        self.isrc = isrc
    }
}

/// Parsed TIDAL DASH `<MPD>` segment plan for remuxing fragmented MP4 FLAC into a single `.flac`.
public struct DashFlacPlan: Equatable, Sendable {
    public let initializationURL: String
    public let mediaTemplateURL: String
    public let startNumber: Int
    public let segmentCount: Int

    public init(
        initializationURL: String,
        mediaTemplateURL: String,
        startNumber: Int,
        segmentCount: Int
    ) {
        self.initializationURL = initializationURL
        self.mediaTemplateURL = mediaTemplateURL
        self.startNumber = startNumber
        self.segmentCount = segmentCount
    }

    public func segmentURLs() -> [String] {
        guard segmentCount > 0 else { return [] }
        return (startNumber..<(startNumber + segmentCount)).map { number in
            mediaTemplateURL.replacingOccurrences(of: "$Number$", with: String(number))
        }
    }
}

// MARK: - HTTP Abstraction

public struct LosslessHTTPResponse: Equatable, Sendable {
    public let statusCode: Int
    public let body: Data

    public init(statusCode: Int, body: Data) {
        self.statusCode = statusCode
        self.body = body
    }
}

public protocol LosslessHTTPClient: Sendable {
    func get(url: URL, headers: [String: String]) async throws -> LosslessHTTPResponse
}

public final class URLSessionLosslessHTTPClient: LosslessHTTPClient, @unchecked Sendable {
    public static let defaultUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"

    private let session: URLSession
    private let timeoutSeconds: TimeInterval

    public init(session: URLSession = .shared, timeoutSeconds: TimeInterval = 8.0) {
        self.session = session
        self.timeoutSeconds = timeoutSeconds
    }

    public func get(url: URL, headers: [String: String] = [:]) async throws -> LosslessHTTPResponse {
        var request = URLRequest(url: url, timeoutInterval: timeoutSeconds)
        request.httpMethod = "GET"
        request.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        for (k, v) in headers {
            request.setValue(v, forHTTPHeaderField: k)
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return LosslessHTTPResponse(statusCode: http.statusCode, body: data)
    }
}

// MARK: - Matching, Manifest Parsing & FLAC/DASH Binary Inspection

/// Recording matcher ensuring lossless hits are the exact same recording (never a remix/live take).
public enum LosslessMatcher {
    /// Minimum duration (seconds) to distinguish full tracks from 30 s previews.
    public static let minFullTrackSeconds = 35
    public static let maxDurationDeltaSeconds = 3

    public static func isrcMatches(_ candidateISRC: String, expectedISRC: String) -> Bool {
        let a = candidateISRC.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = expectedISRC.trimmingCharacters(in: .whitespacesAndNewlines)
        return !a.isEmpty && !b.isEmpty && a.caseInsensitiveCompare(b) == .orderedSame
    }

    public static func pickTidalHit(
        from hits: [LosslessTidalHit],
        info: LosslessTrackInfo
    ) -> LosslessTidalHit? {
        if let exact = hits.first(where: { !$0.id.isEmpty && isrcMatches($0.isrc, expectedISRC: info.isrc) }) {
            return exact
        }
        let wantedTitle = normalizedKey(info.title)
        let wantedArtist = normalizedKey(info.artist)
        guard !wantedTitle.isEmpty, !wantedArtist.isEmpty else { return nil }
        return hits.first { hit in
            guard !hit.id.isEmpty else { return false }
            guard normalizedKey(hit.title) == wantedTitle,
                  normalizedKey(hit.artist) == wantedArtist else {
                return false
            }
            if info.durationSec > 0 && abs(hit.durationSec - info.durationSec) > maxDurationDeltaSeconds {
                return false
            }
            return true
        }
    }

    private static func normalizedKey(_ value: String) -> String {
        value.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}

/// Parses Tidal `/track/` JSON, BTS manifests, AAC manifests, and DASH `<MPD>` timelines.
public enum TidalManifestParser {
    private static let initRegex = try! NSRegularExpression(pattern: #"initialization="([^"]+)""#)
    private static let mediaRegex = try! NSRegularExpression(pattern: #"media="([^"]+)""#)
    private static let startNumberRegex = try! NSRegularExpression(pattern: #"startNumber="(\d+)""#)
    private static let segmentTagRegex = try! NSRegularExpression(pattern: #"<S\b[^>]*/?>"#)
    private static let repeatAttrRegex = try! NSRegularExpression(pattern: #"\br="(\d+)""#)

    /// Extracts a `LosslessFile` from a Tidal `/track/` response body.
    public static func parseTidalTrack(data: Data, endpoint: String) -> LosslessFile? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let inner = obj["data"] as? [String: Any] else {
            return nil
        }
        let rawBits = (inner["bitDepth"] as? NSNumber)?.intValue ?? 16
        let bitDepth = (8...32).contains(rawBits) ? rawBits : 16
        let host = endpoint
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .split(separator: ".").first.map(String.init) ?? endpoint

        if let direct = inner["url"] as? String, direct.hasPrefix("http") {
            guard direct.range(of: ".flac", options: .caseInsensitive) != nil else { return nil }
            return LosslessFile(url: direct, dashBase64: "", provider: "Tidal (\(host))", bitDepth: bitDepth)
        }

        guard let manifestB64 = inner["manifest"] as? String,
              !manifestB64.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let decodedData = Data(base64Encoded: manifestB64, options: [.ignoreUnknownCharacters]),
              let decodedText = String(data: decodedData, encoding: .utf8) else {
            return nil
        }

        if decodedText.contains("<MPD") {
            return LosslessFile(url: "", dashBase64: manifestB64, provider: "Tidal hi-res", bitDepth: 24)
        }

        guard let manifestJSON = (try? JSONSerialization.jsonObject(with: decodedData)) as? [String: Any],
              let urls = manifestJSON["urls"] as? [String],
              urls.count == 1,
              let singleURL = urls.first,
              singleURL.range(of: ".flac", options: .caseInsensitive) != nil else {
            return nil
        }
        return LosslessFile(url: singleURL, dashBase64: "", provider: "Tidal (\(host))", bitDepth: bitDepth)
    }

    /// Extracts a single `audio/mp4` URL from a Tidal BTS AAC manifest (base64 JSON).
    public static func parseAACManifestURL(_ manifestBase64: String) -> String? {
        guard let data = Data(base64Encoded: manifestBase64, options: [.ignoreUnknownCharacters]),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let urls = obj["urls"] as? [String],
              urls.count == 1,
              let mime = obj["mimeType"] as? String,
              mime.range(of: "mp4", options: .caseInsensitive) != nil,
              let url = urls.first,
              url.hasPrefix("http") else {
            return nil
        }
        return url
    }

    /// Parses a DASH `<MPD>` XML string (or `data:application/dash+xml;base64,...` URI) into a `DashFlacPlan`.
    public static func parseDashPlan(from streamOrMPD: String) -> DashFlacPlan? {
        let mpd: String
        if streamOrMPD.hasPrefix("data:application/dash+xml;base64,") {
            let b64 = String(streamOrMPD.dropFirst("data:application/dash+xml;base64,".count))
            guard let data = Data(base64Encoded: b64, options: [.ignoreUnknownCharacters]),
                  let decoded = String(data: data, encoding: .utf8) else {
                return nil
            }
            mpd = decoded
        } else if streamOrMPD.contains("<MPD") {
            mpd = streamOrMPD
        } else {
            return nil
        }

        guard let initURL = firstCapture(initRegex, in: mpd).map(htmlUnescape),
              let mediaTemplate = firstCapture(mediaRegex, in: mpd).map(htmlUnescape) else {
            return nil
        }
        let startNumber = firstCapture(startNumberRegex, in: mpd).flatMap(Int.init) ?? 1
        let count = segmentCount(in: mpd)
        guard count > 0 else { return nil }
        return DashFlacPlan(
            initializationURL: initURL,
            mediaTemplateURL: mediaTemplate,
            startNumber: startNumber,
            segmentCount: count
        )
    }

    private static func segmentCount(in mpd: String) -> Int {
        let ns = mpd as NSString
        let matches = segmentTagRegex.matches(in: mpd, range: NSRange(location: 0, length: ns.length))
        var total = 0
        for m in matches {
            let tag = ns.substring(with: m.range)
            let rep = firstCapture(repeatAttrRegex, in: tag).flatMap(Int.init) ?? 0
            total += 1 + rep
        }
        return total
    }

    private static func firstCapture(_ regex: NSRegularExpression, in text: String) -> String? {
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else {
            return nil
        }
        return ns.substring(with: match.range(at: 1))
    }

    private static func htmlUnescape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
    }
}

/// Pure-Swift FLAC STREAMINFO & fragmented MP4 (`dfLa`/`mdat`) binary helpers
/// ported from `LosslessSource.flacDurationSec` and `DashFlacRemux.kt`.
public enum FlacHeaderInspector {
    private static let flacMagic: [UInt8] = [0x66, 0x4C, 0x61, 0x43] // "fLaC"
    private static let dflaTag: [UInt8] = [0x64, 0x66, 0x4C, 0x61]   // "dfLa"
    private static let mdatTag: [UInt8] = [0x6D, 0x64, 0x61, 0x74]   // "mdat"

    /// Reads the duration in whole seconds from the first >=26 bytes of a FLAC file's STREAMINFO block.
    public static func durationSeconds(from head: Data) -> Int? {
        let bytes = [UInt8](head)
        guard bytes.count >= 26, Array(bytes[0..<4]) == flacMagic else { return nil }
        var bits: UInt64 = 0
        for i in 18...25 {
            bits = (bits << 8) | UInt64(bytes[i])
        }
        let sampleRate = UInt64(bits >> 44)
        let totalSamples = bits & 0x0000_000F_FFFF_FFFF
        guard sampleRate > 0, totalSamples > 0 else { return nil }
        return Int(totalSamples / sampleRate)
    }

    /// Returns `true` if `actualSeconds` matches a full track (rejecting 30 s previews).
    public static func isFullTrack(actualSeconds: Int?, expectedSeconds: Int) -> Bool {
        guard expectedSeconds > 0, let actualSeconds else { return true }
        return actualSeconds >= expectedSeconds - 5
    }

    /// Extracts the 34-byte FLAC STREAMINFO payload from a DASH init segment's `dfLa` box.
    public static func streamInfoFromInitSegment(_ initSegment: Data) -> Data? {
        let bytes = [UInt8](initSegment)
        guard let idx = indexOf(dflaTag, in: bytes), idx + 12 <= bytes.count else {
            return nil
        }
        let length = (Int(bytes[idx + 9]) << 16) | (Int(bytes[idx + 10]) << 8) | Int(bytes[idx + 11])
        guard length > 0, idx + 12 + length <= bytes.count else { return nil }
        return Data(bytes[(idx + 12)..<(idx + 12 + length)])
    }

    /// Extracts and concatenates all `mdat` box payloads (raw FLAC frames) from an MP4 media segment.
    public static func extractMdatPayloads(from segment: Data) -> Data {
        let bytes = [UInt8](segment)
        var out = Data()
        var i = 0
        while i + 8 <= bytes.count {
            var size = (UInt64(bytes[i]) << 24)
                | (UInt64(bytes[i + 1]) << 16)
                | (UInt64(bytes[i + 2]) << 8)
                | UInt64(bytes[i + 3])
            var headerLen = 8
            if size == 1 {
                guard i + 16 <= bytes.count else { break }
                size = 0
                for b in 0..<8 {
                    size = (size << 8) | UInt64(bytes[i + 8 + b])
                }
                headerLen = 16
            } else if size == 0 {
                size = UInt64(bytes.count - i)
            }
            guard size >= UInt64(headerLen), size <= UInt64(bytes.count - i) else { break }
            let boxType = Array(bytes[(i + 4)..<(i + 8)])
            if boxType == mdatTag {
                let payloadStart = i + headerLen
                let payloadEnd = i + Int(size)
                out.append(contentsOf: bytes[payloadStart..<payloadEnd])
            }
            i += Int(size)
        }
        return out
    }

    /// Remuxes extracted `streamInfo` and MP4 media segments into a single valid `.flac` byte stream.
    public static func remuxToFlac(streamInfo: Data, mediaSegments: [Data]) -> Data {
        var out = Data()
        out.append(contentsOf: flacMagic)
        let len = streamInfo.count
        out.append(0x80) // last metadata block flag | STREAMINFO (type 0)
        out.append(UInt8((len >> 16) & 0xFF))
        out.append(UInt8((len >> 8) & 0xFF))
        out.append(UInt8(len & 0xFF))
        out.append(streamInfo)
        for seg in mediaSegments {
            out.append(extractMdatPayloads(from: seg))
        }
        return out
    }

    private static func indexOf(_ needle: [UInt8], in haystack: [UInt8]) -> Int? {
        guard !needle.isEmpty, haystack.count >= needle.count else { return nil }
        for i in 0...(haystack.count - needle.count) {
            var match = true
            for j in 0..<needle.count {
                if haystack[i + j] != needle[j] {
                    match = false
                    break
                }
            }
            if match { return i }
        }
        return nil
    }
}
