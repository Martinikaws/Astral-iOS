// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)

import XCTest
@testable import AstralDownloads
@testable import AstralStorage

/// Scripted fetcher: per-track outcomes in order (then success), optional blocking until released.
final class FakeOfflineDownloadFetcher: OfflineDownloadFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var scripts: [String: [Result<Data, Error>]] = [:]
    private var blocked: Set<String> = []
    private var calls: [String: Int] = [:]
    private var completions: [String: Int] = [:]
    /// When true a blocked fetch keeps going after cancellation (a misbehaving real fetcher).
    var ignoresCancellation = false

    func script(_ trackId: String, _ outcomes: [Result<Data, Error>]) {
        lock.lock(); scripts[trackId] = outcomes; lock.unlock()
    }

    func block(_ trackId: String) {
        lock.lock(); blocked.insert(trackId); lock.unlock()
    }

    func release(_ trackId: String) {
        lock.lock(); blocked.remove(trackId); lock.unlock()
    }

    func callCount(_ trackId: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return calls[trackId] ?? 0
    }

    func completionCount(_ trackId: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return completions[trackId] ?? 0
    }

    private func nextOutcome(_ id: String) -> Result<Data, Error> {
        lock.lock(); defer { lock.unlock() }
        calls[id, default: 0] += 1
        var list = scripts[id] ?? []
        let outcome: Result<Data, Error> = list.isEmpty ? .success(Data("audio-\(id)".utf8)) : list.removeFirst()
        scripts[id] = list
        return outcome
    }

    private func markCompleted(_ id: String) {
        lock.lock(); completions[id, default: 0] += 1; lock.unlock()
    }

    private func isBlocked(_ trackId: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return blocked.contains(trackId)
    }

    func fetch(
        _ request: OfflineDownloadRequest,
        to destination: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> OfflineDownloadFetchResult {
        let id = request.trackId
        let outcome = nextOutcome(id)

        progress(0.5)
        while isBlocked(id) {
            if ignoresCancellation {
                try? await Task.sleep(nanoseconds: 2_000_000)
            } else {
                try await Task.sleep(nanoseconds: 2_000_000)
            }
        }
        let data = try outcome.get()
        try data.write(to: destination)
        progress(1)
        markCompleted(id)
        return OfflineDownloadFetchResult(fileExtension: "m4a", source: "fake")
    }
}

final class OfflineDownloadDelayRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Double] = []
    var values: [Double] {
        lock.lock(); defer { lock.unlock() }
        return stored
    }
    func record(_ value: Double) {
        lock.lock(); stored.append(value); lock.unlock()
    }
}

struct OfflineDownloadTestError: Error {}

@MainActor
func offlineDownloadsWaitUntil(_ timeout: TimeInterval = 3, _ condition: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while !condition() {
        if Date() > end { return false }
        try? await Task.sleep(nanoseconds: 2_000_000)
    }
    return true
}

final class OfflineDownloadManagerTests: XCTestCase {
    private var root: URL!
    private var store: OfflineTrackStore!
    private var crypto: OfflineCrypto!
    private var fetcher: FakeOfflineDownloadFetcher!
    private var delays: OfflineDownloadDelayRecorder!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("astral-downloads-\(UUID().uuidString)", isDirectory: true)
        let dirs = StorageDirectories(
            applicationSupportRoot: root.appendingPathComponent("support", isDirectory: true),
            cachesRoot: root.appendingPathComponent("caches", isDirectory: true)
        )
        try dirs.ensureBaseDirectoriesExist()
        store = OfflineTrackStore(directories: dirs)
        store.load()
        crypto = OfflineCrypto(secretStore: InMemorySecretStore())
        fetcher = FakeOfflineDownloadFetcher()
        delays = OfflineDownloadDelayRecorder()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    @MainActor
    private func makeManager(maxConcurrent: Int = 3, fetcher custom: FakeOfflineDownloadFetcher? = nil) -> OfflineDownloadManager {
        let recorder = delays!
        return OfflineDownloadManager(
            store: store,
            crypto: crypto,
            fetcher: custom ?? fetcher!,
            maxConcurrent: maxConcurrent,
            maxAttempts: 3,
            baseBackoffSeconds: 1,
            backoffSleep: { recorder.record($0) }
        )
    }

    private func request(_ id: String) -> OfflineDownloadRequest {
        OfflineDownloadRequest(trackId: id, title: "Title \(id)", artist: "Artist", durationMs: 1000)
    }

    @MainActor
    private func state(_ manager: OfflineDownloadManager, _ id: String) -> OfflineDownloadJobState? {
        manager.jobs.first { $0.id == id }?.state
    }

