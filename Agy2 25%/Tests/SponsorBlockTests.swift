// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// No network: every lookup goes through FakeTransport with fixture bodies.

import XCTest
@testable import AstralSponsorBlock

private let episodeId = "1asgl8mRtVJhZFF1zYZQvZ"

// Shape of a hash-prefix answer (two episodes share the prefix), trimmed.
private let fixtureBody = """
[{"videoID":"1asgl8mRtVJhZFF1zYZQvZ","segments":[
 {"category":"sponsor","actionType":"skip","segment":[0,76.974],"UUID":"a","videoDuration":4458.26,"locked":0,"votes":0,"description":""},
 {"category":"sponsor","actionType":"full","segment":[0,0],"UUID":"b","videoDuration":4458.26},
 {"category":"sponsor","actionType":"skip","segment":["x",5],"UUID":"bad"}]},
 {"videoID":"2KLAgmjeelP9WPTbC2wpW3","segments":[{"category":"sponsor","actionType":"skip","segment":[860.238,1019.027],"UUID":"c","videoDuration":5242.551}]}]
"""

private actor FakeTransport: SponsorBlockTransport {
    var status = 200
    var body = Data(fixtureBody.utf8)
    var failure: Error?
    private(set) var requests: [URLRequest] = []

    func set(status: Int, failure: Error? = nil) {
        self.status = status
        self.failure = failure
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        if let failure { throw failure }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (body, response)
    }
}

private final class TestClock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
}

private final class FakePlayer: SponsorBlockPlayer {
    var currentURI = "spotify:episode:\(episodeId)"
    var positionMs: Int64 = 0
    var durationMs: Int64 = 4_458_260
    var isPlayingContent = true
    var muted = false
    var seeks: [Int64] = []

    func seek(toMs: Int64) {
        seeks.append(toMs)
        positionMs = toMs
    }

    func setSponsorMuted(_ muted: Bool) {
        self.muted = muted
    }
}

final class SponsorBlockTests: XCTestCase {
    private let all = Set(SponsorBlockCategory.all)

    func testHashPrefixIsFirstFourHexOfSha256() {
        XCTAssertEqual(SponsorBlockSegments.hashPrefix(episodeId), "8004")
    }

    func testEpisodeIdOnlyFromSpotifyEpisodeURIs() {
        XCTAssertEqual(SponsorBlockSegments.episodeId(fromURI: "spotify:episode:abc"), "abc")
        XCTAssertNil(SponsorBlockSegments.episodeId(fromURI: "spotify:track:abc"))
        XCTAssertNil(SponsorBlockSegments.episodeId(fromURI: "spotify:episode:"))
    }

    func testParseKeepsOnlyTheEpisodesValidSkipSegments() {
        let data = Data(fixtureBody.utf8)
        XCTAssertEqual(
            SponsorBlockSegments.parse(data, videoId: episodeId),
            [SponsorBlockSegment(startMs: 0, endMs: 76_974, category: "sponsor", uuid: "a", videoDurationMs: 4_458_260)]
        )
        XCTAssertEqual(SponsorBlockSegments.parse(data, videoId: "other"), [])
        XCTAssertNil(SponsorBlockSegments.parse(Data("Hash prefix does not match format requirements.".utf8), videoId: "x"))
    }

    func testSegmentsOfACopyOfAnotherLengthAreLeftOut() {
        let s = [
            SponsorBlockSegment(startMs: 10_000, endMs: 40_000, category: "sponsor", uuid: "a", videoDurationMs: 600_000),
            SponsorBlockSegment(startMs: 100_000, endMs: 130_000, category: "sponsor", uuid: "b", videoDurationMs: 660_000),
            SponsorBlockSegment(startMs: 200_000, endMs: 230_000, category: "sponsor", uuid: "c", videoDurationMs: 0),
        ]
        XCTAssertEqual(SponsorBlockSegments.usable(s, durationMs: 601_500, categories: all).map(\.uuid), ["a", "c"])
    }

    func testOnlyChosenCategoriesAreKept() {
        let s = [
            SponsorBlockSegment(startMs: 0, endMs: 20_000, category: "intro", uuid: "i"),
            SponsorBlockSegment(startMs: 50_000, endMs: 80_000, category: "sponsor", uuid: "s"),
            SponsorBlockSegment(startMs: 90_000, endMs: 95_000, category: "selfpromo", uuid: "p"),
        ]
        XCTAssertEqual(SponsorBlockSegments.usable(s, durationMs: 0, categories: ["sponsor"]).map(\.uuid), ["s"])
    }

