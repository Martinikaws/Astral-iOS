// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: SpicyLyricsProvider.kt, LyricsApi.kt (AMLL TTML DB),
// LrcMuxLyrics.kt, and UnisonLyrics.kt.
// Pure Swift (Foundation only, iOS 15+ / iOS 16+ / macOS 12+ compatible).

import Foundation

// MARK: - Spicy Lyrics Provider

/// Word- and syllable-synced lyrics from Spicy Lyrics (`https://api.spicylyrics.org/v1/lyrics/{trackId}`),
/// supporting duet opposite alignment and timed backing vocals (mirrors Android `SpicyLyricsProvider`).
public struct SpicyLyricsProvider: LyricsProvider {
    public static let defaultBaseURL = "https://api.spicylyrics.org/v1/lyrics"

    public let id = "spicy"
    public let displayName = "Spicy Lyrics"
    public let supportsWordSync = true

    private let httpClient: any LyricsHTTPClient
    private let baseURL: String
    private let apiKeyProvider: @Sendable () -> String?

    public init(
        httpClient: any LyricsHTTPClient = URLSessionLyricsHTTPClient(),
        baseURL: String = SpicyLyricsProvider.defaultBaseURL,
        apiKeyProvider: @escaping @Sendable () -> String? = { nil }
    ) {
        self.httpClient = httpClient
        self.baseURL = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        self.apiKeyProvider = apiKeyProvider
    }

    public func supports(query: LyricsTrackQuery) -> Bool {
        extractSpotifyTrackID(from: query.trackId) != nil
    }

    public func fetchLyrics(for query: LyricsTrackQuery) async throws -> LyricsTimeline? {
        guard let trackId = extractSpotifyTrackID(from: query.trackId) else { return nil }
        guard let encoded = trackId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "\(baseURL)/\(encoded)") else {
            throw LyricsProviderError.invalidURL("\(baseURL)/\(trackId)")
        }

