// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: base/app/.../data/api/LyricsMatch.kt, LyricsVersions.kt,
// and LyricsApi.kt (parseTtml).
// Pure Swift (Foundation only, iOS 15+ / iOS 16+ / macOS 12+ compatible).

import Foundation

// MARK: - Title / Artist Matching & Version Filtering

/// Accent- and punctuation-insensitive title/artist comparison matching Android `LyricsMatch`.
public enum LyricsMatch {
    private static let notWordRegex = try! NSRegularExpression(pattern: #"[^\p{L}\p{N}\p{M}]+"#)

    /// Lowercases `value`, strips combining accents (`U+0300...U+036F`, preserving kana voicing
    /// marks and Hangul jamo), and folds non-decomposing Latin letters (`ß`, `æ`, `œ`, `ø`, `đ`, `ł`).
    public static func fold(_ value: String) -> String {
        let nfd = value.decomposedStringWithCanonicalMapping
        var stripped = String.UnicodeScalarView()
        stripped.reserveCapacity(nfd.unicodeScalars.count)
        for scalar in nfd.unicodeScalars {
            if scalar.value >= 0x0300 && scalar.value <= 0x036F {
                continue
            }
            stripped.append(scalar)
        }
        let plain = String(stripped).precomposedStringWithCanonicalMapping
        return plain
            .lowercased()
            .replacingOccurrences(of: "ß", with: "ss")
            .replacingOccurrences(of: "æ", with: "ae")
            .replacingOccurrences(of: "œ", with: "oe")
            .replacingOccurrences(of: "ø", with: "o")
            .replacingOccurrences(of: "đ", with: "dj")
            .replacingOccurrences(of: "ł", with: "l")
    }

    /// Folded letters and digits of `value` only.
    public static func key(_ value: String) -> String {
        fold(value).filter { $0.isLetter || $0.isNumber }
    }

    /// Returns `true` when `lhs` and `rhs` represent the same artist (same folded letters or same
    /// set of words in any order, e.g. `"Hi Lee"` vs `"Lee Hi"`).
    public static func sameArtist(_ lhs: String, _ rhs: String) -> Bool {
        let ka = key(lhs)
        guard !ka.isEmpty else { return false }
        if ka == key(rhs) {
            return true
        }
        return wordSet(lhs) == wordSet(rhs)
    }

    /// Checks whether a candidate track matches the requested track metadata.
    public static func sameSong(
        candidateTitle: String,
        candidateArtist: String,
        candidateDurationMs: Int64,
        title: String,
        artist: String,
        durationMs: Int64,
        maxDurationDeltaMs: Int64 = 3_500
    ) -> Bool {
        let kCandTitle = key(candidateTitle)
        let kTitle = key(title)
        guard !kCandTitle.isEmpty, !kTitle.isEmpty else { return false }
        guard kCandTitle == kTitle || kCandTitle.contains(kTitle) || kTitle.contains(kCandTitle) else {
            return false
        }
        let artistMatches = sameArtist(candidateArtist, artist)
            || key(candidateArtist).contains(key(artist))
            || key(artist).contains(key(candidateArtist))
        guard artistMatches else { return false }
        if durationMs > 0 && candidateDurationMs > 0 {
            if abs(candidateDurationMs - durationMs) > maxDurationDeltaMs {
                return false
            }
        }
        return true
    }

    private static func wordSet(_ value: String) -> Set<String> {
        let folded = fold(value)
        let ns = folded as NSString
        let matches = notWordRegex.matches(in: folded, range: NSRange(location: 0, length: ns.length))
        var tokens: Set<String> = []
        var cursor = 0
        for m in matches {
            if m.range.location > cursor {
                let piece = ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
                if !piece.isEmpty { tokens.insert(piece) }
            }
            cursor = m.range.location + m.range.length
        }
        if cursor < ns.length {
            let tail = ns.substring(from: cursor)
            if !tail.isEmpty { tokens.insert(tail) }
        }
        return tokens
    }
}

/// Detects when a catalogue entry names a different recording (remix, live, acoustic, sped up)
/// that the requested track does not (mirrors Android `LyricsVersions`).
public enum LyricsVersions {
    private static let sameRecordingRegex = try! NSRegularExpression(
        pattern: #"deluxe|expanded|edition|taylor|explicit|clean|remaster|anniversary|original|album|single"#,
        options: [.caseInsensitive]
    )
    private static let versionRegex = try! NSRegularExpression(
        pattern: #"\b(?:ver(?:sion)?\b\.?|remix|live|acoustic|instrumental|inst\.|sped up|slowed|tv size|demo)"#,
        options: [.caseInsensitive]
    )
    private static let bracketedRegex = try! NSRegularExpression(
        pattern: #"[(\[\{].*?[)\]\}]"#
    )

