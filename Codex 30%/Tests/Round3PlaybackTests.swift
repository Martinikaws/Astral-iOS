// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import AstralCore

final class Round3PlaybackTests: XCTestCase {
    private let episodeURI = "spotify:episode:" + String(repeating: "E", count: 22)
    private let showURI = "spotify:show:" + String(repeating: "S", count: 22)
    private let trackURI = "spotify:track:" + String(repeating: "T", count: 22)

    private var episodeData: CatalogRead.Object {
        ["uri": episodeURI, "name": "Field recording", "description": "Notes",
         "podcastV2": ["data": ["uri": showURI, "name": "Field notes"]],
         "duration": ["totalMilliseconds": 120_000], "contentRating": ["label": "EXPLICIT"],
         "releaseDate": ["isoString": "2026-01-02"],
         "playedState": ["playPositionMilliseconds": 12_500, "state": "IN_PROGRESS"]]
    }

    func testPodcastEntitiesPagingAndProgress() throws {
        let show: CatalogRead.Object = ["uri": showURI, "name": "Field notes", "publisher": ["name": "Publisher"],
            "episodesV2": ["totalCount": 4, "items": [["entity": ["data": episodeData]], ["entity": NSNull()]]]]
        let root: CatalogRead.Object = ["data": ["podcastUnionV2": show]]
        XCTAssertEqual(try CatalogRead.spotifyShow(root, uri: showURI).publisher, "Publisher")
        XCTAssertThrowsError(try CatalogRead.spotifyShow(root, uri: episodeURI))
        let page = try CatalogRead.spotifyEpisodes(root, showURI: showURI, offset: 0, limit: 2)
        XCTAssertEqual(page.nextOffset, 2)
        XCTAssertEqual(page.items.count, 1)
        let episode = try XCTUnwrap(page.items.first)
        XCTAssertEqual(episode.showURI, showURI)
        XCTAssertEqual(episode.song.artists, ["Field notes"])
        XCTAssertTrue(episode.song.isExplicit)
        XCTAssertTrue(episode.song.isPodcastEpisode)
        XCTAssertEqual(episode.song.source, .spotify)
        XCTAssertEqual(episode.releaseDate, "2026-01-02")
        XCTAssertEqual(EpisodePlayback.resumePosition(episode, local: nil), 12.5)
        XCTAssertEqual(EpisodePlayback.resumePosition(episode, local: 6_000), 6)
        XCTAssertEqual(EpisodePlayback.resumePosition(episode, local: 0), 0)
        XCTAssertEqual(EpisodePlayback.resumePosition(episode, local: 119_500), 0)
        XCTAssertEqual(CatalogRead.spotifyCard(["data": episodeData])?.song, episode.song)
        XCTAssertEqual(try SpotifySession.webTrackURL(for: episode.song).path, "/episode/" + String(repeating: "E", count: 22))
        var complete = episodeData
        complete["playedState"] = ["state": "COMPLETED", "playPositionMilliseconds": 100_000]
        let finished = try XCTUnwrap(CatalogRead.spotifyEpisode(complete))
        XCTAssertEqual(EpisodePlayback.resumePosition(finished, local: nil), 0)
        complete["uri"] = trackURI
        XCTAssertNil(CatalogRead.spotifyEpisode(complete))
        XCTAssertThrowsError(try CatalogRead.spotifyEpisodes(root, showURI: showURI + "a", offset: 0, limit: 1))
    }

    func testPlaylistKeepsEpisodeAndImportedOccurrenceIdentity() throws {
        let rows: [CatalogRead.Object] = [
            ["uid": "a", "itemV2": ["data": episodeData]],
            ["uid": "b", "itemV2": ["_uri": "spotify:local:Artist:Album:Title:60"]],
            ["uid": "c", "itemV2": ["_uri": "spotify:local:Artist:Album:Missing:60"]]
        ]
        let root: CatalogRead.Object = ["data": ["playlistV2": ["content": ["items": rows]]]]
        let page = try CatalogRead.spotifyCollectionPage(root, playlist: true, offset: 0, limit: 20) { uri, uid in
            guard uri.contains(":Title:") else { return nil }
            return CatalogSong(uri: "local:import", title: "Title", artists: ["Artist"],
                               milliseconds: 60_000, playable: true, playlistItemID: uid)
        }
        XCTAssertEqual(page.items.map(\.uri), [episodeURI, "local:import"])
        XCTAssertEqual(page.items.compactMap(\.playlistItemID), ["a", "b"])
    }

