// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import AstralCore

final class DiscoveryTests: XCTestCase {
    private let id = "0123456789012345678901"
    private typealias Object = CatalogRead.Object

    func testHomeShortcutsAndProviderMetadata() throws {
        let credit: Object = ["uri": "spotify:artist:" + id, "profile": ["name": "Artist"]]
        let release: Object = ["name": "Record", "coverArt": ["sources": [["url": "https://example.invalid/cover"]]]]
        let track: Object = ["uri": "spotify:track:" + id, "name": "Song", "artists": ["items": [credit]],
                             "albumOfTrack": release, "contentRating": ["label": "EXPLICIT"]]
        let grid: Object = ["sectionItems": ["items": [["content": ["data": track]]]]]
        let shelf: Object = ["uri": "shelf", "data": ["title": ["transformedLabel": "For me"]],
                             "sectionItems": ["items": [["content": ["data": credit]]]]]
        let home: Object = ["homeChips": [["id": "podcasts-chip"]],
                            "sectionContainer": ["sections": ["items": [grid, shelf]]]]
        let feed = try CatalogRead.spotifyHome(["data": ["home": home]], filter: .all, categories: [])
        XCTAssertTrue(feed.supportsPodcastFilter)
        XCTAssertEqual(feed.shortcuts.first?.uri, "spotify:collection:tracks")
        XCTAssertNil(feed.shortcuts.first?.collection)
        let song = try XCTUnwrap(feed.shortcuts.last?.song)
        XCTAssertEqual(song.artistURIs, ["spotify:artist:" + id])
        XCTAssertEqual(song.albumTitle, "Record")
        XCTAssertTrue(song.isExplicit)
        XCTAssertEqual(song.artworkURL?.lastPathComponent, "cover")
        XCTAssertEqual(feed.shelves.first?.items.first?.kind, .artist)
        XCTAssertThrowsError(try CatalogRead.spotifyHome([:], filter: .all, categories: []))
    }

    func testCategoryAndArtistUseProviderIDs() throws {
        let card: Object = ["title": ["transformedLabel": "Jazz"], "backgroundColor": ["hex": "#123456"]]
        let tile: Object = ["uri": "spotify:genre:jazz", "content": ["data": ["data": ["cardRepresentation": card]]]]
        let section: Object = ["sectionItems": ["items": [tile, tile]]]
        let root: Object = ["data": ["browseStart": ["sections": ["items": [section]]]]]
        let categories = try CatalogRead.spotifyCategories(root)
        XCTAssertEqual(categories.map(\.id), ["spotify:genre:jazz"])
        XCTAssertEqual(categories.first?.accentHex, 0x123456)
        let track = ["uri": "spotify:track:" + id, "name": "Top"]
        let artist: Object = ["uri": "spotify:artist:" + id, "profile": ["name": "Artist"],
                              "discography": ["topTracks": ["items": [["track": track]]]]]
        let result: Object = ["data": ["artistUnion": artist]]
        XCTAssertEqual(try CatalogRead.artistPage(result, uri: "spotify:artist:" + id).topTracks.first?.title, "Top")
        XCTAssertThrowsError(try CatalogRead.artistPage(result, uri: "spotify:artist:wrong"))
    }

    func testYouTubeHomeRoutesVideoCardsAndArtistPagesByID() throws {
        let endpoint: Object = ["watchEndpoint": ["videoId": "abcdefghijk"]]
        let title: Object = ["runs": [["text": "Clip"]]]
        let card: Object = ["title": title, "navigationEndpoint": endpoint,
                            "subtitle": ["runs": [["text": "Singer"], ["text": "3:17"]]]]
        let carousel: Object = ["contents": [["musicTwoRowItemRenderer": card]]]
        let home: Object = ["contents": ["musicCarouselShelfRenderer": carousel]]
        let feed = try CatalogRead.youtubeHome(home)
        let song = try XCTUnwrap(feed.shortcuts.first?.song)
        XCTAssertEqual(song.uri, "ytmusic:track:abcdefghijk")
        XCTAssertEqual(song.source, .youtubeMusic)
        XCTAssertEqual(song.milliseconds, 197_000)
        XCTAssertFalse(feed.supportsPodcastFilter)
        let header: Object = ["title": ["simpleText": "Singer"]]
        let page = try CatalogRead.youtubeArtistPage(["musicImmersiveHeaderRenderer": header], uri: "ytmusic:artist:UC123")
        XCTAssertEqual(page.artist.name, "Singer")
        XCTAssertEqual(page.artist.uri, "ytmusic:artist:UC123")
        XCTAssertThrowsError(try CatalogRead.youtubeKey("ytmusic:artist:../other", kind: "artist"))
    }

