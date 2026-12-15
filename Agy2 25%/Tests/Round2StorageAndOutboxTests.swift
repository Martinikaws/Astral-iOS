// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)

import Foundation
import XCTest
@testable import AstralStorage

private struct MockClassifiedError: LibraryOutboxErrorClassifiable {
    let outboxFailureCategory: LibraryOutboxFailure
}

private struct MockMessageError: LocalizedError {
    let errorDescription: String?
}

private final class SendRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(uri: String, saved: Bool)] = []
    private var delays: [TimeInterval] = []
    private var attemptCount = 0

    func recordSend(uri: String, saved: Bool) -> Int {
        lock.withSync {
            attemptCount += 1
            entries.append((uri, saved))
            return attemptCount
        }
    }

    func recordDelay(_ delay: TimeInterval) {
        lock.withSync {
            delays.append(delay)
        }
    }

    var sent: [(uri: String, saved: Bool)] {
        lock.withSync { entries }
    }

    var recordedDelays: [TimeInterval] {
        lock.withSync { delays }
    }
}

final class Round2StorageAndOutboxTests: XCTestCase {
    private var tempRoot: URL!
    private var dirs: StorageDirectories!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("AstralRound2StorageTests-\(UUID().uuidString)", isDirectory: true)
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

    // MARK: - Recent Searches & Migration

    func testRecentSearchesAccountIsolationAndLegacyMigration() throws {
        let prefs = InMemoryPreferenceStore()
        // Seed legacy unscoped RecentItems.items from Round 1.
        let legacyItems = [
            RecentSearchItem(type: "song", key: "spotify:track:legacy1", name: "Legacy Song"),
            RecentSearchItem(type: "artist", key: "artist:legacy2", name: "Legacy Artist"),
        ]
        let legacyData = try JSONEncoder().encode(legacyItems)
        prefs.setString(String(data: legacyData, encoding: .utf8), forKey: "items", in: .recentItems)

        // Signed out initially: empty and legacy not yet adopted.
        let store = RecentSearchesStore(store: prefs, activeAccountKey: nil, maxItems: 5)
        XCTAssertTrue(store.items.isEmpty)
        store.recordQuery("ignored while signed out")
        XCTAssertTrue(store.items.isEmpty)

        // First signed-in account adopts legacy unscoped items and removes the legacy key.
        store.switchAccount(to: "spotify:userA")
        XCTAssertEqual(store.items.map(\.key), ["spotify:track:legacy1", "artist:legacy2"])
        XCTAssertNil(prefs.string(forKey: "items", in: .recentItems))

        // Record new query, deduplicate existing item, ignore blank input, enforce cap.
        store.recordQuery("Daft Punk")
        store.recordQuery("   ")
        store.record(RecentSearchItem(type: "artist", key: "artist:legacy2", name: "Legacy Artist"))
        XCTAssertEqual(store.items.first?.key, "artist:legacy2")
        XCTAssertEqual(store.items.count, 3)

        // Account B starts completely clean.
        store.switchAccount(to: "spotify:userB")
        XCTAssertTrue(store.items.isEmpty)
        store.recordQuery("Miles Davis")
        XCTAssertEqual(store.items.map(\.name), ["Miles Davis"])

        // Switching back to Account A restores Account A's searches.
        store.switchAccount(to: "spotify:userA")
        XCTAssertEqual(store.items.count, 3)
        XCTAssertFalse(store.items.contains(where: { $0.name == "Miles Davis" }))

        // Forgetting Account B wipes only Account B.
        store.forgetAccount("spotify:userB")
        store.switchAccount(to: "spotify:userB")
        XCTAssertTrue(store.items.isEmpty)
    }

    // MARK: - Local Playlists Migration, Backup Recovery & Operations