    @MainActor
    func testFinishedDownloadIsEncryptedAndIndexed() async throws {
        let manager = makeManager()
        manager.restore(accountKey: "spotify:a")
        XCTAssertEqual(manager.enqueue([request("t1")]), 1)
        let finished = await offlineDownloadsWaitUntil { self.state(manager, "t1") == .done }
        XCTAssertTrue(finished)

        let track = try XCTUnwrap(store.track(for: "t1"))
        XCTAssertEqual(track.file, "t1.m4a")
        XCTAssertEqual(track.source, "fake")
        let audio = store.audioFileURL(for: track)
        XCTAssertTrue(OfflineCrypto.isEncrypted(fileURL: audio))
        let plain = root.appendingPathComponent("plain.m4a")
        try crypto.decrypt(encryptedURL: audio, outputURL: plain)
        XCTAssertEqual(try Data(contentsOf: plain), Data("audio-t1".utf8))
        XCTAssertEqual(store.statusOf("t1"), .done)

        // Done jobs leave the saved queue, and no temp files remain.
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: store.pendingFile)) as? [Any]
        XCTAssertEqual(saved?.count, 0)
        let temps = (try? FileManager.default.contentsOfDirectory(atPath: store.tmpDir.path)) ?? []
        XCTAssertTrue(temps.allSatisfy { !$0.hasSuffix(".dlpart") && !$0.hasSuffix(".dlenc") })

        // Already downloaded and unsafe IDs are not queued.
        XCTAssertEqual(manager.enqueue([request("t1"), request("../evil"), request(""), request("a.b")]), 0)
        XCTAssertTrue(OfflineDownloadManager.isSafeTrackId("dQw4w9WgXc-_Q"))
        XCTAssertFalse(OfflineDownloadManager.isSafeTrackId("ytmusic:track:x"))
    }

    @MainActor
    func testTransientFailuresRetryWithBackoff() async throws {
        fetcher.script("t1", [.failure(OfflineDownloadTestError()), .failure(OfflineDownloadTestError())])
        let manager = makeManager()
        manager.restore(accountKey: nil)
        manager.enqueue([request("t1")])
        let finished = await offlineDownloadsWaitUntil { self.state(manager, "t1") == .done }
        XCTAssertTrue(finished)
        XCTAssertEqual(fetcher.callCount("t1"), 3)
        XCTAssertEqual(delays.values, [1, 2])
        XCTAssertEqual(manager.jobs.first?.attempts, 3)
    }

    @MainActor
    func testFailsAfterMaxAttemptsThenManualRetrySucceeds() async throws {
        fetcher.script("t1", Array(repeating: .failure(OfflineDownloadTestError()), count: 3))
        let manager = makeManager()
        manager.restore(accountKey: nil)
        manager.enqueue([request("t1")])
        let failed = await offlineDownloadsWaitUntil { self.state(manager, "t1") == .failed }
        XCTAssertTrue(failed)
        XCTAssertEqual(store.statusOf("t1"), .failed)
        XCTAssertNotNil(manager.jobs.first?.errorMessage)
        XCTAssertFalse(store.isDownloaded("t1"))

        manager.retry("t1")
        let finished = await offlineDownloadsWaitUntil { self.state(manager, "t1") == .done }
        XCTAssertTrue(finished)
        XCTAssertTrue(store.isDownloaded("t1"))
    }

    @MainActor
    func testUnavailableAndNotAnsweringAreNotRetried() async throws {
        fetcher.script("t1", [.failure(OfflineDownloadFetchError.unavailable("no source"))])
        fetcher.script("t2", [.failure(OfflineDownloadFetchError.notAnswering(sources: ["ext.a", "ext.b"]))])
        let manager = makeManager()
        manager.restore(accountKey: nil)
        manager.enqueue([request("t1"), request("t2")])
        let settled = await offlineDownloadsWaitUntil {
            self.state(manager, "t1") == .unavailable && self.state(manager, "t2") == .failed
        }
        XCTAssertTrue(settled)
        XCTAssertEqual(fetcher.callCount("t1"), 1)
        XCTAssertEqual(fetcher.callCount("t2"), 1)
        XCTAssertEqual(store.statusOf("t1"), .unavailable)
        XCTAssertEqual(store.notAnsweringReasons["t2"], "ext.a, ext.b")
        XCTAssertTrue(delays.values.isEmpty)
    }

    @MainActor
    func testPauseStopsRunningJobAndResumeFinishesIt() async throws {
        fetcher.block("t1")
        let manager = makeManager()
        manager.restore(accountKey: nil)
        manager.enqueue([request("t1")])
        let started = await offlineDownloadsWaitUntil { self.fetcher.callCount("t1") == 1 }
        XCTAssertTrue(started)
        XCTAssertEqual(state(manager, "t1"), .running)

        manager.pause("t1")
        XCTAssertEqual(state(manager, "t1"), .paused)
        XCTAssertNil(store.statusOf("t1"))
        fetcher.release("t1")
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(state(manager, "t1"), .paused)
        XCTAssertFalse(store.isDownloaded("t1"))

        manager.resume("t1")
        let finished = await offlineDownloadsWaitUntil { self.state(manager, "t1") == .done }
        XCTAssertTrue(finished)
        XCTAssertEqual(fetcher.callCount("t1"), 2)
    }

    @MainActor
    func testConcurrencyLimit() async throws {
        for id in ["t1", "t2", "t3"] { fetcher.block(id) }
        let manager = makeManager(maxConcurrent: 2)
        manager.restore(accountKey: nil)
        manager.enqueue(["t1", "t2", "t3"].map { request($0) })
        let two = await offlineDownloadsWaitUntil { self.fetcher.callCount("t1") + self.fetcher.callCount("t2") == 2 }
        XCTAssertTrue(two)
        XCTAssertEqual(state(manager, "t3"), .queued)
        XCTAssertEqual(fetcher.callCount("t3"), 0)

        fetcher.release("t1")
        let third = await offlineDownloadsWaitUntil { self.fetcher.callCount("t3") == 1 }
        XCTAssertTrue(third)
        for id in ["t2", "t3"] { fetcher.release(id) }
        let all = await offlineDownloadsWaitUntil { manager.jobs.allSatisfy { $0.state == .done } }
        XCTAssertTrue(all)
    }

    @MainActor
    func testQueueSurvivesRelaunch() async throws {
        for id in ["t1", "t2"] { fetcher.block(id) }
        let first = makeManager(maxConcurrent: 1)
        first.restore(accountKey: "spotify:a")
        first.enqueue(["t1", "t2", "t3"].map { request($0) })
        first.pause("t3")
        let started = await offlineDownloadsWaitUntil { self.fetcher.callCount("t1") == 1 }
        XCTAssertTrue(started)

        // Saved in Android's pending.json shape plus the job state.
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: store.pendingFile)) as? [[String: Any]])
        XCTAssertEqual(saved.map { $0["id"] as? String }, ["t1", "t2", "t3"])
        XCTAssertEqual(saved.first?["duration"] as? Int, 1000)
        XCTAssertEqual(saved.first?["state"] as? String, "running")
        XCTAssertEqual(saved.last?["state"] as? String, "paused")

        // "Kill" the first instance; a new one reads the same folder.
        first.accountWillChange()
        let second = makeManager(fetcher: FakeOfflineDownloadFetcher())
        second.restore(accountKey: "spotify:a")
        XCTAssertEqual(state(second, "t3"), .paused)
        let finished = await offlineDownloadsWaitUntil {
            self.state(second, "t1") == .done && self.state(second, "t2") == .done
        }
        XCTAssertTrue(finished)
        XCTAssertFalse(store.isDownloaded("t3"))
    }

    @MainActor
    func testAccountSwitchScopesQueueAndDropsLateFinish() async throws {
        fetcher.ignoresCancellation = true
        fetcher.block("t1")
        XCTAssertEqual(store.claimForAccount(userId: "user-a"), .ready)
        let manager = makeManager()
        manager.restore(accountKey: "spotify:a")
        manager.enqueue([request("t1")])
        let started = await offlineDownloadsWaitUntil { self.fetcher.callCount("t1") == 1 }
        XCTAssertTrue(started)

        manager.accountWillChange()
        XCTAssertEqual(store.claimForAccount(userId: "user-b"), .ready)
        manager.restore(accountKey: "spotify:b")
        XCTAssertTrue(manager.jobs.isEmpty)
        XCTAssertEqual(manager.enqueue([request("t2")]), 1)

        // The stale fetch finishes anyway: nothing of it may land in account B.
        // B's run creates its tmp folder first, so the stale write has somewhere to land.
        let bDone = await offlineDownloadsWaitUntil { self.state(manager, "t2") == .done }
        XCTAssertTrue(bDone)
        fetcher.release("t1")
        let staleDone = await offlineDownloadsWaitUntil { self.fetcher.completionCount("t1") == 1 }
        XCTAssertTrue(staleDone)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertFalse(store.isDownloaded("t1"))
        XCTAssertNil(manager.jobs.first { $0.id == "t1" })

        // Back to A: its queue comes back with its folder and finishes there.
        manager.accountWillChange()
        XCTAssertEqual(store.claimForAccount(userId: "user-a"), .ready)
        manager.restore(accountKey: "spotify:a")
        XCTAssertFalse(store.isDownloaded("t2"))
        let aDone = await offlineDownloadsWaitUntil { self.state(manager, "t1") == .done }
        XCTAssertTrue(aDone)
        XCTAssertTrue(store.isDownloaded("t1"))
    }

    @MainActor
    func testEnqueueIgnoredBeforeRestoreAndForeignEntriesKept() async throws {
        let manager = makeManager()
        XCTAssertEqual(manager.enqueue([request("t1")]), 0)

        // An entry from another account in this folder is kept on disk but never run.
        let foreign = #"[{"id":"x1","title":"X","state":"queued","account":"spotify:other"}]"#
        try Data(foreign.utf8).write(to: store.pendingFile)
        manager.restore(accountKey: "spotify:a")
        XCTAssertTrue(manager.jobs.isEmpty)
        manager.enqueue([request("t1")])
        let done = await offlineDownloadsWaitUntil { self.state(manager, "t1") == .done }
        XCTAssertTrue(done)
        XCTAssertEqual(fetcher.callCount("x1"), 0)
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: store.pendingFile)) as? [[String: Any]])
        XCTAssertEqual(saved.map { $0["id"] as? String }, ["x1"])
    }
}
