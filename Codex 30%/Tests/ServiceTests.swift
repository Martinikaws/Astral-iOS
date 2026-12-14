// SPDX-License-Identifier: GPL-3.0-only
import XCTest
@testable import AstralCore

// These checks do not open provider pages, use credentials or activate audio.
final class ServiceTests: XCTestCase {
    private func song(_ uri: String, playable: Bool = true) -> CatalogSong {
        CatalogSong(uri: uri, title: "Test", artists: [], milliseconds: 60_000, playable: playable)
    }

    @MainActor
    func testInvalidQueueDoesNotStartProviderOrDiscardExistingEntries() async throws {
        let service = AstralCoreService(provider: .spotify)
        let first = song("spotify:track:0123456789012345678901")
        try service.enqueue(first)
        let original = service.queue
        do {
            try await service.play([first, song("ytmusic:track:abcdefghijk")])
            XCTFail("A mixed provider queue requires an authorized URL for the other provider")
        } catch { XCTAssertEqual(error as? PlaybackFailure, .wrongProvider) }
        XCTAssertEqual(service.signInState, .idle)
        XCTAssertEqual(service.queue, original)
        XCTAssertFalse(service.isChangingTrack)
        XCTAssertEqual(service.lastError, PlaybackFailure.wrongProvider.errorDescription)
        service.stop()
        XCTAssertTrue(service.queue.entries.isEmpty)
    }

    @MainActor
    func testNativeQueueRequiresExplicitLocalOrSecureMedia() async throws {
        let service = AstralCoreService(provider: .youtubeMusic)
        let local = song("local:song")
        let stream = song("media:stream")
        let localURL = URL(fileURLWithPath: "/media/song.m4a")
        let streamURL = try XCTUnwrap(URL(string: "https://example.invalid/track.m4a"))
        try service.enqueue(local, authorizedURL: localURL)
        try service.enqueue(stream, authorizedURL: streamURL, playNext: true)
        XCTAssertEqual(service.queue.entries.map(\.authorizedURL), [streamURL, localURL])
        XCTAssertThrowsError(try service.enqueue(local)) {
            XCTAssertEqual($0 as? PlaybackFailure, .wrongProvider)
        }
        let cleartext = try XCTUnwrap(URL(string: "http://example.invalid/track"))
        XCTAssertThrowsError(try service.enqueue(stream, authorizedURL: cleartext)) {
            XCTAssertEqual(($0 as? URLError)?.code, .unsupportedURL)
        }
        XCTAssertEqual(service.queue.entries.count, 2)
        XCTAssertEqual(service.signInState, .idle)
    }

    @MainActor
    func testUnavailableSelectionAndInvalidSeekAreRejectedBeforeNavigation() async {
        let service = AstralCoreService(provider: .youtubeMusic)
        do {
            try await service.play(song("ytmusic:track:abcdefghijk", playable: false))
            XCTFail("Expected an unavailable track error")
        } catch { XCTAssertEqual(error as? PlaybackFailure, .unavailable) }
        do {
            try await service.seek(to: .nan)
            XCTFail("Expected an invalid seek error")
        } catch { XCTAssertEqual(error as? PlaybackFailure, .unavailable) }
        XCTAssertFalse(service.isChangingTrack)
        XCTAssertEqual(service.signInState, .idle)
        XCTAssertNil(service.queue.current)
        XCTAssertThrowsError(try service.enqueue(song("ytmusic:track:bad"))) {
            XCTAssertEqual($0 as? CatalogFailure, .malformed)
        }
    }

    @MainActor
    func testLibraryCapabilitiesAndUnsupportedProviderDoNotOpenWebKit() async {
        let spotify = AstralCoreService(provider: .spotify)
        let youtube = AstralCoreService(provider: .youtubeMusic)
        XCTAssertTrue(spotify.libraryCapabilities.canRead)
        XCTAssertTrue(spotify.libraryCapabilities.canWriteTrackLikes)
        XCTAssertFalse(youtube.libraryCapabilities.canRead)
        XCTAssertFalse(youtube.libraryCapabilities.canWriteTrackLikes)
        do {
            _ = try await youtube.likedTracks()
            XCTFail("Expected unsupported provider")
        } catch { XCTAssertEqual(CoreProviderFailure.from(error), .libraryUnavailable) }
        do {
            _ = try await spotify.libraryCollections(offset: -1)
            XCTFail("Expected invalid offset")
        } catch { XCTAssertEqual(CoreProviderFailure.from(error), .invalidRequest) }
        XCTAssertEqual(spotify.signInState, .idle)
        XCTAssertEqual(youtube.signInState, .idle)
    }

    @MainActor
    func testAnEndedServiceCannotStartAnotherLibraryRead() async {
        let service = AstralCoreService(provider: .spotify)
        service.endProviderSession()
        do {
            _ = try await service.likedTracks()
            XCTFail("The old account service must remain closed")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(service.signInState, .idle)
        XCTAssertNil(service.signInFailure)
    }
}