        var headers: [String: String] = ["Accept": "application/json"]
        if let key = apiKeyProvider()?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            headers["Authorization"] = "Bearer \(key)"
        }

        let response = try await httpClient.get(url: url, headers: headers)
        if response.statusCode == 404 {
            return nil
        }
        guard response.statusCode == 200 else {
            throw LyricsProviderError.providerDown(id: id, reason: "HTTP \(response.statusCode)")
        }
        return Self.parseResponse(data: response.body, durationMs: query.durationMs)
    }

    /// Parses a Spicy Lyrics v1 JSON payload into a `LyricsTimeline`.
    public static func parseResponse(data: Data, durationMs: Int64 = 0) -> LyricsTimeline? {
        guard !data.isEmpty,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        let payload = (root["data"] as? [String: Any]) ?? root
        let typeStr = (stringValue(payload, keys: ["Type", "type"]) ?? "").lowercased()
        guard let content = (payload["Content"] as? [[String: Any]])
                ?? (payload["content"] as? [[String: Any]])
                ?? (payload["Lines"] as? [[String: Any]])
                ?? (payload["lines"] as? [[String: Any]]),
              !content.isEmpty else {
            return nil
        }

        let inSeconds = detectSecondsScale(content: content, durationMs: durationMs)
        var lines: [LyricsLine] = []
        var hasWordSync = false
        var groupCounter = 0

        for item in content {
            let itemType = (stringValue(item, keys: ["Type", "type"]) ?? "").lowercased()
            if itemType == "gap" || itemType == "instrumental" { continue }

            let oppositeAligned: Bool
            if let opp = boolValue(item, keys: ["OppositeAligned", "oppositeAligned"]) {
                oppositeAligned = opp
            } else if let voice = intValue(item, keys: ["voice"]) {
                oppositeAligned = voice >= 2
            } else {
                oppositeAligned = false
            }

            let lead = (item["Lead"] as? [String: Any]) ?? (item["lead"] as? [String: Any]) ?? item
            let syllables = (lead["Syllables"] as? [[String: Any]])
                ?? (lead["syllables"] as? [[String: Any]])
                ?? (lead["Words"] as? [[String: Any]])
                ?? (lead["words"] as? [[String: Any]])

            let leadWords: [LyricsWord]
            let lineStart: Int64
            let lineEnd: Int64
            let isLineTimed: Bool

            if let syllables, !syllables.isEmpty {
                let parsed = parseSyllables(syllables, inSeconds: inSeconds)
                guard !parsed.words.isEmpty else { continue }
                leadWords = parsed.words
                lineStart = parsed.startMs
                lineEnd = parsed.endMs
                isLineTimed = false
                hasWordSync = true
            } else {
                guard let rawText = stringValue(lead, keys: ["Text", "text"])?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !rawText.isEmpty else { continue }
                let s = readTimeMs(lead, keys: ["StartTime", "startTime", "startMs", "time"], inSeconds: inSeconds)
                let e = max(s, readTimeMs(lead, keys: ["EndTime", "endTime", "endMs", "end"], inSeconds: inSeconds))
                leadWords = [LyricsWord(text: rawText, startMs: s, endMs: e)]
                lineStart = s
                lineEnd = e
                isLineTimed = true
            }

            let translation = stringValue(item, keys: ["Translation", "translation"])?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let groupId = groupCounter
            groupCounter += 1

            lines.append(LyricsLine(
                words: leadWords,
                startMs: lineStart,
                endMs: lineEnd,
                role: .lead,
                groupId: groupId,
                oppositeAligned: oppositeAligned,
                lineTimed: isLineTimed,
                translation: (translation?.isEmpty == false) ? translation : nil
            ))

            if let bgArray = (item["Background"] as? [[String: Any]]) ?? (item["background"] as? [[String: Any]]),
               !bgArray.isEmpty,
               let bgLine = parseBackground(bgArray, inSeconds: inSeconds, groupId: groupId, oppositeAligned: oppositeAligned) {
                lines.append(bgLine)
            }
        }

        guard !lines.isEmpty else { return nil }
        let synced = typeStr != "static" && lines.contains { $0.startMs > 0 || !$0.lineTimed }
        let syncType: LyricsSyncType = !synced ? .static : (hasWordSync ? .syllable : .line)
        let language = stringValue(payload, keys: ["Language", "language"])?.trimmingCharacters(in: .whitespacesAndNewlines)
        return LyricsTimeline(
            lines: lines,
            syncType: syncType,
            provider: "Spicy Lyrics",
            language: (language?.isEmpty == false) ? language : nil
        )
    }

    private static func parseSyllables(
        _ array: [[String: Any]],
        inSeconds: Bool
    ) -> (words: [LyricsWord], startMs: Int64, endMs: Int64) {
        var words: [LyricsWord] = []
        var earliest = Int64.max
        var latest: Int64 = 0
        var previousPartOfWord = false
        var previousEndedWithSpace = true

        for obj in array {
            guard let raw = stringValue(obj, keys: ["Text", "text"]), !raw.isEmpty else { continue }
            let startMs = readTimeMs(obj, keys: ["StartTime", "startTime", "startMs", "time"], inSeconds: inSeconds)
            let rawEnd = readTimeMs(obj, keys: ["EndTime", "endTime", "endMs", "end"], inSeconds: inSeconds)
            let endMs: Int64
            if rawEnd > startMs {
                endMs = rawEnd
            } else {
                let dur = readTimeMs(obj, keys: ["Duration", "duration", "durationMs", "dur"], inSeconds: inSeconds)
                endMs = dur > 0 ? LyricsTimeMath.clampedAdd(startMs, dur) : startMs
            }

            let partOfWord = boolValue(obj, keys: ["PartOfWord", "partOfWord", "IsPartOfWord", "isPartOfWord"]) ?? false
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else {
                previousEndedWithSpace = true
                continue
            }
            let glued = !words.isEmpty && (previousPartOfWord || (!previousEndedWithSpace && raw.first != " "))
            words.append(LyricsWord(
                text: trimmed,
                startMs: startMs,
                endMs: endMs,
                isPartOfWord: glued
            ))
            earliest = min(earliest, startMs)
            latest = max(latest, endMs)
            previousPartOfWord = partOfWord
            previousEndedWithSpace = !partOfWord
        }

        let start = earliest == Int64.max ? 0 : earliest
        return (words, start, max(start, latest))
    }

    private static func parseBackground(
        _ array: [[String: Any]],
        inSeconds: Bool,
        groupId: Int,
        oppositeAligned: Bool
    ) -> LyricsLine? {
        var words: [LyricsWord] = []
        var earliest = Int64.max
        var latest: Int64 = 0

        for bg in array {
            let syls = (bg["Syllables"] as? [[String: Any]])
                ?? (bg["syllables"] as? [[String: Any]])
                ?? (bg["Words"] as? [[String: Any]])
                ?? (bg["words"] as? [[String: Any]])
            if let syls, !syls.isEmpty {
                let parsed = parseSyllables(syls, inSeconds: inSeconds)
                for w in parsed.words {
                    let clean = w.text.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty {
                        words.append(LyricsWord(
                            text: clean,
                            startMs: w.startMs,
                            endMs: w.endMs,
                            isPartOfWord: w.isPartOfWord
                        ))
                        earliest = min(earliest, w.startMs)
                        latest = max(latest, w.endMs)
                    }
                }
            } else if let raw = stringValue(bg, keys: ["Text", "text"]) {
                var clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if clean.hasPrefix("(") && clean.hasSuffix(")") && clean.count >= 2 {
                    clean = String(clean.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if !clean.isEmpty {
                    let s = readTimeMs(bg, keys: ["StartTime", "startTime", "startMs", "time"], inSeconds: inSeconds)
                    let e = max(s, readTimeMs(bg, keys: ["EndTime", "endTime", "endMs", "end"], inSeconds: inSeconds))
                    words.append(LyricsWord(text: clean, startMs: s, endMs: e))
                    earliest = min(earliest, s)
                    latest = max(latest, e)
                }
            }
        }

        guard !words.isEmpty else { return nil }
        let start = earliest == Int64.max ? 0 : earliest
        return LyricsLine(
            words: words,
            startMs: start,
            endMs: max(start, latest),
            role: .background,
            groupId: groupId,
            oppositeAligned: oppositeAligned
        )
    }

    private static func detectSecondsScale(content: [[String: Any]], durationMs: Int64) -> Bool {
        var maxVal = 0.0
        var hasFraction = false
        let unitlessKeys = ["StartTime", "startTime", "EndTime", "endTime", "time", "end"]
        func inspect(_ obj: [String: Any]) {
            for key in unitlessKeys {
                guard let v = doubleValue(obj, key: key), v.isFinite, v >= 0 else { continue }
                maxVal = max(maxVal, v)
                if abs(v - v.rounded()) > 1e-4 {
                    hasFraction = true
                }
            }
        }
        for item in content {
            let lead = (item["Lead"] as? [String: Any]) ?? (item["lead"] as? [String: Any]) ?? item
            inspect(lead)
            let syls = (lead["Syllables"] as? [[String: Any]])
                ?? (lead["syllables"] as? [[String: Any]])
                ?? (lead["Words"] as? [[String: Any]])
                ?? (lead["words"] as? [[String: Any]])
            if let syls {
                for syl in syls {
                    inspect(syl)
                }
            }
        }
        if hasFraction { return true }
        guard maxVal > 0 else { return false }
        if durationMs > 0 {
            let durationSec = Double(durationMs) / 1_000.0
            return maxVal <= durationSec * 1.25 && maxVal < Double(durationMs) * 0.1
        }
        return false
    }

    private static let explicitMillisecondKeys: Set<String> = ["startMs", "endMs", "durationMs"]

    private static func readTimeMs(_ obj: [String: Any], keys: [String], inSeconds: Bool) -> Int64 {
        for key in keys {
            guard let v = doubleValue(obj, key: key), v.isFinite, v > 0 else { continue }
            if explicitMillisecondKeys.contains(key) {
                if let ms = LyricsTimeMath.safeMs(fromMilliseconds: v) {
                    return ms
                }
                return 0
            }
            if let ms = inSeconds
                ? LyricsTimeMath.safeMs(fromSeconds: v)
                : LyricsTimeMath.safeMs(fromMilliseconds: v) {
                return ms
            }
            return 0
        }
        return 0
    }

    private static func stringValue(_ obj: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let s = obj[key] as? String, !s.isEmpty { return s }
        }
        return nil
    }

    private static func boolValue(_ obj: [String: Any], keys: [String]) -> Bool? {
        for key in keys {
            if let b = obj[key] as? Bool { return b }
        }
        return nil
    }

    private static func intValue(_ obj: [String: Any], keys: [String]) -> Int? {
        for key in keys {
            if let i = obj[key] as? Int { return i }
            if let n = obj[key] as? NSNumber { return n.intValue }
        }
        return nil
    }

    private static func doubleValue(_ obj: [String: Any], key: String) -> Double? {
        if let d = obj[key] as? Double { return d }
        if let i = obj[key] as? Int { return Double(i) }
        if let n = obj[key] as? NSNumber { return n.doubleValue }
        return nil
    }
}

