// SPDX-License-Identifier: GPL-3.0-only
import XCTest
@testable import AstralCore

// These checks do not open provider pages, use credentials or activate audio.
final class ServiceTests: XCTestCase {
    private func song(_ uri: String, playable: Bool = true) -> CatalogSong {
        CatalogSong(uri: uri, title: "Test", artists: [], milliseconds: 60_000, playable: playable)
    }

    func testPlaybackLogOmitsTrackIdentifiersAndMediaLocations() throws {
        let track = song("spotify:track:0123456789012345678901")
        let file = URL(fileURLWithPath: "/private/recording.m4a")
        let sources: [URL?] = [nil, file]
        for source in sources {
            let queue = try AstralPlaybackQueue([.init(track, authorizedURL: source)])
            let log = CoreEventLog.playbackStart(provider: "open.spotify.com", queue: queue)
            let mode = source == nil ? "web" : "native"
            XCTAssertEqual(log, "[open.spotify.com] playback start mode=\(mode) index=0 count=1")
        }
    }

    func testPageLogsOnlyIncludeKnownHosts() throws {
        let signIn = try XCTUnwrap(URL(string: "https://accounts.google.com/private/path?code=value#token"))
        XCTAssertEqual(CoreEventLog.safeURL(signIn), "accounts.google.com")
        XCTAssertEqual(CoreEventLog.safeURL(URL(string: "https://private.example.org/session")), "external")
        XCTAssertEqual(CoreEventLog.safeURL(URL(fileURLWithPath: "/private/song.m4a")), "local file")
        XCTAssertEqual(CoreEventLog.safeURL(nil), "none")
    }

    func testBackgroundRefreshIsBoundedAndRearmedByMediaChanges() {
        var sync = WebPlaybackSync()
        XCTAssertFalse(sync.takeRead(inBackground: true))
        for _ in 0..<2 {
            sync.requestRefresh()
            XCTAssertTrue(sync.takeRead(inBackground: true))
            XCTAssertTrue(sync.takeRead(inBackground: true))
            XCTAssertTrue(sync.takeRead(inBackground: true))
            XCTAssertFalse(sync.takeRead(inBackground: true))
        }
        XCTAssertTrue(sync.takeRead(inBackground: false))
    }

    @MainActor
    func testMediaChangeRequiresReadyCurrentPage() async {
        let channel = PageChannel()
        var updates = 0
        channel.mediaChanged = { updates += 1 }
        let change = Data(#"{"type":"mediaChanged"}"#.utf8)
        channel.receive(change, from: 0)
        channel.receive(Data(#"{"type":"ready"}"#.utf8), from: 0)
        channel.receive(change, from: 0)
        channel.reset()
        channel.receive(Data(#"{"type":"ready"}"#.utf8), from: 1)
        channel.receive(change, from: 0)
        XCTAssertEqual(updates, 1)
        channel.receive(change, from: 1)
        XCTAssertEqual(updates, 2)
    }

    func testRemoteCommandSnapshotRejectsStaleGenerationAndDisabledActions() {
        let snapshot = NowPlayingCommandSnapshot()
        XCTAssertFalse(snapshot.accepts(.play, generation: 0))
        let availability = NowPlayingControls.CommandAvailability(
            canPlay: false,
            canPause: true,
            canGoNext: true,
            canGoBack: false,
            canSeek: true
        )
        snapshot.update(generation: 2, availability: availability)
        XCTAssertFalse(snapshot.accepts(.pause, generation: 1))
        XCTAssertFalse(snapshot.accepts(.play, generation: 2))
        XCTAssertTrue(snapshot.accepts(.pause, generation: 2))
        XCTAssertTrue(snapshot.accepts(.toggle, generation: 2))
        XCTAssertTrue(snapshot.accepts(.next, generation: 2))
        XCTAssertFalse(snapshot.accepts(.previous, generation: 2))
        XCTAssertTrue(snapshot.accepts(.seek(15), generation: 2))
        snapshot.update(generation: 3, availability: nil)
        XCTAssertFalse(snapshot.accepts(.pause, generation: 2))
        XCTAssertFalse(snapshot.accepts(.pause, generation: 3))
    }

    func testRouteLossSurvivesOpeningAndLateTransportResult() {
        var sync = WebPlaybackSync()
        sync.routeLost()
        XCTAssertTrue(sync.takeRead(inBackground: true))
        XCTAssertNil(sync.reconcile(paused: true, buffering: true, ad: false))
        XCTAssertEqual(sync.reconcile(paused: false, buffering: false, ad: false), .pause)
        XCTAssertNil(sync.reconcile(paused: true, buffering: false, ad: false))
        XCTAssertEqual(sync.reconcile(paused: false, buffering: false, ad: false), .pause)
        sync.userRequestedPlay(true)
        XCTAssertNil(sync.reconcile(paused: false, buffering: false, ad: false))
    }

    func testRouteLossDuringAdRequiresStoppingMediaWithoutTrackCommands() {
        var sync = WebPlaybackSync()
        XCTAssertNil(sync.reconcile(paused: false, buffering: false, ad: true))
        sync.routeLost()
        XCTAssertTrue(sync.stopForAd)
        XCTAssertEqual(sync.reconcile(paused: false, buffering: false, ad: true), .pause)
        XCTAssertFalse(WebPlaybackSync().pauseRequired)
    }

    func testInterruptionResumesOnceOnlyIfStillWantedAndActuallyPaused() {
        var sync = WebPlaybackSync()
        sync.beginInterruption()
        sync.endInterruption(mayResume: true)
        XCTAssertNil(sync.reconcile(paused: true, buffering: true, ad: false))
        XCTAssertEqual(sync.reconcile(paused: true, buffering: false, ad: false), .resume)
        XCTAssertNil(sync.reconcile(paused: true, buffering: false, ad: false))
        sync.userRequestedPlay(true)
        sync.beginInterruption()
        sync.routeLost()
        sync.endInterruption(mayResume: true)
        XCTAssertNil(sync.reconcile(paused: true, buffering: false, ad: false))
        XCTAssertEqual(sync.reconcile(paused: false, buffering: false, ad: false), .pause)
        sync.userRequestedPlay(true)
        sync.beginInterruption()
        sync.endInterruption(mayResume: true)
        XCTAssertNil(sync.reconcile(paused: false, buffering: false, ad: false))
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
