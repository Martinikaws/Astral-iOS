// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)

import XCTest
@testable import AstralStorage

final class StorageTests: XCTestCase {
    private var tempRoot: URL!
    private var dirs: StorageDirectories!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("AstralStorageTests-\(UUID().uuidString)", isDirectory: true)
        dirs = StorageDirectories(
            applicationSupportRoot: tempRoot.appendingPathComponent("support", isDirectory: true),
            cachesRoot: tempRoot.appendingPathComponent("caches", isDirectory: true)
        )
        try dirs.ensureBaseDirectoriesExist()
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    func testSafeFileStoreAtomicWriteAndBackup() throws {
        let target = dirs.applicationSupportRoot.appendingPathComponent("sample.json")
        try SafeFileStore.writeTextSafely("{\"v\":1}", to: target, createBackup: true)
        try SafeFileStore.writeTextSafely("{\"v\":2}", to: target, createBackup: true)

        XCTAssertEqual(try SafeFileStore.readText(from: target), "{\"v\":2}")
        let backup = target.appendingPathExtension("bak")
        XCTAssertEqual(try SafeFileStore.readText(from: backup), "{\"v\":1}")
        XCTAssertTrue(SafeFileStore.isSafeAlphanumericID("4cOdK2wGLETKBW3PvgPWqT"))
        XCTAssertFalse(SafeFileStore.isSafeAlphanumericID("../escape"))
    }

    func testSettingsProfileScopingAndPassExportFiltering() throws {
        let store = InMemoryPreferenceStore()
        let settings = AppSettings(store: store, activeProfile: "Default")

        settings.look = .starryNight
        XCTAssertTrue(settings.starryNightEffective)
        XCTAssertEqual(settings.pageStyle, .orpheonGlass)

        settings.setStreamingQuality(.high, cellular: false)
        settings.activeProfile = "work"
        // Secondary profile inherits Default until overridden.
        XCTAssertEqual(settings.streamingQuality(cellular: false), .high)
        settings.setStreamingQuality(.low, cellular: false)
        XCTAssertEqual(settings.streamingQuality(cellular: false), .low)
        settings.activeProfile = "Default"
        XCTAssertEqual(settings.streamingQuality(cellular: false), .high)

        // Device-local keys and suites must not be exported in :pass payloads.
        settings.setupDone = true
        settings.addRecentSearchItem(RecentSearchItem(type: "song", key: "k1", name: "Song"))
        let exported = settings.exportTransferablePreferences()
        XCTAssertNil(exported[PreferenceSuite.recentItems.rawValue])
        XCTAssertNil(exported[PreferenceSuite.myspotiPrefs.rawValue]?["SetupDone"])
        XCTAssertEqual(exported[PreferenceSuite.settingsPrefs.rawValue]?["look"], PassPrefValue.string("STARRY_NIGHT"))

        // Round-trip PassPrefValue JSON encoding and import into a fresh store.
        let encoded = try JSONEncoder().encode(exported)
        let decoded = try JSONDecoder().decode([String: [String: PassPrefValue]].self, from: encoded)
        let importedSettings = AppSettings(store: InMemoryPreferenceStore())
        importedSettings.applyTransferablePreferences(decoded)
        XCTAssertEqual(importedSettings.look, .starryNight)
        XCTAssertFalse(importedSettings.setupDone)
    }