// MARK: - AMLL TTML DB Provider

/// Community-made syllable-synced TTML lyrics from AMLL TTML DB on GitHub
/// (mirrors Android `LyricsApi.fromAmll`).
public struct AMLLLyricsProvider: LyricsProvider {
    public static let defaultBaseURL = "https://raw.githubusercontent.com/amll-dev/amll-ttml-db/main"

    public let id = "amll"
    public let displayName = "AMLL TTML DB"
    public let supportsWordSync = true

    private let httpClient: any LyricsHTTPClient
    private let baseURL: String
    private let folder: String

    public init(
        httpClient: any LyricsHTTPClient = URLSessionLyricsHTTPClient(),
        baseURL: String = AMLLLyricsProvider.defaultBaseURL,
        folder: String = "spotify-lyrics"
    ) {
        self.httpClient = httpClient
        self.baseURL = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        self.folder = folder
    }

    public func supports(query: LyricsTrackQuery) -> Bool {
        guard let trackId = extractSpotifyTrackID(from: query.trackId) else { return false }
        return trackId.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) }
    }

    public func fetchLyrics(for query: LyricsTrackQuery) async throws -> LyricsTimeline? {
        guard let trackId = extractSpotifyTrackID(from: query.trackId),
              trackId.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) }) else {
            return nil
        }
        guard let url = URL(string: "\(baseURL)/\(folder)/\(trackId).ttml") else {
            throw LyricsProviderError.invalidURL("\(baseURL)/\(folder)/\(trackId).ttml")
        }
        let response = try await httpClient.get(url: url, headers: [:])
        if response.statusCode == 404 { return nil }
        guard response.statusCode == 200 else {
            throw LyricsProviderError.providerDown(id: id, reason: "HTTP \(response.statusCode)")
        }
        guard let xml = String(data: response.body, encoding: .utf8) else { return nil }
        return LyricsTTMLParser.parse(xml, provider: displayName)
    }
}

