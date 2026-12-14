// SPDX-License-Identifier: GPL-3.0-only
import XCTest
@testable import AstralCore

final class PlaybackQueueTests: XCTestCase {
    private func entry(_ name: String, playable: Bool = true) -> AstralPlaybackQueue.Entry {
        let song = CatalogSong(uri: "local:" + name, title: name, artists: [], milliseconds: 30_000,
                               playable: playable)
        return .init(song, authorizedURL: URL(fileURLWithPath: "/media/" + name))
    }

    func testQueuePreservesOccurrencesAndSkipsUnavailableTracks() throws {
        let a = entry("a")
        let queue = try AstralPlaybackQueue([a, entry("unavailable", playable: false), a, entry("b")])
        XCTAssertEqual(queue.nextIndex, 2)
        XCTAssertFalse(queue.hasPreviousPlayable)
        XCTAssertEqual(queue.previousIndex(elapsed: 0), 0)
        let secondA = try queue.selecting(2)
        XCTAssertEqual(secondA.current, a)
        XCTAssertTrue(secondA.hasPreviousPlayable)
        XCTAssertEqual(secondA.previousIndex(elapsed: 3), 0)
        XCTAssertEqual(secondA.previousIndex(elapsed: 3.001), 2)
        XCTAssertEqual(secondA.nextIndex, 3)
        XCTAssertNil(try queue.selecting(3).nextIndex)
        let leadingUnavailable = try AstralPlaybackQueue([entry("unavailable", playable: false), a], startingAt: 1)
        XCTAssertFalse(leadingUnavailable.hasPreviousPlayable)
        XCTAssertThrowsError(try queue.selecting(1))
        XCTAssertThrowsError(try queue.selecting(-1))
        XCTAssertThrowsError(try queue.selecting(4))
        XCTAssertThrowsError(try AstralPlaybackQueue([]))
    }

    func testQueueEditsKeepCurrentOccurrence() throws {
        let a = entry("a")
        let b = entry("b")
        let c = entry("c")
        var queue = try AstralPlaybackQueue([a, b, a], startingAt: 2)
        queue.enqueue(c, playNext: true)
        queue.enqueue(b)
        XCTAssertEqual(queue.entries, [a, b, a, c, b])
        try queue.move(from: 0, to: 4)
        XCTAssertEqual(queue.index, 1)
        try queue.move(from: 4, to: 0)
        XCTAssertEqual(queue.index, 2)
        try queue.move(from: 2, to: 1)
        XCTAssertEqual(queue.index, 1)
        try queue.remove(at: 0)
        XCTAssertEqual(queue.index, 0)
        XCTAssertEqual(queue.current, a)
        let before = queue
        XCTAssertThrowsError(try queue.remove(at: 0))
        XCTAssertThrowsError(try queue.move(from: -1, to: 1))
        XCTAssertThrowsError(try queue.move(from: 0, to: 200))
        XCTAssertEqual(queue, before)
    }

    func testEnqueueBeforePlayAndPlayNext() throws {
        var queue = AstralPlaybackQueue()
        queue.enqueue(entry("a"))
        queue.enqueue(entry("b"), playNext: true)
        XCTAssertNil(queue.current)
        let first = try queue.selecting(XCTUnwrap(queue.nextIndex))
        XCTAssertEqual(first.current, entry("b"))
        XCTAssertEqual(first.nextIndex, 1)
    }
}