    /// Returns `true` when `theirs` names a recording variant (in brackets or after `" - "`)
    /// that `ours` does not mention.
    public static func otherVersion(theirs: String, ours: String) -> Bool {
        let nsTheirs = theirs as NSString
        var extras: [String] = bracketedRegex
            .matches(in: theirs, range: NSRange(location: 0, length: nsTheirs.length))
            .map { nsTheirs.substring(with: $0.range) }

        if let dashRange = theirs.range(of: " - ") {
            let afterDash = String(theirs[dashRange.upperBound...])
            if !afterDash.isEmpty {
                extras.append(afterDash)
            }
        }

        let oursLower = ours.lowercased()
        for extra in extras {
            let nsExtra = extra as NSString
            let extraRange = NSRange(location: 0, length: nsExtra.length)
            if sameRecordingRegex.firstMatch(in: extra, range: extraRange) != nil {
                continue
            }
            let versionMatches = versionRegex.matches(in: extra, range: extraRange)
            for match in versionMatches {
                let token = nsExtra.substring(with: match.range).lowercased()
                if !oursLower.contains(token) {
                    return true
                }
            }
        }
        return false
    }
}

// MARK: - Checked Lyric Timestamp Math

/// Shared checked timestamp conversion and arithmetic helpers for all lyrics parsers/providers.
/// Rejects NaN, infinity, negative values, and values beyond 24 hours so malformed third-party
/// timing data can never trap with an `Int64` overflow.
enum LyricsTimeMath {
    /// 24 hours in milliseconds — upper bound for any valid track/podcast lyric timestamp.
    static let maxTimestampMs: Int64 = 86_400_000
    static let maxTimestampSeconds: Double = Double(maxTimestampMs) / 1_000.0

    static func safeMs(fromSeconds seconds: Double) -> Int64? {
        guard seconds.isFinite, seconds >= 0.0, seconds <= maxTimestampSeconds else {
            return nil
        }
        return Int64((seconds * 1_000.0).rounded())
    }

    static func safeMs(fromMilliseconds ms: Double) -> Int64? {
        guard ms.isFinite, ms >= 0.0, ms <= Double(maxTimestampMs) else {
            return nil
        }
        return Int64(ms.rounded())
    }

    static func clampedAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        if overflow {
            return rhs >= 0 ? maxTimestampMs : 0
        }
        return min(max(0, sum), maxTimestampMs)
    }

    static func clampedSubtract(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (diff, overflow) = lhs.subtractingReportingOverflow(rhs)
        if overflow {
            return rhs < 0 ? maxTimestampMs : 0
        }
        return min(max(0, diff), maxTimestampMs)
    }
}

// MARK: - Apple Music / AMLL TTML Parser (ported from LyricsApi.parseTtml)