// MARK: - LRCMux Provider

/// Word-timed lyrics aggregator (`https://api.lrcmux.dev/get`) with track/version validation
/// (mirrors Android `LrcMuxLyrics`).
public struct LrcMuxLyricsProvider: LyricsProvider {
    public static let defaultBaseURL = "https://api.lrcmux.dev"

    public let id = "lrcmux"
    public let displayName = "LRCMux"
    public let supportsWordSync = true

    private let httpClient: any LyricsHTTPClient
    private let baseURL: String

    public init(
        httpClient: any LyricsHTTPClient = URLSessionLyricsHTTPClient(),
        baseURL: String = LrcMuxLyricsProvider.defaultBaseURL
    ) {
        self.httpClient = httpClient
        self.baseURL = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
    }

    public func fetchLyrics(for query: LyricsTrackQuery) async throws -> LyricsTimeline? {
        let title = query.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = query.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !artist.isEmpty else { return nil }

        guard var components = URLComponents(string: "\(baseURL)/get") else {
            throw LyricsProviderError.invalidURL("\(baseURL)/get")
        }
        components.queryItems = [
            URLQueryItem(name: "artist", value: artist),
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "duration", value: String(max(0, query.durationMs / 1000))),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "level", value: "word"),
        ]
        guard let url = components.url else {
            throw LyricsProviderError.invalidURL("\(baseURL)/get")
        }

        let response = try await httpClient.get(url: url, headers: ["Accept": "application/json"])
        if response.statusCode == 404 { return nil }
        guard response.statusCode == 200 else {
            throw LyricsProviderError.providerDown(id: id, reason: "HTTP \(response.statusCode)")
        }
        return Self.parseResponse(data: response.body, query: query)
    }

    /// Parses an LRCMux JSON response, rejecting mismatched tracks or remix/live versions.
    public static func parseResponse(data: Data, query: LyricsTrackQuery) -> LyricsTimeline? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }

        if let track = root["track"] as? [String: Any] {
            let candTitle = (track["title"] as? String) ?? ""
            let candAlbum = (track["album"] as? String) ?? ""
            let candArtist = (track["artist"] as? String) ?? ""
            let candDurationSec = (track["duration"] as? NSNumber)?.doubleValue ?? 0.0
            let candDurationMs = LyricsTimeMath.safeMs(fromSeconds: candDurationSec) ?? 0

            let theirs = [candTitle, candAlbum].filter { !$0.isEmpty }.joined(separator: " ")
            let ours = [query.title, query.album ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
            if !theirs.isEmpty && LyricsVersions.otherVersion(theirs: theirs, ours: ours) {
                return nil
            }

            let effectiveTitle = candTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? query.title : candTitle
            let effectiveArtist = candArtist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? query.artist : candArtist
            if !LyricsMatch.sameSong(
                candidateTitle: effectiveTitle,
                candidateArtist: effectiveArtist,
                candidateDurationMs: candDurationMs,
                title: query.title,
                artist: query.artist,
                durationMs: query.durationMs
            ) {
                return nil
            }
        }

        guard let rawLines = root["lines"] as? [[String: Any]], !rawLines.isEmpty else {
            return nil
        }

        let origin = ((root["meta"] as? [String: Any])?["source"] as? [String: Any])?["name"] as? String
        let providerName = (origin?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? "LRCMux · \(origin!)"
            : "LRCMux"

        // Decide ms vs seconds once for the entire response using both line and word timestamps.
        var maxTime = 0.0
        var hasFraction = false
        func sampleTime(_ value: Double) {
            guard value.isFinite, value >= 0 else { return }
            maxTime = max(maxTime, value)
            if abs(value - value.rounded()) > 1e-4 {
                hasFraction = true
            }
        }
        for line in rawLines {
            if let s = (line["start"] as? NSNumber)?.doubleValue { sampleTime(s) }
            if let e = (line["end"] as? NSNumber)?.doubleValue { sampleTime(e) }
            if let rawWords = line["words"] as? [[String: Any]] {
                for word in rawWords {
                    if let s = (word["start"] as? NSNumber)?.doubleValue { sampleTime(s) }
                    if let e = (word["end"] as? NSNumber)?.doubleValue { sampleTime(e) }
                }
            }
        }
        let inSeconds: Bool
        if hasFraction {
            inSeconds = true
        } else if query.durationMs > 0 {
            let durationSec = Double(query.durationMs) / 1_000.0
            inSeconds = maxTime > 0 && maxTime <= durationSec * 1.25 && maxTime < Double(query.durationMs) * 0.1
        } else {
            inSeconds = maxTime > 0 && maxTime <= 1_000.0
        }

        var lines: [LyricsLine] = []
        var anyTimed = false
        var anyWordTimed = false
        var groupCounter = 0

        for line in rawLines {
            let lineText = (line["text"] as? String) ?? ""
            let rawWords = line["words"] as? [[String: Any]]
            let parsedWords = parseWords(rawWords, lineText: lineText, inSeconds: inSeconds)
            let explicitStart = (line["start"] as? NSNumber).flatMap {
                inSeconds
                    ? LyricsTimeMath.safeMs(fromSeconds: $0.doubleValue)
                    : LyricsTimeMath.safeMs(fromMilliseconds: $0.doubleValue)
            }
            let explicitEnd = (line["end"] as? NSNumber).flatMap {
                inSeconds
                    ? LyricsTimeMath.safeMs(fromSeconds: $0.doubleValue)
                    : LyricsTimeMath.safeMs(fromMilliseconds: $0.doubleValue)
            }

            if let parsedWords, !parsedWords.isEmpty {
                let s = explicitStart ?? parsedWords[0].startMs
                let e = max(explicitEnd ?? 0, parsedWords.last?.endMs ?? s)
                lines.append(LyricsLine(
                    words: parsedWords,
                    startMs: s,
                    endMs: e,
                    role: .lead,
                    groupId: groupCounter,
                    lineTimed: false
                ))
                groupCounter += 1
                anyTimed = true
                anyWordTimed = true
            } else {
                let trimmed = lineText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let s = explicitStart ?? 0
                let e = max(s, explicitEnd ?? s)
                if explicitStart != nil { anyTimed = true }
                lines.append(LyricsLine(
                    words: [LyricsWord(text: trimmed, startMs: s, endMs: e)],
                    startMs: s,
                    endMs: e,
                    role: .lead,
                    groupId: groupCounter,
                    lineTimed: true
                ))
                groupCounter += 1
            }
        }

        guard !lines.isEmpty else { return nil }
        if !anyTimed {
            let plainLines = lines.map { line in
                LyricsLine(
                    words: [LyricsWord(text: line.fullText, startMs: 0, endMs: 0)],
                    startMs: 0,
                    endMs: 0
                )
            }
            return LyricsTimeline(lines: plainLines, syncType: .static, provider: providerName)
        }
        return LyricsTimeline(
            lines: lines,
            syncType: anyWordTimed ? .syllable : .line,
            provider: providerName
        )
    }

    private static func parseWords(
        _ array: [[String: Any]]?,
        lineText: String,
        inSeconds: Bool
    ) -> [LyricsWord]? {
        guard let array, !array.isEmpty else { return nil }
        var raw: [(text: String, startMs: Int64, endMs: Int64)] = []
        for item in array {
            guard let text = item["text"] as? String, !text.isEmpty,
                  let s = (item["start"] as? NSNumber)?.doubleValue,
                  let e = (item["end"] as? NSNumber)?.doubleValue,
                  let startMs = inSeconds
                    ? LyricsTimeMath.safeMs(fromSeconds: s)
                    : LyricsTimeMath.safeMs(fromMilliseconds: s),
                  let rawEndMs = inSeconds
                    ? LyricsTimeMath.safeMs(fromSeconds: e)
                    : LyricsTimeMath.safeMs(fromMilliseconds: e) else {
                continue
            }
            let endMs = max(startMs, rawEndMs)
            raw.append((text, startMs, endMs))
        }
        guard !raw.isEmpty else { return nil }

        let gluedText = raw.map(\.text).joined()
        let spacedText = raw.map(\.text).joined(separator: " ")
        let trimmedLine = lineText.trimmingCharacters(in: .whitespacesAndNewlines)
        let wordsNeedSpaces = !trimmedLine.isEmpty && gluedText != trimmedLine && spacedText == trimmedLine

        var words: [LyricsWord] = []
        var prevEndedWithSpace = true
        for item in raw {
            let trimmed = item.text.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else {
                prevEndedWithSpace = true
                continue
            }
            let startsWithSpace = item.text.first?.isWhitespace == true
            let isPartOfWord = !wordsNeedSpaces && !words.isEmpty && !prevEndedWithSpace && !startsWithSpace
            words.append(LyricsWord(
                text: trimmed,
                startMs: item.startMs,
                endMs: item.endMs,
                isPartOfWord: isPartOfWord
            ))
            prevEndedWithSpace = wordsNeedSpaces || item.text.last?.isWhitespace == true
        }
        return words.isEmpty ? nil : words
    }
}

