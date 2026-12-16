// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import AstralCore

private final class FixtureQueueStore: QueueCheckpointStore {
    var values: [String: QueueCheckpoint] = [:]
    func load(owner: String) throws -> QueueCheckpoint? { values[owner] }
    func save(_ value: QueueCheckpoint?, owner: String) throws { values[owner] = value }
}

final class QueueModeTests: XCTestCase {
    private func song(_ name: String, playable: Bool = true) -> CatalogSong {
        CatalogSong(uri: "spotify:track:0123456789012345678901", title: name, artists: [],
                    milliseconds: 220_000, playable: playable,
                    artworkURL: URL(string: "https://example.invalid/art?private=omit"))
    }

    private func entry(_ name: String) -> AstralPlaybackQueue.Entry { .init(song(name)) }

    func testRepeatOneOnlyChangesNaturalAdvanceAndAllWrapsPastUnavailableRows() throws {
        let skipped = AstralPlaybackQueue.Entry(song("skipped", playable: false))
        var queue = try AstralPlaybackQueue([skipped, entry("a"), entry("b"), skipped], startingAt: 1)
        queue.repeatMode = .one
        XCTAssertEqual(queue.automaticIndex, 1)
        XCTAssertEqual(queue.nextIndex, 2)
        queue.repeatMode = .all
        XCTAssertEqual(queue.previousIndex(elapsed: 1), 2)
        queue = try queue.selecting(2)
        XCTAssertEqual(queue.nextIndex, 1)
        XCTAssertEqual(queue.automaticIndex, 1)
        queue.repeatMode = .off
        XCTAssertNil(queue.automaticIndex)
    }

    func testShufflePreservesHistoryManualPriorityAndExactDuplicatePositions() throws {
        var queue = try AstralPlaybackQueue([entry("a"), entry("b"), entry("a"), entry("b"), entry("c")], startingAt: 1)
        let original = queue.slots
        queue.setShuffle(.normal)
        XCTAssertEqual(Array(queue.slots.prefix(2)), Array(original.prefix(2)))
        XCTAssertEqual(Set(queue.slots.map(\.id)), Set(original.map(\.id)))
        queue.enqueue(entry("next"), playNext: true)
        queue.setShuffle(.off)
        XCTAssertEqual(queue.entries.map(\.song.title), ["a", "b", "next", "a", "b", "c"])
        XCTAssertEqual(queue.origin(at: 2), .manual)
        XCTAssertEqual(queue.occurrenceID(at: 3), original[2].id)
        XCTAssertEqual(queue.occurrenceID(at: 1), original[1].id)
    }

    func testSmartRowsCanBeRemovedWithoutLosingManualAndRadioRows() throws {
        var queue = try AstralPlaybackQueue([entry("current"), entry("a"), entry("b"), entry("c")])
        queue.setShuffle(.smart, suggestions: [song("suggested")])
        XCTAssertEqual(queue.origin(at: 4), .smart)
        queue.appendRadio([song("radio")])
        queue.enqueue(entry("manual"), playNext: true)
        queue.setShuffle(.off)
        XCTAssertEqual(queue.entries.map(\.song.title), ["current", "manual", "a", "b", "c", "radio"])
        XCTAssertEqual(queue.origin(at: 5), .autoplay)
    }