    func testLocalPlaylistsLegacyV0MigrationAndOperations() throws {
        // Legacy v0 JSON without a "version" field.
        let legacyJSON = """
        {
          "playlists": [
            {
              "id": "pl-1",
              "name": "Road Trip",
              "created": 1700000000000,
              "items": [
                {"key": "k1", "uri": "file:///a.mp3", "title": "Alpha", "artist": "Band A", "album": "One", "duration": 180000, "art": ""}
              ]
            }
          ]
        }
        """
        try SafeFileStore.writeTextSafely(legacyJSON, to: dirs.localPlaylistsFile)

        let store = LocalPlaylistsStore(directories: dirs)
        store.load()
        XCTAssertFalse(store.isLoadFailed)
        XCTAssertEqual(store.playlist(id: "pl-1")?.name, "Road Trip")

        // Verify file was migrated to schema version 1 on disk.
        let migratedText = try SafeFileStore.readText(from: dirs.localPlaylistsFile)
        XCTAssertTrue(migratedText.contains("\"version\":1"))

        // Bulk add, reorder, containsTrack, and search.
        let b = LocalPlaylistItem(key: "k2", uri: "file:///b.mp3", title: "Beta", artist: "Band B")
        let c = LocalPlaylistItem(key: "k3", uri: "file:///c.mp3", title: "Gamma", artist: "Band C")
        store.addItems([b, c], toPlaylist: "pl-1")
        XCTAssertTrue(store.containsTrack(uri: "file:///b.mp3", inPlaylist: "pl-1"))
        XCTAssertEqual(store.playlist(id: "pl-1")?.items.map(\.key), ["k1", "k2", "k3"])

        store.reorderItem(inPlaylist: "pl-1", fromIndex: 2, toIndex: 0)
        XCTAssertEqual(store.playlist(id: "pl-1")?.items.map(\.key), ["k3", "k1", "k2"])

        XCTAssertEqual(store.searchPlaylists(query: "gamma").map(\.id), ["pl-1"])
        XCTAssertEqual(store.searchItems(inPlaylist: "pl-1", query: "band b").map(\.key), ["k2"])
    }

    func testLocalPlaylistsRecoversFromBackupWhenPrimaryCorrupt() throws {
        let store = LocalPlaylistsStore(directories: dirs)
        let first = store.create(name: "First")
        // Second mutation writes backup containing `first`.
        _ = store.create(name: "Second")

        // Corrupt primary file.
        try SafeFileStore.writeTextSafely("{truncated-corrupt-json", to: dirs.localPlaylistsFile)

        let reloaded = LocalPlaylistsStore(directories: dirs)
        reloaded.load()
        XCTAssertFalse(reloaded.isLoadFailed)
        XCTAssertEqual(reloaded.playlist(id: first.id)?.name, "First")
    }

    // MARK: - Listen History & ListenSessionTracker

    func testListenHistoryRecentDeduplicationRemoveAndYouTubeSource() {
        let history = ListenHistoryStore(directories: dirs)
        history.record(ListenRecord(atMs: 1_700_000_000_000, key: "ytmusic:track:abc", title: "YT Song", artist: "Artist 1", playedMs: 60_000, source: .youtubeMusic))
        history.record(ListenRecord(atMs: 1_700_000_100_000, key: "spotify:track:xyz", title: "Spot Song", artist: "Artist 2", playedMs: 90_000, source: .spotify))
        history.record(ListenRecord(atMs: 1_700_000_200_000, key: "ytmusic:track:abc", title: "YT Song", artist: "Artist 1", playedMs: 60_000, source: .youtubeMusic))

        XCTAssertEqual(history.playCount(forKey: "ytmusic:track:abc"), 2)
        XCTAssertEqual(history.recent(limit: 10, deduplicateByKey: false).map(\.atMs), [1_700_000_200_000, 1_700_000_100_000, 1_700_000_000_000])
        XCTAssertEqual(history.recent(limit: 10, deduplicateByKey: true).map(\.key), ["ytmusic:track:abc", "spotify:track:xyz"])
        XCTAssertEqual(history.recent(limit: 1, deduplicateByKey: false).first?.source, .youtubeMusic)

        XCTAssertTrue(history.remove(atMs: 1_700_000_100_000, key: "spotify:track:xyz"))
        XCTAssertEqual(history.playCount(forKey: "spotify:track:xyz"), 0)
        XCTAssertEqual(history.all().count, 2)
    }

