// SPDX-License-Identifier: GPL-3.0-only
// Round 5: extension Home blocks, playback events and the Spotify Connect hand-off guard.
// No provider page, credential or audio is used.
import Foundation
import XCTest
@testable import AstralCore

private final class HandOffQueueStore: QueueCheckpointStore {
    var values: [String: QueueCheckpoint] = [:]
    func load(owner: String) throws -> QueueCheckpoint? { values[owner] }
    func save(_ value: QueueCheckpoint?, owner: String) throws { values[owner] = value }
}

private final class FakeHooks: CoreExtensionHooks, @unchecked Sendable {
    var answers: [CoreExtensionAnswer] = []
    var emitted: [(CoreExtensionEvent, String)] = []
    func emit(_ event: CoreExtensionEvent, payloadJSON: String) { emitted.append((event, payloadJSON)) }
    func homeAnswers() async -> [CoreExtensionAnswer] { answers }
}

final class Round5ExtensionTests: XCTestCase {
    private func fixture(_ key: String) throws -> String {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Round5Extensions", withExtension: "json",
                                                   subdirectory: "Fixtures"))
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let value = try XCTUnwrap(root[key])
        return String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self)
    }

    private func song(_ title: String, uri: String = "spotify:track:4uLU6hMCjMI75M1A2tKUQC") -> CatalogSong {
        CatalogSong(uri: uri, title: title, artists: ["A", "B"], milliseconds: 215_000, playable: true,
                    albumTitle: "Album", artworkURL: URL(string: "https://i.scdn.co/image/abc"))
    }

    private func object(_ json: String) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    // MARK: Home blocks

    func testHomeBlocksKeepSectionsGroupLooseBlocksAndSkipUnknownTypes() throws {
        let sections = try ExtensionBlocks.home(try fixture("sections"))
        XCTAssertEqual(sections.count, 2)
        XCTAssertEqual(sections[0].title, "Fresh finds")
        XCTAssertEqual(sections[0].subtitle, "From LRCLIB")
        XCTAssertEqual(sections[0].blocks, [
            .items(.tracks, title: "Songs", items: [
                CoreExtensionItem(uri: "spotify:track:4uLU6hMCjMI75M1A2tKUQC", title: "Song", subtitle: "Artist",
                                  image: URL(string: "https://i.scdn.co/image/abc")),
            ]),
            .button(label: "Refresh", icon: "extension", action: "refresh_now"),
            .image(try XCTUnwrap(URL(string: "https://images.example.org/a.jpg")), ratio: 3,
                   target: .open(uri: "spotify:album:1abc")),
        ], "An unknown icon falls back, an unknown type is skipped, the ratio is clamped")
        XCTAssertEqual(sections[1], CoreExtensionSection(title: "", subtitle: nil, blocks: [
            .card(title: "Loose card", subtitle: nil, image: nil, target: .action("open.card")),
            .text("Hello", style: .caption),
        ]))
        XCTAssertEqual(try ExtensionBlocks.home("null"), [])
        XCTAssertEqual(try ExtensionBlocks.home(#"{"blocks":[{"type":"text","text":"x"}]}"#).first?.blocks,
                       [CoreExtensionBlock.text("x", style: .body)])
    }

    func testHomeBlocksRefuseTheWholeAnswerWhenOneBlockBreaksTheRules() throws {
        for key in ["menuOnHome", "wrongItemKind", "localImage", "plainHTTPImage", "openAndAction", "badAction",
                    "nestedSection", "eleven"] {
            XCTAssertThrowsError(try ExtensionBlocks.home(try fixture(key)), key)
        }
        XCTAssertThrowsError(try ExtensionBlocks.home("not json"))
        XCTAssertThrowsError(try ExtensionBlocks.home(String(repeating: " ", count: ExtensionBlocks.maxJSON + 1)))
        XCTAssertTrue(ExtensionBlocks.publicHost("i.scdn.co"))
        for host in ["192.168.1.4", "localhost", "printer.local", "::1", "intranet", "nas.home.arpa"] {
            XCTAssertFalse(ExtensionBlocks.publicHost(host), host)
        }
    }

    @MainActor
    func testHomeFeedIsolatesFailingExtensions() async throws {
        let service = AstralCoreService(provider: .spotify, queueStore: HandOffQueueStore())
        let none = await service.extensionHomeFeed()
        XCTAssertEqual(none, [], "No hooks: no feed")
        let hooks = FakeHooks()
        hooks.answers = [
            CoreExtensionAnswer(extensionID: "good", name: "Good", json: #"[{"type":"text","text":"hi"}]"#),
            CoreExtensionAnswer(extensionID: "broken", name: "Broken", json: #"[{"type":"menu","label":"x","action":"y"}]"#),
            CoreExtensionAnswer(extensionID: "slow", name: "Slow", json: nil, problem: "budgetExceeded"),
            CoreExtensionAnswer(extensionID: "quiet", name: "Quiet", json: nil),
        ]
        service.extensionHooks = hooks
        let feed = await service.extensionHomeFeed()
        XCTAssertEqual(feed.map(\.extensionID), ["good", "broken", "slow", "quiet"])
        XCTAssertEqual(feed[0].sections.first?.blocks, [CoreExtensionBlock.text("hi", style: .body)])
        XCTAssertNil(feed[0].problem)
        XCTAssertEqual(feed[1].sections, [])
        XCTAssertNotNil(feed[1].problem)
        XCTAssertEqual(feed[2].problem, "budgetExceeded")
        XCTAssertEqual(feed[3], CoreExtensionFeed(extensionID: "quiet", name: "Quiet", sections: [], problem: nil))
        service.endProviderSession()
        XCTAssertNil(service.extensionHooks)
        let ended = await service.extensionHomeFeed()
        XCTAssertEqual(ended, [])
    }

    // MARK: Playback events

    func testPlaybackEventsTellEachSongOneStartAndOneLeave() {
        typealias E = ExtensionPlaybackFeed.Event
        var feed = ExtensionPlaybackFeed()
        XCTAssertEqual(feed.setPlaying(true), [], "Nothing current")
        XCTAssertEqual(feed.end(finished: false), [])
        XCTAssertEqual(feed.start("a"), [E(type: "start", reason: "play")])
        XCTAssertEqual(feed.start("a"), [], "A source switch keeps the same occurrence")
        XCTAssertEqual(feed.setPlaying(false), [E(type: "pause", reason: nil)])
        XCTAssertEqual(feed.setPlaying(false), [])
        XCTAssertEqual(feed.setPlaying(true), [E(type: "resume", reason: nil)])
        XCTAssertEqual(feed.start("b"), [E(type: "skip", reason: "other"), E(type: "start", reason: "skip")])
        XCTAssertEqual(feed.end(finished: true), [E(type: "end", reason: "finished")])
        XCTAssertEqual(feed.end(finished: false), [], "Exactly one leave per song")
        XCTAssertEqual(feed.start("b"), [E(type: "start", reason: "next")], "Repeat one restarts after its end")
        XCTAssertEqual(feed.end(finished: false), [E(type: "end", reason: "stop")])
        XCTAssertEqual(feed.start("c"), [E(type: "start", reason: "play")])
    }

    func testPayloadsFollowTrackInfoAndHideLocalArtwork() throws {
        let track = try object(ExtensionPayload.trackEvent(song("Song"), origin: "spotify"))
        XCTAssertEqual(track["id"] as? String, "4uLU6hMCjMI75M1A2tKUQC")
        XCTAssertEqual(track["artist"] as? String, "A")
        XCTAssertEqual(track["artists"] as? [String], ["A", "B"])
        XCTAssertEqual(track["durationMs"] as? Int, 215_000)
        XCTAssertEqual(track["cover"] as? String, "https://i.scdn.co/image/abc")
        XCTAssertTrue(track["providerId"] is NSNull)
        XCTAssertEqual(track["origin"] as? String, "spotify")

        let local = CatalogSong(uri: "local:abc", title: "Mine", artists: [], milliseconds: -5, playable: true,
                                artworkURL: URL(fileURLWithPath: "/private/var/art.jpg"))
        let localTrack = ExtensionPayload.track(local)
        XCTAssertTrue(localTrack["cover"] is NSNull, "A file path never reaches an extension")
        XCTAssertEqual(localTrack["artists"] as? [String], [""])
        XCTAssertEqual(localTrack["durationMs"] as? Int64, 0)

        let pause = try object(ExtensionPayload.playbackEvent(
            .init(type: "pause", reason: nil), song: song("Song"), positionMs: 42_000, timestampMs: 7,
            local: false, origin: "spotify", contextURI: nil, shuffle: true))
        XCTAssertEqual(pause["type"] as? String, "pause")
        XCTAssertTrue(pause["reason"] is NSNull)
        XCTAssertEqual(pause["positionMs"] as? Int, 42_000)
        XCTAssertEqual(pause["source"] as? String, "spotify")
        XCTAssertEqual(pause["contextUri"] as? String, "")
        XCTAssertEqual(pause["shuffle"] as? Bool, true)
        XCTAssertEqual((pause["track"] as? [String: Any])?["title"] as? String, "Song")

        XCTAssertEqual(ExtensionPayload.origin(song("x"), source: .download), "download")
        XCTAssertEqual(ExtensionPayload.origin(song("x"), source: .authorized), "local-file")
        XCTAssertEqual(ExtensionPayload.origin(song("x"), source: .provider), "spotify")
        XCTAssertEqual(ExtensionPayload.origin(song("x", uri: "ytmusic:track:abc"), source: .provider), "youtube-music")
    }

    func testControlActionsAreTheRuntimesOnly() {
        XCTAssertEqual(ExtensionControl(action: "play", argumentMs: -1), .play)
        XCTAssertEqual(ExtensionControl(action: "previous", argumentMs: nil), .previous)
        XCTAssertEqual(ExtensionControl(action: "seek", argumentMs: 1_500), .seek(1.5))
        XCTAssertNil(ExtensionControl(action: "seek", argumentMs: -1))
        XCTAssertNil(ExtensionControl(action: "seek", argumentMs: nil))
        XCTAssertNil(ExtensionControl(action: "eject", argumentMs: nil))
    }

    // MARK: Spotify Connect hand-off (round 4 risk)

    @MainActor
    func testConnectTransferKeepsLocalPlaybackFromFightingTheRemoteDevice() async throws {
        let store = HandOffQueueStore()
        let service = AstralCoreService(provider: .spotify, queueStore: store)
        let key = try XCTUnwrap(QueueCheckpoint.scope(provider: "open.spotify.com", identifier: "alice"))
        let queue = try AstralPlaybackQueue([.init(song("one")), .init(song("two"))])
        store.values[key] = QueueCheckpoint(queue: queue, owner: key, elapsed: 30)
        service.bindQueueAccount("alice")
        XCTAssertEqual(service.queue.current?.song.title, "one")

        let speaker = CoreConnectDevice(id: "speaker1", name: "Kitchen", type: "speaker", isActive: false,
                                        isLocal: false, volume: 0.5)
        service.connectTransferred(to: speaker.id, device: speaker)
        XCTAssertEqual(service.remotePlaybackDevice, speaker)

        let refused = SocialFailure.unsupported(AstralCoreService.remoteRefusal(speaker))
        let attempts: [(String, @MainActor () async throws -> Void)] = [
            ("resume", { try await service.resume() }),
            ("next", { try await service.next() }),
            ("select", { try await service.select(at: 1) }),
            ("play", { try await service.play(self.song("three")) }),
        ]
        for (name, attempt) in attempts {
            do {
                try await attempt()
                XCTFail("\(name) must not start local playback while Kitchen plays")
            } catch {
                XCTAssertEqual(error as? SocialFailure, refused, name)
            }
        }
        let controlled = await service.performExtensionControl("play", argumentMs: nil)
        XCTAssertFalse(controlled, "Extensions cannot start local playback either")
        XCTAssertEqual(service.session.page.phase, .idle, "WebKit never started")
        XCTAssertNil(service.playbackFailure, "A refusal is not shown as a provider failure")
        XCTAssertNil(service.activePlaybackSource)
        XCTAssertEqual(service.queue.current?.song.title, "one", "The queue is kept for a transfer back")
        XCTAssertEqual(store.values[key]?.seconds, 30, "The position is kept")

        let phone = CoreConnectDevice(id: "phone", name: "iPhone", type: "smartphone", isActive: false, isLocal: true,
                                      volume: nil)
        service.connectTransferred(to: phone.id, device: phone)
        XCTAssertNil(service.remotePlaybackDevice, "A transfer back to this device lifts the guard")

        service.connectTransferred(to: "ghost", device: nil)
        XCTAssertEqual(service.remotePlaybackDevice?.id, "ghost", "An unknown device counts as remote")
        service.forgetRemotePlayback()
        XCTAssertNil(service.remotePlaybackDevice)

        service.connectTransferred(to: "ghost", device: nil)
        service.bindQueueAccount("bob")
        XCTAssertNil(service.remotePlaybackDevice, "An account change forgets the other account's device")
        service.connectTransferred(to: "ghost", device: nil)
        service.stop()
        XCTAssertNil(service.remotePlaybackDevice)
    }
}