// MARK: - Unison Provider

/// Community-synced lyrics from Unison (`https://unison.boidu.dev`), supporting TTML, LRC, and plain
/// text using only title and artist (mirrors Android `UnisonLyrics`).
public struct UnisonLyricsProvider: LyricsProvider {
    public static let defaultBaseURL = "https://unison.boidu.dev"

    public let id = "unison"
    public let displayName = "Unison"
    public let supportsWordSync = true

    private let httpClient: any LyricsHTTPClient
    private let baseURL: String

    public init(
        httpClient: any LyricsHTTPClient = URLSessionLyricsHTTPClient(),
        baseURL: String = UnisonLyricsProvider.defaultBaseURL
    ) {
        self.httpClient = httpClient
        self.baseURL = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
    }

    public func fetchLyrics(for query: LyricsTrackQuery) async throws -> LyricsTimeline? {
        let title = query.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = query.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !artist.isEmpty else { return nil }

        // 1. Search -> detail by id
        if let searchURL = buildURL(path: "/lyrics/search", items: [URLQueryItem(name: "q", value: "\(artist) \(title)")]) {
            let searchResp = try await httpClient.get(url: searchURL, headers: ["Accept": "application/json"])
            if searchResp.statusCode == 200,
               let root = (try? JSONSerialization.jsonObject(with: searchResp.body)) as? [String: Any],
               let entries = root["data"] as? [[String: Any]],
               let hit = entries.first(where: { Self.matches($0, title: title, artist: artist) }),
               let hitId = (hit["id"] as? String) ?? (hit["id"] as? NSNumber)?.stringValue,
               !hitId.isEmpty,
               let encodedId = hitId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
               let detailURL = URL(string: "\(baseURL)/lyrics/\(encodedId)") {
                let detailResp = try await httpClient.get(url: detailURL, headers: ["Accept": "application/json"])
                if detailResp.statusCode == 200,
                   let detailRoot = (try? JSONSerialization.jsonObject(with: detailResp.body)) as? [String: Any],
                   let dataObj = detailRoot["data"] as? [String: Any],
                   let timeline = Self.lyricsOf(dataObj, songDurationMs: query.durationMs) {
                    return timeline
                }
            } else if searchResp.statusCode >= 500 {
                throw LyricsProviderError.providerDown(id: id, reason: "HTTP \(searchResp.statusCode)")
            }
        }

        // 2. Direct fallback lookup
        guard let directURL = buildURL(path: "/lyrics", items: [
            URLQueryItem(name: "song", value: title),
            URLQueryItem(name: "artist", value: artist),
        ]) else {
            return nil
        }
        let directResp = try await httpClient.get(url: directURL, headers: ["Accept": "application/json"])
        if directResp.statusCode == 404 { return nil }
        guard directResp.statusCode == 200 else {
            throw LyricsProviderError.providerDown(id: id, reason: "HTTP \(directResp.statusCode)")
        }
        guard let root = (try? JSONSerialization.jsonObject(with: directResp.body)) as? [String: Any],
              let dataObj = root["data"] as? [String: Any],
              Self.matches(dataObj, title: title, artist: artist) else {
            return nil
        }
        return Self.lyricsOf(dataObj, songDurationMs: query.durationMs)
    }

