// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: base/app/.../spicy/models/ (LyricsType, Letter, Word, Line, LyricsTimeline)
// and base/app/.../spicy/parser/ (LetterSynthesizer, RtlDetector).
// Pure Swift (Foundation only, no UIKit/SwiftUI).

import Foundation

/// Synchronization granularity of a parsed lyrics timeline.
public enum LyricsSyncType: String, Codable, Equatable, Sendable {
    /// Word- or syllable-timed karaoke lyrics.
    case syllable = "SYLLABLE"
    /// Line-timed lyrics (whole line highlights together).
    case line = "LINE"
    /// Unsynced plain text lyrics.
    case `static` = "STATIC"
}

/// Structural role of a line inside a normalized lyrics timeline.
public enum LyricsLineRole: String, Codable, Equatable, Sendable {
    case lead = "LEAD"
    case background = "BACKGROUND"
    case interlude = "INTERLUDE"
}

/// A single grapheme cluster (letter) with its start/end time inside a held word.
public struct LyricsLetter: Codable, Equatable, Sendable {
    public let char: String
    public let startMs: Int64
    public let endMs: Int64

    public var durationMs: Int64 {
        max(1, endMs - startMs)
    }

    public init(char: String, startMs: Int64, endMs: Int64) {
        self.char = char
        self.startMs = startMs
        self.endMs = max(startMs, endMs)
    }
}

/// A single word or syllable in a lyrics line, optionally subdivided into timed letters.
public struct LyricsWord: Codable, Equatable, Sendable {
    public let text: String
    public let startMs: Int64
    public let endMs: Int64
    /// True when glued to the preceding word with no intervening space (a syllable).
    public let isPartOfWord: Bool
    /// True when `letters` carries per-grapheme emphasis timings.
    public let isLetterGroup: Bool
    public let letters: [LyricsLetter]
    public let romanizedText: String?
    public let translatedText: String?
    /// Component syllables when a multi-syllable word has been merged.
    public let syllables: [LyricsWord]

    public var durationMs: Int64 {
        max(1, endMs - startMs)
    }

    public init(
        text: String,
        startMs: Int64,
        endMs: Int64,
        isPartOfWord: Bool = false,
        isLetterGroup: Bool = false,
        letters: [LyricsLetter] = [],
        romanizedText: String? = nil,
        translatedText: String? = nil,
        syllables: [LyricsWord] = []
    ) {
        self.text = text
        self.startMs = startMs
        self.endMs = max(startMs, endMs)
        self.isPartOfWord = isPartOfWord
        self.isLetterGroup = isLetterGroup
        self.letters = letters
        self.romanizedText = romanizedText
        self.translatedText = translatedText
        self.syllables = syllables
    }
}

/// One normalized line of lyrics (lead vocal, background vocal, or instrumental interlude).
public struct LyricsLine: Codable, Equatable, Sendable {
    public let words: [LyricsWord]
    public let startMs: Int64
    public let endMs: Int64
    public let agent: String?
    public let role: LyricsLineRole
    public let groupId: Int?
    public let oppositeAligned: Bool
    /// Timed only as a whole line inside a word-synced document.
    public let lineTimed: Bool
    public let translation: String?
    /// Line with no timing of its own placed in a gap.
    public let untimed: Bool

    public var isBackground: Bool { role == .background }
    public var isInterlude: Bool { role == .interlude }

    public var durationMs: Int64 {
        max(1, endMs - startMs)
    }

    /// Reconstructed plain line text joining glued syllables without extra spaces.
    public var fullText: String {
        var result = ""
        for (index, word) in words.enumerated() {
            if index > 0 && !word.isPartOfWord && !result.hasSuffix(" ") && !word.text.hasPrefix(" ") {
                result.append(" ")
            }
            result.append(word.text)
        }
        return result
    }

    public init(
        words: [LyricsWord],
        startMs: Int64,
        endMs: Int64? = nil,
        agent: String? = nil,
        role: LyricsLineRole = .lead,
        groupId: Int? = nil,
        oppositeAligned: Bool = false,
        lineTimed: Bool = false,
        translation: String? = nil,
        untimed: Bool = false
    ) {
        self.words = words
        self.startMs = startMs
        let derivedEnd = endMs ?? words.last?.endMs ?? startMs
        self.endMs = max(startMs, derivedEnd)
        self.agent = agent
        self.role = role
        self.groupId = groupId
        self.oppositeAligned = oppositeAligned
        self.lineTimed = lineTimed
        self.translation = translation
        self.untimed = untimed
    }