    func testOverlappingSegmentsMergeAndTinyOnesDrop() {
        let s = [
            SponsorBlockSegment(startMs: 80_500, endMs: 90_000, category: "selfpromo", uuid: "b"),
            SponsorBlockSegment(startMs: 50_000, endMs: 80_000, category: "sponsor", uuid: "a"),
            SponsorBlockSegment(startMs: 120_000, endMs: 120_400, category: "sponsor", uuid: "tiny"),
        ]
        let u = SponsorBlockSegments.usable(s, durationMs: 0, categories: all)
        XCTAssertEqual(u.count, 1)
        XCTAssertEqual(u.first?.startMs, 50_000)
        XCTAssertEqual(u.first?.endMs, 90_000)
        XCTAssertEqual(u.first?.category, "sponsor")
        XCTAssertEqual(u.first?.uuid, "a+b")
    }

    func testSegmentEndsWithTheEpisode() {
        let u = SponsorBlockSegments.usable([SponsorBlockSegment(startMs: 500_000, endMs: 700_000, category: "outro", uuid: "o")], durationMs: 600_000, categories: all)
        XCTAssertEqual(u.map(\.endMs), [600_000])
    }

    func testEachSegmentIsSkippedOnce() {
        let a = SponsorBlockSegment(startMs: 10_000, endMs: 40_000, category: "sponsor", uuid: "a")
        let b = SponsorBlockSegment(startMs: 100_000, endMs: 130_000, category: "sponsor", uuid: "b")
        var p = SponsorBlockPlaybackPolicy(segments: [a, b], durationMs: 0, config: SponsorBlockConfig(categories: all))
        XCTAssertEqual(p.evaluate(positionMs: 5_000), .none)
        XCTAssertEqual(p.evaluate(positionMs: 10_200), .seek(SponsorSkipEvent(segment: a, fromMs: 10_200, toMs: 40_000)))
        // Undo goes back into it: it plays.
        XCTAssertEqual(p.evaluate(positionMs: 10_200), .none)
        XCTAssertEqual(p.evaluate(positionMs: 20_000), .none)
        XCTAssertEqual(p.untilNext(positionMs: 40_000), 60_000)
        XCTAssertEqual(p.evaluate(positionMs: 100_300), .seek(SponsorSkipEvent(segment: b, fromMs: 100_300, toMs: 130_000)))
        XCTAssertNil(p.untilNext(positionMs: 131_000))
    }

    func testSegmentAboutToEndIsLetEndAndSeekStopsBeforeEpisodeEnd() {
        let a = SponsorBlockSegment(startMs: 10_000, endMs: 40_000, category: "sponsor", uuid: "a")
        var p = SponsorBlockPlaybackPolicy(segments: [a], durationMs: 0, config: SponsorBlockConfig(categories: all))
        XCTAssertEqual(p.evaluate(positionMs: 39_000), .none)

        let outro = SponsorBlockSegment(startMs: 500_000, endMs: 600_000, category: "outro", uuid: "o")
        var q = SponsorBlockPlaybackPolicy(segments: [outro], durationMs: 600_000, config: SponsorBlockConfig(categories: all))
        guard case .seek(let event) = q.evaluate(positionMs: 500_100) else { return XCTFail("expected a seek") }
        XCTAssertEqual(event.toMs, 599_000)
    }

    func testMuteModeMutesInsideSegmentsEveryTime() {
        let a = SponsorBlockSegment(startMs: 10_000, endMs: 40_000, category: "sponsor", uuid: "a")
        var p = SponsorBlockPlaybackPolicy(segments: [a], durationMs: 0, config: SponsorBlockConfig(categories: all, mode: .mute))
        XCTAssertEqual(p.evaluate(positionMs: 10_200), .mute(a))
        XCTAssertEqual(p.evaluate(positionMs: 10_200), .mute(a))
        XCTAssertEqual(p.evaluate(positionMs: 40_000), .none)
        XCTAssertEqual(p.untilNext(positionMs: 0), 10_000)
    }