    public static func matches(_ entry: [String: Any], title: String, artist: String) -> Bool {
        let songStr = (entry["song"] as? String) ?? ""
        let titleStr = (entry["title"] as? String) ?? ""
        let theirTitle = songStr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? titleStr : songStr
        let theirArtist = (entry["artist"] as? String) ?? ""
        guard !theirTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !theirArtist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        guard LyricsMatch.key(theirTitle) == LyricsMatch.key(title) else { return false }
        let candidate = LyricsMatch.key(theirArtist)
        let wanted = LyricsMatch.key(artist)
        return !candidate.isEmpty && !wanted.isEmpty
            && (candidate == wanted || candidate.contains(wanted) || wanted.contains(candidate))
    }

    public static func lyricsOf(_ dataObj: [String: Any], songDurationMs: Int64 = 0) -> LyricsTimeline? {
        guard let text = dataObj["lyrics"] as? String,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let format = ((dataObj["format"] as? String) ?? "").lowercased()
        return textToLyrics(text: text, format: format, provider: "Unison", songDurationMs: songDurationMs)
    }

    public static func textToLyrics(
        text: String,
        format: String,
        provider: String = "Unison",
        songDurationMs: Int64 = 0
    ) -> LyricsTimeline? {
        let parsed: LyricsTimeline?
        if format == "ttml" || text.range(of: "<tt", options: .caseInsensitive) != nil {
            parsed = LyricsTTMLParser.parse(text, provider: provider)
        } else if format == "lrc" {
            let lrc = LyricsParser.parseLRC(text, provider: provider, songDurationMs: songDurationMs)
            parsed = lrc.isEmpty ? nil : lrc
        } else if format == "plain" || format == "txt" {
            let plain = LyricsParser.parsePlain(text, provider: provider)
            parsed = plain.isEmpty ? nil : plain
        } else if format.isEmpty {
            let auto = LyricsParser.parseAuto(text, provider: provider, songDurationMs: songDurationMs)
            parsed = auto.isEmpty ? nil : auto
        } else {
            // Unsupported format (e.g. YAML)
            parsed = nil
        }
        return parsed.flatMap { $0.isEmpty ? nil : $0 }
    }