    func testListenSessionTrackerThresholdAndNoDoubleRecording() {
        let history = ListenHistoryStore(directories: dirs)
        let tracker = ListenSessionTracker(historyStore: history, minPlayedMs: 30_000)

        let track = ListenSessionTracker.TrackMetadata(
            key: "spotify:track:1",
            title: "Starlight",
            artist: "Astral",
            source: .spotify
        )

        // Play for 20s, pause for 60s (should not count paused time), resume for 15s -> 35s total!
        XCTAssertNil(tracker.beginTrack(track, isPlaying: true, nowMs: 1_000))
        XCTAssertNil(tracker.updatePlayback(isPlaying: false, nowMs: 21_000))
        XCTAssertNil(tracker.updatePlayback(isPlaying: true, nowMs: 81_000))
        let recorded = tracker.updatePlayback(isPlaying: true, nowMs: 96_000)
        XCTAssertNotNil(recorded)
        XCTAssertEqual(recorded?.playedMs, 35_000)
        XCTAssertEqual(history.all().count, 1)

        // Further updates on the same session must NOT double-record.
        XCTAssertNil(tracker.updatePlayback(isPlaying: true, nowMs: 120_000))
        XCTAssertNil(tracker.endTrack(nowMs: 130_000))
        XCTAssertEqual(history.all().count, 1)
    }

    // MARK: - Hidden Songs 30-Day Snooze

    func testHiddenSongsThirtyDaySnoozeAndExpiry() {
        let settings = AppSettings(store: InMemoryPreferenceStore())
        let t0: Int64 = 1_700_000_000_000

        settings.hideSong(id: "perm", title: "Permanent", artist: "A", snooze30Days: false, nowMs: t0)
        settings.hideSong(id: "snoozed", title: "Snoozed", artist: "B", snooze30Days: true, nowMs: t0)

        XCTAssertTrue(settings.isSongHidden(trackId: "perm", atMs: t0 + 1_000))
        XCTAssertTrue(settings.isSongHidden(trackId: "snoozed", atMs: t0 + HiddenSong.thirtyDaysMs - 1))

        let after30Days = t0 + HiddenSong.thirtyDaysMs
        XCTAssertTrue(settings.isSongHidden(trackId: "perm", atMs: after30Days))
        XCTAssertFalse(settings.isSongHidden(trackId: "snoozed", atMs: after30Days))

        settings.pruneExpiredSnoozes(atMs: after30Days)
        XCTAssertEqual(settings.activeHiddenSongs(atMs: after30Days).map(\.id), ["perm"])
    }

    // MARK: - Outbox Classification, Backoff, Migration & Retry

    func testOutboxClassifierAndBackoffSchedule() {
        XCTAssertEqual(LibraryOutboxClassifier.classify(URLError(.notConnectedToInternet)), .network)
        XCTAssertEqual(LibraryOutboxClassifier.classify(URLError(.userAuthenticationRequired)), .session)
        XCTAssertEqual(LibraryOutboxClassifier.classify(MockMessageError(errorDescription: "HTTP 429 Too Many Requests")), .network)
        XCTAssertEqual(LibraryOutboxClassifier.classify(MockMessageError(errorDescription: "status 401 unauthorized")), .session)
        XCTAssertEqual(LibraryOutboxClassifier.classify(MockMessageError(errorDescription: "HTTP 404 Not Found")), .refused)
        XCTAssertEqual(LibraryOutboxClassifier.classify(MockMessageError(errorDescription: "HTTP 503 Service Unavailable")), .server)
        XCTAssertEqual(LibraryOutboxClassifier.classify(MockClassifiedError(outboxFailureCategory: .refused)), .refused)

        let expected: [TimeInterval] = [5, 10, 20, 40, 80, 160, 320, 600, 600]
        for (failures, seconds) in expected.enumerated() {
            XCTAssertEqual(LibraryOutboxBackoff.delaySeconds(afterFailures: failures), seconds)
        }
    }

