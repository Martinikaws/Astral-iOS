// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: base/catalog/OpenLyrics.kt, base/app/.../data/api/LyricsApi.kt,
// and base/app/.../spicy/SpicyLyricsAdapter.kt.
// Pure Swift (Foundation only, iOS 15+ / iOS 16+ / macOS 12+ compatible via NSRegularExpression).

import Foundation

/// Pure-Swift parsers for standard LRC, Enhanced LRC (word-timed `<mm:ss.xx>`),
/// NetEase YRC (`[start,dur](start,dur,0)word`), Kugou KRC (`[start,dur]<off,dur,0>word`),
/// and plain unsynced lyrics.
public enum LyricsParser {
    /// Default bounds used when estimating a whole-line's end time before a long gap
    /// (mirrors `SpicyLyricsAdapter.kt`).
    private static let minLineDurationMs: Int64 = 2_500
    private static let maxLineDurationMs: Int64 = 7_000
    private static let msPerChar: Int64 = 90
    private static let interludeAfterMs: Int64 = 3_000
    private static let unknownWordMaxMs: Int64 = 700

    private static let lrcLineTagRegex = try! NSRegularExpression(
        pattern: #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#
    )
    private static let lrcOffsetTagRegex = try! NSRegularExpression(
        pattern: #"^\s*\[offset\s*:\s*([+-]?\d+)\s*\]\s*$"#,
        options: [.caseInsensitive]
    )
    private static let enhancedWordTagRegex = try! NSRegularExpression(
        pattern: #"<(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?>"#
    )
    private static let yrcLineRegex = try! NSRegularExpression(
        pattern: #"^\[(\d+),(\d+)\](.*)$"#
    )
    private static let yrcWordRegex = try! NSRegularExpression(
        pattern: #"\((\d+),(\d+),\d+\)([^(]*)"#
    )
    private static let krcLineRegex = try! NSRegularExpression(
        pattern: #"^\[(\d+),(\d+)\](.*)$"#
    )
    private static let krcWordRegex = try! NSRegularExpression(
        pattern: #"<(\d+),(\d+),\d+>([^<]*)"#
    )

    // MARK: - Auto Detection

    /// Automatically detects YRC, KRC, Enhanced LRC, Standard LRC, or plain text.
    public static func parseAuto(
        _ input: String,
        provider: String? = nil,
        songDurationMs: Int64 = 0,
        buildDisplayTimeline: Bool = false
    ) -> LyricsTimeline {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return LyricsTimeline(lines: [], syncType: .static, provider: provider)
        }

        if trimmed.range(of: "<tt", options: .caseInsensitive) != nil,
           let ttml = LyricsTTMLParser.parse(trimmed, provider: provider),
           !ttml.isEmpty {
            return finalize(ttml, buildDisplayTimeline: buildDisplayTimeline)
        }

        let yrc = parseYRC(trimmed, provider: provider)
        if !yrc.isEmpty {
            return finalize(yrc, buildDisplayTimeline: buildDisplayTimeline)
        }

        let krc = parseKRC(trimmed, provider: provider)
        if !krc.isEmpty {
            return finalize(krc, buildDisplayTimeline: buildDisplayTimeline)
        }

        let lrc = parseLRC(trimmed, provider: provider, songDurationMs: songDurationMs)
        if !lrc.isEmpty {
            return finalize(lrc, buildDisplayTimeline: buildDisplayTimeline)
        }

