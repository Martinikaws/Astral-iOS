// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import AstralCore

final class LibraryEditTests: XCTestCase {
    private let list = "spotify:playlist:0123456789012345678901"
    private let track = "spotify:track:0123456789012345678902"

    func testReorderUsesFinalIndexAndRemovalRejectsAmbiguousTrackIDs() throws {
        let songs = ["a", "b", "c", "d"].map {
            CatalogSong(uri: track, title: "Repeated", artists: [], milliseconds: 0, playable: true, playlistItemID: $0)
        }
        let down = try PlaylistEdit.move(in: songs, from: 0, to: 2).arguments(uri: list)
        XCTAssertEqual(down.path("variables.uids") as? [String], ["a"])
        XCTAssertEqual(down.path("variables.newPosition.fromUid") as? String, "d")
        let up = try PlaylistEdit.move(in: songs, from: 3, to: 1).arguments(uri: list)
        XCTAssertEqual(up.path("variables.newPosition.fromUid") as? String, "b")
        let last = try PlaylistEdit.move(in: songs, from: 1, to: 3).arguments(uri: list)
        XCTAssertTrue(last.path("variables.newPosition.fromUid") is NSNull)
        XCTAssertThrowsError(try PlaylistEdit.removal(in: songs, uris: [track]))
        XCTAssertThrowsError(try PlaylistEdit.move("a", before: "a").arguments(uri: list))
        let exact = try PlaylistEdit.remove(["b"]).arguments(uri: list)
        XCTAssertEqual(exact.path("variables.uids") as? [String], ["b"])
    }

    func testBulkAddPreservesOccurrencesAndRejectsCrossProviderWrites() throws {
        let args = try PlaylistEdit.add([track, track]).arguments(uri: list)
        XCTAssertEqual(args.path("variables.playlistItemUris") as? [String], [track, track])
        XCTAssertThrowsError(try PlaylistEdit.add([track, "ytmusic:track:abcdefghijk"]).arguments(uri: list))
        XCTAssertThrowsError(try PlaylistEdit.add([]).arguments(uri: list))
        XCTAssertThrowsError(try PlaylistEdit.remove(["a", "a"]).arguments(uri: list))
        XCTAssertThrowsError(try PlaylistEdit.remove(["b"]).arguments(uri: track))
    }

    func testMalformedAndRejectedMutationsAreNotSuccess() {
        XCTAssertThrowsError(try PlaylistEdit.confirmed(["data": ["edit": NSNull()]]))
        XCTAssertThrowsError(try PlaylistEdit.confirmed(["data": ["edit": ["success": false]]]))
        XCTAssertThrowsError(try PlaylistEdit.confirmed(["errors": [["status": "UNAUTHENTICATED"]]])) {
            XCTAssertEqual(CoreProviderFailure.from($0), .signInRequired)
        }
        XCTAssertNoThrow(try PlaylistEdit.confirmed(["data": ["edit": ["success": true]]]))
    }

    func testYouTubeRequiresEditMenuAndMatchingAddedVideo() {
        let item: CatalogRead.Object = ["title": ["simpleText": "List"],
            "navigationEndpoint": ["browseEndpoint": ["browseId": "VLabc"]]]
        var owned = item
        owned["menu"] = ["menuNavigationItemRenderer": ["icon": ["iconType": "EDIT"]]]
        let root: CatalogRead.Object = ["musicTwoRowItemRenderer": item]
        XCTAssertTrue(CatalogRead.youtubeLibraryLists(root, editableOnly: true).isEmpty)
        XCTAssertEqual(CatalogRead.youtubeLibraryLists(["musicTwoRowItemRenderer": owned], editableOnly: true)
            .first?.uri, "ytmusic:playlist:abc")
        let result: CatalogRead.Object = ["status": "STATUS_SUCCEEDED",
            "playlistEditResults": [["playlistEditVideoAddedResultData": ["videoId": "abcdefghijk"]]]]
        XCTAssertTrue(CatalogRead.youtubeAdded(result, video: "abcdefghijk"))
        XCTAssertFalse(CatalogRead.youtubeAdded(result, video: "different"))
        XCTAssertFalse(CatalogRead.youtubeAdded([:], video: "abcdefghijk"))
    }

    @MainActor
    func testInvalidWritesFailBeforeOpeningProvider() async {
        let service = AstralCoreService(provider: .spotify)
        do {
            try await service.addTracks([track, "local:file"], toPlaylist: list)
            XCTFail("Should reject the whole request")
        } catch { XCTAssertEqual(CoreProviderFailure.from(error), .invalidRequest) }
        XCTAssertEqual(service.session.page.phase, .idle)
    }
}