/// Parses Apple Music / AMLL / Unison TTML XML documents into a `LyricsTimeline`.
/// Supports word-timed `<span>` elements, glued syllables (`isPartOfWord`), `ttm:agent` duet
/// alignment, `ttm:role="x-bg"` timed backing vocals, and head/inline translations & romanizations.
public enum LyricsTTMLParser {
    private static let multiSpaceRegex = try! NSRegularExpression(pattern: #"\s+"#)

    /// Parses a TTML XML string into a `LyricsTimeline`, or returns `nil` if empty or invalid.
    public static func parse(_ xml: String, provider: String? = nil) -> LyricsTimeline? {
        guard let data = xml.data(using: .utf8), !data.isEmpty else { return nil }
        let delegate = TTMLParserDelegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.shouldReportNamespacePrefixes = false
        parser.delegate = delegate
        guard parser.parse() else { return nil }
        return delegate.buildTimeline(provider: provider)
    }

    /// Parses TTML clock expressions (`"11.859"`, `"1:02.345"`, `"00:01:02.345"`, `"12.3s"`) to ms.
    /// Returns `-1` when blank, invalid, negative, or beyond realistic duration bounds.
    public static func parseClockMs(_ value: String?) -> Int64 {
        guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return -1
        }
        let cleaned = raw.hasSuffix("s") ? String(raw.dropLast()) : raw
        let parts = cleaned.split(separator: ":", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 3 else { return -1 }
        var totalSeconds = 0.0
        for part in parts {
            guard let numeric = Double(part), numeric.isFinite, numeric >= 0.0 else { return -1 }
            totalSeconds = totalSeconds * 60.0 + numeric
            guard totalSeconds.isFinite, totalSeconds <= LyricsTimeMath.maxTimestampSeconds else { return -1 }
        }
        return LyricsTimeMath.safeMs(fromSeconds: totalSeconds) ?? -1
    }

    fileprivate static func tidy(_ text: String) -> String {
        let ns = text as NSString
        let collapsed = multiSpaceRegex.stringByReplacingMatches(
            in: text,
            range: NSRange(location: 0, length: ns.length),
            withTemplate: " "
        )
        return collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    fileprivate static func stripOuterParens(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("(") && s.hasSuffix(")") && s.count >= 2 {
            s = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s
    }

    fileprivate static func voiceNumber(from agent: String?) -> Int? {
        guard let agent else { return nil }
        let digits = agent.filter(\.isNumber)
        guard let num = Int(digits), num > 0 else { return nil }
        return num
    }
}

private final class TTMLParserDelegate: NSObject, XMLParserDelegate {
    private struct RawSpan {
        var startMs: Int64
        var endMs: Int64
        var text: String
    }

    // Head state
    private var inBody = false
    private var headTranslation: [String: String] = [:]
    private var headRoman: [String: String] = [:]
    private var translationLanguage: String?
    private var headKind = 0 // 1 = translation, 2 = transliteration, -1 = skip duplicate
    private var headSeenTr = false
    private var headSeenRo = false
    private var headKey: String?
    private var headText = ""
    private var headSkipDepth = 0

    // Body / <p> state
    private var lines: [LyricsLine] = []
    private var groupCounter = 0
    private var inParagraph = false
    private var lineStartMs: Int64 = -1
    private var lineEndMs: Int64 = -1
    private var lineKey: String?
    private var lineAgent: String?
    private var lineVoice: Int?

    private var leadSpans: [RawSpan] = []
    private var leadPlain = ""
    private var leadPrefix = ""
    private var activeWordStart: Int64 = -1
    private var activeWordEnd: Int64 = 0
    private var activeWordText = ""

    private var activeRole: String?
    private var roleDepth = 0
    private var bgSpans: [RawSpan] = []
    private var bgPlain = ""
    private var bgWordStart: Int64 = -1
    private var bgWordEnd: Int64 = 0
    private var bgWordText = ""
    private var bgContainerStart: Int64 = -1
    private var bgContainerEnd: Int64 = 0

    private var inlineTranslation = ""
    private var inlineRoman = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let name = elementName.lowercased()
        if name == "body" {
            inBody = true
            return
        }

        if !inBody {
            if headKey != nil {
                if headSkipDepth > 0 {
                    headSkipDepth += 1
                } else if attributeDict["ttm:role"]?.hasPrefix("x-") == true {
                    headSkipDepth = 1
                }
            } else if name == "translation" {
                if !headSeenTr {
                    headSeenTr = true
                    headKind = 1
                    translationLanguage = attributeDict["xml:lang"]
                } else {
                    headKind = -1
                }
            } else if name == "transliteration" {
                if !headSeenRo {
                    headSeenRo = true
                    headKind = 2
                } else {
                    headKind = -1
                }
            } else if name == "text" && headKind > 0 {
                headKey = attributeDict["for"]
                headText = ""
                headSkipDepth = 0
            }
            return
        }

        if let role = activeRole {
            roleDepth += 1
            if role == "x-bg" && name == "span" && roleDepth == 2 {
                bgWordStart = LyricsTTMLParser.parseClockMs(attributeDict["begin"])
                bgWordEnd = LyricsTTMLParser.parseClockMs(attributeDict["end"])
                bgWordText = ""
            }
            return
        }

        if let role = attributeDict["ttm:role"], role.hasPrefix("x-") {
            activeRole = role
            roleDepth = 1
            if role == "x-bg" {
                bgContainerStart = LyricsTTMLParser.parseClockMs(attributeDict["begin"])
                bgContainerEnd = LyricsTTMLParser.parseClockMs(attributeDict["end"])
            }
            if role == "x-translation" && translationLanguage == nil {
                translationLanguage = attributeDict["xml:lang"]
            }
            return
        }

        if name == "p" {
            inParagraph = true
            lineStartMs = LyricsTTMLParser.parseClockMs(attributeDict["begin"])
            lineEndMs = LyricsTTMLParser.parseClockMs(attributeDict["end"])
            lineKey = attributeDict.first { $0.key == "key" || $0.key.hasSuffix(":key") }?.value
            lineAgent = attributeDict["ttm:agent"]
            lineVoice = LyricsTTMLParser.voiceNumber(from: lineAgent)
            leadSpans = []
            leadPlain = ""
            leadPrefix = ""
            activeWordStart = -1
            bgSpans = []
            bgPlain = ""
            bgWordStart = -1
            bgContainerStart = -1
            bgContainerEnd = 0
            inlineTranslation = ""
            inlineRoman = ""
        } else if name == "span" && inParagraph {
            activeWordStart = LyricsTTMLParser.parseClockMs(attributeDict["begin"])
            activeWordEnd = LyricsTTMLParser.parseClockMs(attributeDict["end"])
            activeWordText = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if !inBody {
            if headKey != nil && headSkipDepth == 0 {
                headText.append(string)
            }
            return
        }

        guard inParagraph else { return }

        switch activeRole {
        case nil:
            if activeWordStart >= 0 {
                activeWordText.append(string)
            } else if !leadSpans.isEmpty {
                leadSpans[leadSpans.count - 1].text.append(string)
            } else {
                leadPrefix.append(string)
            }
            leadPlain.append(string)

        case "x-bg":
            bgPlain.append(string)
            if bgWordStart >= 0 {
                bgWordText.append(string)
            } else if !bgSpans.isEmpty {
                bgSpans[bgSpans.count - 1].text.append(string)
            }

        case "x-translation":
            inlineTranslation.append(string)

        case "x-roman":
            inlineRoman.append(string)

        default:
            break
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = elementName.lowercased()

        if !inBody {
            if headKey != nil && headSkipDepth > 0 {
                headSkipDepth -= 1
            } else if let currentKey = headKey, name == "text" {
                let text = LyricsTTMLParser.tidy(headText)
                if !text.isEmpty {
                    if headKind == 1 {
                        headTranslation[currentKey] = text
                    } else if headKind == 2 {
                        headRoman[currentKey] = text
                    }
                }
                headKey = nil
            } else if name == "translation" || name == "transliteration" {
                headKind = 0
            }
            return
        }

        if let role = activeRole {
            if role == "x-bg" && roleDepth == 2 && name == "span" && bgWordStart >= 0 {
                bgSpans.append(RawSpan(startMs: bgWordStart, endMs: max(bgWordStart, bgWordEnd), text: bgWordText))
                bgWordStart = -1
            }
            roleDepth -= 1
            if roleDepth == 0 {
                if role == "x-bg" && bgSpans.isEmpty && bgContainerStart >= 0 {
                    let trimmedBg = LyricsTTMLParser.stripOuterParens(LyricsTTMLParser.tidy(bgPlain))
                    if !trimmedBg.isEmpty {
                        bgSpans.append(RawSpan(
                            startMs: bgContainerStart,
                            endMs: max(bgContainerStart, bgContainerEnd),
                            text: trimmedBg
                        ))
                    }
                }
                activeRole = nil
            }
            return
        }

        if name == "span" && activeWordStart >= 0 {
            leadSpans.append(RawSpan(startMs: activeWordStart, endMs: max(activeWordStart, activeWordEnd), text: activeWordText))
            activeWordStart = -1
            return
        }

        if name == "p" && inParagraph {
            finalizeParagraph()
            inParagraph = false
        }
    }

    private func finalizeParagraph() {
        var text = LyricsTTMLParser.tidy(leadPlain)
        var fgWords = convertSpansToWords(leadSpans, stripParens: false)
        var bgWords = convertSpansToWords(bgSpans, stripParens: true)
        var bgText = LyricsTTMLParser.stripOuterParens(LyricsTTMLParser.tidy(bgPlain))

        if text.isEmpty && !bgText.isEmpty {
            text = bgText
            fgWords = bgWords
            bgWords = []
            bgText = ""
        }

        guard !text.isEmpty else { return }

        let trimmedLeadPrefix = LyricsTTMLParser.tidy(leadPrefix)
        if !trimmedLeadPrefix.isEmpty, let firstWord = fgWords.first {
            let prefixStart = lineStartMs >= 0 ? min(lineStartMs, firstWord.startMs) : firstWord.startMs
            let prefixWord = LyricsWord(
                text: trimmedLeadPrefix,
                startMs: prefixStart,
                endMs: max(prefixStart, firstWord.startMs),
                isPartOfWord: false
            )
            fgWords.insert(prefixWord, at: 0)
        }

        let resolvedStart: Int64
        if lineStartMs >= 0 {
            resolvedStart = lineStartMs
        } else if let firstStart = fgWords.first?.startMs {
            resolvedStart = firstStart
        } else {
            return
        }

        let resolvedEnd: Int64
        if lineEndMs > resolvedStart {
            resolvedEnd = max(lineEndMs, fgWords.last?.endMs ?? resolvedStart)
        } else {
            resolvedEnd = fgWords.last?.endMs ?? resolvedStart
        }

        let rawTr = LyricsTTMLParser.tidy(inlineTranslation)
        let candidateTr = rawTr.isEmpty ? (lineKey.flatMap { headTranslation[$0] }) : rawTr
        let translation = candidateTr.flatMap { LyricsMatch.key($0) != LyricsMatch.key(text) ? $0 : nil }

        let rawRo = LyricsTTMLParser.tidy(inlineRoman)
        let candidateRo = rawRo.isEmpty ? (lineKey.flatMap { headRoman[$0] }) : rawRo
        let romanization = candidateRo.flatMap { LyricsMatch.key($0) != LyricsMatch.key(text) ? $0 : nil }

        let oppositeAligned = (lineVoice ?? 1) >= 2
        let groupId = groupCounter
        groupCounter += 1

        let leadWords: [LyricsWord]
        let isLineTimed: Bool
        if !fgWords.isEmpty {
            if let romanization, fgWords.count == 1 {
                let first = fgWords[0]
                leadWords = [LyricsWord(
                    text: first.text,
                    startMs: first.startMs,
                    endMs: first.endMs,
                    isPartOfWord: first.isPartOfWord,
                    romanizedText: romanization
                )]
            } else {
                leadWords = fgWords
            }
            isLineTimed = false
        } else {
            leadWords = [LyricsWord(
                text: text,
                startMs: resolvedStart,
                endMs: resolvedEnd,
                romanizedText: romanization
            )]
            isLineTimed = true
        }

        lines.append(LyricsLine(
            words: leadWords,
            startMs: resolvedStart,
            endMs: resolvedEnd,
            agent: lineAgent,
            role: .lead,
            groupId: groupId,
            oppositeAligned: oppositeAligned,
            lineTimed: isLineTimed,
            translation: translation
        ))

        if !bgText.isEmpty || !bgWords.isEmpty {
            let bStart = bgWords.first?.startMs ?? (bgContainerStart >= 0 ? bgContainerStart : resolvedStart)
            let bEnd = bgWords.last?.endMs ?? max(bStart, bgContainerEnd > 0 ? bgContainerEnd : resolvedEnd)
            let finalBgWords = bgWords.isEmpty
                ? [LyricsWord(text: bgText, startMs: bStart, endMs: bEnd)]
                : bgWords
            lines.append(LyricsLine(
                words: finalBgWords,
                startMs: bStart,
                endMs: bEnd,
                agent: lineAgent,
                role: .background,
                groupId: groupId,
                oppositeAligned: oppositeAligned,
                lineTimed: bgWords.isEmpty
            ))
        }
    }

    private func convertSpansToWords(_ spans: [RawSpan], stripParens: Bool) -> [LyricsWord] {
        var words: [LyricsWord] = []
        var previousEndedWithSpace = true

        for span in spans {
            var raw = span.text
            if stripParens {
                raw = raw.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "")
            }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                if raw.contains(where: \.isWhitespace) {
                    previousEndedWithSpace = true
                }
                continue
            }
            let startsWithSpace = raw.first?.isWhitespace == true
            let isPartOfWord = !words.isEmpty && !previousEndedWithSpace && !startsWithSpace
            words.append(LyricsWord(
                text: trimmed,
                startMs: span.startMs,
                endMs: max(span.startMs, span.endMs),
                isPartOfWord: isPartOfWord
            ))
            previousEndedWithSpace = raw.last?.isWhitespace == true
        }
        return words
    }

    func buildTimeline(provider: String?) -> LyricsTimeline? {
        guard !lines.isEmpty else { return nil }
        let hasWordSync = lines.contains { !$0.lineTimed && $0.words.count > 1 }
            || lines.contains { !$0.lineTimed && $0.words.first.map({ $0.endMs > $0.startMs }) == true }
        return LyricsTimeline(
            lines: lines,
            syncType: hasWordSync ? .syllable : .line,
            provider: provider
        )
    }
}