    func testEpisodeWrapperAndForeignShowValidation() throws {
        var metadata = episodeData
        metadata.removeValue(forKey: "uri")
        let row: CatalogRead.Object = ["uid": "episode-row", "itemV2": ["_uri": episodeURI, "data": metadata]]
        let root: CatalogRead.Object = ["data": ["playlistV2": ["content": ["items": [row]]]]]
        let page = try CatalogRead.spotifyCollectionPage(root, playlist: true, offset: 0, limit: 30)
        XCTAssertEqual(page.items.first?.uri, episodeURI)
        XCTAssertEqual(page.items.first?.playlistItemID, "episode-row")
        XCTAssertNil(CatalogRead.spotifyEpisode(episodeData, showURI: "spotify:show:" + String(repeating: "Z", count: 22)))
        let gone: CatalogRead.Object = ["errors": [["extensions": ["http": ["status": 410]]]]]
        XCTAssertThrowsError(try CatalogRead.checked(gone, allowPartial: false)) {
            XCTAssertEqual($0 as? CatalogFailure, .http(410))
        }
    }

    @MainActor
    func testEpisodeQueueRoutingCheckpointAndLikeValidation() async throws {
        let episode = try XCTUnwrap(CatalogRead.spotifyEpisode(episodeData))
        let service = AstralCoreService(provider: .spotify)
        try service.enqueue(episode.song)
        XCTAssertEqual(service.signInState, .idle)
        XCTAssertThrowsError(try SpotifyWebSession.validateTrackURI(episodeURI))
        let other = AstralCoreService(provider: .youtubeMusic)
        XCTAssertThrowsError(try other.enqueue(episode.song))
        var queue = try AstralPlaybackQueue([.init(episode.song)])
        queue.contextURI = showURI
        let saved = try XCTUnwrap(QueueCheckpoint(queue: queue, owner: "one", elapsed: 60))
        XCTAssertEqual(try saved.restore(owner: "one").current?.song, episode.song)
        XCTAssertEqual(saved.contextURI, showURI)
        XCTAssertThrowsError(try saved.restore(owner: "two"))
        let offline = try AstralPlaybackQueue([.init(episode.song, requiresDownload: true)])
        XCTAssertNil(QueueCheckpoint(queue: offline, owner: "one", elapsed: 5))
        do {
            _ = try await service.podcastEpisodes(showURI: trackURI)
            XCTFail("Track URI cannot be used as a show")
        } catch { XCTAssertEqual(error as? CoreProviderFailure, .invalidRequest) }
        XCTAssertEqual(service.session.page.phase, .idle)
    }

    func testSafeTimingAndQuality() {
        for speed in [Double.nan, .infinity, -1, 0, 0.9, 3] { XCTAssertFalse(EpisodePlayback.validSpeed(speed)) }
        for speed in [0.75, 1, 1.25, 1.5, 1.75, 2] { XCTAssertTrue(EpisodePlayback.validSpeed(speed)) }
        XCTAssertEqual(EpisodePlayback.milliseconds(.nan), 0)
        XCTAssertEqual(EpisodePlayback.milliseconds(.infinity), 0)
        XCTAssertEqual(EpisodePlayback.milliseconds(-1), 0)
        XCTAssertEqual(EpisodePlayback.milliseconds(123.25), 123_250)
        XCTAssertEqual(CoreStreamingQuality.resolve(setting: "very_high", dataSaver: true), .low)
        XCTAssertEqual(CoreStreamingQuality.resolve(setting: "very_high", dataSaver: false), .veryHigh)
        XCTAssertEqual(CoreStreamingQuality.resolve(setting: "unknown", dataSaver: false), .auto)
        XCTAssertEqual(CoreStreamingQuality.auto.preferredPeakBitRate, 0)
    }

    private func stationRow(_ number: Int, address: String = "https://example.invalid/audio.m3u8?temporary=yes") -> CatalogRead.Object {
        ["stationuuid": String(format: "00000000-0000-4000-8000-%012d", number),
         "name": "Station \(number)", "country": "IT", "codec": "AAC", "bitrate": 128,
         "tags": " jazz, ,live ", "url": "https://example.invalid/unresolved", "url_resolved": address,
         "favicon": "https://example.invalid/art?temporary=yes", "lastcheckok": 1]
    }

