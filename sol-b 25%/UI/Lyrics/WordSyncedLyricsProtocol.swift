// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Local lyrics display models & mock provider mirroring sol-c 25%/Lyrics/LyricsTimeline.swift.
//
// 1:1 Type Mapping to sol-c 25%/Lyrics/LyricsTimeline.swift (prefixed `LyricsDisplay...`
// to prevent symbol collisions if Agy1 and Agy2 compile into the same flat Xcode target):
// - LyricsDisplaySyncType       <-> LyricsSyncType
// - LyricsDisplayLineRole       <-> LyricsLineRole
// - LyricsDisplayLetter         <-> LyricsLetter
// - LyricsDisplayWord           <-> LyricsWord
// - LyricsDisplayLine           <-> LyricsLine (+ `id: String` for SwiftUI `Identifiable`)
// - LyricsDisplayTimeline       <-> LyricsTimeline (+ `hasTranslations`)
// - LyricsDisplayInterludeTiming <-> LyricsTimelineBuilder.interludeDotTimes

import Foundation

/// Synchronization granularity of a lyrics display timeline (mirrors `LyricsSyncType`).
enum LyricsDisplaySyncType: String, Equatable, Hashable, Sendable {
    /// Word- or syllable-timed karaoke lyrics.
    case syllable = "SYLLABLE"
    /// Line-timed lyrics (whole line highlights together).
    case line = "LINE"
    /// Unsynced plain text lyrics.
    case `static` = "STATIC"
}

/// Structural role of a line inside a normalized lyrics timeline (mirrors `LyricsLineRole`).
enum LyricsDisplayLineRole: String, Equatable, Hashable, Sendable {
    case lead = "LEAD"
    case background = "BACKGROUND"
    case interlude = "INTERLUDE"
}

/// A single grapheme cluster (letter) with its start/end time inside a held word (mirrors `LyricsLetter`).
struct LyricsDisplayLetter: Equatable, Hashable, Sendable {
    let char: String
    let startMs: Int64
    let endMs: Int64

    var durationMs: Int64 {
        max(1, endMs - startMs)
    }

    init(char: String, startMs: Int64, endMs: Int64) {
        self.char = char
        self.startMs = startMs
        self.endMs = max(startMs, endMs)
    }
}

/// A single word or syllable in a lyrics line, optionally subdivided into timed letters (mirrors `LyricsWord`).
struct LyricsDisplayWord: Equatable, Hashable, Sendable {
    let text: String
    let startMs: Int64
    let endMs: Int64
    /// True when glued to the preceding word with no intervening space (a syllable).
    let isPartOfWord: Bool
    /// True when `letters` carries per-grapheme emphasis timings.
    let isLetterGroup: Bool
    let letters: [LyricsDisplayLetter]
    let romanizedText: String?
    let translatedText: String?
    /// Component syllables when a multi-syllable word has been merged.
    let syllables: [LyricsDisplayWord]

    var durationMs: Int64 {
        max(1, endMs - startMs)
    }