    func testRequestSendsOnlyHashPrefixAndAllCategories() throws {
        let request = try XCTUnwrap(SponsorBlockService.request(episodeId: episodeId))
        let url = try XCTUnwrap(request.url)
        XCTAssertFalse(url.absoluteString.contains(episodeId))
        let c = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(c.scheme, "https")
        XCTAssertEqual(c.host, "sponsor.ajay.app")
        XCTAssertEqual(c.path, "/api/skipSegments/8004")
        let items = Dictionary(uniqueKeysWithValues: (c.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items["service"], "Spotify")
        XCTAssertEqual(items["actionTypes"], "[\"skip\"]")
        let categories = try JSONSerialization.jsonObject(with: Data((items["categories"] ?? "").utf8)) as? [String]
        XCTAssertEqual(categories, SponsorBlockCategory.all)
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-CLIENT-NAME"), "Astral")
    }

    func testServiceCachesAnswersAndTreats404AsNoSegments() async {
        let transport = FakeTransport()
        let service = SponsorBlockService(transport: transport)
        let first = await service.segments(episodeId: episodeId)
        XCTAssertEqual(first?.map(\.uuid), ["a"])
        _ = await service.segments(episodeId: episodeId)
        let afterCache = await transport.requests.count
        XCTAssertEqual(afterCache, 1)

        await transport.set(status: 404)
        let none = await service.segments(episodeId: "other")
        XCTAssertEqual(none, [])
    }

    func testServiceRetriesFailedLookupOnlyAfterInterval() async {
        let transport = FakeTransport()
        await transport.set(status: 500)
        let clock = TestClock()
        let service = SponsorBlockService(transport: transport, retryInterval: 60, now: { clock.now })
        let failed = await service.segments(episodeId: episodeId)
        XCTAssertNil(failed)
        let stillFailed = await service.segments(episodeId: episodeId)
        XCTAssertNil(stillFailed)
        var count = await transport.requests.count
        XCTAssertEqual(count, 1)

        await transport.set(status: 200)
        clock.now = clock.now.addingTimeInterval(61)
        let recovered = await service.segments(episodeId: episodeId)
        XCTAssertEqual(recovered?.count, 1)
        count = await transport.requests.count
        XCTAssertEqual(count, 2)
    }

    func testServiceEvictsLeastRecentlyUsed() async {
        let transport = FakeTransport()
        let service = SponsorBlockService(transport: transport, cacheSize: 2)
        _ = await service.segments(episodeId: "a")
        _ = await service.segments(episodeId: "b")
        _ = await service.segments(episodeId: "a")
        _ = await service.segments(episodeId: "c") // evicts b
        _ = await service.segments(episodeId: "a")
        var count = await transport.requests.count
        XCTAssertEqual(count, 3)
        _ = await service.segments(episodeId: "b")
        count = await transport.requests.count
        XCTAssertEqual(count, 4)
    }

    @MainActor
    func testControllerSkipsOnceAndUndoReturns() async {
        let player = FakePlayer()
        player.positionMs = 10_200
        let controller = SponsorBlockController(
            service: SponsorBlockService(transport: FakeTransport()),
            player: player,
            config: { SponsorBlockConfig(categories: ["sponsor"]) }
        )
        let delay = await controller.tick()
        XCTAssertEqual(delay, SponsorBlockController.checkMs)
        XCTAssertEqual(player.seeks, [76_974])
        let event = controller.lastSkip
        XCTAssertEqual(event?.fromMs, 10_200)

        if let event { controller.undo(event) }
        XCTAssertEqual(player.positionMs, 10_200)
        _ = await controller.tick()
        XCTAssertEqual(player.seeks, [76_974, 10_200])
    }

    @MainActor
    func testControllerMutesThenUnmutesAndIgnoresMusicOrOff() async {
        let player = FakePlayer()
        player.positionMs = 1_000
        var config = SponsorBlockConfig(categories: ["sponsor"], mode: .mute)
        let controller = SponsorBlockController(
            service: SponsorBlockService(transport: FakeTransport()),
            player: player,
            config: { config }
        )
        _ = await controller.tick()
        XCTAssertTrue(player.muted)
        XCTAssertTrue(player.seeks.isEmpty)
        player.positionMs = 80_000
        _ = await controller.tick()
        XCTAssertFalse(player.muted)

        player.positionMs = 1_000
        _ = await controller.tick()
        XCTAssertTrue(player.muted)
        config.categories = []
        let idle = await controller.tick()
        XCTAssertEqual(idle, SponsorBlockController.idleMs)
        XCTAssertFalse(player.muted)

        config.categories = ["sponsor"]
        _ = await controller.tick()
        XCTAssertTrue(player.muted)
        player.currentURI = "spotify:track:x"
        _ = await controller.tick()
        XCTAssertFalse(player.muted)
    }
}
