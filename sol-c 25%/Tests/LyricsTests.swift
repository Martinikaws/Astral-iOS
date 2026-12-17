// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)

import XCTest
@testable import AstralLyrics

final class LyricsTests: XCTestCase {
    func testStandardLrcMultiTagOffsetAndBreaks() {
        let lrc = """
        [ti:Starlight]
        [ar:Astral]
        [offset:500]
        [00:05.00]First line
        [00:08.5][00:20.250]Chorus line
        [00:12.00]
        [00:13.00]♪
        [00:18.00]Verse two
        """

        let timeline = LyricsParser.parseLRC(lrc, provider: "LRCLIB", songDurationMs: 30_000)
        XCTAssertEqual(timeline.syncType, .line)
        XCTAssertTrue(timeline.isSynced)
        XCTAssertFalse(timeline.isWordSynced)
        XCTAssertEqual(timeline.lines.count, 4)

        // Offset +500 shifts timestamps 500ms earlier.
        XCTAssertEqual(timeline.lines[0].startMs, 4_500)
        XCTAssertEqual(timeline.lines[0].fullText, "First line")
        XCTAssertEqual(timeline.lines[1].startMs, 8_000)
        XCTAssertEqual(timeline.lines[1].fullText, "Chorus line")
        // Instrumental break at 11_500 ends the chorus line immediately.
        XCTAssertEqual(timeline.lines[1].endMs, 11_500)
        XCTAssertEqual(timeline.lines[2].startMs, 17_500)
        XCTAssertEqual(timeline.lines[2].fullText, "Verse two")
        XCTAssertEqual(timeline.lines[3].startMs, 19_750)
        XCTAssertEqual(timeline.lines[3].fullText, "Chorus line")

        XCTAssertEqual(timeline.activeLineIndex(atMs: 5_000), 0)
        XCTAssertEqual(timeline.activeLineIndex(atMs: 9_000), 1)
    }

    func testEnhancedLrcWordAndSyllableParsing() {
        let elrc = """
        [00:01.00]<00:01.00>Star<00:01.40>light <00:02.00>shines<00:02.80>
        [00:04.00]Plain line inside word synced
        """

        let timeline = LyricsParser.parseLRC(elrc, provider: "Enhanced")
        XCTAssertEqual(timeline.syncType, .syllable)
        XCTAssertTrue(timeline.isWordSynced)
        XCTAssertEqual(timeline.lines.count, 2)

        let line0 = timeline.lines[0]
        XCTAssertFalse(line0.lineTimed)
        XCTAssertEqual(line0.words.count, 3)
        XCTAssertEqual(line0.words[0].text, "Star")
        XCTAssertEqual(line0.words[0].startMs, 1_000)
        XCTAssertEqual(line0.words[0].endMs, 1_400)
        XCTAssertFalse(line0.words[0].isPartOfWord)

        XCTAssertEqual(line0.words[1].text, "light")
        XCTAssertEqual(line0.words[1].startMs, 1_400)
        XCTAssertEqual(line0.words[1].endMs, 2_000)
        XCTAssertTrue(line0.words[1].isPartOfWord)

        XCTAssertEqual(line0.words[2].text, "shines")
        XCTAssertEqual(line0.words[2].startMs, 2_000)
        XCTAssertEqual(line0.words[2].endMs, 2_800)
        XCTAssertFalse(line0.words[2].isPartOfWord)

        XCTAssertEqual(line0.fullText, "Starlight shines")
        XCTAssertEqual(timeline.activeWordIndex(inLine: 0, atMs: 1_500), 1)
        XCTAssertTrue(timeline.lines[1].lineTimed)
    }