    public func withEndMs(_ newEndMs: Int64) -> LyricsLine {
        LyricsLine(
            words: words,
            startMs: startMs,
            endMs: newEndMs,
            agent: agent,
            role: role,
            groupId: groupId,
            oppositeAligned: oppositeAligned,
            lineTimed: lineTimed,
            translation: translation,
            untimed: untimed
        )
    }

    public func withWords(_ newWords: [LyricsWord]) -> LyricsLine {
        LyricsLine(
            words: newWords,
            startMs: startMs,
            endMs: endMs,
            agent: agent,
            role: role,
            groupId: groupId,
            oppositeAligned: oppositeAligned,
            lineTimed: lineTimed,
            translation: translation,
            untimed: untimed
        )
    }
}

/// Complete lyrics timeline for a track, independent of any UI framework.
public struct LyricsTimeline: Codable, Equatable, Sendable {
    public let lines: [LyricsLine]
    public let syncType: LyricsSyncType
    public let provider: String?
    public let language: String?
    public let instrumental: Bool

    public var isEmpty: Bool { lines.isEmpty }
    public var isSynced: Bool { syncType != .static }
    public var isWordSynced: Bool { syncType == .syllable }

    public init(
        lines: [LyricsLine],
        syncType: LyricsSyncType,
        provider: String? = nil,
        language: String? = nil,
        instrumental: Bool = false
    ) {
        self.lines = lines
        self.syncType = syncType
        self.provider = provider
        self.language = language
        self.instrumental = instrumental
    }

    /// Returns the index of the active line at `positionMs`, or `nil` for unsynced/before-start timelines.
    public func activeLineIndex(atMs positionMs: Int64) -> Int? {
        guard isSynced, !lines.isEmpty else { return nil }
        var candidate: Int?
        for (index, line) in lines.enumerated() {
            if positionMs >= line.startMs && positionMs < line.endMs {
                return index
            }
            if positionMs >= line.startMs {
                candidate = index
            }
        }
        return candidate
    }

    /// Returns the index of the active word inside `lines[lineIndex]` at `positionMs`, or `nil`.
    public func activeWordIndex(inLine lineIndex: Int, atMs positionMs: Int64) -> Int? {
        guard isSynced, lines.indices.contains(lineIndex) else { return nil }
        let words = lines[lineIndex].words
        guard !words.isEmpty else { return nil }
        for (index, word) in words.enumerated() {
            if positionMs >= word.startMs && positionMs < word.endMs {
                return index
            }
        }
        return words.lastIndex { positionMs >= $0.startMs }
    }
}

// MARK: - Timeline Builder & Letter Synthesizer

/// Pure-Swift timeline normalization helpers (interlude insertion, dot timing, held-word letter synthesis).
public enum LyricsTimelineBuilder {
    public static let normalInterludeThresholdMs: Int64 = 3_000
    public static let minimalInterludeThresholdMs: Int64 = 5_000
    public static let interludeTimePaddingMs: Double = -550.0

    /// Inserts instrumental `.interlude` lines for gaps meeting the threshold and optionally
    /// stretches lead lines across short gaps (`holdThroughShortGaps`).
    public static func buildDisplayTimeline(
        lines: [LyricsLine],
        minimalMode: Bool = false,
        holdThroughShortGaps: Bool = false
    ) -> [LyricsLine] {
        guard !lines.isEmpty else { return [] }
        let threshold = minimalMode ? minimalInterludeThresholdMs : normalInterludeThresholdMs
        let leads = lines.filter { $0.role == .lead }
        guard !leads.isEmpty else { return lines }

        var timeline: [LyricsLine] = []
        timeline.reserveCapacity(lines.count + 8)

        var previousLead: LyricsLine?
        var leadIndex = 0

        for line in lines {
            var shown = line
            if line.role == .lead {
                let gapStart: Int64 = previousLead?.endMs ?? 0
                let gapEnd: Int64
                if previousLead == nil {
                    gapEnd = line.words.map(\.startMs).min() ?? line.startMs
                } else {
                    gapEnd = line.startMs
                }
                if gapEnd - gapStart >= threshold {
                    timeline.append(LyricsLine(
                        words: [],
                        startMs: gapStart,
                        endMs: gapEnd,
                        role: .interlude
                    ))
                }
                previousLead = line
                leadIndex += 1
                if holdThroughShortGaps,
                   leadIndex < leads.count {
                    let next = leads[leadIndex]
                    if next.startMs > line.endMs && next.startMs - line.endMs < threshold {
                        shown = line.withEndMs(next.startMs)
                    }
                }
            }
            timeline.append(shown)
        }

        return timeline
    }

