// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// SwiftPM XCTests for Round 3 Agy2 deliverables:
//   - Lyrics disk cache, local LRC/TTML import, timing offsets, and LyricsCoordinator
//   - Local audio file import, metadata fallback, persistence, and LocalFileMatcher
//   - PlaybackListenBridge (ads, podcasts, repeat-one, account isolation)
//   - AudioPipelineCapabilities, NativeAudioDSPChain (simulator-safe), LosslessSourceCoordinator,
//     and VisualPerformanceOverride persistence.

import Foundation
import XCTest
@testable import AstralAutomix
@testable import AstralLossless
@testable import AstralLyrics
@testable import AstralStorage

final class Round3WiringTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("AstralRound3Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    // MARK: - 1. Lyrics Cache, Local Import, Timing Offset & Coordinator

    private struct StubLyricsProvider: LyricsProvider {
        let id: String
        let displayName: String
        let supportsWordSync: Bool
        let timeline: LyricsTimeline?
        let shouldThrow: Bool

        func fetchLyrics(for query: LyricsTrackQuery) async throws -> LyricsTimeline? {
            if shouldThrow {
                throw LyricsProviderError.providerDown(id: id, reason: "Simulated outage")
            }
            return timeline
        }
    }

    func testTimelineApplyingOffsetShiftsAndClampsAtZero() {
        let line = LyricsLine(
            words: [LyricsWord(text: "Hello", startMs: 1_000, endMs: 1_500)],
            startMs: 1_000,
            endMs: 1_500
        )
        let timeline = LyricsTimeline(lines: [line], syncType: .syllable, provider: "Test")

        let forward = timeline.applyingOffsetMs(250)
        XCTAssertEqual(forward.lines[0].startMs, 1_250)
        XCTAssertEqual(forward.lines[0].endMs, 1_750)
        XCTAssertEqual(forward.lines[0].words[0].startMs, 1_250)

        let backward = timeline.applyingOffsetMs(-2_000)
        XCTAssertEqual(backward.lines[0].startMs, 0)
        XCTAssertEqual(backward.lines[0].endMs, 0)
        XCTAssertEqual(backward.lines[0].words[0].startMs, 0)
    }

    func testLyricsDiskCachePinsOfflineEntriesAcrossClearUnpinned() {
        let cacheDir = tempRoot.appendingPathComponent("lyrics_cache", isDirectory: true)
        let cache = LyricsDiskCache(directory: cacheDir)

        let pinnedQuery = LyricsTrackQuery(trackId: "spotify:track:pinned1", title: "Pinned", artist: "Artist", durationMs: 180_000)
        let tempQuery = LyricsTrackQuery(trackId: "spotify:track:temp1", title: "Temp", artist: "Artist", durationMs: 180_000)
        let sample = LyricsTimeline(
            lines: [LyricsLine(words: [LyricsWord(text: "Line", startMs: 1_000, endMs: 2_000)], startMs: 1_000, endMs: 2_000)],
            syncType: .line,
            provider: "LRCLIB"
        )

        cache.save(sample, for: pinnedQuery, pinnedForOffline: true)
        cache.save(sample, for: tempQuery, pinnedForOffline: false)

        XCTAssertNotNil(cache.load(for: pinnedQuery))
        XCTAssertNotNil(cache.load(for: tempQuery))

        cache.clearUnpinned()
        XCTAssertNotNil(cache.load(for: pinnedQuery))
        XCTAssertNil(cache.load(for: tempQuery))
    }

    func testLocalLyricsStoreImportsLRCAndTTMLAndMatchesCorrectly() throws {
        let dir = tempRoot.appendingPathComponent("local_lyrics", isDirectory: true)
        let store = LocalLyricsStore(directory: dir)

        let lrc = "\u{FEFF}[00:01.00]First line\n[00:05.00]Second line\n"
        let imported = try store.importText(lrc, filename: "Daft Punk - Instant Crush.lrc")
        XCTAssertEqual(imported.fileExtension, "lrc")
        XCTAssertEqual(imported.syncType, .line)
        XCTAssertEqual(store.list().count, 1)

        let matched = store.find(for: LyricsTrackQuery(title: "Instant Crush", artist: "Daft Punk, Julian Casablancas", durationMs: 337_000))
        XCTAssertNotNil(matched)
        XCTAssertEqual(matched?.provider, LocalLyricsStore.providerName)
        XCTAssertEqual(matched?.lines.count, 2)

        // Bound track ID takes precedence over filename
        let bound = try store.importText("[00:02.00]Bound line\n", filename: "custom_name.lrc", boundTrackId: "track-42")
        XCTAssertEqual(bound.boundTrackId, "track-42")
        let boundHit = store.find(for: LyricsTrackQuery(trackId: "track-42", title: "Other", artist: "Nobody"))
        XCTAssertEqual(boundHit?.lines.first?.fullText, "Bound line")

        // Unsupported extension rejected
        XCTAssertThrowsError(try store.importText("hi", filename: "bad.pdf")) { err in
            XCTAssertEqual(err as? LocalLyricsImportError, .unsupportedExtension("pdf"))
        }
    }

    func testLyricsCoordinatorPriorityOfflineAndOffsetWithoutDoubleApplication() async throws {
        let localDir = tempRoot.appendingPathComponent("coord_local", isDirectory: true)
        let cacheDir = tempRoot.appendingPathComponent("coord_cache", isDirectory: true)
        let suiteName = "astral.tests.lyrics.offset.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let localStore = LocalLyricsStore(directory: localDir)
        let diskCache = LyricsDiskCache(directory: cacheDir)
        let offsetStore = LyricsTimingOffsetStore(userDefaults: defaults)

        let onlineLine = LyricsLine(
            words: [LyricsWord(text: "Online", startMs: 1_000, endMs: 2_000)],
            startMs: 1_000,
            endMs: 2_000
        )
        let onlineTimeline = LyricsTimeline(lines: [onlineLine], syncType: .syllable, provider: "StubOnline")
        let provider = StubLyricsProvider(
            id: "stub_online",
            displayName: "Stub Online",
            supportsWordSync: true,
            timeline: onlineTimeline,
            shouldThrow: false
        )

        let query = LyricsTrackQuery(trackId: "spotify:track:abc", title: "Starlight", artist: "Nova", durationMs: 200_000)
        offsetStore.setOffsetMs(500, forTrackId: "spotify:track:abc")

        let coordinator = LyricsCoordinator(
            localStore: localStore,
            diskCache: diskCache,
            offsetStore: offsetStore,
            providers: [provider],
            isProviderEnabled: { _ in true },
            isOffline: { false }
        )

        // 1. Online hit saved to cache and returned with +500ms offset
        let first = await coordinator.resolve(for: query)
        XCTAssertFalse(first.servedFromDiskCache)
        XCTAssertEqual(first.appliedOffsetMs, 500)
        XCTAssertEqual(first.timeline?.lines.first?.startMs, 1_500)

        // 2. Prefetch pins cached entry without baking the +500ms offset into disk
        let pinned = await coordinator.prefetchForOffline(query: query)
        XCTAssertTrue(pinned)

        // 3. Offline coordinator still serves cached entry with +500ms (not +1000ms)
        let offlineCoordinator = LyricsCoordinator(
            localStore: localStore,
            diskCache: diskCache,
            offsetStore: offsetStore,
            providers: [provider],
            isProviderEnabled: { _ in true },
            isOffline: { true }
        )
        let second = await offlineCoordinator.resolve(for: query)
        XCTAssertTrue(second.servedFromDiskCache)
        XCTAssertEqual(second.timeline?.lines.first?.startMs, 1_500)

        // 4. Local import overrides disk cache
        _ = try localStore.importText("[00:03.00]Local override\n", filename: "Nova - Starlight.lrc")
        let third = await offlineCoordinator.resolve(for: query)
        XCTAssertTrue(third.servedFromLocalImport)
        XCTAssertEqual(third.timeline?.lines.first?.fullText, "Local override")
        XCTAssertEqual(third.timeline?.lines.first?.startMs, 3_500)
    }

    // MARK: - 2. Local Audio File Import & Matching

    func testLocalFileMatcherParsesSpotifyLocalURIAndMatchesClosestDuration() {
        let uri = "spotify:local:Daft+Punk:Discovery:Digital+Love:301"
        XCTAssertTrue(LocalFileMatcher.isSpotifyLocalURI(uri))
        let parsed = LocalFileMatcher.parseSpotifyLocalURI(uri)
        XCTAssertEqual(parsed?.artist, "Daft Punk")
        XCTAssertEqual(parsed?.album, "Discovery")
        XCTAssertEqual(parsed?.title, "Digital Love")
        XCTAssertEqual(parsed?.durationMs, 301_000)

        let tracks = [
            ImportedAudioTrack(id: "a", storedFilename: "a.flac", originalFilename: "a.flac", title: "Digital Love", artist: "Daft Punk", durationMs: 303_500, fileExtension: "flac"),
            ImportedAudioTrack(id: "b", storedFilename: "b.flac", originalFilename: "b.flac", title: "Digital Love", artist: "Daft Punk", durationMs: 301_200, fileExtension: "flac"),
            ImportedAudioTrack(id: "c", storedFilename: "c.flac", originalFilename: "c.flac", title: "Digital Love", artist: "Daft Punk", durationMs: 360_000, fileExtension: "flac"),
        ]

        let match = LocalFileMatcher.findMatch(forSpotifyLocalURI: uri, in: tracks)
        XCTAssertEqual(match?.id, "b")
    }

    func testLocalAudioImportStoreImportsDeduplicatesPersistsAndRemoves() throws {
        let dirs = StorageDirectories(
            applicationSupportRoot: tempRoot.appendingPathComponent("support", isDirectory: true),
            cachesRoot: tempRoot.appendingPathComponent("caches", isDirectory: true)
        )
        try dirs.ensureBaseDirectoriesExist()

        let srcFile = tempRoot.appendingPathComponent("Boards of Canada - Roygbiv.flac")
        try Data("FAKE_FLAC_PAYLOAD_12345".utf8).write(to: srcFile)

        let store = LocalAudioImportStore(
            directories: dirs,
            metadataExtractor: { _ in
                // Simulate untagged file with artwork bytes so filename fallback is exercised
                LocalAudioMetadata(
                    title: "",
                    artist: "",
                    album: "Music Has the Right to Children",
                    durationMs: 151_000,
                    artworkData: Data([0x89, 0x50, 0x4E, 0x47])
                )
            }
        )

        let imported = try store.importFile(from: srcFile)
        XCTAssertEqual(imported.title, "Roygbiv")
        XCTAssertEqual(imported.artist, "Boards of Canada")
        XCTAssertEqual(imported.durationMs, 151_000)
        XCTAssertTrue(imported.playKey.hasPrefix("local:"))
        XCTAssertNotNil(store.fileURL(forPlayKey: imported.playKey))
        XCTAssertNotNil(store.artworkURL(for: imported))

        // Deduplicates identical file content
        let duplicate = try store.importFile(from: srcFile)
        XCTAssertEqual(duplicate.id, imported.id)
        XCTAssertEqual(store.list().count, 1)

        // Reload from disk in a fresh store instance
        let reloaded = LocalAudioImportStore(directories: dirs)
        reloaded.load()
        XCTAssertEqual(reloaded.list().count, 1)
        XCTAssertEqual(reloaded.match(title: "Roygbiv", artist: "Boards of Canada", durationMs: 151_000)?.id, imported.id)

        // Remove cleans up audio + artwork + index
        XCTAssertTrue(reloaded.remove(id: imported.id))
        XCTAssertTrue(reloaded.list().isEmpty)
        XCTAssertNil(reloaded.fileURL(for: imported))
    }

    // MARK: - 3. Listen Tracking Playback Bridge

    func testPlaybackListenBridgeHandlesAdsPodcastsRepeatOneAndAccountSwitch() throws {
        let coordinator = try AstralStorageCoordinator.makeInMemory(rootDirectory: tempRoot)
        let acctA = try XCTUnwrap(AstralAccountScope(provider: .spotify, accountId: "userA"))
        let acctB = try XCTUnwrap(AstralAccountScope(provider: .spotify, accountId: "userB"))
        coordinator.activateAccount(acctA)

        let bridge = coordinator.listenBridge
        let song = PlaybackListenEvent(
            trackKey: "spotify:track:t1",
            occurrenceId: "occ-1",
            title: "Midnight City",
            artist: "M83",
            album: "Hurry Up, We're Dreaming",
            source: .spotify,
            isPlaying: true,
            positionMs: 0,
            durationMs: 243_000
        )

        // Start playing at t=0
        XCTAssertNil(bridge.observe(song, nowMs: 1_000_000))
        // 20s in -> not yet 30s
        XCTAssertNil(bridge.observe(
            PlaybackListenEvent(trackKey: "spotify:track:t1", occurrenceId: "occ-1", title: "Midnight City", artist: "M83", source: .spotify, isPlaying: true, positionMs: 20_000),
            nowMs: 1_020_000
        ))
        // Ad plays for 25s -> must NOT count toward song's 30s threshold
        XCTAssertNil(bridge.observe(
            PlaybackListenEvent(trackKey: "spotify:track:t1", occurrenceId: "occ-1", title: "Midnight City", artist: "M83", source: .spotify, isPlaying: true, isAd: true, positionMs: 20_000),
            nowMs: 1_020_000
        ))
        XCTAssertNil(bridge.observe(
            PlaybackListenEvent(trackKey: "spotify:track:t1", occurrenceId: "occ-1", title: "Midnight City", artist: "M83", source: .spotify, isPlaying: true, isAd: true, positionMs: 20_000),
            nowMs: 1_045_000
        ))
        // Song resumes at t=1_045_000, plays 12 more seconds -> total active 32s -> emits once
        XCTAssertNil(bridge.observe(
            PlaybackListenEvent(trackKey: "spotify:track:t1", occurrenceId: "occ-1", title: "Midnight City", artist: "M83", source: .spotify, isPlaying: true, positionMs: 20_000),
            nowMs: 1_045_000
        ))
        let emitted1 = bridge.observe(
            PlaybackListenEvent(trackKey: "spotify:track:t1", occurrenceId: "occ-1", title: "Midnight City", artist: "M83", source: .spotify, isPlaying: true, positionMs: 32_000),
            nowMs: 1_057_000
        )
        XCTAssertNotNil(emitted1)
        XCTAssertEqual(bridge.playCount(forKey: "spotify:track:t1"), 1)

        // Repeat-one restart back to 1s starts a fresh listen session
        XCTAssertNil(bridge.observe(
            PlaybackListenEvent(trackKey: "spotify:track:t1", occurrenceId: "occ-1", title: "Midnight City", artist: "M83", source: .spotify, isPlaying: true, positionMs: 1_000),
            nowMs: 1_200_000
        ))
        let emitted2 = bridge.observe(
            PlaybackListenEvent(trackKey: "spotify:track:t1", occurrenceId: "occ-1", title: "Midnight City", artist: "M83", source: .spotify, isPlaying: true, positionMs: 31_000),
            nowMs: 1_231_000
        )
        XCTAssertNotNil(emitted2)
        XCTAssertEqual(bridge.playCount(forKey: "spotify:track:t1"), 2)

        // Podcast episode is never recorded in music listen history
        XCTAssertNil(bridge.observe(
            PlaybackListenEvent(trackKey: "spotify:episode:ep1", title: "Podcast Ep 1", artist: "Host", source: .spotify, isPlaying: true, isPodcastEpisode: true, positionMs: 0),
            nowMs: 1_300_000
        ))
        XCTAssertNil(bridge.observe(
            PlaybackListenEvent(trackKey: "spotify:episode:ep1", title: "Podcast Ep 1", artist: "Host", source: .spotify, isPlaying: true, isPodcastEpisode: true, positionMs: 40_000),
            nowMs: 1_340_000
        ))
        XCTAssertEqual(bridge.playCount(forKey: "spotify:episode:ep1"), 0)

        // Account switch isolates listen history
        coordinator.activateAccount(acctB)
        XCTAssertEqual(bridge.playCount(forKey: "spotify:track:t1"), 0)
        coordinator.activateAccount(acctA)
        XCTAssertEqual(bridge.playCount(forKey: "spotify:track:t1"), 2)
    }

    // MARK: - 4. DSP, AutoMix, FLAC Capabilities & Visual Performance Pref

    @MainActor
    func testAudioCapabilitiesAndNativeDSPChainState() {
        let webCaps = AudioPipelineCapabilities.forBackend(.webViewProvider)
        XCTAssertFalse(webCaps.equalizer.isActive)
        XCTAssertFalse(webCaps.audioEffects.isActive)
        XCTAssertFalse(webCaps.crossfadeAndAutoMix.isActive)
        XCTAssertFalse(webCaps.losslessFLAC.isActive)
        XCTAssertTrue(webCaps.equalizer.unavailableReason?.contains("WKWebView") == true)

        let engineCaps = AudioPipelineCapabilities.forBackend(.nativeAudioEngine)
        XCTAssertTrue(engineCaps.equalizer.isActive)
        XCTAssertTrue(engineCaps.audioEffects.isActive)
        XCTAssertTrue(engineCaps.losslessFLAC.isActive)
        XCTAssertFalse(engineCaps.crossfadeAndAutoMix.isActive)

        let chain = NativeAudioDSPChain()
        XCTAssertFalse(chain.isAttached)
        XCTAssertTrue(chain.state.isTimePitchBypassed)
        XCTAssertTrue(chain.state.isReverbBypassed)

        let tuning = EqTuning(gainsDB: EqPreset.bassBoost.gains, preampDB: EqPreset.bassBoost.preamp)
        chain.applyEqualizerTuning(tuning)
        XCTAssertTrue(chain.state.eqEnabled)
        XCTAssertEqual(chain.state.eqPreampDB, EqPreset.bassBoost.preamp)

        chain.audioEffectsDidChange(speed: 0.85, pitch: 0.5, reverb: 0.55, karaoke: 0.0)
        XCTAssertEqual(chain.state.speed, 0.85, accuracy: 0.001)
        XCTAssertEqual(chain.state.pitchCents, -1_200.0, accuracy: 0.5)
        XCTAssertEqual(chain.state.reverbWetDryMix, 55.0, accuracy: 0.1)
        XCTAssertFalse(chain.state.isTimePitchBypassed)
        XCTAssertFalse(chain.state.isReverbBypassed)

        chain.resetNeutral()
        XCTAssertFalse(chain.state.eqEnabled)
        XCTAssertTrue(chain.state.isTimePitchBypassed)
        XCTAssertTrue(chain.state.isReverbBypassed)
    }

    func testLosslessSourceCoordinatorRespectsBackendAndPolicy() async {
        let store = InMemoryPreferenceStore()
        let settings = AppSettings(store: store)
        settings.losslessEnabled = true
        settings.dataSaverEnabled = false
        settings.setStreamingQuality(.low, cellular: true)
        settings.downloadQuality = .cd

        let coordinator = LosslessSourceCoordinator(settings: settings, isOfflineProvider: { false })
        let info = LosslessTrackInfo(title: "Track", artist: "Artist", durationSec: 200)

        // WKWebView playback always skipped without network calls
        let webResult = await coordinator.resolveForPlayback(spotifyId: "abc", info: info, backend: .webViewProvider)
        XCTAssertEqual(webResult, .skipped(.webViewPlaybackUnsupported))

        // Cellular low quality skipped
        let cellLowResult = await coordinator.resolveForPlayback(spotifyId: "abc", info: info, backend: .nativeAVPlayer, isCellular: true)
        XCTAssertEqual(cellLowResult, .skipped(.qualityNotLossless))

        // Data Saver skips both playback and downloads
        settings.dataSaverEnabled = true
        let saverPlayback = await coordinator.resolveForPlayback(spotifyId: "abc", info: info, backend: .nativeAVPlayer, isCellular: false)
        XCTAssertEqual(saverPlayback, .skipped(.dataSaverEnabled))
        let saverDownload = await coordinator.resolveForDownload(spotifyId: "abc", info: info)
        XCTAssertEqual(saverDownload, .skipped(.dataSaverEnabled))

        // Downloads disabled skips download resolution
        settings.dataSaverEnabled = false
        settings.downloadQuality = .off
        let offDownload = await coordinator.resolveForDownload(spotifyId: "abc", info: info)
        XCTAssertEqual(offDownload, .skipped(.disabledInSettings))
    }

    func testVisualPerformanceOverridePersistsAndExportsInPass() {
        let store = InMemoryPreferenceStore()
        let settings = AppSettings(store: store)
        XCTAssertEqual(settings.visualPerformanceOverride, .auto)

        settings.visualPerformanceOverride = .reduced
        XCTAssertEqual(settings.visualPerformanceOverride, .reduced)

        let exported = settings.exportTransferablePreferences()
        let freshStore = InMemoryPreferenceStore()
        let freshSettings = AppSettings(store: freshStore)
        freshSettings.applyTransferablePreferences(exported)
        XCTAssertEqual(freshSettings.visualPerformanceOverride, .reduced)
    }
}