    func testBoundedCheckpointKeepsSelectedOccurrenceModeAndNoSignedURLs() throws {
        var queue = try AstralPlaybackQueue((0..<250).map { entry(String($0)) }, startingAt: 210)
        queue.contextURI = "spotify:collection:tracks"
        queue.repeatMode = .one
        queue.autoplay = true
        queue.setShuffle(.normal)
        let saved = try XCTUnwrap(QueueCheckpoint(queue: queue, owner: "owner", elapsed: 35))
        let data = try JSONEncoder().encode(saved)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("private"))
        let decoded = try JSONDecoder().decode(QueueCheckpoint.self, from: data)
        XCTAssertThrowsError(try decoded.restore(owner: "other"))
        let restored = try decoded.restore(owner: "owner")
        XCTAssertEqual(restored.entries.count, 100)
        XCTAssertEqual(restored.current?.song.title, "210")
        XCTAssertEqual(restored.occurrenceID(at: 60), queue.occurrenceID(at: 210))
        XCTAssertEqual(restored.shuffleMode, .normal)
        XCTAssertEqual(restored.repeatMode, .one)
        XCTAssertEqual(restored.contextURI, queue.contextURI)
        XCTAssertTrue(restored.autoplay)
        XCTAssertEqual(decoded.seconds, 35)
        let native = try AstralPlaybackQueue([.init(song("native"), authorizedURL: URL(fileURLWithPath: "/private"))])
        XCTAssertNil(QueueCheckpoint(queue: native, owner: "owner", elapsed: 2))
    }

    @MainActor
    func testRestoredDownloadSelectionDoesNotStartWebKitWhenFileIsMissing() async throws {
        let store = FixtureQueueStore()
        let service = AstralCoreService(provider: .spotify, queueStore: store)
        let key = try XCTUnwrap(QueueCheckpoint.scope(provider: "open.spotify.com", identifier: "listener"))
        let queue = try AstralPlaybackQueue([entry("saved")])
        let pinned = try XCTUnwrap(QueueCheckpoint(queue: queue, owner: key, elapsed: 15, requestedSource: .download))
        let data = try JSONEncoder().encode(pinned)
        store.values[key] = try JSONDecoder().decode(QueueCheckpoint.self, from: data)
        service.bindQueueAccount("listener")
        do {
            try await service.resume()
            XCTFail("An explicit download choice cannot fall back to streaming")
        } catch { XCTAssertEqual(error as? PlaybackFailure, .unavailable) }
        XCTAssertEqual(service.session.page.phase, .idle)
        XCTAssertNil(service.activePlaybackSource)
        XCTAssertEqual(service.availablePlaybackSources, [.automatic, .provider])
        try await service.selectPlaybackSource(.provider)
        XCTAssertEqual(store.values[key]?.requestedSource, .provider)
        XCTAssertEqual(store.values[key]?.seconds, 15)
        XCTAssertEqual(service.session.page.phase, .idle)
        try await service.selectPlaybackSource(.automatic)
        XCTAssertNil(store.values[key]?.requestedSource)
        let legacy = try JSONEncoder().encode(XCTUnwrap(store.values[key]))
        XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("requestedSource"))
        XCTAssertEqual(try JSONDecoder().decode(QueueCheckpoint.self, from: legacy).restore(owner: key), service.queue)
    }

    @MainActor
    func testAutoplayPreferenceCanBeAppliedBeforeTheFirstQueue() async throws {
        let service = AstralCoreService(provider: .spotify, queueStore: FixtureQueueStore())
        try service.setAutoplay(true)
        try service.enqueue(song("one"))
        XCTAssertTrue(service.queue.autoplay)
        XCTAssertEqual(service.session.page.phase, .idle)
    }

    @MainActor
    func testRestoreIsCuedAndAccountBoundAndSignOutClearsCheckpoint() async throws {
        let store = FixtureQueueStore()
        let service = AstralCoreService(provider: .spotify, queueStore: store)
        let queue = try AstralPlaybackQueue([entry("one"), entry("two")], startingAt: 1)
        let key = try XCTUnwrap(QueueCheckpoint.scope(provider: "open.spotify.com", identifier: "alice"))
        XCTAssertNotEqual(key, QueueCheckpoint.scope(provider: "music.youtube.com", identifier: "alice"))
        store.values[key] = QueueCheckpoint(queue: queue, owner: key, elapsed: 18)
        service.bindQueueAccount("bob")
        XCTAssertTrue(service.queue.entries.isEmpty)
        service.bindQueueAccount("alice")
        XCTAssertEqual(service.queue.current?.song.title, "two")
        XCTAssertEqual(service.signInState, .idle)
        XCTAssertEqual(service.session.page.phase, .idle)
        XCTAssertEqual(service.guest?.page.phase, .idle)
        try await service.setRepeatMode(.one)
        XCTAssertEqual(store.values[key]?.seconds, 18)
        try await service.seek(to: 45)
        XCTAssertEqual(store.values[key]?.seconds, 45)
        XCTAssertEqual(service.session.page.phase, .idle)
        service.endProviderSession()
        XCTAssertNil(service.accountIdentifier)
        XCTAssertNil(store.values[key])
        XCTAssertNil(service.queue.current)
    }
}