    /// Computes the three interlude dots' `[startMs, endMs)` intervals over an interlude gap,
    /// matching Android `interludeDotTimes`.
    public static func interludeDotTimes(startMs: Int64, endMs: Int64) -> [(startMs: Int64, endMs: Int64)] {
        let total = Double(max(0, endMs - startMs))
        let base = total / 3.0
        let padding = interludeTimePaddingMs / 3.0
        let startD = Double(startMs)
        let dot1 = max(startD, startD + base + padding)
        let dot2 = max(dot1, startD + base * 2.0 + padding * 2.0)
        let dot3 = max(dot2, startD + total + interludeTimePaddingMs)
        let e1 = Int64(dot1.rounded())
        let e2 = Int64(dot2.rounded())
        let e3 = Int64(dot3.rounded())
        return [
            (startMs: startMs, endMs: e1),
            (startMs: e1, endMs: e2),
            (startMs: e2, endMs: e3),
        ]
    }

    /// Returns `true` if `text` starts with a strong right-to-left character (Hebrew, Arabic, Syriac, Thaana, etc.).
    public static func isRightToLeft(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            // Strong RTL blocks: Hebrew (0590-05FF), Arabic (0600-06FF), Syriac (0700-074F),
            // Arabic Supplement (0750-077F), Thaana (0780-07BF), NKo (07C0-07FF),
            // Arabic Extended-A (08A0-08FF), Presentation Forms (FB1D-FDFF, FE70-FEFF).
            if (v >= 0x0590 && v <= 0x05FF)
                || (v >= 0x0600 && v <= 0x06FF)
                || (v >= 0x0700 && v <= 0x07FF)
                || (v >= 0x08A0 && v <= 0x08FF)
                || (v >= 0xFB1D && v <= 0xFDFF)
                || (v >= 0xFE70 && v <= 0xFEFF) {
                return true
            }
            // Strong LTR letters: ASCII A-Z/a-z, Latin Extended, Greek, Cyrillic, CJK, Kana, Hangul.
            if (v >= 0x0041 && v <= 0x005A)
                || (v >= 0x0061 && v <= 0x007A)
                || (v >= 0x00C0 && v <= 0x02AF)
                || (v >= 0x0370 && v <= 0x052F)
                || (v >= 0x3040 && v <= 0x30FF)
                || (v >= 0x4E00 && v <= 0x9FFF)
                || (v >= 0xAC00 && v <= 0xD7AF) {
                return false
            }
        }
        return false
    }

    /// Splits held words (>= `minDurationMs`, grapheme count within `minLength...maxLength`, non-RTL)
    /// into evenly timed `LyricsLetter` grapheme clusters, matching Android `LetterSynthesizer`.
    public static func synthesizeLetters(
        in lines: [LyricsLine],
        minDurationMs: Int64 = 1_000,
        minLength: Int = 1,
        maxLength: Int = Int.max,
        windowStartShiftMs: Int64 = 0,
        windowEndShiftMs: Int64 = -250
    ) -> [LyricsLine] {
        lines.map { line in
            guard !line.isInterlude, !line.lineTimed else { return line }
            let updatedWords = line.words.map { word -> LyricsWord in
                let graphemes = word.text.map { String($0) }
                guard word.durationMs >= minDurationMs,
                      graphemes.count >= minLength,
                      graphemes.count <= maxLength,
                      !graphemes.isEmpty,
                      !isRightToLeft(word.text) else {
                    if word.isLetterGroup {
                        return LyricsWord(
                            text: word.text,
                            startMs: word.startMs,
                            endMs: word.endMs,
                            isPartOfWord: word.isPartOfWord,
                            isLetterGroup: false,
                            letters: [],
                            romanizedText: word.romanizedText,
                            translatedText: word.translatedText,
                            syllables: word.syllables
                        )
                    }
                    return word
                }

                let windowStart = word.startMs + windowStartShiftMs
                let windowEnd = max(windowStart + 1, word.endMs + windowEndShiftMs)
                let span = Double(windowEnd - windowStart) / Double(graphemes.count)
                let letters = graphemes.enumerated().map { idx, char in
                    LyricsLetter(
                        char: char,
                        startMs: windowStart + Int64(Double(idx) * span),
                        endMs: windowStart + Int64(Double(idx + 1) * span)
                    )
                }
                return LyricsWord(
                    text: word.text,
                    startMs: windowStart,
                    endMs: windowEnd,
                    isPartOfWord: word.isPartOfWord,
                    isLetterGroup: true,
                    letters: letters,
                    romanizedText: word.romanizedText,
                    translatedText: word.translatedText,
                    syllables: word.syllables
                )
            }
            return line.withWords(updatedWords)
        }
    }
}
