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

    func testListenHistoryFirstListenNotDoubleCountedAndParkedKeysDoNotCollide() {
        let history = ListenHistoryStore(directories: dirs)
        history.record(ListenRecord(atMs: 1_700_000_000_000, key: "t1", title: "Song", artist: "Artist", playedMs: 120_000, source: .spotify))
        XCTAssertEqual(history.all().count, 1)
        XCTAssertEqual(history.totalMinutesListened(), 2)

        // Distinct account keys "a:b" and "a_b" must park to separate files without colliding.
        history.claim(accountKey: "a:b")
        history.record(ListenRecord(atMs: 1_700_000_100_000, key: "k_colon", title: "Colon Song", artist: "Artist", playedMs: 60_000, source: .spotify))
        history.claim(accountKey: "a_b")
        history.record(ListenRecord(atMs: 1_700_000_200_000, key: "k_under", title: "Underscore Song", artist: "Artist", playedMs: 60_000, source: .spotify))
        XCTAssertEqual(history.all().map(\.key), ["k_under"])

        history.claim(accountKey: "a:b")
        XCTAssertTrue(history.all().contains(where: { $0.key == "k_colon" }))
        XCTAssertFalse(history.all().contains(where: { $0.key == "k_under" }))
    }

    func testOfflineTrackStoreMissingBothIndexesPreservesSurvivingMedia() throws {
        let store = OfflineTrackStore(directories: dirs)
        try FileManager.default.createDirectory(at: store.audioDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: store.coverDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: store.lyricsDir, withIntermediateDirectories: true)

        try SafeFileStore.writeDataSafely(Data("audio".utf8), to: store.audioDir.appendingPathComponent("orphan.flac"))
        try SafeFileStore.writeDataSafely(Data("cover".utf8), to: store.coverDir.appendingPathComponent("orphan.jpg"))
        try SafeFileStore.writeDataSafely(Data("{}".utf8), to: store.lyricsDir.appendingPathComponent("orphan.json"))

        // Neither index.json nor index.json.bak exists, but media files are present -> recover instead of sweep.
        _ = store.load()
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.recoveredDir.appendingPathComponent("audio/orphan.flac").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.recoveredDir.appendingPathComponent("covers/orphan.jpg").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.recoveredDir.appendingPathComponent("lyrics/orphan.json").path))
    }

    func testOfflineTrackStoreUnreadableOwnerRejectsClaimAndClearsNotAnswering() throws {
        let store = OfflineTrackStore(directories: dirs)
        _ = store.load()
        let ownerFile = store.rootDir.appendingPathComponent("owner")
        try SafeFileStore.writeTextSafely("../escape", to: ownerFile)
        XCTAssertEqual(store.claimForAccount(userId: "userA"), .notCleared)

        // Valid switch clears both statusMap and notAnsweringMap.
        try FileManager.default.removeItem(at: ownerFile)
        XCTAssertEqual(store.claimForAccount(userId: "userA"), .ready)
        store.setNotAnsweringReason("timeout", for: "t1")
        XCTAssertEqual(store.notAnsweringReasons["t1"], "timeout")
        XCTAssertEqual(store.claimForAccount(userId: "userB"), .ready)
        XCTAssertNil(store.notAnsweringReasons["t1"])
    }

    func testOfflineAndPlaybackCacheRejectPathTraversalNames() throws {
        let outsideFile = tempRoot.appendingPathComponent("do-not-delete.txt")
        try SafeFileStore.writeTextSafely("keep", to: outsideFile)

        let offline = OfflineTrackStore(directories: dirs)
        _ = offline.load()
        offline.add(OfflineTrack(trackId: "bad", title: "Bad", artist: "A", album: "", file: "../../do-not-delete.txt"))
        _ = offline.remove(trackId: "bad")
        XCTAssertTrue(FileManager.default.fileExists(atPath: outsideFile.path))

        let cache = PlaybackCacheStore(directories: dirs)
        cache.load()
        cache.addTrack(CachedTrack(trackId: "bad", title: "Bad", artist: "A", fileName: "../../do-not-delete.txt", bytes: 4))
        XCTAssertFalse(cache.isCached("bad"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outsideFile.path))
    }

    func testLocalPlaylistsStoreFailedReadDoesNotOverwriteFile() throws {
        let playlists = LocalPlaylistsStore(directories: dirs)
        let newerSchema = #"{"version":99,"playlists":[],"additions":{}}"#
        try SafeFileStore.writeTextSafely(newerSchema, to: dirs.localPlaylistsFile)

        _ = playlists.create(name: "Should Not Clobber")
        let onDisk = try SafeFileStore.readText(from: dirs.localPlaylistsFile)
        XCTAssertEqual(onDisk, newerSchema)
    }

    func testUserDefaultsPreferenceStoreRoundTripAllTypes() throws {
        let suiteName = "astral.test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = UserDefaultsPreferenceStore(userDefaults: defaults)
        store.setBool(true, forKey: "k_bool", in: .settingsPrefs)
        store.setInt(42, forKey: "k_int", in: .settingsPrefs)
        store.setInt64(9_000_000_000, forKey: "k_int64", in: .settingsPrefs)
        store.setFloat(1.25, forKey: "k_float", in: .settingsPrefs)
        store.setString("STARRY_NIGHT", forKey: "k_str", in: .settingsPrefs)
        store.setStringSet(["a", "b"], forKey: "k_set", in: .settingsPrefs)

        XCTAssertTrue(store.bool(forKey: "k_bool", in: .settingsPrefs, default: false))
        XCTAssertEqual(store.int(forKey: "k_int", in: .settingsPrefs, default: 0), 42)
        XCTAssertEqual(store.int64(forKey: "k_int64", in: .settingsPrefs, default: 0), 9_000_000_000)
        XCTAssertEqual(store.float(forKey: "k_float", in: .settingsPrefs, default: 0), 1.25, accuracy: 0.001)
        XCTAssertEqual(store.string(forKey: "k_str", in: .settingsPrefs), "STARRY_NIGHT")
        XCTAssertEqual(store.stringSet(forKey: "k_set", in: .settingsPrefs), ["a", "b"])

        let all = store.allValues(in: .settingsPrefs)
        XCTAssertEqual(all["k_bool"], .bool(true))
        XCTAssertEqual(all["k_int"], .int(42))
        XCTAssertEqual(all["k_int64"], .int64(9_000_000_000))
        XCTAssertEqual(all["k_str"], .string("STARRY_NIGHT"))

        store.removeAll(in: .settingsPrefs)
        XCTAssertTrue(store.allValues(in: .settingsPrefs).isEmpty)
    }
}