    init(
        text: String,
        startMs: Int64,
        endMs: Int64,
        isPartOfWord: Bool = false,
        isLetterGroup: Bool = false,
        letters: [LyricsDisplayLetter] = [],
        romanizedText: String? = nil,
        translatedText: String? = nil,
        syllables: [LyricsDisplayWord] = []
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

/// One normalized line of lyrics: lead vocal, background vocal, or instrumental interlude (mirrors `LyricsLine`).
struct LyricsDisplayLine: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let words: [LyricsDisplayWord]
    let startMs: Int64
    let endMs: Int64
    let agent: String?
    let role: LyricsDisplayLineRole
    let groupId: Int?
    let oppositeAligned: Bool
    /// Timed only as a whole line inside a word-synced document.
    let lineTimed: Bool
    let translation: String?
    /// Line with no timing of its own placed in a gap or static document.
    let untimed: Bool

    var isBackground: Bool { role == .background }
    var isInterlude: Bool { role == .interlude }

    var durationMs: Int64 {
        max(1, endMs - startMs)
    }

    /// Reconstructed plain line text joining glued syllables without extra spaces.
    var fullText: String {
        var result = ""
        for (index, word) in words.enumerated() {
            if index > 0 && !word.isPartOfWord && !result.hasSuffix(" ") && !word.text.hasPrefix(" ") {
                result.append(" ")
            }
            result.append(word.text)
        }
        return result
    }

    init(
        id: String,
        words: [LyricsDisplayWord],
        startMs: Int64,
        endMs: Int64? = nil,
        agent: String? = nil,
        role: LyricsDisplayLineRole = .lead,
        groupId: Int? = nil,
        oppositeAligned: Bool = false,
        lineTimed: Bool = false,
        translation: String? = nil,
        untimed: Bool = false
    ) {
        self.id = id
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
}

/// Complete lyrics display timeline for a track (mirrors `LyricsTimeline`).
struct LyricsDisplayTimeline: Equatable, Hashable, Sendable {
    let lines: [LyricsDisplayLine]
    let syncType: LyricsDisplaySyncType
    let provider: String?
    let language: String?
    let instrumental: Bool

    var isEmpty: Bool { lines.isEmpty }
    var isSynced: Bool { syncType != .static }
    var isWordSynced: Bool { syncType == .syllable }

    var hasTranslations: Bool {
        lines.contains { line in
            guard let translation = line.translation else { return false }
            return !translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    init(
        lines: [LyricsDisplayLine],
        syncType: LyricsDisplaySyncType,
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
    func activeLineIndex(atMs positionMs: Int64) -> Int? {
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
    func activeWordIndex(inLine lineIndex: Int, atMs positionMs: Int64) -> Int? {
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

/// Interlude dot timing helpers matching `LyricsTimelineBuilder.interludeDotTimes` in Agy2.
enum LyricsDisplayInterludeTiming {
    static let interludeTimePaddingMs: Double = -550.0

    /// Computes the three interlude dots' `[startMs, endMs)` intervals over an interlude gap.
    static func interludeDotTimes(startMs: Int64, endMs: Int64) -> [(startMs: Int64, endMs: Int64)] {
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
            (startMs: e2, endMs: e3)
        ]
    }

    /// Computes normalized `[0, 1]` fill progress for a single interlude dot window at `positionMs`.
    static func dotFillFraction(atMs positionMs: Int64, dotStartMs: Int64, dotEndMs: Int64) -> Double {
        guard positionMs > dotStartMs else { return 0.0 }
        if positionMs >= dotEndMs { return 1.0 }
        let duration = Double(max(1, dotEndMs - dotStartMs))
        let elapsed = Double(positionMs - dotStartMs)
        return min(max(elapsed / duration, 0.0), 1.0)
    }
}

/// Small local protocol supplying a lyrics timeline for the currently playing track.
protocol LyricsTimelineProviding: Sendable {
    func timeline(for track: TrackItem) -> LyricsDisplayTimeline?
    func loadTimeline(for track: TrackItem) async throws -> LyricsDisplayTimeline?
    func invalidateCache(forTrackID trackID: String) async
}

extension LyricsTimelineProviding {
    func loadTimeline(for track: TrackItem) async throws -> LyricsDisplayTimeline? {
        timeline(for: track)
    }

    func invalidateCache(forTrackID trackID: String) async {}
}

// MARK: - Live Provider Chain Adapter (Agy2 LyricsProviderChain -> UI LyricsDisplayTimeline)

extension LyricsDisplayLetter {
    init(from letter: LyricsLetter) {
        self.init(char: letter.char, startMs: letter.startMs, endMs: letter.endMs)
    }
}

extension LyricsDisplayWord {
    init(from word: LyricsWord) {
        self.init(
            text: word.text,
            startMs: word.startMs,
            endMs: word.endMs,
            isPartOfWord: word.isPartOfWord,
            isLetterGroup: word.isLetterGroup,
            letters: word.letters.map(LyricsDisplayLetter.init(from:)),
            romanizedText: word.romanizedText,
            translatedText: word.translatedText,
            syllables: word.syllables.map(LyricsDisplayWord.init(from:))
        )
    }
}

extension LyricsDisplayTimeline {
    /// Adapts a pure-Swift `LyricsTimeline` from `LyricsProviderChain` into a UI display timeline,
    /// applying held-word letter synthesis and instrumental interlude insertion for synced lyrics.
    init(from timeline: LyricsTimeline, trackID: String) {
        let displaySyncType = LyricsDisplaySyncType(rawValue: timeline.syncType.rawValue) ?? .static
        let normalizedLines: [LyricsLine]
        if !timeline.instrumental && timeline.isSynced && !timeline.lines.isEmpty {
            let lettered = timeline.isWordSynced
                ? LyricsTimelineBuilder.synthesizeLetters(in: timeline.lines)
                : timeline.lines
            normalizedLines = LyricsTimelineBuilder.buildDisplayTimeline(lines: lettered)
        } else {
            normalizedLines = timeline.lines
        }

        let mappedLines = normalizedLines.enumerated().map { index, line in
            let role = LyricsDisplayLineRole(rawValue: line.role.rawValue) ?? .lead
            return LyricsDisplayLine(
                id: "\(trackID)#\(index)#\(line.startMs)",
                words: line.words.map(LyricsDisplayWord.init(from:)),
                startMs: line.startMs,
                endMs: line.endMs,
                agent: line.agent,
                role: role,
                groupId: line.groupId,
                oppositeAligned: line.oppositeAligned,
                lineTimed: line.lineTimed,
                translation: line.translation,
                untimed: line.untimed
            )
        }

        self.init(
            lines: mappedLines,
            syncType: displaySyncType,
            provider: timeline.provider,
            language: timeline.language,
            instrumental: timeline.instrumental
        )
    }
}

/// Live lyrics provider backed by `LyricsProviderChain.fullChain()`
/// (Spicy Lyrics -> AMLL TTML DB -> LRCMux -> Unison -> LRCLIB) with bounded in-memory caching.
actor LiveLyricsTimelineProvider: LyricsTimelineProviding {
    static let shared = LiveLyricsTimelineProvider()

    private enum CacheEntry {
        case found(LyricsDisplayTimeline)
        case notFound
    }

    private struct CacheKey: Hashable {
        let trackID: String
        let durationSeconds: Int
    }

    private let chain: LyricsProviderChain
    private let maxCacheEntries: Int
    private var cache: [CacheKey: CacheEntry] = [:]
    private var cacheOrder: [CacheKey] = []

    init(
        chain: LyricsProviderChain = LyricsProviderChain.fullChain(),
        maxCacheEntries: Int = 64
    ) {
        self.chain = chain
        self.maxCacheEntries = max(1, maxCacheEntries)
    }

    nonisolated func timeline(for track: TrackItem) -> LyricsDisplayTimeline? {
        nil
    }

    func invalidateCache(forTrackID trackID: String) {
        for key in cacheOrder where key.trackID == trackID {
            cache.removeValue(forKey: key)
        }
        cacheOrder.removeAll { $0.trackID == trackID }
    }

    func loadTimeline(for track: TrackItem) async throws -> LyricsDisplayTimeline? {
        guard !track.isPodcastEpisode else { return nil }
        let title = track.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = track.artistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !artist.isEmpty else { return nil }

        let key = CacheKey(trackID: track.id, durationSeconds: max(0, track.durationSeconds))
        if let cached = cache[key] {
            switch cached {
            case .found(let timeline):
                return timeline
            case .notFound:
                return nil
            }
        }

        try Task.checkCancellation()
        let trimmedAlbum = track.albumTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = LyricsTrackQuery(
            trackId: track.id,
            title: title,
            artist: artist,
            album: trimmedAlbum.isEmpty ? nil : trimmedAlbum,
            durationMs: Int64(key.durationSeconds) * 1000
        )

        let result = try await chain.fetchLyrics(for: query, preferWordSync: true)
        try Task.checkCancellation()
        guard let rawTimeline = result else {
            store(.notFound, forKey: key)
            return nil
        }

        let display = LyricsDisplayTimeline(from: rawTimeline, trackID: track.id)
        if !display.instrumental && display.isEmpty {
            store(.notFound, forKey: key)
            return nil
        }
        store(.found(display), forKey: key)
        return display
    }

    private func store(_ entry: CacheEntry, forKey key: CacheKey) {
        cache[key] = entry
        cacheOrder.removeAll { $0 == key }
        cacheOrder.append(key)
        while cacheOrder.count > maxCacheEntries {
            let evicted = cacheOrder.removeFirst()
            cache.removeValue(forKey: evicted)
        }
    }
}

/// Mock provider delivering word-synced, line-synced, static, and instrumental timelines for `MockCatalog.tracks`.
struct MockLyricsTimelineProvider: LyricsTimelineProviding {
    init() {}

    func timeline(for track: TrackItem) -> LyricsDisplayTimeline? {
        guard !track.isPodcastEpisode else { return nil }
        switch track.id {
        case "astral:track:1":
            return Self.starlightDriftTimeline
        case "astral:track:2":
            return Self.nebulaPulseTimeline
        case "astral:track:3":
            return Self.eventHorizonTimeline
        case "astral:track:4":
            return Self.lunarTideTimeline
        case "astral:track:5":
            return Self.solarWindTimeline
        case "astral:track:6":
            return Self.midnightObservatoryTimeline
        default:
            return nil
        }
    }

    // MARK: - Helpers

    private static func heldWord(
        _ text: String,
        startMs: Int64,
        endMs: Int64,
        isPartOfWord: Bool = false
    ) -> LyricsDisplayWord {
        let graphemes = text.map { String($0) }
        let safeEnd = max(startMs + 1, endMs)
        let count = max(1, graphemes.count)
        let span = Double(safeEnd - startMs) / Double(count)
        let letters = graphemes.enumerated().map { idx, char in
            let letterStart = startMs + Int64((Double(idx) * span).rounded())
            let letterEnd = idx == graphemes.count - 1
                ? safeEnd
                : startMs + Int64((Double(idx + 1) * span).rounded())
            return LyricsDisplayLetter(
                char: char,
                startMs: letterStart,
                endMs: max(letterStart, letterEnd)
            )
        }
        return LyricsDisplayWord(
            text: text,
            startMs: startMs,
            endMs: safeEnd,
            isPartOfWord: isPartOfWord,
            isLetterGroup: true,
            letters: letters
        )
    }

    private static func evenlyTimedWords(
        _ tokens: [(text: String, isPartOfWord: Bool)],
        startMs: Int64,
        endMs: Int64
    ) -> [LyricsDisplayWord] {
        guard !tokens.isEmpty else { return [] }
        let safeEnd = max(startMs + Int64(tokens.count), endMs)
        let totalWeight = Double(tokens.reduce(0) { $0 + max(2, $1.text.count) })
        let totalSpan = Double(safeEnd - startMs)
        var cursor = Double(startMs)
        return tokens.enumerated().map { index, token in
            let weight = Double(max(2, token.text.count))
            let nextCursor = index == tokens.count - 1
                ? Double(safeEnd)
                : cursor + (totalSpan * (weight / totalWeight))
            let word = LyricsDisplayWord(
                text: token.text,
                startMs: Int64(cursor.rounded()),
                endMs: Int64(nextCursor.rounded()),
                isPartOfWord: token.isPartOfWord
            )
            cursor = nextCursor
            return word
        }
    }

    private static func lineSyncedLine(
        id: String,
        text: String,
        startMs: Int64,
        endMs: Int64,
        oppositeAligned: Bool = false
    ) -> LyricsDisplayLine {
        LyricsDisplayLine(
            id: id,
            words: [LyricsDisplayWord(text: text, startMs: startMs, endMs: endMs)],
            startMs: startMs,
            endMs: endMs,
            role: .lead,
            oppositeAligned: oppositeAligned,
            lineTimed: true
        )
    }

    private static func staticLine(id: String, text: String) -> LyricsDisplayLine {
        LyricsDisplayLine(
            id: id,
            words: [LyricsDisplayWord(text: text, startMs: 0, endMs: 0)],
            startMs: 0,
            endMs: 0,
            role: .lead,
            untimed: true
        )
    }

    // MARK: - Track 1: Starlight Drift (224s, .syllable, rich showcase)

    private static let starlightDriftTimeline = LyricsDisplayTimeline(
        lines: [
            LyricsDisplayLine(
                id: "t1-l0",
                words: [],
                startMs: 0,
                endMs: 6_000,
                role: .interlude
            ),
            LyricsDisplayLine(
                id: "t1-l1",
                words: evenlyTimedWords(
                    [
                        ("Soft", false), ("ly", true), ("we", false), ("drift", false),
                        ("past", false), ("the", false), ("edge", false), ("of", false),
                        ("the", false), ("night", false)
                    ],
                    startMs: 6_000,
                    endMs: 14_500
                ),
                startMs: 6_000,
                endMs: 14_500,
                agent: "v1",
                role: .lead,
                translation: "Suavemente flotamos mas alla del borde de la noche"
            ),
            LyricsDisplayLine(
                id: "t1-l2",
                words: evenlyTimedWords(
                    [
                        ("Chas", false), ("ing", true), ("a", false), ("rib", false),
                        ("bon", true), ("of", false), ("sil", false), ("ver", true),
                        ("star", false), ("light", true)
                    ],
                    startMs: 15_000,
                    endMs: 24_000
                ),
                startMs: 15_000,
                endMs: 24_000,
                agent: "v1",
                role: .lead,
                translation: "Siguiendo una cinta de luz estelar plateada"
            ),
            LyricsDisplayLine(
                id: "t1-l3",
                words: evenlyTimedWords(
                    [
                        ("(sil", false), ("ver", true), ("star", false), ("light,", true),
                        ("fad", false), ("ing", true), ("slow)", false)
                    ],
                    startMs: 24_300,
                    endMs: 29_800
                ),
                startMs: 24_300,
                endMs: 29_800,
                agent: "v2",
                role: .background,
                translation: "(luz estelar plateada, desvaneciendose lento)"
            ),
            LyricsDisplayLine(
                id: "t1-l4",
                words: evenlyTimedWords(
                    [
                        ("Grav", false), ("i", true), ("ty", true), ("loos", false),
                        ("ens", true), ("its", false), ("hold", false), ("on", false),
                        ("our", false), ("hands", false)
                    ],
                    startMs: 30_500,
                    endMs: 39_500
                ),
                startMs: 30_500,
                endMs: 39_500,
                agent: "v1",
                role: .lead,
                translation: "La gravedad suelta su agarre en nuestras manos"
            ),
            LyricsDisplayLine(
                id: "t1-l5",
                words: [
                    LyricsDisplayWord(text: "Float", startMs: 40_000, endMs: 40_900),
                    LyricsDisplayWord(text: "ing", startMs: 40_900, endMs: 41_500, isPartOfWord: true),
                    LyricsDisplayWord(text: "through", startMs: 41_500, endMs: 42_500),
                    LyricsDisplayWord(text: "o", startMs: 42_500, endMs: 43_100),
                    LyricsDisplayWord(text: "ceans", startMs: 43_100, endMs: 43_800, isPartOfWord: true),
                    LyricsDisplayWord(text: "of", startMs: 43_800, endMs: 44_300),
                    LyricsDisplayWord(text: "star", startMs: 44_300, endMs: 45_000),
                    LyricsDisplayWord(text: "light", startMs: 45_000, endMs: 45_800, isPartOfWord: true),
                    heldWord("glow", startMs: 45_800, endMs: 48_800)
                ],
                startMs: 40_000,
                endMs: 48_800,
                agent: "v1",
                role: .lead,
                translation: "Flotando por oceanos de brillo estelar"
            ),
            LyricsDisplayLine(
                id: "t1-l6",
                words: evenlyTimedWords(
                    [
                        ("Do", false), ("you", false), ("hear", false), ("the", false),
                        ("qui", false), ("et", true), ("sat", false), ("el", true),
                        ("lites", true), ("call?", false)
                    ],
                    startMs: 49_500,
                    endMs: 59_000
                ),
                startMs: 49_500,
                endMs: 59_000,
                agent: "v2",
                role: .lead,
                oppositeAligned: true,
                translation: "Escuchas llamar a los satelites silenciosos?"
            ),
            LyricsDisplayLine(
                id: "t1-l7",
                words: [
                    LyricsDisplayWord(text: "We", startMs: 60_000, endMs: 60_800),
                    LyricsDisplayWord(text: "leave", startMs: 60_800, endMs: 61_800),
                    LyricsDisplayWord(text: "our", startMs: 61_800, endMs: 62_600),
                    LyricsDisplayWord(text: "sha", startMs: 62_600, endMs: 63_300),
                    LyricsDisplayWord(text: "dows", startMs: 63_300, endMs: 64_200, isPartOfWord: true),
                    LyricsDisplayWord(text: "where", startMs: 64_200, endMs: 65_100),
                    LyricsDisplayWord(text: "the", startMs: 65_100, endMs: 65_700),
                    LyricsDisplayWord(text: "moon", startMs: 65_700, endMs: 66_500),
                    LyricsDisplayWord(text: "light", startMs: 66_500, endMs: 67_400, isPartOfWord: true),
                    heldWord("falls", startMs: 67_400, endMs: 70_200)
                ],
                startMs: 60_000,
                endMs: 70_200,
                agent: "v1",
                role: .lead,
                translation: "Dejamos nuestras sombras donde cae la luz de la luna"
            ),
            LyricsDisplayLine(
                id: "t1-l8",
                words: evenlyTimedWords(
                    [
                        ("(in", false), ("to", true), ("the", false),
                        ("end", false), ("less", true), ("blue)", false)
                    ],
                    startMs: 70_800,
                    endMs: 76_800
                ),
                startMs: 70_800,
                endMs: 76_800,
                agent: "v2",
                role: .background,
                oppositeAligned: true,
                translation: "(hacia el azul infinito)"
            ),
            LyricsDisplayLine(
                id: "t1-l9",
                words: evenlyTimedWords(
                    [
                        ("Hold", false), ("on", false), ("to", false), ("the", false),
                        ("warmth", false), ("of", false), ("a", false), ("dis", false),
                        ("tant", true), ("sun", false)
                    ],
                    startMs: 78_000,
                    endMs: 89_000
                ),
                startMs: 78_000,
                endMs: 89_000,
                agent: "v1",
                role: .lead,
                translation: "Aferrate al calor de un sol lejano"
            ),
            LyricsDisplayLine(
                id: "t1-l10",
                words: evenlyTimedWords(
                    [
                        ("Two", false), ("small", false), ("or", false), ("bits", true),
                        ("spin", false), ("ning", true), ("in", false), ("to", true),
                        ("one", false)
                    ],
                    startMs: 90_000,
                    endMs: 102_000
                ),
                startMs: 90_000,
                endMs: 102_000,
                agent: "v1",
                role: .lead,
                translation: "Dos pequenas orbitas girando en una"
            ),
            LyricsDisplayLine(
                id: "t1-l11",
                words: [],
                startMs: 102_000,
                endMs: 118_000,
                role: .interlude
            ),
            LyricsDisplayLine(
                id: "t1-l12",
                words: evenlyTimedWords(
                    [
                        ("Con", false), ("stel", true), ("la", true), ("tions", true),
                        ("trace", false), ("a", false), ("map", false), ("on", false),
                        ("the", false), ("glass", false)
                    ],
                    startMs: 118_000,
                    endMs: 130_000
                ),
                startMs: 118_000,
                endMs: 130_000,
                agent: "v1",
                role: .lead,
                translation: "Las constelaciones trazan un mapa en el cristal"
            ),
            LyricsDisplayLine(
                id: "t1-l13",
                words: evenlyTimedWords(
                    [
                        ("Ev", false), ("ery", true), ("com", false), ("et", true),
                        ("whis", false), ("pers", true), ("as", false), ("we", false),
                        ("pass", false)
                    ],
                    startMs: 131_000,
                    endMs: 143_000
                ),
                startMs: 131_000,
                endMs: 143_000,
                agent: "v2",
                role: .lead,
                oppositeAligned: true,
                translation: "Cada cometa susurra cuando pasamos"
            ),
            LyricsDisplayLine(
                id: "t1-l14",
                words: evenlyTimedWords(
                    [
                        ("No", false), ("com", false), ("pass", true), ("need", false),
                        ("ed", true), ("in", false), ("this", false), ("weight", false),
                        ("less", true), ("sea", false)
                    ],
                    startMs: 144_500,
                    endMs: 157_500
                ),
                startMs: 144_500,
                endMs: 157_500,
                agent: "v1",
                role: .lead,
                translation: "No hace falta brujula en este mar sin peso"
            ),
            LyricsDisplayLine(
                id: "t1-l15",
                words: [
                    LyricsDisplayWord(text: "Just", startMs: 158_500, endMs: 159_800),
                    LyricsDisplayWord(text: "a", startMs: 159_800, endMs: 160_500),
                    LyricsDisplayWord(text: "stea", startMs: 160_500, endMs: 161_700),
                    LyricsDisplayWord(text: "dy", startMs: 161_700, endMs: 162_800, isPartOfWord: true),
                    LyricsDisplayWord(text: "pulse", startMs: 162_800, endMs: 164_600),
                    LyricsDisplayWord(text: "of", startMs: 164_600, endMs: 165_800),
                    heldWord("melody", startMs: 165_800, endMs: 171_500)
                ],
                startMs: 158_500,
                endMs: 171_500,
                agent: "v1",
                role: .lead,
                translation: "Solo un pulso constante de melodia"
            ),
            LyricsDisplayLine(
                id: "t1-l16",
                words: evenlyTimedWords(
                    [
                        ("(drift", false), ("ing", true), ("home,", false),
                        ("drift", false), ("ing", true), ("home)", false)
                    ],
                    startMs: 172_500,
                    endMs: 180_500
                ),
                startMs: 172_500,
                endMs: 180_500,
                agent: "v2",
                role: .background,
                translation: "(flotando a casa, flotando a casa)"
            ),
            LyricsDisplayLine(
                id: "t1-l17",
                words: evenlyTimedWords(
                    [
                        ("Turn", false), ("down", false), ("the", false), ("sta", false),
                        ("tic", true), ("till", false), ("the", false), ("dawn", false),
                        ("ar", false), ("rives", true)
                    ],
                    startMs: 182_000,
                    endMs: 196_000
                ),
                startMs: 182_000,
                endMs: 196_000,
                agent: "v1",
                role: .lead,
                translation: "Baja la estatica hasta que llegue el alba"
            ),
            LyricsDisplayLine(
                id: "t1-l18",
                words: [
                    LyricsDisplayWord(text: "We", startMs: 197_500, endMs: 198_800),
                    LyricsDisplayWord(text: "keep", startMs: 198_800, endMs: 200_400),
                    LyricsDisplayWord(text: "the", startMs: 200_400, endMs: 201_400),
                    LyricsDisplayWord(text: "star", startMs: 201_400, endMs: 203_000),
                    LyricsDisplayWord(text: "light", startMs: 203_000, endMs: 204_800, isPartOfWord: true),
                    LyricsDisplayWord(text: "drift", startMs: 204_800, endMs: 207_200),
                    heldWord("alive", startMs: 207_200, endMs: 214_000)
                ],
                startMs: 197_500,
                endMs: 214_000,
                agent: "v1",
                role: .lead,
                translation: "Mantenemos viva la deriva estelar"
            ),
            LyricsDisplayLine(
                id: "t1-l19",
                words: [],
                startMs: 214_000,
                endMs: 224_000,
                role: .interlude
            )
        ],
        syncType: .syllable,
        provider: "Astral Sync (Mock)",
        language: "en",
        instrumental: false
    )

    // MARK: - Track 2: Nebula Pulse (198s, .syllable with translations)

    private static let nebulaPulseTimeline = LyricsDisplayTimeline(
        lines: [
            LyricsDisplayLine(
                id: "t2-l0",
                words: [],
                startMs: 0,
                endMs: 8_000,
                role: .interlude
            ),
            LyricsDisplayLine(
                id: "t2-l1",
                words: evenlyTimedWords(
                    [
                        ("Vi", false), ("o", true), ("let", true), ("clouds", false),
                        ("be", false), ("gin", true), ("to", false), ("breathe", false)
                    ],
                    startMs: 8_000,
                    endMs: 20_000
                ),
                startMs: 8_000,
                endMs: 20_000,
                role: .lead,
                translation: "Las nubes violetas comienzan a respirar"
            ),
            LyricsDisplayLine(
                id: "t2-l2",
                words: evenlyTimedWords(
                    [
                        ("Un", false), ("der", true), ("neath", true), ("the", false),
                        ("qui", false), ("et", true), ("pul", false), ("sar", true),
                        ("beat", false)
                    ],
                    startMs: 21_000,
                    endMs: 34_000
                ),
                startMs: 21_000,
                endMs: 34_000,
                role: .lead,
                translation: "Bajo el pulso silencioso del pulsar"
            ),
            LyricsDisplayLine(
                id: "t2-l3",
                words: evenlyTimedWords(
                    [
                        ("Sig", false), ("nals", true), ("ripp", false), ("le", true),
                        ("through", false), ("the", false), ("deep", false)
                    ],
                    startMs: 36_000,
                    endMs: 50_000
                ),
                startMs: 36_000,
                endMs: 50_000,
                role: .lead,
                translation: "Las senales ondulan en la profundidad"
            ),
            LyricsDisplayLine(
                id: "t2-l4",
                words: [
                    LyricsDisplayWord(text: "Wak", startMs: 52_000, endMs: 53_500),
                    LyricsDisplayWord(text: "ing", startMs: 53_500, endMs: 54_800, isPartOfWord: true),
                    LyricsDisplayWord(text: "col", startMs: 54_800, endMs: 56_200),
                    LyricsDisplayWord(text: "ors", startMs: 56_200, endMs: 57_600, isPartOfWord: true),
                    LyricsDisplayWord(text: "from", startMs: 57_600, endMs: 59_000),
                    LyricsDisplayWord(text: "their", startMs: 59_000, endMs: 60_500),
                    heldWord("sleep", startMs: 60_500, endMs: 66_000)
                ],
                startMs: 52_000,
                endMs: 66_000,
                role: .lead,
                translation: "Despertando colores de su sueno"
            ),
            LyricsDisplayLine(
                id: "t2-l5",
                words: [],
                startMs: 66_000,
                endMs: 84_000,
                role: .interlude
            ),
            LyricsDisplayLine(
                id: "t2-l6",
                words: evenlyTimedWords(
                    [
                        ("Ev", false), ("ery", true), ("wave", false), ("is", false),
                        ("pull", false), ("ing", true), ("near", false)
                    ],
                    startMs: 84_000,
                    endMs: 100_000
                ),
                startMs: 84_000,
                endMs: 100_000,
                role: .lead,
                translation: "Cada onda se acerca mas"
            ),
            LyricsDisplayLine(
                id: "t2-l7",
                words: evenlyTimedWords(
                    [
                        ("Cry", false), ("stal", true), ("clear", false), ("in", false),
                        ("mid", false), ("night", true), ("air", false)
                    ],
                    startMs: 102_000,
                    endMs: 120_000
                ),
                startMs: 102_000,
                endMs: 120_000,
                role: .lead,
                translation: "Cristalina en el aire de medianoche"
            ),
            LyricsDisplayLine(
                id: "t2-l8",
                words: evenlyTimedWords(
                    [
                        ("Let", false), ("the", false), ("neb", false), ("u", true),
                        ("la", true), ("pulse", false), ("guide", false), ("us", false),
                        ("through", false)
                    ],
                    startMs: 124_000,
                    endMs: 146_000
                ),
                startMs: 124_000,
                endMs: 146_000,
                role: .lead,
                translation: "Deja que el pulso de la nebulosa nos guie"
            ),
            LyricsDisplayLine(
                id: "t2-l9",
                words: evenlyTimedWords(
                    [
                        ("Fade", false), ("in", false), ("to", true), ("the", false),
                        ("gold", false), ("en", true), ("hue", false)
                    ],
                    startMs: 150_000,
                    endMs: 176_000
                ),
                startMs: 150_000,
                endMs: 176_000,
                role: .lead,
                translation: "Desvanecete en el tono dorado"
            ),
            LyricsDisplayLine(
                id: "t2-l10",
                words: [],
                startMs: 176_000,
                endMs: 198_000,
                role: .interlude
            )
        ],
        syncType: .syllable,
        provider: "Astral Sync (Mock)",
        language: "en",
        instrumental: false
    )

    // MARK: - Track 3: Event Horizon (246s, .line synced)

    private static let eventHorizonTimeline = LyricsDisplayTimeline(
        lines: [
            lineSyncedLine(id: "t3-l0", text: "Standing at the edge where the light bends back", startMs: 8_000, endMs: 26_000),
            lineSyncedLine(id: "t3-l1", text: "Engines humming low on a silver track", startMs: 27_000, endMs: 46_000),
            lineSyncedLine(id: "t3-l2", text: "Clocks slow down as the horizon glows", startMs: 48_000, endMs: 68_000),
            lineSyncedLine(id: "t3-l3", text: "Into the pull where no radio goes", startMs: 70_000, endMs: 92_000),
            lineSyncedLine(id: "t3-l4", text: "Zero gravity, zero fear tonight", startMs: 96_000, endMs: 120_000, oppositeAligned: true),
            lineSyncedLine(id: "t3-l5", text: "Crossing the threshold into blinding white", startMs: 124_000, endMs: 150_000),
            lineSyncedLine(id: "t3-l6", text: "Echoes of tomorrow ripple in the wake", startMs: 156_000, endMs: 184_000),
            lineSyncedLine(id: "t3-l7", text: "Every quiet promise we are bold enough to make", startMs: 188_000, endMs: 218_000),
            lineSyncedLine(id: "t3-l8", text: "Beyond the event horizon, we arrive", startMs: 220_000, endMs: 244_000)
        ],
        syncType: .line,
        provider: "Astral Lines (Mock)",
        language: "en",
        instrumental: false
    )

    // MARK: - Track 4: Lunar Tide (211s, .static unsynced plain lyrics)

    private static let lunarTideTimeline = LyricsDisplayTimeline(
        lines: [
            staticLine(id: "t4-l0", text: "Silver water climbs the quiet shore"),
            staticLine(id: "t4-l1", text: "Carrying the lanterns we left before"),
            staticLine(id: "t4-l2", text: "Every crescent wave knows the way back home"),
            staticLine(id: "t4-l3", text: "Tracing constellations in the sea-salt foam"),
            staticLine(id: "t4-l4", text: "Breathe in the hush of the lunar tide"),
            staticLine(id: "t4-l5", text: "Nothing left to hurry, nothing left to hide"),
            staticLine(id: "t4-l6", text: "Wait for the morning on the harbor stone"),
            staticLine(id: "t4-l7", text: "Listening to the ocean keep its steady tone")
        ],
        syncType: .static,
        provider: "Astral Plain (Mock)",
        language: "en",
        instrumental: false
    )

    // MARK: - Track 5: Solar Wind (185s, instrumental)

    private static let solarWindTimeline = LyricsDisplayTimeline(
        lines: [],
        syncType: .static,
        provider: "Astral Sync (Mock)",
        language: nil,
        instrumental: true
    )

    // MARK: - Track 6: Midnight Observatory (263s, .syllable)

    private static let midnightObservatoryTimeline = LyricsDisplayTimeline(
        lines: [
            LyricsDisplayLine(
                id: "t6-l0",
                words: [],
                startMs: 0,
                endMs: 10_000,
                role: .interlude
            ),
            LyricsDisplayLine(
                id: "t6-l1",
                words: evenlyTimedWords(
                    [
                        ("Brass", false), ("and", false), ("glass", false), ("beneath", false),
                        ("the", false), ("o", false), ("pen", true), ("dome", false)
                    ],
                    startMs: 10_000,
                    endMs: 28_000
                ),
                startMs: 10_000,
                endMs: 28_000,
                role: .lead
            ),
            LyricsDisplayLine(
                id: "t6-l2",
                words: evenlyTimedWords(
                    [
                        ("Count", false), ("ing", true), ("an", false), ("cient", true),
                        ("pho", false), ("tons", true), ("wan", false), ("der", true),
                        ("ing", true), ("home", false)
                    ],
                    startMs: 30_000,
                    endMs: 52_000
                ),
                startMs: 30_000,
                endMs: 52_000,
                role: .lead
            ),
            LyricsDisplayLine(
                id: "t6-l3",
                words: evenlyTimedWords(
                    [
                        ("Notes", false), ("in", false), ("the", false), ("mar", false),
                        ("gin", true), ("of", false), ("a", false), ("mid", false),
                        ("night", true), ("log", false)
                    ],
                    startMs: 55_000,
                    endMs: 80_000
                ),
                startMs: 55_000,
                endMs: 80_000,
                role: .lead
            ),
            LyricsDisplayLine(
                id: "t6-l4",
                words: [
                    LyricsDisplayWord(text: "High", startMs: 83_000, endMs: 86_000),
                    LyricsDisplayWord(text: "a", startMs: 86_000, endMs: 87_500),
                    LyricsDisplayWord(text: "bove", startMs: 87_500, endMs: 90_500, isPartOfWord: true),
                    LyricsDisplayWord(text: "the", startMs: 90_500, endMs: 92_500),
                    LyricsDisplayWord(text: "val", startMs: 92_500, endMs: 95_000),
                    LyricsDisplayWord(text: "ley", startMs: 95_000, endMs: 97_500, isPartOfWord: true),
                    heldWord("fog", startMs: 97_500, endMs: 104_000)
                ],
                startMs: 83_000,
                endMs: 104_000,
                role: .lead
            ),
            LyricsDisplayLine(
                id: "t6-l5",
                words: [],
                startMs: 104_000,
                endMs: 128_000,
                role: .interlude
            ),
            LyricsDisplayLine(
                id: "t6-l6",
                words: evenlyTimedWords(
                    [
                        ("Lan", false), ("terns", true), ("dim", false), ("so", false),
                        ("all", false), ("the", false), ("ne", false), ("bu", true),
                        ("lae", true), ("shine", false)
                    ],
                    startMs: 128_000,
                    endMs: 158_000
                ),
                startMs: 128_000,
                endMs: 158_000,
                role: .lead
            ),
            LyricsDisplayLine(
                id: "t6-l7",
                words: evenlyTimedWords(
                    [
                        ("Quiet", false), ("mir", false), ("rors", true), ("keep", false),
                        ("the", false), ("shape", false), ("of", false), ("time", false)
                    ],
                    startMs: 162_000,
                    endMs: 196_000
                ),
                startMs: 162_000,
                endMs: 196_000,
                role: .lead
            ),
            LyricsDisplayLine(
                id: "t6-l8",
                words: [
                    LyricsDisplayWord(text: "Watch", startMs: 200_000, endMs: 204_000),
                    LyricsDisplayWord(text: "the", startMs: 204_000, endMs: 206_500),
                    LyricsDisplayWord(text: "night", startMs: 206_500, endMs: 211_000),
                    LyricsDisplayWord(text: "sky", startMs: 211_000, endMs: 215_500),
                    LyricsDisplayWord(text: "slow", startMs: 215_500, endMs: 219_500),
                    LyricsDisplayWord(text: "ly", startMs: 219_500, endMs: 222_500, isPartOfWord: true),
                    heldWord("turn", startMs: 222_500, endMs: 238_000)
                ],
                startMs: 200_000,
                endMs: 238_000,
                role: .lead
            ),
            LyricsDisplayLine(
                id: "t6-l9",
                words: [],
                startMs: 238_000,
                endMs: 263_000,
                role: .interlude
            )
        ],
        syncType: .syllable,
        provider: "Astral Sync (Mock)",
        language: "en",
        instrumental: false
    )
}