    func testRadioRejectsBrokenAndUnsafeRowsDeduplicatesAndDoesNotPersistStream() throws {
        var broken = stationRow(4)
        broken["lastcheckok"] = 0
        let rows = [stationRow(1), stationRow(1), stationRow(2, address: "http://example.invalid/live"),
                    stationRow(3, address: "https://person@example.invalid/live"), broken, stationRow(5)]
        let result = RadioDirectory.results(rows, limit: 1)
        XCTAssertEqual(result.unplayable, 3)
        XCTAssertEqual(result.stations.count, 1)
        let station = try XCTUnwrap(result.stations.first)
        XCTAssertTrue(station.isHLS)
        XCTAssertTrue(station.song.isLiveRadio)
        XCTAssertEqual(station.song.milliseconds, 0)
        XCTAssertEqual(station.tags, ["jazz", "live"])
        var bookmarks = RadioBookmarks()
        bookmarks.favorite(true, station: station)
        bookmarks.favorite(true, station: station)
        XCTAssertEqual(bookmarks.favorites.count, 1)
        let all = RadioDirectory.results((1...12).map { stationRow($0) }, limit: 20)
        all.stations.forEach { bookmarks.record($0) }
        bookmarks.record(station)
        XCTAssertEqual(bookmarks.recent.count, 10)
        XCTAssertEqual(bookmarks.recent.first?.id, station.id)
        XCTAssertEqual(Set(bookmarks.recent.map(\.id)).count, 10)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(bookmarks), as: UTF8.self).contains("temporary"))
        bookmarks.favorite(false, station: station)
        XCTAssertTrue(bookmarks.favorites.isEmpty)
    }

    func testSourcePriorityAndExplicitChoiceFailClosed() throws {
        let all = PlaybackChoices(authorized: true, download: true, provider: true)
        XCTAssertEqual(try all.select(.automatic), .authorized)
        XCTAssertEqual(try all.select(.provider), .provider)
        let indexed = PlaybackChoices(authorized: false, download: true, provider: true)
        XCTAssertEqual(try indexed.select(.automatic), .download)
        XCTAssertTrue(indexed.canRecoverToProvider(requested: .automatic, selected: .download, requiresDownload: false))
        XCTAssertFalse(indexed.canRecoverToProvider(requested: .download, selected: .download, requiresDownload: false))
        XCTAssertFalse(indexed.canRecoverToProvider(requested: .automatic, selected: .download, requiresDownload: true))
        XCTAssertFalse(all.canRecoverToProvider(requested: .automatic, selected: .authorized, requiresDownload: false))
        XCTAssertThrowsError(try indexed.select(.authorized))
        let web = PlaybackChoices(authorized: false, download: false, provider: true)
        XCTAssertEqual(try web.select(.automatic), .provider)
        XCTAssertThrowsError(try web.select(.download))
        XCTAssertThrowsError(try web.select(.automatic, requiresDownload: true))
        let missing = PlaybackChoices(authorized: false, download: false, provider: false)
        XCTAssertThrowsError(try missing.select(.automatic))
    }

    func testLiveRadioPreviousNeverSeeksIntoTheBroadcast() throws {
        let stations = RadioDirectory.results([stationRow(1), stationRow(2)], limit: 2).stations
        let queue = try AstralPlaybackQueue(stations.map { .init($0.song, authorizedURL: $0.streamURL) })
        XCTAssertNil(queue.previousIndex(elapsed: 60))
        XCTAssertEqual(try queue.selecting(1).previousIndex(elapsed: 60), 0)
        XCTAssertNil(QueueCheckpoint(queue: queue, owner: "listener", elapsed: 60))
    }

    func testManagedImportRequiresAnIndexedFileInsideTheExpectedDirectory() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = base.appendingPathComponent("imports", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        let id = String(repeating: "1a", count: 16)
        let inside = folder.appendingPathComponent(id + ".wav")
        let outside = base.appendingPathComponent(id + ".wav")
        try Data([1]).write(to: inside)
        try Data([2]).write(to: outside)
        XCTAssertEqual(MediaAddress.bareID("local:file:" + id), id)
        XCTAssertNil(MediaAddress.bareID("local:file:../" + id))
        XCTAssertNil(MediaAddress.bareID("local:file:bad"))
        XCTAssertEqual(MediaAddress.managedFile(inside, in: folder, id: id), inside)
        XCTAssertNil(MediaAddress.managedFile(inside, in: folder, id: "another"))
        XCTAssertNil(MediaAddress.managedFile(outside, in: folder, id: id))
        try fm.removeItem(at: inside)
        XCTAssertNil(MediaAddress.managedFile(inside, in: folder, id: id))
    }

    func testDownloadRequiresSafeIdentityTransportAndConcreteRendition() throws {
        let url = try XCTUnwrap(URL(string: "https://example.invalid/music"))
        let audio = try AuthorizedAudio(uri: trackURI, url: url, quality: "CD", fileExtension: "FLAC")
        XCTAssertEqual(audio.fileExtension, "flac")
        XCTAssertNil(MediaAddress.bareID("ytmusic:track:bad/path"))
        XCTAssertNil(MediaAddress.bareID("local:track:segment:more"))
        let importedID = String(repeating: "1a", count: 16)
        XCTAssertEqual(MediaAddress.bareID("local:" + importedID), importedID)
        XCTAssertNil(MediaAddress.bareID("local:another-file"))
        XCTAssertEqual(MediaAddress.bareID("ytmusic:track:ab_cd-EF123"), "ab_cd-EF123")
        XCTAssertEqual(MediaAddress.bareID(trackURI), String(repeating: "T", count: 22))
        XCTAssertThrowsError(try AuthorizedAudio(uri: episodeURI, url: url, quality: "CD", fileExtension: "flac"))
        XCTAssertThrowsError(try AuthorizedAudio(uri: trackURI, url: url, quality: "ASK", fileExtension: "mp3"))
        XCTAssertThrowsError(try AuthorizedAudio(uri: trackURI, url: url, quality: "CD", fileExtension: "../flac"))
        let insecure = try XCTUnwrap(URL(string: "http://example.invalid/song"))
        XCTAssertThrowsError(try AuthorizedAudio(uri: trackURI, url: insecure, quality: "CD", fileExtension: "m4a"))
        XCTAssertFalse(AuthorizedAudio.matches(quality: "CD", lossless: false, sampleRate: 44_100, bits: 0))
        XCTAssertFalse(AuthorizedAudio.matches(quality: "HI_RES", lossless: true, sampleRate: 44_100, bits: 16))
        XCTAssertTrue(AuthorizedAudio.matches(quality: "HI_RES", lossless: true, sampleRate: 96_000, bits: 24))
    }

    func testAuthorizedLocalCopyPreservesAudioAndRejectsMislabeledQuality() async throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        let source = folder.appendingPathComponent("source.wav")
        let destination = folder.appendingPathComponent("plain.dlpart")
        // 100 ms of silence, 44.1 kHz mono PCM, 16 bits per sample.
        var wav = try XCTUnwrap(Data(base64Encoded: "UklGRpgiAABXQVZFZm10IBAAAAABAAEARKwAAIhYAQACABAAZGF0YXQiAAA="))
        wav.append(Data(repeating: 0, count: 8_820))
        try wav.write(to: source)
        let grant = try AuthorizedAudio(uri: trackURI, url: source, quality: "CD", fileExtension: "wav")
        try await grant.write(to: destination, progress: { _ in })
        XCTAssertEqual(try Data(contentsOf: destination), wav)
        XCTAssertEqual(try Data(contentsOf: source), wav)
        let other = folder.appendingPathComponent("rejected.dlpart")
        let wrong = try AuthorizedAudio(uri: trackURI, url: source, quality: "HI_RES", fileExtension: "wav")
        do {
            try await wrong.write(to: other, progress: { _ in })
            XCTFail("CD audio must not be indexed as high resolution")
        } catch { XCTAssertEqual(error as? PlaybackFailure, .unavailable) }
        XCTAssertFalse(manager.fileExists(atPath: other.path))
    }

    func testCancelledAudioTransferNeverCreatesDestination() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = folder.appendingPathComponent("source.wav")
        let destination = folder.appendingPathComponent("part")
        let grant = try AuthorizedAudio(uri: trackURI, url: source, quality: "CD", fileExtension: "wav")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await grant.write(to: destination, progress: { _ in })
        }
        do { try await task.value; XCTFail("Cancelled transfer ran") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }
}