    private func buildURL(path: String, items: [URLQueryItem]) -> URL? {
        guard var components = URLComponents(string: baseURL + path) else { return nil }
        components.queryItems = items
        return components.url
    }
}

// MARK: - Helpers

/// Extracts a Spotify track ID from either a bare ID or `spotify:track:<id>`.
/// Returns `nil` for other URI schemes (e.g. `ytmusic:track:...`, `local:...`) so
/// Spotify-only providers do not send invalid lookups or trip circuit breakers.
private func extractSpotifyTrackID(from rawId: String?) -> String? {
    guard let rawId else { return nil }
    let trimmed = rawId.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    if trimmed.contains(":") {
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "spotify", parts[1] == "track" else {
            return nil
        }
        let id = String(parts[2])
        return id.isEmpty ? nil : id
    }
    return trimmed
}

// MARK: - Full Provider Chain Factory

extension LyricsProviderChain {
    /// Default saved-preference check reading `AppSettings` (`UserDefaultsPreferenceStore`) keys
    /// under `astral.pref.settings_prefs.lyrics_source_<id>`.
    public static func defaultSavedPreferenceCheck(
        providerId: String,
        userDefaults: UserDefaults = .standard,
        keyPrefix: String = "astral.pref"
    ) -> Bool {
        let storageKey = "\(keyPrefix).settings_prefs.lyrics_source_\(providerId)"
        if userDefaults.object(forKey: storageKey) != nil {
            return userDefaults.bool(forKey: storageKey)
        }
        return true
    }