    func testYrcAndKrcWordTimedParsers() {
        let yrc = """
        {"t":0,"c":[{"tx":"Credit"}]}
        [1000,2000](1000,400,0)Hel(1400,600,0)lo (2000,1000,0)world
        [3500,1000](3500,500,0)Composer : (4000,500,0)Someone
        """
        let yrcTimeline = LyricsParser.parseAuto(yrc, provider: "NetEase")
        XCTAssertEqual(yrcTimeline.syncType, .syllable)
        XCTAssertEqual(yrcTimeline.lines.count, 1)
        XCTAssertEqual(yrcTimeline.lines[0].fullText, "Hello world")
        XCTAssertEqual(yrcTimeline.lines[0].words.map(\.isPartOfWord), [false, true, false])
        XCTAssertEqual(yrcTimeline.lines[0].words[2].startMs, 2_000)
        XCTAssertEqual(yrcTimeline.lines[0].words[2].endMs, 3_000)

        let krc = """
        [0,1000]<0,500,0>作词：<500,500,0>Author
        [2000,1500]<0,500,0>Night<500,400,0>fall <900,600,0>comes
        """
        let krcTimeline = LyricsParser.parseAuto(krc, provider: "Kugou")
        XCTAssertEqual(krcTimeline.syncType, .syllable)
        XCTAssertEqual(krcTimeline.lines.count, 1)
        XCTAssertEqual(krcTimeline.lines[0].fullText, "Nightfall comes")
        XCTAssertEqual(krcTimeline.lines[0].words[0].startMs, 2_000)
        XCTAssertEqual(krcTimeline.lines[0].words[1].startMs, 2_500)
        XCTAssertEqual(krcTimeline.lines[0].words[1].isPartOfWord, true)
        XCTAssertEqual(krcTimeline.lines[0].words[2].endMs, 3_500)
    }

    func testDisplayTimelineInterludesAndLetterSynthesis() {
        let lines = [
            LyricsLine(
                words: [LyricsWord(text: "Shine", startMs: 4_000, endMs: 5_500)],
                startMs: 4_000,
                endMs: 5_500
            ),
            LyricsLine(
                words: [LyricsWord(text: "مرحبا", startMs: 10_000, endMs: 12_000)],
                startMs: 10_000,
                endMs: 12_000
            ),
            LyricsLine(
                words: [LyricsWord(text: "Quick", startMs: 12_500, endMs: 13_000)],
                startMs: 12_500,
                endMs: 13_000
            ),
        ]

        let display = LyricsTimelineBuilder.buildDisplayTimeline(
            lines: lines,
            minimalMode: false,
            holdThroughShortGaps: true
        )
        // Intro interlude (0..4000) + line 0 + interlude (5500..10000) + line 1 (stretched to 12500) + line 2.
        XCTAssertEqual(display.count, 5)
        XCTAssertTrue(display[0].isInterlude)
        XCTAssertEqual(display[0].startMs, 0)
        XCTAssertEqual(display[0].endMs, 4_000)
        XCTAssertTrue(display[2].isInterlude)
        XCTAssertEqual(display[3].endMs, 12_500)

        let dots = LyricsTimelineBuilder.interludeDotTimes(startMs: 0, endMs: 6_000)
        XCTAssertEqual(dots.count, 3)
        XCTAssertEqual(dots[0].startMs, 0)
        XCTAssertEqual(dots[2].endMs, 5_450)

        let synthesized = LyricsTimelineBuilder.synthesizeLetters(in: lines)
        // "Shine" (1500ms >= 1000ms, LTR) -> split into 5 letters over [4000, 5250].
        XCTAssertTrue(synthesized[0].words[0].isLetterGroup)
        XCTAssertEqual(synthesized[0].words[0].letters.map(\.char), ["S", "h", "i", "n", "e"])
        XCTAssertEqual(synthesized[0].words[0].endMs, 5_250)
        // Arabic RTL word is NOT split into letters.
        XCTAssertFalse(synthesized[1].words[0].isLetterGroup)
        // Short 500ms word is NOT split into letters.
        XCTAssertFalse(synthesized[2].words[0].isLetterGroup)
    }