    func testOfflineTrackStoreRecoveryAndAccountParking() throws {
        let store = OfflineTrackStore(directories: dirs)
        _ = store.load()

        let audio1 = store.audioDir.appendingPathComponent("track1.flac")
        let audio2 = store.audioDir.appendingPathComponent("track2.flac")
        try SafeFileStore.writeDataSafely(Data(repeating: 0xAB, count: 64), to: audio1)
        try SafeFileStore.writeDataSafely(Data(repeating: 0xCD, count: 32), to: audio2)
        let track1 = OfflineTrack(
            trackId: "track1",
            title: "Starlight",
            artist: "Astral",
            file: "track1.flac",
            source: "Tidal",
            verified: true,
            bytes: 64,
            addedAt: 1_700_000_000_000
        )
        let track2 = OfflineTrack(
            trackId: "track2",
            title: "Comet",
            artist: "Astral",
            file: "track2.flac",
            source: "Qobuz",
            verified: true,
            bytes: 32,
            addedAt: 1_700_000_001_000
        )
        store.add(track1)
        // Second add writes index.json.bak containing track1.
        store.add(track2)
        XCTAssertTrue(store.isDownloaded("track1"))
        XCTAssertTrue(store.isDownloaded("track2"))
        XCTAssertEqual(store.totalBytes(), 96)

        // Corrupt index.json; reload must recover track1 from index.json.bak and move track2 to recovered/audio/.
        try SafeFileStore.writeTextSafely("{not-valid-json", to: store.indexFile)
        _ = store.load()
        XCTAssertTrue(store.isDownloaded("track1"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: audio1.path))
        let recovered2 = store.recoveredDir.appendingPathComponent("audio/track2.flac")
        XCTAssertTrue(FileManager.default.fileExists(atPath: recovered2.path))

        // Park account A and claim account B, then switch back to A.
        XCTAssertEqual(store.claimForAccount(userId: "userA"), .ready)
        XCTAssertTrue(store.parkForSignOut(userId: "userA"))
        XCTAssertEqual(store.claimForAccount(userId: "userB"), .ready)
        XCTAssertFalse(store.isDownloaded("track1"))
        XCTAssertEqual(store.claimForAccount(userId: "userA"), .ready)
        XCTAssertTrue(store.isDownloaded("track1"))
    }

    func testOfflineTrackStoreCorruptPrimitiveArrayDoesNotCrash() throws {
        let store = OfflineTrackStore(directories: dirs)
        _ = store.load()
        try SafeFileStore.writeTextSafely("[123, \"bad\", null]", to: store.indexFile)
        _ = store.load()
        XCTAssertTrue(store.list().isEmpty)
    }

    func testPlaybackCacheStoreLruEviction() throws {
        let cache = PlaybackCacheStore(directories: dirs)
        cache.load()

        let f1 = try cache.makeCacheFileURL(trackId: "trk1", fileExtension: "m4a")
        let f2 = try cache.makeCacheFileURL(trackId: "trk2", fileExtension: "m4a")
        try SafeFileStore.writeDataSafely(Data(repeating: 1, count: 100), to: f1)
        try SafeFileStore.writeDataSafely(Data(repeating: 2, count: 100), to: f2)

        cache.addTrack(CachedTrack(trackId: "trk1", title: "Old", artist: "A", fileName: "trk1.m4a", bytes: 100, cachedAt: 100, lastPlayedAt: 100))
        cache.addTrack(CachedTrack(trackId: "trk2", title: "New", artist: "B", fileName: "trk2.m4a", bytes: 100, cachedAt: 200, lastPlayedAt: 200))
        cache.enforceCap(maxCapBytes: 120)

        XCTAssertFalse(cache.isCached("trk1"))
        XCTAssertTrue(cache.isCached("trk2"))
        XCTAssertThrowsError(try cache.makeCacheFileURL(trackId: "trk2", fileExtension: "../bad"))
    }

    func testLocalPlaylistsListenHistoryAndOutbox() {
        let playlists = LocalPlaylistsStore(directories: dirs)
        let created = playlists.create(name: "Local Mix")
        playlists.addItem(LocalPlaylistItem(uri: "file:///song.mp3", title: "Song"), toPlaylist: created.id)
        let reloaded = LocalPlaylistsStore(directories: dirs)
        reloaded.load()
        XCTAssertEqual(reloaded.list().first?.items.count, 1)

        let history = ListenHistoryStore(directories: dirs)
        // Below 30s threshold is ignored.
        history.record(ListenRecord(atMs: 1_700_000_000_000, key: "t0", title: "Short", artist: "A", playedMs: 15_000, source: .spotify))
        XCTAssertTrue(history.all().isEmpty)
        history.record(ListenRecord(atMs: 1_700_000_000_000, key: "t1", title: "Full", artist: "Tyler, The Creator", playedMs: 120_000, source: .download, artists: ListenHistoryStore.splitArtists(line: "Tyler, The Creator", artistIds: ["id1"])))
        XCTAssertEqual(history.all().count, 1)
        XCTAssertEqual(history.all().first?.artists, ["Tyler, The Creator"])

        var outbox = LibraryOutboxBook()
        outbox.put(uri: "spotify:track:1", saved: true)
        outbox.signedIn(accountId: "acc1")
        XCTAssertEqual(outbox.due().count, 1)
        let roundTripped = LibraryOutboxBook.decodeJSON(outbox.encodeJSON())
        XCTAssertEqual(roundTripped, outbox)
    }
}