        return parsePlain(trimmed, provider: provider)
    }

    // MARK: - Standard & Enhanced LRC

    /// Parses standard `[mm:ss.xx] line` LRC and Enhanced LRC (`[mm:ss.xx] <mm:ss.xx>word ...`).
    /// Supports multiple timestamps per line and `[offset:+/-ms]` metadata.
    public static func parseLRC(
        _ lrc: String,
        provider: String? = nil,
        songDurationMs: Int64 = 0
    ) -> LyricsTimeline {
        var offsetMs: Int64 = 0
        struct RawEntry {
            let startMs: Int64
            let rawBody: String
        }

        var entries: [RawEntry] = []
        let rows = lrc.components(separatedBy: .newlines)

        for rawRow in rows {
            let row = rawRow.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            let nsRow = row as NSString
            let fullRange = NSRange(location: 0, length: nsRow.length)

            if let offsetMatch = lrcOffsetTagRegex.firstMatch(in: row, range: fullRange),
               let parsedOffset = Int64(nsRow.substring(with: offsetMatch.range(at: 1))) {
                offsetMs = min(max(parsedOffset, -LyricsTimeMath.maxTimestampMs), LyricsTimeMath.maxTimestampMs)
                continue
            }

            let tagMatches = lrcLineTagRegex.matches(in: row, range: fullRange)
            guard !tagMatches.isEmpty else { continue }

            let lastTag = tagMatches[tagMatches.count - 1]
            let bodyStart = lastTag.range.location + lastTag.range.length
            let body = bodyStart <= nsRow.length ? nsRow.substring(from: bodyStart) : ""

            for match in tagMatches {
                guard let ts = parseClockMatch(match, in: nsRow) else { continue }
                entries.append(RawEntry(startMs: ts, rawBody: body))
            }
        }

        guard !entries.isEmpty else {
            return LyricsTimeline(lines: [], syncType: .static, provider: provider)
        }

        // Apply LRC [offset:] (positive offset means lyrics appear earlier, standard LRC convention:
        // shifted = max(0, timestamp - offset); keep clamped to valid bounds).
        let shifted = entries
            .map { RawEntry(startMs: LyricsTimeMath.clampedSubtract($0.startMs, offsetMs), rawBody: $0.rawBody) }
            .sorted { $0.startMs < $1.startMs }

        // Parse each line, collapsing duplicate instrumental breaks.
        struct IntermediateLine {
            let startMs: Int64
            let text: String
            let words: [LyricsWord]?
            let isBreak: Bool
        }

        var intermediate: [IntermediateLine] = []
        intermediate.reserveCapacity(shifted.count)

        for entry in shifted {
            let parsedWords = parseEnhancedWords(in: entry.rawBody, lineStartMs: entry.startMs, offsetMs: offsetMs)
            if let parsedWords, !parsedWords.isEmpty {
                let text = parsedWords.map(\.text).joined()
                let isBreak = isBreakText(text)
                if isBreak && intermediate.last?.isBreak == true { continue }
                intermediate.append(IntermediateLine(
                    startMs: min(entry.startMs, parsedWords[0].startMs),
                    text: text,
                    words: parsedWords,
                    isBreak: isBreak
                ))
            } else {
                let text = entry.rawBody.trimmingCharacters(in: .whitespacesAndNewlines)
                let isBreak = isBreakText(text)
                if isBreak && intermediate.last?.isBreak == true { continue }
                intermediate.append(IntermediateLine(
                    startMs: entry.startMs,
                    text: isBreak ? "♪" : text,
                    words: nil,
                    isBreak: isBreak
                ))
            }
        }

        let hasAnyWordTiming = intermediate.contains { !$0.isBreak && $0.words != nil }
        let syncType: LyricsSyncType = hasAnyWordTiming ? .syllable : .line

        var result: [LyricsLine] = []
        result.reserveCapacity(intermediate.count)
        var groupCounter = 0

        for index in intermediate.indices {
            let item = intermediate[index]
            if item.isBreak { continue }

            let nextStart: Int64? = (index + 1 < intermediate.count && intermediate[index + 1].startMs > item.startMs)
                ? intermediate[index + 1].startMs
                : nil
            let nextNonBreakStart: Int64? = intermediate[(index + 1)...]
                .first(where: { !$0.isBreak && $0.startMs > item.startMs })?.startMs
            let limit: Int64? = nextStart ?? (songDurationMs > item.startMs ? songDurationMs : nil)
            let breakFollows = (index + 1 < intermediate.count) && intermediate[index + 1].isBreak && nextStart != nil

            let groupId = groupCounter
            groupCounter += 1

            if let rawWords = item.words, !rawWords.isEmpty {
                let resolvedWords = resolveWordEndTimes(rawWords, lineLimitMs: limit)
                let lineStart = min(item.startMs, resolvedWords.first?.startMs ?? item.startMs)
                let lineEnd = resolvedWords.last?.endMs ?? lineStart
                result.append(LyricsLine(
                    words: resolvedWords,
                    startMs: lineStart,
                    endMs: lineEnd,
                    role: .lead,
                    groupId: groupId,
                    lineTimed: false
                ))
            } else {
                let endMs = wholeLineEndMs(
                    startMs: item.startMs,
                    textLength: item.text.count,
                    nextStartMs: breakFollows ? nextStart : (nextNonBreakStart ?? limit),
                    breakFollows: breakFollows
                )
                let word = LyricsWord(text: item.text, startMs: item.startMs, endMs: endMs)
                result.append(LyricsLine(
                    words: [word],
                    startMs: item.startMs,
                    endMs: endMs,
                    role: .lead,
                    groupId: groupId,
                    lineTimed: hasAnyWordTiming
                ))
            }
        }

        guard !result.isEmpty else {
            return LyricsTimeline(lines: [], syncType: .static, provider: provider)
        }
        return LyricsTimeline(lines: result, syncType: syncType, provider: provider)
    }

    // MARK: - NetEase YRC (`[start,dur](wordStart,wordDur,0)text`)

    /// Parses NetEase Cloud Music word-timed YRC lyrics.
    public static func parseYRC(_ yrc: String, provider: String? = nil) -> LyricsTimeline {
        var lines: [LyricsLine] = []
        var groupCounter = 0

        for rawRow in yrc.components(separatedBy: .newlines) {
            let row = rawRow.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            let nsRow = row as NSString
            let fullRange = NSRange(location: 0, length: nsRow.length)
            guard let head = yrcLineRegex.firstMatch(in: row, range: fullRange),
                  let lineStart = Int64(nsRow.substring(with: head.range(at: 1))),
                  let lineDuration = Int64(nsRow.substring(with: head.range(at: 2))),
                  lineStart >= 0, lineStart <= LyricsTimeMath.maxTimestampMs else {
                continue
            }

            let bodyRange = head.range(at: 3)
            let wordMatches = yrcWordRegex.matches(in: row, range: bodyRange)
            guard !wordMatches.isEmpty else { continue }

            var words: [LyricsWord] = []
            var previousEndedWithSpace = true

            for wm in wordMatches {
                guard let wStart = Int64(nsRow.substring(with: wm.range(at: 1))),
                      let wDur = Int64(nsRow.substring(with: wm.range(at: 2))),
                      wStart >= 0, wStart <= LyricsTimeMath.maxTimestampMs else {
                    continue
                }
                let rawText = nsRow.substring(with: wm.range(at: 3))
                let trimmed = rawText.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty {
                    previousEndedWithSpace = true
                    continue
                }
                let startsWithSpace = rawText.first?.isWhitespace == true
                let isPartOfWord = !words.isEmpty && !previousEndedWithSpace && !startsWithSpace
                let wEnd = LyricsTimeMath.clampedAdd(wStart, max(0, wDur))
                words.append(LyricsWord(
                    text: trimmed,
                    startMs: wStart,
                    endMs: wEnd,
                    isPartOfWord: isPartOfWord
                ))
                previousEndedWithSpace = rawText.last?.isWhitespace == true
            }

            guard !words.isEmpty else { continue }
            let joined = LyricsLine(words: words, startMs: lineStart).fullText
            if joined.isEmpty || joined.contains(" : ") { continue }

            let lineEnd = max(LyricsTimeMath.clampedAdd(lineStart, max(0, lineDuration)), words.last?.endMs ?? lineStart)
            lines.append(LyricsLine(
                words: words,
                startMs: lineStart,
                endMs: lineEnd,
                role: .lead,
                groupId: groupCounter
            ))
            groupCounter += 1
        }

        guard !lines.isEmpty else {
            return LyricsTimeline(lines: [], syncType: .static, provider: provider)
        }
        return LyricsTimeline(lines: lines, syncType: .syllable, provider: provider)
    }

    // MARK: - Kugou KRC (`[start,dur]<offset,dur,0>text`)

    /// Parses Kugou word-timed KRC lyrics (word offsets are relative to line start).
    public static func parseKRC(_ krc: String, provider: String? = nil) -> LyricsTimeline {
        var lines: [LyricsLine] = []
        var groupCounter = 0

        for rawRow in krc.components(separatedBy: .newlines) {
            let row = rawRow.trimmingCharacters(in: .whitespacesAndNewlines)
            let nsRow = row as NSString
            let fullRange = NSRange(location: 0, length: nsRow.length)
            guard let head = krcLineRegex.firstMatch(in: row, range: fullRange),
                  let lineStart = Int64(nsRow.substring(with: head.range(at: 1))),
                  let lineDuration = Int64(nsRow.substring(with: head.range(at: 2))),
                  lineStart >= 0, lineStart <= LyricsTimeMath.maxTimestampMs else {
                continue
            }

            let bodyRange = head.range(at: 3)
            let wordMatches = krcWordRegex.matches(in: row, range: bodyRange)
            guard !wordMatches.isEmpty else { continue }

            var words: [LyricsWord] = []
            var previousEndedWithSpace = true

            for wm in wordMatches {
                guard let offset = Int64(nsRow.substring(with: wm.range(at: 1))),
                      let wDur = Int64(nsRow.substring(with: wm.range(at: 2))),
                      offset >= 0 else {
                    continue
                }
                let rawText = nsRow.substring(with: wm.range(at: 3))
                let trimmed = rawText.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty {
                    previousEndedWithSpace = true
                    continue
                }
                let startsWithSpace = rawText.first?.isWhitespace == true
                let isPartOfWord = !words.isEmpty && !previousEndedWithSpace && !startsWithSpace
                let wStart = LyricsTimeMath.clampedAdd(lineStart, offset)
                let wEnd = LyricsTimeMath.clampedAdd(wStart, max(0, wDur))
                words.append(LyricsWord(
                    text: trimmed,
                    startMs: wStart,
                    endMs: wEnd,
                    isPartOfWord: isPartOfWord
                ))
                previousEndedWithSpace = rawText.last?.isWhitespace == true
            }

            guard !words.isEmpty else { continue }
            let joined = LyricsLine(words: words, startMs: lineStart).fullText
            if joined.isEmpty || joined.contains("：") { continue }

            let lineEnd = max(LyricsTimeMath.clampedAdd(lineStart, max(0, lineDuration)), words.last?.endMs ?? lineStart)
            lines.append(LyricsLine(
                words: words,
                startMs: lineStart,
                endMs: lineEnd,
                role: .lead,
                groupId: groupCounter
            ))
            groupCounter += 1
        }

        guard !lines.isEmpty else {
            return LyricsTimeline(lines: [], syncType: .static, provider: provider)
        }
        return LyricsTimeline(lines: lines, syncType: .syllable, provider: provider)
    }

    // MARK: - Plain Unsynced Text

    /// Parses plain (unsynced) lyrics into a `.static` timeline.
    public static func parsePlain(_ text: String, provider: String? = nil) -> LyricsTimeline {
        let lines: [LyricsLine] = text
            .components(separatedBy: .newlines)
            .compactMap { raw in
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, trimmed != "♪" else { return nil }
                return LyricsLine(
                    words: [LyricsWord(text: trimmed, startMs: 0, endMs: 0)],
                    startMs: 0,
                    endMs: 0
                )
            }
        return LyricsTimeline(lines: lines, syncType: .static, provider: provider)
    }

    // MARK: - Private Helpers

    private static func finalize(_ timeline: LyricsTimeline, buildDisplayTimeline: Bool) -> LyricsTimeline {
        guard buildDisplayTimeline, timeline.isSynced else { return timeline }
        let displayLines = LyricsTimelineBuilder.buildDisplayTimeline(lines: timeline.lines)
        return LyricsTimeline(
            lines: displayLines,
            syncType: timeline.syncType,
            provider: timeline.provider,
            language: timeline.language,
            instrumental: timeline.instrumental
        )
    }

    private static func parseClockMatch(_ match: NSTextCheckingResult, in nsString: NSString) -> Int64? {
        guard let mins = Int64(nsString.substring(with: match.range(at: 1))),
              let secs = Int64(nsString.substring(with: match.range(at: 2))),
              mins >= 0, secs >= 0 else {
            return nil
        }
        var fracMs: Int64 = 0
        let fracRange = match.range(at: 3)
        if fracRange.location != NSNotFound, fracRange.length > 0 {
            let frac = nsString.substring(with: fracRange)
            let numeric = Int64(frac) ?? 0
            switch frac.count {
            case 1: fracMs = numeric * 100
            case 2: fracMs = numeric * 10
            default: fracMs = Int64(String(frac.prefix(3))) ?? 0
            }
        }
        let (minsMs, overflow1) = mins.multipliedReportingOverflow(by: 60_000)
        let (secsMs, overflow2) = secs.multipliedReportingOverflow(by: 1_000)
        guard !overflow1, !overflow2 else { return nil }
        let (sum1, overflow3) = minsMs.addingReportingOverflow(secsMs)
        let (total, overflow4) = sum1.addingReportingOverflow(fracMs)
        guard !overflow3, !overflow4, total >= 0, total <= LyricsTimeMath.maxTimestampMs else {
            return nil
        }
        return total
    }

    /// Parses Enhanced LRC `<mm:ss.xx>word` spans inside a line body.
    /// Preserves any nonblank prefix before the first `<mm:ss...>` tag using `lineStartMs`.
    /// Returns `nil` when the line contains no `<mm:ss...>` inline word tags.
    private static func parseEnhancedWords(in body: String, lineStartMs: Int64, offsetMs: Int64) -> [LyricsWord]? {
        let nsBody = body as NSString
        let matches = enhancedWordTagRegex.matches(
            in: body,
            range: NSRange(location: 0, length: nsBody.length)
        )
        guard !matches.isEmpty else { return nil }

        var words: [LyricsWord] = []
        var previousEndedWithSpace = true

        // Preserve any untimed prefix text before the first inline word tag.
        let firstTagLoc = matches[0].range.location
        if firstTagLoc > 0,
           let firstTagRawMs = parseClockMatch(matches[0], in: nsBody) {
            let rawPrefix = nsBody.substring(with: NSRange(location: 0, length: firstTagLoc))
            let trimmedPrefix = rawPrefix.trimmingCharacters(in: .whitespaces)
            if !trimmedPrefix.isEmpty {
                let firstTagStart = LyricsTimeMath.clampedSubtract(firstTagRawMs, offsetMs)
                let prefixStart = min(lineStartMs, firstTagStart)
                words.append(LyricsWord(
                    text: trimmedPrefix,
                    startMs: prefixStart,
                    endMs: max(prefixStart, firstTagStart),
                    isPartOfWord: false
                ))
                previousEndedWithSpace = rawPrefix.last?.isWhitespace == true
            }
        }

        for i in matches.indices {
            let current = matches[i]
            guard let rawCurrentMs = parseClockMatch(current, in: nsBody) else { continue }
            let startMs = LyricsTimeMath.clampedSubtract(rawCurrentMs, offsetMs)
            let textStart = current.range.location + current.range.length
            let textEnd = (i + 1 < matches.count) ? matches[i + 1].range.location : nsBody.length
            let nextTagStartMs: Int64? = (i + 1 < matches.count)
                ? parseClockMatch(matches[i + 1], in: nsBody).map { LyricsTimeMath.clampedSubtract($0, offsetMs) }
                : nil

            guard textEnd >= textStart else { continue }
            let rawSegment = nsBody.substring(with: NSRange(location: textStart, length: textEnd - textStart))
            let trimmed = rawSegment.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                // Trailing end-marker tag (e.g. `<00:15.20>` at end of line) closes the previous word.
                if let last = words.last, startMs > last.startMs {
                    words[words.count - 1] = LyricsWord(
                        text: last.text,
                        startMs: last.startMs,
                        endMs: startMs,
                        isPartOfWord: last.isPartOfWord
                    )
                }
                previousEndedWithSpace = true
                continue
            }

            let startsWithSpace = rawSegment.first?.isWhitespace == true
            let isPartOfWord = !words.isEmpty && !previousEndedWithSpace && !startsWithSpace
            let endMs = nextTagStartMs.flatMap { $0 > startMs ? $0 : nil } ?? startMs
            words.append(LyricsWord(
                text: trimmed,
                startMs: startMs,
                endMs: endMs,
                isPartOfWord: isPartOfWord
            ))
            previousEndedWithSpace = rawSegment.last?.isWhitespace == true
        }

        return words.isEmpty ? nil : words
    }

    private static func resolveWordEndTimes(_ words: [LyricsWord], lineLimitMs: Int64?) -> [LyricsWord] {
        words.enumerated().map { index, word in
            if word.endMs > word.startMs {
                return word
            }
            let nextStart = (index + 1 < words.count) ? words[index + 1].startMs : nil
            let fallbackEnd = nextStart ?? lineLimitMs ?? (word.startMs + 500)
            let cappedEnd = min(max(word.startMs, fallbackEnd), word.startMs + unknownWordMaxMs)
            return LyricsWord(
                text: word.text,
                startMs: word.startMs,
                endMs: cappedEnd,
                isPartOfWord: word.isPartOfWord,
                isLetterGroup: word.isLetterGroup,
                letters: word.letters,
                romanizedText: word.romanizedText,
                translatedText: word.translatedText,
                syllables: word.syllables
            )
        }
    }

    private static func wholeLineEndMs(
        startMs: Int64,
        textLength: Int,
        nextStartMs: Int64?,
        breakFollows: Bool
    ) -> Int64 {
        let estimated = min(max(Int64(textLength) * msPerChar, minLineDurationMs), maxLineDurationMs)
        let sungEnd = startMs + estimated
        guard let nextStartMs else { return sungEnd }
        if breakFollows {
            return max(startMs, nextStartMs)
        }
        return (nextStartMs - sungEnd > interludeAfterMs) ? sungEnd : max(startMs, nextStartMs)
    }

    private static func isBreakText(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed == "♪"
    }
}