    func testYouTubePagePreservesOccurrencesAndRejectsLoops() throws {
        func row(_ key: String) -> Object {
            let column: Object = ["musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": [["text": "Song"]]]]]
            let item: Object = ["playlistItemData": ["videoId": "abcdefghijk", "playlistSetVideoId": key],
                                "flexColumns": [column]]
            return ["musicResponsiveListItemRenderer": item]
        }
        let shelf: Object = ["contents": [row("one"), row("two")],
                             "continuations": [["nextContinuationData": ["continuation": "more"]]]]
        let root: Object = ["musicPlaylistShelfRenderer": shelf, "musicShelfRenderer": ["contents": [row("related")]]]
        let owner = UUID()
        let page = try CatalogRead.youtubePage(root, uri: "list", cursor: nil, owner: owner)
        XCTAssertEqual(page.items.compactMap(\.playlistItemID), ["one", "two"])
        XCTAssertEqual(page.next?.token, "more")
        XCTAssertThrowsError(try CatalogRead.youtubePage(root, uri: "list", cursor: page.next, owner: owner))
        XCTAssertThrowsError(try CatalogRead.youtubePage([:], uri: "list", cursor: nil, owner: owner))
    }

    func testMixedRecordingsRequireMatchingDurationArtistsAndVersion() {
        func song(_ uri: String, _ title: String, _ artists: [String], _ ms: Int64) -> CatalogSong {
            CatalogSong(uri: uri, title: title, artists: artists, milliseconds: ms, playable: true)
        }
        let a = song("spotify:track:" + id, "Café (feat. B)", ["A", "B"], 150_000)
        let b = song("video", "Cafe [Official Music Video]", ["A - Topic"], 152_000)
        let c = song("live", "Café (Live)", ["A"], 150_000)
        let d = song("different", "Cafe", ["A", "C"], 150_000)
        let e = song("long", "Cafe", ["AVEVO"], 152_001)
        let f = song("unknown", "Cafe", ["A"], 0)
        XCTAssertEqual(RecordingKey.merge(primary: [a], extra: [b, c, c, d, e, f]), [a, c, d, e, f])
    }

    @MainActor
    func testCursorCannotCrossAnAccountBoundary() async throws {
        let service = AstralCoreService(provider: .spotify)
        let collection = CatalogCollection(kind: .playlist, uri: "spotify:playlist:" + id, title: "List")
        let cursor = CollectionCursor(uri: collection.uri, offset: 10, token: nil, visited: [],
                                      owner: service.session.page.instanceID)
        service.session.page.accountChanged()
        do {
            _ = try await service.collectionPage(collection, cursor: cursor)
            XCTFail("A cursor belongs only to its original account")
        } catch { XCTAssertEqual(CoreProviderFailure.from(error), .invalidRequest) }
        XCTAssertEqual(service.signInState, .idle)
    }

    @MainActor
    func testSourceRoutingUsesIsolatedViewAndDoesNotStartWebKit() async throws {
        let service = AstralCoreService(provider: .spotify)
        let track = CatalogSong(uri: "ytmusic:track:abcdefghijk", title: "Video", artists: [], milliseconds: 0, playable: true)
        try service.enqueue(track)
        let entry = try XCTUnwrap(service.queue.entries.first)
        let secondary = service.sourceSession(for: entry)
        XCTAssertEqual(secondary.page.site, .youtubeMusic)
        XCTAssertFalse(secondary.page === service.session.page)
        XCTAssertTrue(service.guest?.anonymous == true)
        XCTAssertFalse(service.guest?.isSignedIn == true)
        XCTAssertEqual(service.signInState, .idle)
        service.endProviderSession()
        XCTAssertThrowsError(try service.enqueue(track))
    }
}