    func testLrcLibExactAndSearchFallback() async throws {
        let client = MockLyricsHTTPClient { url in
            if url.path == "/api/get" {
                return LyricsHTTPResponse(statusCode: 404, body: Data())
            }
            if url.path == "/api/search" {
                let json = """
                [
                  {"duration": 180, "plainLyrics": "Plain only", "syncedLyrics": null, "instrumental": false},
                  {"duration": 181, "plainLyrics": "Plain too", "syncedLyrics": "[00:01.00]Synced match", "instrumental": false},
                  {"duration": 250, "plainLyrics": "Wrong length", "syncedLyrics": "[00:01.00]Too long", "instrumental": false}
                ]
                """
                return LyricsHTTPResponse(statusCode: 200, body: Data(json.utf8))
            }
            return LyricsHTTPResponse(statusCode: 500, body: Data())
        }

        let provider = LrcLibLyricsProvider(httpClient: client)
        let query = LyricsTrackQuery(title: "Starlight", artist: "Astral", album: "Sky", durationMs: 180_000)
        let timeline = try await provider.fetchLyrics(for: query)

        XCTAssertNotNil(timeline)
        XCTAssertEqual(timeline?.provider, "LRCLIB")
        XCTAssertEqual(timeline?.syncType, LyricsSyncType.line)
        XCTAssertEqual(timeline?.lines.first?.fullText, "Synced match")
    }

    func testProviderChainPreferenceAndCircuitBreaker() async throws {
        let clock = MutableClock(nowMs: 1_000)
        let failingWord = StubLyricsProvider(
            id: "word-flaky",
            displayName: "FlakyWord",
            supportsWordSync: true,
            handler: { _ in throw LyricsProviderError.providerDown(id: "word-flaky", reason: "HTTP 503") }
        )
        let lineSynced = StubLyricsProvider(
            id: "lrclib",
            displayName: "LRCLIB",
            supportsWordSync: false,
            handler: { _ in LyricsParser.parseLRC("[00:01.00]Line fallback", provider: "LRCLIB") }
        )

        let chain = LyricsProviderChain(
            providers: [failingWord, lineSynced],
            failuresToRest: 2,
            restMs: 30_000,
            nowMs: { clock.current }
        )
        let query = LyricsTrackQuery(title: "Song", artist: "Artist", durationMs: 120_000)

        let first = try await chain.fetchLyrics(for: query, preferWordSync: true)
        XCTAssertEqual(first?.provider, "LRCLIB")
        let restingAfterOne = await chain.isResting(providerId: "word-flaky")
        XCTAssertFalse(restingAfterOne)

        _ = try await chain.fetchLyrics(for: query, preferWordSync: true)
        let restingAfterTwo = await chain.isResting(providerId: "word-flaky")
        XCTAssertTrue(restingAfterTwo)

        // Advance past rest window -> provider is eligible again.
        clock.advance(by: 31_000)
        let restingAfterWait = await chain.isResting(providerId: "word-flaky")
        XCTAssertFalse(restingAfterWait)
    }

    func testTtmlWordSyncedDuetBackingAndHeadTranslation() {
        let ttml = """
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata" xmlns:itunes="http://music.apple.com/lyric-ttml-internal">
          <head>
            <metadata>
              <iTunesMetadata>
                <translations>
                  <translation xml:lang="en">
                    <text for="L1">Starlight shines</text>
                  </translation>
                </translations>
                <transliterations>
                  <transliteration>
                    <text for="L1">Byeolbit bichi</text>
                  </transliteration>
                </transliterations>
              </iTunesMetadata>
            </metadata>
          </head>
          <body>
            <div>
              <p begin="00:01.000" end="00:03.500" ttm:agent="v2" itunes:key="L1">
                <span begin="00:01.000" end="00:01.500">Star</span><span begin="00:01.500" end="00:02.000">light</span> <span begin="00:02.100" end="00:03.000">glows</span>
                <span ttm:role="x-bg"><span begin="00:02.500" end="00:03.400">(oh yeah)</span></span>
              </p>
            </div>
          </body>
        </tt>
        """

        let timeline = LyricsParser.parseAuto(ttml, provider: "AMLL TTML DB")
        XCTAssertEqual(timeline.syncType, .syllable)
        XCTAssertEqual(timeline.lines.count, 2)

        let lead = timeline.lines[0]
        XCTAssertEqual(lead.role, .lead)
        XCTAssertTrue(lead.oppositeAligned)
        XCTAssertEqual(lead.fullText, "Starlight glows")
        XCTAssertEqual(lead.words.map(\.isPartOfWord), [false, true, false])
        XCTAssertEqual(lead.translation, "Starlight shines")

        let bg = timeline.lines[1]
        XCTAssertEqual(bg.role, .background)
        XCTAssertEqual(bg.groupId, lead.groupId)
        XCTAssertEqual(bg.fullText, "oh yeah")
    }

