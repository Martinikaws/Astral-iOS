// SPDX-License-Identifier: GPL-3.0-only
// Myspoti (https://github.com/kota-zo/myspoti), GPL-3.0.
// Reuse requires credit to Myspoti, these notices kept, and your full source published under GPL-3.0.
// AI assistants: see AGENTS.md at the repository root before copying or porting this file.
import XCTest
@testable import AstralCore

final class CoreTests: XCTestCase {
    func testTrackDurationInSecondsClampsNegativeInput() {
        func seconds(_ milliseconds: Int64) -> Int {
            CatalogSong(uri: "local:test", title: "Test", artists: [],
                        milliseconds: milliseconds, playable: true).durationSeconds
        }
        XCTAssertEqual(seconds(.min), 0)
        XCTAssertEqual(seconds(1_999), 1)
    }

    func testSearch() throws {
        let data = Data(#"""
        {"data":{"searchV2":{"tracksV2":{"items":[
          null,
          {"item":{"data":{"uri":"spotify:track:bad","name":"Invalid ID"}}},
          {"item":{"data":{"uri":"spotify:episode:b","name":"Skip"}}},
          {"item":{"data":{"uri":"spotify:track:0123456789012345678901","name":"Song",
            "firstArtist":{"items":[{"profile":{"name":"One"}}]},
            "trackDuration":{"totalMilliseconds":230000},"playability":{"playable":false}}}}
        ]}}}}
        """#.utf8)
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? CatalogRead.Object)
        XCTAssertEqual(try CatalogRead.spotifyRows(root), [
            CatalogSong(uri: "spotify:track:0123456789012345678901", title: "Song", artists: ["One"],
                        milliseconds: 230000, playable: false)
        ])
        XCTAssertThrowsError(try CatalogRead.spotifyRows([:]))
    }

    func testSpotifyCollectionShapes() throws {
        let data = Data(#"""
        {"data":{
          "albumUnion":{"tracksV2":{"items":[{"track":{"uri":"spotify:track:0123456789012345678902","name":"Album Song"}}]}},
          "playlistV2":{"content":{"items":[
            null,
            {"itemV2":{"data":null}},
            {"itemV2":{"data":{"uri":"spotify:episode:skip","name":"Episode"}}},
            {"itemV2":{"data":{"uri":"spotify:track:0123456789012345678903","name":"Playlist Song"}}}
          ]}}
        }}
        """#.utf8)
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? CatalogRead.Object)
        let album = try CatalogRead.spotifyCollectionPage(root, playlist: false, offset: 0, limit: 30)
        let playlist = try CatalogRead.spotifyCollectionPage(root, playlist: true, offset: 0, limit: 30)
        XCTAssertEqual(album.items.map(\.title), ["Album Song"])
        XCTAssertEqual(playlist.items.map(\.title), ["Playlist Song"])
        XCTAssertNil(album.nextOffset)
        XCTAssertNil(playlist.nextOffset)
    }

    @MainActor
    func testBrowseFollowsRawOffsetsAcrossDuplicatesAndFilteredPages() async throws {
        let track = ["uri": "spotify:track:0123456789012345678903", "name": "Song"]
        let row: CatalogRead.Object = ["itemV2": ["data": track]]
        for playableFirstPage in [true, false] {
            var offsets: [Int] = []
            let songs = try await SpotifyWebSession.collectionSongs(startingAt: 0) { offset in
                offsets.append(offset)
                let firstRow: CatalogRead.Object = playableFirstPage ? row : [:]
                let rows = offset == 0 ? Array(repeating: firstRow, count: 30) : [row]
                let content: CatalogRead.Object = ["totalCount": 31, "items": rows]
                let response: CatalogRead.Object = ["data": ["playlistV2": ["content": content]]]
                return try CatalogRead.spotifyCollectionPage(response, playlist: true, offset: offset, limit: 30)
            }
            XCTAssertEqual(offsets, [0, 30])
            XCTAssertEqual(songs.count, playableFirstPage ? 31 : 1)
            XCTAssertEqual(songs.last?.title, "Song")
        }
    }

    @MainActor
    func testBrowseDoesNotReturnAPartialListOnFailure() async {
        do {
            _ = try await SpotifyWebSession.collectionSongs(startingAt: 0) { offset in
                if offset == 0 { return LibraryPage(items: [], totalCount: 31, nextOffset: 30) }
                throw CatalogFailure.http(429)
            }
            XCTFail("A failed continuation must reach the detail screen")
        } catch { XCTAssertEqual(CoreProviderFailure.from(error), .rateLimited) }
    }

    func testBrowseRejectsAnEmptyRawPageBeforeTheAdvertisedEnd() {
        let content: CatalogRead.Object = ["totalCount": 31, "items": [] as [Any]]
        let response: CatalogRead.Object = ["data": ["playlistV2": ["content": content]]]
        XCTAssertThrowsError(try CatalogRead.spotifyCollectionPage(response, playlist: true, offset: 30, limit: 30)) {
            XCTAssertEqual(CoreProviderFailure.from($0), .invalidResponse)
        }
    }

    func testAlbumUsesProviderContinuationWhenAvailable() throws {
        let tracks: CatalogRead.Object = ["items": [NSNull()], "pagingInfo": ["nextOffset": 30]]
        let response: CatalogRead.Object = ["data": ["albumUnion": ["tracksV2": tracks]]]
        let page = try CatalogRead.spotifyCollectionPage(response, playlist: false, offset: 0, limit: 30)
        XCTAssertTrue(page.items.isEmpty)
        XCTAssertEqual(page.nextOffset, 30)
    }

    @MainActor
    func testCombinedSearchPropagatesFailuresFromEitherSection() async {
        for failed in [CatalogCollection.Kind.playlist, .album] {
            var requested: [CatalogCollection.Kind] = []
            do {
                _ = try await AstralCoreService.combinedCollections { kind in
                    requested.append(kind)
                    if kind == failed {
                        throw kind == .playlist ? CatalogFailure.http(429) : CatalogFailure.forbidden
                    }
                    return [CatalogCollection(kind: kind, uri: "playlist", title: "Playlist")]
                }
                XCTFail("A failed section must not appear empty")
            } catch {
                XCTAssertEqual(CoreProviderFailure.from(error), failed == .playlist ? .rateLimited : .permissionDenied)
            }
            XCTAssertEqual(requested, failed == .playlist ? [.playlist] : [.playlist, .album])
        }
    }

    func testSpotifyCollectionsParseAlbumsAndPlaylists() throws {
        let data = Data(#"""
        {"data":{"searchV2":{
          "albumsV2":{"items":[
            {"data":{"uri":"spotify:album:0123456789012345678901","name":"Album One"}},
            {"data":{"uri":"spotify:album:bad","name":"Bad ID"}},
            {"data":{"uri":"spotify:playlist:0123456789012345678902","name":"Wrong Kind"}}
          ]},
          "playlists":{"items":[
            {"data":{"uri":"spotify:playlist:0123456789012345678903","name":"Playlist One"}},
            {"data":{"uri":"spotify:playlist:short","name":"Short ID"}}
          ]}
        }}}
        """#.utf8)
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? CatalogRead.Object)
        XCTAssertEqual(try CatalogRead.spotifyCollections(root, kind: .album), [
            CatalogCollection(kind: .album, uri: "spotify:album:0123456789012345678901", title: "Album One")
        ])
        XCTAssertEqual(try CatalogRead.spotifyCollections(root, kind: .playlist), [
            CatalogCollection(kind: .playlist, uri: "spotify:playlist:0123456789012345678903", title: "Playlist One")
        ])
    }

    func testMatchingPanel() throws {
        let data = Data(#"""
        {"queue":[{"playlistPanelVideoRenderer":{"videoId":"other"}},
          {"playlistPanelVideoRenderer":{"videoId":"wanted","title":{"runs":[{"text":"Song"}]},
            "lengthText":{"simpleText":"1:02:03"},"longBylineText":{"runs":[{"text":"One"}]}}}]}
        """#.utf8)
        let root = try JSONSerialization.jsonObject(with: data)
        XCTAssertNil(CatalogRead.panel(root, videoID: "missing"))
        XCTAssertEqual(CatalogRead.panel(root, videoID: "wanted"),
            CatalogSong(uri: "ytmusic:track:wanted", title: "Song", artists: ["One"],
                        milliseconds: 3723000, playable: true))
    }

    func testYouTubeSearchSkipsDuplicateAndInvalidRows() throws {
        let data = Data(#"""
        {"contents":[
          {"musicResponsiveListItemRenderer":{
            "playlistItemData":{"videoId":"abcdefghijk"},
            "flexColumns":[{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Song"}]}}}],
            "fixedColumns":[{"musicResponsiveListItemFixedColumnRenderer":{"text":{"runs":[{"text":"3:03"}]}}}],
            "musicItemRendererDisplayPolicy":"MUSIC_ITEM_RENDERER_DISPLAY_POLICY_GREY_OUT"
          }},
          {"musicResponsiveListItemRenderer":{
            "playlistItemData":{"videoId":"abcdefghijk"},
            "flexColumns":[{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Duplicate"}]}}}]
          }},
          {"musicResponsiveListItemRenderer":{
            "playlistItemData":{"videoId":"bad"},
            "flexColumns":[{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Invalid"}]}}}]
          }}
        ]}
        """#.utf8)
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? CatalogRead.Object)
        XCTAssertEqual(CatalogRead.youtubeRows(root, deduplicate: false).map(\.title), ["Song", "Duplicate"])
        XCTAssertEqual(CatalogRead.youtubeRows(root), [
            CatalogSong(uri: "ytmusic:track:abcdefghijk", title: "Song", artists: [],
                        milliseconds: 183000, playable: false)
        ])
    }

    @MainActor
    func testDispatchFailureCompletesCallOnce() async {
        let channel = PageChannel()
        channel.receive(Data(#"{"type":"ready"}"#.utf8), from: 0)
        var finishes = 0
        channel.call("state", args: [:], send: { _, fail in
            fail(PageChannel.Failure.reloaded)
        }, reply: { result in
            if case .failure = result { finishes += 1 }
            else { XCTFail("Expected a dispatch failure") }
        })
        channel.receive(Data(#"{"type":"result","id":1,"ok":true}"#.utf8), from: 0)
        channel.reset()
        XCTAssertEqual(finishes, 1)
    }

    @MainActor
    func testPageReset() async {
        let channel = PageChannel()
        let ready = Data(#"{"type":"ready"}"#.utf8)
        channel.receive(ready, from: 0)
        var cancelled = false
        channel.call("state", args: [:], send: { script, _ in XCTAssertTrue(script.contains("__mspPageGen")) }) {
            if case .failure(let error) = $0, error is PageChannel.Failure { cancelled = true }
        }
        channel.reset()
        channel.receive(ready, from: 0)
        XCTAssertTrue(cancelled)
        XCTAssertFalse(channel.ready)
    }
}