    func testOutboxLegacyMigrationSignedInAndSignedOut() {
        // Signed-in migration adopts legacy pending map into active bucket, with newer book entries winning.
        let prefsIn = InMemoryPreferenceStore()
        var existingBook = LibraryOutboxBook(account: "spotify:u1")
        existingBook.put(uri: "spotify:track:1", saved: false) // newer tap
        prefsIn.setString(existingBook.encodeJSON(), forKey: "book", in: .libraryOutbox)
        prefsIn.setString(#"{"spotify:track:1":true,"spotify:track:2":true}"#, forKey: "pending", in: .libraryOutbox)

        let outboxIn = LibraryOutboxStore(store: prefsIn, autoSync: false, isSignedInForLegacyMigration: true)
        XCTAssertNil(prefsIn.string(forKey: "pending", in: .libraryOutbox))
        XCTAssertEqual(outboxIn.pendingState(forURI: "spotify:track:1"), false)
        XCTAssertEqual(outboxIn.pendingState(forURI: "spotify:track:2"), true)
        XCTAssertEqual(outboxIn.pendingCount, 2)

        // Signed-out migration puts legacy pending map aside so the next account never sends it.
        let prefsOut = InMemoryPreferenceStore()
        prefsOut.setString(#"{"spotify:track:old":true}"#, forKey: "pending", in: .libraryOutbox)
        let outboxOut = LibraryOutboxStore(store: prefsOut, autoSync: false, isSignedInForLegacyMigration: false)
        XCTAssertEqual(outboxOut.pendingCount, 0)
        XCTAssertEqual(outboxOut.keptForOtherAccountsCount, 1)
    }

    func testOutboxRetryPoliciesNetworkServerRefusedAndRecovery() async {
        let prefs = InMemoryPreferenceStore()
        let recorder = SendRecorder()

        // 1. Network error stops pass immediately, keeps all items, increments backoff (5s -> 10s).
        let networkSender = ClosureLibraryOutboxSender(send: { uri, saved in
            _ = recorder.recordSend(uri: uri, saved: saved)
            throw MockClassifiedError(outboxFailureCategory: .network)
        })
        let outbox = LibraryOutboxStore(
            store: prefs,
            sender: networkSender,
            autoSync: false,
            sleeper: { delay in recorder.recordDelay(delay) }
        )
        outbox.signedIn(accountId: "spotify:u1")
        outbox.enqueue(uri: "spotify:track:1", saved: true)
        outbox.enqueue(uri: "spotify:track:2", saved: true)

        let first = await outbox.flushNow(scheduleRetryOnFailure: false)
        XCTAssertEqual(first, .retryScheduled(delaySeconds: 5, failure: .network, remaining: 2))
        XCTAssertEqual(recorder.sent.count, 1, "Network failure must stop pass before trying second item")
        XCTAssertEqual(outbox.pendingCount, 2)

        let second = await outbox.flushNow(scheduleRetryOnFailure: false)
        XCTAssertEqual(second, .retryScheduled(delaySeconds: 10, failure: .network, remaining: 2))
        XCTAssertEqual(outbox.consecutiveFailures, 2)

        // 2. Server error on track:1 + Refused on track:2 + Success on track:3:
        //    track:1 stays, track:2 is dropped, track:3 is sent.
        outbox.enqueue(uri: "spotify:track:3", saved: false)
        let mixedSender = ClosureLibraryOutboxSender(send: { uri, _ in
            switch uri {
            case "spotify:track:1":
                throw MockClassifiedError(outboxFailureCategory: .server)
            case "spotify:track:2":
                throw MockClassifiedError(outboxFailureCategory: .refused)
            default:
                return
            }
        })
        outbox.attachSender(mixedSender)
        let mixed = await outbox.flushNow(scheduleRetryOnFailure: false)
        XCTAssertEqual(mixed, .retryScheduled(delaySeconds: 20, failure: .server, remaining: 1))
        XCTAssertEqual(outbox.pendingEntries.map(\.uri), ["spotify:track:1"])

        // 3. Recovery clears remaining entry and resets failure counter to 0.
        outbox.attachSender(ClosureLibraryOutboxSender(send: { _, _ in }))
        let recovered = await outbox.flushNow(scheduleRetryOnFailure: false)
        XCTAssertEqual(recovered, .completed(sent: 1, dropped: 0))
        XCTAssertEqual(outbox.pendingCount, 0)
        XCTAssertEqual(outbox.consecutiveFailures, 0)
    }

    func testOutboxScheduledRetryCompletesAfterTransientFailure() async {
        let prefs = InMemoryPreferenceStore()
        let recorder = SendRecorder()

        let flakySender = ClosureLibraryOutboxSender(send: { uri, saved in
            let attempt = recorder.recordSend(uri: uri, saved: saved)
            if attempt == 1 {
                throw MockClassifiedError(outboxFailureCategory: .network)
            }
        })

        let outbox = LibraryOutboxStore(
            store: prefs,
            sender: flakySender,
            autoSync: false,
            sleeper: { delay in
                recorder.recordDelay(delay)
                try await Task.sleep(nanoseconds: 10_000_000)
            }
        )
        outbox.signedIn(accountId: "spotify:retryUser")
        outbox.enqueue(uri: "spotify:track:retry1", saved: true)

        let first = await outbox.flushNow(scheduleRetryOnFailure: true)
        XCTAssertEqual(first, .retryScheduled(delaySeconds: 5, failure: .network, remaining: 1))

        // Wait up to ~500ms for the scheduled retry task to fire and succeed.
        for _ in 0..<25 where outbox.pendingCount > 0 {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        outbox.stop()

        XCTAssertEqual(outbox.pendingCount, 0)
        XCTAssertEqual(outbox.consecutiveFailures, 0)
        XCTAssertEqual(recorder.recordedDelays, [5])
        XCTAssertEqual(recorder.sent.count, 2)
    }

    func testOutboxAccountIsolationAcrossSwitchAndRestart() async {
        let prefs = InMemoryPreferenceStore()
        let outbox = LibraryOutboxStore(store: prefs, autoSync: false)

        // Queue while signed in as A.
        outbox.signedIn(accountId: "spotify:A")
        outbox.enqueue(uri: "spotify:track:A1", saved: true)
        XCTAssertEqual(outbox.pendingCount, 1)

        // Sign out and sign in as B: A's edit is kept for A and never sent to B.
        outbox.signedOut()
        outbox.signedIn(accountId: "spotify:B")
        XCTAssertEqual(outbox.pendingCount, 0)
        XCTAssertEqual(outbox.keptForOtherAccountsCount, 1)

        let recorder = SendRecorder()
        outbox.attachSender(ClosureLibraryOutboxSender(send: { uri, saved in
            _ = recorder.recordSend(uri: uri, saved: saved)
        }))
        let bResult = await outbox.flushNow(scheduleRetryOnFailure: false)
        XCTAssertEqual(bResult, .idle)
        XCTAssertTrue(recorder.sent.isEmpty)

        // Restart store from same preferences and sign back in as A: A's edit replays now.
        let restarted = LibraryOutboxStore(
            store: prefs,
            sender: ClosureLibraryOutboxSender(send: { uri, saved in
                _ = recorder.recordSend(uri: uri, saved: saved)
            }),
            autoSync: false
        )
        restarted.signedIn(accountId: "spotify:A")
        XCTAssertEqual(restarted.pendingCount, 1)
        let aResult = await restarted.flushNow(scheduleRetryOnFailure: false)
        XCTAssertEqual(aResult, .completed(sent: 1, dropped: 0))
        XCTAssertEqual(recorder.sent.map(\.uri), ["spotify:track:A1"])
    }

    // MARK: - Unified AstralStorageCoordinator

    func testStorageCoordinatorAccountLifecycleIsolationAndRestart() throws {
        let prefs = InMemoryPreferenceStore()
        let coordinator = AstralStorageCoordinator(
            directories: dirs,
            preferences: prefs,
            autoSyncOutbox: false
        )
        coordinator.loadPersistentStores()

        let accountA = try XCTUnwrap(AstralAccountScope(provider: .spotify, accountId: "user_a:123"))
        let accountB = try XCTUnwrap(AstralAccountScope(provider: .youtubeMusic, accountId: "UC-user-b"))

        // Activate A and populate all account-scoped stores.
        let reportA = coordinator.activateAccount(accountA)
        XCTAssertEqual(reportA.offlineClaimResult, .ready)
        XCTAssertEqual(coordinator.activeAccount, accountA)

        coordinator.recentSearches.recordQuery("Boards of Canada")
        coordinator.listenHistory.record(ListenRecord(atMs: 1_700_000_000_000, key: "spotify:track:a", title: "Roygbiv", artist: "Boards of Canada", playedMs: 120_000, source: .spotify))
        coordinator.libraryOutbox.enqueue(uri: "spotify:track:a", saved: true)
        coordinator.settings.setStreamingQuality(.veryHigh, cellular: false)

        // active_storage_account must stay device-local and not appear in :pass export.
        let exported = coordinator.settings.exportTransferablePreferences()
        XCTAssertNil(exported[PreferenceSuite.myspotiPrefs.rawValue]?["active_storage_account"])

        // Switch to B: A's recent searches, history, and outbox are isolated from B.
        let reportB = coordinator.activateAccount(accountB)
        XCTAssertEqual(reportB.offlineClaimResult, .ready)
        XCTAssertEqual(reportB.pendingOutboxCount, 0)
        XCTAssertEqual(reportB.keptForOtherAccountsOutboxCount, 1)
        XCTAssertTrue(coordinator.recentSearches.items.isEmpty)
        XCTAssertTrue(coordinator.listenHistory.all().isEmpty)

        coordinator.recentSearches.recordQuery("Nujabes")
        coordinator.listenHistory.record(ListenRecord(atMs: 1_700_000_100_000, key: "ytmusic:track:b", title: "Feather", artist: "Nujabes", playedMs: 180_000, source: .youtubeMusic))

        // Restart coordinator with same backing stores: active account B is restored with B's data.
        let restored = AstralStorageCoordinator(
            directories: dirs,
            preferences: prefs,
            autoSyncOutbox: false
        )
        restored.loadPersistentStores()
        XCTAssertEqual(restored.activeAccount, accountB)
        XCTAssertEqual(restored.recentSearches.items.map(\.name), ["Nujabes"])
        XCTAssertEqual(restored.listenHistory.all().map(\.key), ["ytmusic:track:b"])

        // Switch back to A: A's data returns intact.
        let reportA2 = restored.activateAccount(accountA)
        XCTAssertEqual(reportA2.pendingOutboxCount, 1)
        XCTAssertEqual(restored.recentSearches.items.map(\.name), ["Boards of Canada"])
        XCTAssertEqual(restored.listenHistory.all().map(\.key), ["spotify:track:a"])

        // Sign out clears active visibility; forgetAccount permanently removes B.
        restored.signOut()
        XCTAssertNil(restored.activeAccount)
        XCTAssertTrue(restored.recentSearches.items.isEmpty)
        XCTAssertTrue(restored.listenHistory.all().isEmpty)

        restored.forgetAccount(accountB)
        _ = restored.activateAccount(accountB)
        XCTAssertTrue(restored.recentSearches.items.isEmpty)
        XCTAssertTrue(restored.listenHistory.all().isEmpty)
    }
}