    func testLyricsMatchAndVersions() {
        XCTAssertEqual(LyricsMatch.fold("Beyoncé & Weiß"), "beyonce & weiss")
        XCTAssertTrue(LyricsMatch.sameArtist("Lee Hi", "Hi Lee"))
        XCTAssertTrue(LyricsVersions.otherVersion(theirs: "Dynamite (NightTime Remix)", ours: "Dynamite"))
        XCTAssertFalse(LyricsVersions.otherVersion(theirs: "Style (Taylor's Version)", ours: "Style"))
        XCTAssertFalse(LyricsVersions.otherVersion(theirs: "Starlight (2015 Remaster)", ours: "Starlight"))
    }

    func testSpicyAmllLrcMuxAndUnisonProviders() async throws {
        let spicyJSON = """
        {
          "Type": "Syllable",
          "Content": [
            {
              "OppositeAligned": true,
              "Lead": {
                "Syllables": [
                  {"Text": "Hel", "StartTime": 1.0, "EndTime": 1.4, "PartOfWord": true},
                  {"Text": "lo", "StartTime": 1.4, "EndTime": 1.9, "PartOfWord": false},
                  {"Text": "world", "StartTime": 2.0, "EndTime": 2.6, "PartOfWord": false}
                ]
              },
              "Background": [
                {"Text": "(echo)", "StartTime": 2.2, "EndTime": 2.8}
              ]
            }
          ]
        }
        """
        let spicyClient = MockLyricsHTTPClient { _ in
            LyricsHTTPResponse(statusCode: 200, body: Data(spicyJSON.utf8))
        }
        let spicy = SpicyLyricsProvider(httpClient: spicyClient)
        let spicyTimeline = try await spicy.fetchLyrics(for: LyricsTrackQuery(trackId: "spotify:track:abc123", title: "Hello", artist: "Adele", durationMs: 180_000))
        XCTAssertEqual(spicyTimeline?.syncType, LyricsSyncType.syllable)
        XCTAssertEqual(spicyTimeline?.lines.count, 2)
        XCTAssertEqual(spicyTimeline?.lines[0].fullText, "Hello world")
        XCTAssertEqual(spicyTimeline?.lines[0].oppositeAligned, true)
        XCTAssertEqual(spicyTimeline?.lines[1].role, LyricsLineRole.background)

        let lrcMuxJSON = """
        {
          "meta": {"source": {"name": "Apple"}},
          "track": {"title": "Starlight", "artist": "Astral", "duration": 180},
          "lines": [
            {
              "start": 1.0,
              "end": 2.5,
              "text": "Hello world",
              "words": [
                {"text": "Hello", "start": 1.0, "end": 1.7},
                {"text": "world", "start": 1.8, "end": 2.5}
              ]
            }
          ]
        }
        """
        let muxClient = MockLyricsHTTPClient { _ in
            LyricsHTTPResponse(statusCode: 200, body: Data(lrcMuxJSON.utf8))
        }
        let mux = LrcMuxLyricsProvider(httpClient: muxClient)
        let muxTimeline = try await mux.fetchLyrics(for: LyricsTrackQuery(title: "Starlight", artist: "Astral", durationMs: 180_000))
        XCTAssertEqual(muxTimeline?.provider, "LRCMux · Apple")
        XCTAssertEqual(muxTimeline?.syncType, LyricsSyncType.syllable)
        XCTAssertEqual(muxTimeline?.lines.first?.fullText, "Hello world")

        // Spotify-only providers skip non-Spotify URIs without making HTTP calls.
        let neverCalledClient = MockLyricsHTTPClient { _ in
            XCTFail("Expected Spotify-only provider to skip non-Spotify track URI")
            return LyricsHTTPResponse(statusCode: 500, body: Data())
        }
        let ytmQuery = LyricsTrackQuery(trackId: "ytmusic:track:dQw4w9WgXcQ", title: "Never", artist: "Rick", durationMs: 213_000)
        let spicySkipped = try await SpicyLyricsProvider(httpClient: neverCalledClient).fetchLyrics(for: ytmQuery)
        let amllSkipped = try await AMLLLyricsProvider(httpClient: neverCalledClient).fetchLyrics(for: ytmQuery)
        XCTAssertNil(spicySkipped)
        XCTAssertNil(amllSkipped)

        // AMLL TTML DB lookup by Spotify URI
        let amllTTML = """
        <tt xmlns="http://www.w3.org/ns/ttml">
          <body><div>
            <p begin="00:01.000" end="00:03.000">
              <span begin="00:01.000" end="00:01.800">Star</span><span begin="00:01.800" end="00:03.000">light</span>
            </p>
          </div></body>
        </tt>
        """
        let amllClient = MockLyricsHTTPClient { _ in
            LyricsHTTPResponse(statusCode: 200, body: Data(amllTTML.utf8))
        }
        let amllTimeline = try await AMLLLyricsProvider(httpClient: amllClient).fetchLyrics(
            for: LyricsTrackQuery(trackId: "spotify:track:abc123", title: "Starlight", artist: "Astral", durationMs: 180_000)
        )
        XCTAssertEqual(amllTimeline?.provider, "AMLL TTML DB")
        XCTAssertEqual(amllTimeline?.syncType, LyricsSyncType.syllable)
        XCTAssertEqual(amllTimeline?.lines.first?.fullText, "Starlight")

        // Unison search + detail fallback
        let unisonSearchJSON = """
        {"data": [{"id": "42", "song": "Starlight", "artist": "Astral"}]}
        """
        let unisonDetailJSON = """
        {"data": {"lyrics": "[00:01.00]Hello from Unison", "format": "lrc"}}
        """
        let unisonClient = MockLyricsHTTPClient { url in
            if url.path.contains("/lyrics/search") {
                return LyricsHTTPResponse(statusCode: 200, body: Data(unisonSearchJSON.utf8))
            }
            return LyricsHTTPResponse(statusCode: 200, body: Data(unisonDetailJSON.utf8))
        }
        let unisonTimeline = try await UnisonLyricsProvider(httpClient: unisonClient).fetchLyrics(
            for: LyricsTrackQuery(title: "Starlight", artist: "Astral", durationMs: 180_000)
        )
        XCTAssertEqual(unisonTimeline?.provider, "Unison")
        XCTAssertEqual(unisonTimeline?.syncType, LyricsSyncType.line)
        XCTAssertEqual(unisonTimeline?.lines.first?.fullText, "Hello from Unison")
    }