    /// Full word-synced-first lyrics provider chain:
    /// AMLL TTML DB -> LRCMux -> Unison -> LRCLIB (plus Spicy Lyrics when an API key is configured).
    /// Respects saved lyrics-source preferences before issuing any network request.
    public static func fullChain(
        httpClient: any LyricsHTTPClient = URLSessionLyricsHTTPClient(),
        spicyAPIKeyProvider: @escaping @Sendable () -> String? = { nil },
        isProviderEnabled: (@Sendable (String) -> Bool)? = nil
    ) -> LyricsProviderChain {
        let enabledCheck: @Sendable (String) -> Bool = { providerId in
            if providerId == "spicy" {
                let key = spicyAPIKeyProvider()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !key.isEmpty else { return false }
            }
            if let isProviderEnabled {
                return isProviderEnabled(providerId)
            }
            return Self.defaultSavedPreferenceCheck(providerId: providerId)
        }
        return LyricsProviderChain(
            providers: [
                AMLLLyricsProvider(httpClient: httpClient),
                LrcMuxLyricsProvider(httpClient: httpClient),
                UnisonLyricsProvider(httpClient: httpClient),
                LrcLibLyricsProvider(httpClient: httpClient),
                SpicyLyricsProvider(httpClient: httpClient, apiKeyProvider: spicyAPIKeyProvider),
            ],
            isProviderEnabled: enabledCheck
        )
    }
}