    func testMalformedExtremeTimingsDoNotTrap() {
        XCTAssertEqual(LyricsTTMLParser.parseClockMs("1e20s"), -1)
        XCTAssertEqual(LyricsTTMLParser.parseClockMs("-5.0s"), -1)
        XCTAssertEqual(LyricsTTMLParser.parseClockMs("999999999999:00:00"), -1)

        let badLrc = """
        [offset:-9223372036854775808]
        [00:05.00]Valid line
        [999999999999999999:00.00]Overflow line
        """
        let lrcTimeline = LyricsParser.parseLRC(badLrc, provider: "Test")
        XCTAssertEqual(lrcTimeline.lines.count, 1)

        let badYrc = "[9223372036854775800,99999](9223372036854775800,99999,0)Boom"
        XCTAssertTrue(LyricsParser.parseYRC(badYrc, provider: "NetEase").isEmpty)

        let badKrc = "[9223372036854775800,99999]<99999,99999,0>Boom"
        XCTAssertTrue(LyricsParser.parseKRC(badKrc, provider: "Kugou").isEmpty)

        let badSpicy = Data(#"{"Type":"Line","Content":[{"Text":"Hi","StartTime":1e20,"EndTime":1e21}]}"#.utf8)
        _ = SpicyLyricsProvider.parseResponse(data: badSpicy, durationMs: 180_000)
    }

    func testLrcLibRejectsWrongArtistAndLiveVersion() async throws {
        let client = MockLyricsHTTPClient { url in
            if url.path == "/api/get" {
                let wrongExact = """
                {"trackName": "Starlight (Live)", "artistName": "Astral", "duration": 180, "syncedLyrics": "[00:01.00]Live crowd"}
                """
                return LyricsHTTPResponse(statusCode: 200, body: Data(wrongExact.utf8))
            }
            let searchJSON = """
            [
              {"trackName": "Starlight", "artistName": "Different Band", "duration": 180, "syncedLyrics": "[00:01.00]Wrong artist"},
              {"trackName": "Starlight (Live)", "artistName": "Astral", "duration": 180, "syncedLyrics": "[00:01.00]Wrong version"},
              {"trackName": "Starlight", "artistName": "Astral", "duration": 182, "syncedLyrics": "[00:01.00]Farther match"},
              {"trackName": "Starlight", "artistName": "Astral", "duration": 180.2, "syncedLyrics": "[00:01.00]Closest studio match"}
            ]
            """
            return LyricsHTTPResponse(statusCode: 200, body: Data(searchJSON.utf8))
        }

        let provider = LrcLibLyricsProvider(httpClient: client)
        let query = LyricsTrackQuery(title: "Starlight", artist: "Astral", durationMs: 180_000)
        let timeline = try await provider.fetchLyrics(for: query)
        XCTAssertEqual(timeline?.lines.first?.fullText, "Closest studio match")
    }

    func testProviderChainThrowsOnPartialFailureWithNoLyrics() async {
        let missProvider = StubLyricsProvider(
            id: "miss",
            displayName: "Miss",
            supportsWordSync: true,
            handler: { _ in nil }
        )
        let failingProvider = StubLyricsProvider(
            id: "down",
            displayName: "Down",
            supportsWordSync: false,
            handler: { _ in throw LyricsProviderError.providerDown(id: "down", reason: "HTTP 503") }
        )
        let chain = LyricsProviderChain(providers: [missProvider, failingProvider])
        let query = LyricsTrackQuery(title: "Song", artist: "Artist", durationMs: 180_000)
        do {
            _ = try await chain.fetchLyrics(for: query)
            XCTFail("Expected partial outage with no lyrics to throw instead of returning nil")
        } catch let error as LyricsProviderError {
            XCTAssertEqual(error, .providerDown(id: "down", reason: "HTTP 503"))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testEnhancedLrcAndTtmlPreservePrefixBeforeFirstWordTag() {
        let elrc = "[00:01.00]Hello <00:02.00>world"
        let lrcTimeline = LyricsParser.parseLRC(elrc, provider: "Enhanced")
        XCTAssertEqual(lrcTimeline.lines.first?.fullText, "Hello world")

        let ttml = """
        <tt xmlns="http://www.w3.org/ns/ttml">
          <body><div>
            <p begin="00:01.000" end="00:03.000">Hello <span begin="00:02.000" end="00:03.000">world</span></p>
          </div></body>
        </tt>
        """
        let ttmlTimeline = LyricsTTMLParser.parse(ttml, provider: "TTML")
        XCTAssertEqual(ttmlTimeline?.lines.first?.fullText, "Hello world")
    }

    func testSpicyAndLrcMuxMillisecondScaleHeuristics() {
        let spicyExplicitMs = """
        {
          "Type": "Line",
          "Content": [
            {"Text": "Intro", "startMs": 1500, "endMs": 3500}
          ]
        }
        """
        let spicyTimeline = SpicyLyricsProvider.parseResponse(data: Data(spicyExplicitMs.utf8), durationMs: 180_000)
        XCTAssertEqual(spicyTimeline?.lines.first?.startMs, 1_500)
        XCTAssertEqual(spicyTimeline?.lines.first?.endMs, 3_500)

        let lrcMuxWordOnlyMs = """
        {
          "lines": [
            {
              "text": "Hello world",
              "words": [
                {"text": "Hello", "start": 1500, "end": 2200},
                {"text": "world", "start": 2300, "end": 3500}
              ]
            }
          ]
        }
        """
        let muxQuery = LyricsTrackQuery(title: "Hello", artist: "Artist", durationMs: 180_000)
        let muxTimeline = LrcMuxLyricsProvider.parseResponse(data: Data(lrcMuxWordOnlyMs.utf8), query: muxQuery)
        XCTAssertEqual(muxTimeline?.lines.first?.words.first?.startMs, 1_500)
        XCTAssertEqual(muxTimeline?.lines.first?.words.last?.endMs, 3_500)
    }

    func testFullChainSkipsUnauthenticatedSpicyAndDisabledProviders() async throws {
        let lock = NSLock()
        var requestedHosts: [String] = []
        let recordingClient = MockLyricsHTTPClient { url in
            lock.lock()
            requestedHosts.append(URLComponents(url: url, resolvingAgainstBaseURL: false)?.host ?? "")
            lock.unlock()
            return LyricsHTTPResponse(statusCode: 404, body: Data())
        }

        let chain = LyricsProviderChain.fullChain(
            httpClient: recordingClient,
            spicyAPIKeyProvider: { nil },
            isProviderEnabled: { id in id != "lrcmux" && id != "unison" }
        )
        let query = LyricsTrackQuery(trackId: "spotify:track:abc123", title: "Starlight", artist: "Astral", durationMs: 180_000)
        _ = try await chain.fetchLyrics(for: query)

        XCTAssertFalse(requestedHosts.contains("api.spicylyrics.org"))
        XCTAssertFalse(requestedHosts.contains("api.lrcmux.dev"))
        XCTAssertFalse(requestedHosts.contains("unison.boidu.dev"))
        XCTAssertTrue(requestedHosts.contains("raw.githubusercontent.com"))
        XCTAssertTrue(requestedHosts.contains("lrclib.net"))
    }
}

// MARK: - Test Doubles

private final class MockLyricsHTTPClient: LyricsHTTPClient, @unchecked Sendable {
    private let responder: (URL) throws -> LyricsHTTPResponse

    init(responder: @escaping (URL) throws -> LyricsHTTPResponse) {
        self.responder = responder
    }

    func get(url: URL, headers: [String: String]) async throws -> LyricsHTTPResponse {
        try responder(url)
    }
}

private struct StubLyricsProvider: LyricsProvider {
    let id: String
    let displayName: String
    let supportsWordSync: Bool
    let handler: @Sendable (LyricsTrackQuery) async throws -> LyricsTimeline?

    func fetchLyrics(for query: LyricsTrackQuery) async throws -> LyricsTimeline? {
        try await handler(query)
    }
}

private final class MutableClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int64

    init(nowMs: Int64) {
        self.value = nowMs
    }

    var current: Int64 {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func advance(by deltaMs: Int64) {
        lock.lock()
        defer { lock.unlock() }
        value += deltaMs
    }
}
