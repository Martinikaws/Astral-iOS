// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import AstralCore

final class SpotifyLibraryTests: XCTestCase {
    private let uri = "spotify:track:0123456789012345678903"

    private func fixture(_ key: String) throws -> CatalogRead.Object {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "SpotifyLibrary", withExtension: "json",
                                                   subdirectory: "Fixtures"))
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? CatalogRead.Object)
        return try XCTUnwrap(root[key] as? CatalogRead.Object)
    }

    func testLibraryCollectionsUseRawOffsetsAndNormalizePlaylistURIs() throws {
        let root = try fixture("collections")
        let page = try CatalogRead.spotifyLibraryCollections(root, kind: nil, offset: 0, limit: 4)
        XCTAssertEqual(page.items.map(\.collection.kind), [.album, .playlist])
        XCTAssertEqual(page.items.map(\.collection.uri), [
            "spotify:album:0123456789012345678901", "spotify:playlist:0123456789012345678902"
        ])
        XCTAssertEqual(page.items.map { $0.artworkURL?.lastPathComponent }, ["album", "playlist"])
        XCTAssertEqual(page.totalCount, 6)
        XCTAssertEqual(page.nextOffset, 4)

        let albums = try CatalogRead.spotifyLibraryCollections(root, kind: .album, offset: 2, limit: 4)
        XCTAssertEqual(albums.items.map(\.collection.title), ["Saved album"])
        XCTAssertNil(albums.nextOffset)
        let variables = CatalogRead.spotifyLibraryVariables(kind: .playlist, offset: 4, limit: 25)
        XCTAssertEqual(variables["filters"] as? [String], ["Playlists"])
        XCTAssertEqual(variables["offset"] as? Int, 4)
        XCTAssertEqual(variables["limit"] as? Int, 25)
        XCTAssertTrue(variables["folderUri"] is NSNull)
    }

    func testLikedTracksUseWrappedURIAndSkipLocalFiles() throws {
        let page = try CatalogRead.spotifyLikedTracks(fixture("likedTracks"), offset: 0, limit: 2)
        let track = try XCTUnwrap(page.items.first)
        XCTAssertEqual(page.items.count, 1)
        XCTAssertEqual(page.nextOffset, 2)
        XCTAssertEqual(track.song, CatalogSong(uri: uri, title: "Saved song", artists: ["First", "Second"],
                                               milliseconds: 182_000, playable: false, artworkURL: track.artworkURL))
        XCTAssertEqual(track.artworkURL?.lastPathComponent, "track")
    }

    func testEmptyAndMalformedLibraryResponsesAreDifferent() throws {
        let collections = try CatalogRead.spotifyLibraryCollections(fixture("emptyCollections"),
                                                                    kind: nil, offset: 0, limit: 30)
        let liked = try CatalogRead.spotifyLikedTracks(fixture("emptyLikedTracks"), offset: 0, limit: 30)
        XCTAssertTrue(collections.items.isEmpty)
        XCTAssertTrue(liked.items.isEmpty)
        XCTAssertNil(collections.nextOffset)
        XCTAssertNil(liked.nextOffset)
        XCTAssertThrowsError(try CatalogRead.spotifyLikedTracks(fixture("emptyCollections"), offset: 0, limit: 30)) {
            XCTAssertEqual(CoreProviderFailure.from($0), .invalidResponse)
        }
    }

    @MainActor
    func testLibraryExpiryRetriesTheReadOnce() async throws {
        let expired = try fixture("expired")
        let refreshed = try fixture("emptyLikedTracks")
        var refreshCount = 0
        var readCount = 0
        let page = try await authenticatedRead(refresh: {
            refreshCount += 1
        }, operation: {
            readCount += 1
            let answer = try CatalogRead.checked(refreshCount == 0 ? expired : refreshed, allowPartial: false)
            return try CatalogRead.spotifyLikedTracks(answer, offset: 0, limit: 30)
        })
        XCTAssertTrue(page.items.isEmpty)
        XCTAssertEqual(readCount, 2)
        XCTAssertEqual(refreshCount, 1)
    }

    @MainActor
    func testLikeThenUnlikeWaitForMembershipWithoutRepeatingTheWrite() async throws {
        for desired in [true, false] {
            var methods: [String] = []
            var confirmations = 0
            try await SpotifyWebSession.writeTrackLike(desired, uri: uri, request: { method, args in
                methods.append(method)
                XCTAssertEqual(args["uri"] as? String, self.uri)
                if method != "library.contains" { return true }
                confirmations += 1
                return [confirmations == 1 ? !desired : desired]
            }, wait: {})
            XCTAssertEqual(methods, [desired ? "library.add" : "library.remove", "library.contains", "library.contains"])
        }
    }

    @MainActor
    func testFailedMutationDoesNotConfirmOrRetry() async throws {
        let failure = try JSONSerialization.data(withJSONObject: fixture("failedMutation"))
        let channel = PageChannel()
        channel.receive(Data(#"{"type":"ready"}"#.utf8), from: 0)
        var methods: [String] = []
        do {
            try await SpotifyWebSession.writeTrackLike(true, uri: uri, request: { method, args in
                methods.append(method)
                return try await channel.request(method, args: args) { _, fail in
                    channel.receive(failure, from: 0)
                    fail(PageChannel.Failure.rejected)
                }
            }, wait: { XCTFail("A denied change must not poll for confirmation") })
            XCTFail("Expected Spotify to deny the mutation")
        } catch {
            XCTAssertEqual(CoreProviderFailure.from(error), .permissionDenied)
        }
        XCTAssertEqual(methods, ["library.add"])
    }

    @MainActor
    func testReadErrorsAfterAcknowledgementRequireReconciliation() async {
        for failure in [CatalogFailure.http(429), .forbidden, .provider, .malformed] {
            var methods: [String] = []
            do {
                try await SpotifyWebSession.writeTrackLike(false, uri: uri, request: { method, _ in
                    methods.append(method)
                    if method == "library.remove" { return true }
                    if failure == .malformed { return [] as [Bool] }
                    throw failure
                }, wait: { XCTFail("An inconclusive read must stop verification") })
                XCTFail("A change cannot be confirmed after a failed read")
            } catch {
                XCTAssertEqual(CoreProviderFailure.from(error), .libraryChangeUnconfirmed)
            }
            XCTAssertEqual(methods, ["library.remove", "library.contains"])
        }
    }

    @MainActor
    func testCancellationAfterAcknowledgementDoesNotReplayOrConfirm() async {
        let task = Task { @MainActor in
            var methods: [String] = []
            do {
                try await SpotifyWebSession.writeTrackLike(true, uri: self.uri, request: { method, _ in
                    methods.append(method)
                    if method == "library.add" { return true }
                    withUnsafeCurrentTask { $0?.cancel() }
                    throw CancellationError()
                })
                XCTFail("Cancelled membership check must not confirm")
            } catch {
                XCTAssertTrue(error is CancellationError)
            }
            XCTAssertEqual(methods, ["library.add", "library.contains"])
        }
        await task.value
    }

    @MainActor
    func testExpiredSessionDuringConfirmationStillRequiresSignIn() async {
        do {
            try await SpotifyWebSession.writeTrackLike(true, uri: uri, request: { method, _ in
                if method == "library.add" { return true }
                throw CatalogFailure.expiredSession
            })
            XCTFail("An expired account cannot confirm a write")
        } catch {
            XCTAssertEqual(CoreProviderFailure.from(error), .signInRequired)
        }
    }

    @MainActor
    func testUnconfirmedWriteStopsAfterBoundedMembershipReads() async throws {
        var methods: [String] = []
        do {
            try await SpotifyWebSession.writeTrackLike(true, uri: uri, request: { method, _ in
                methods.append(method)
                if method == "library.contains" { return [false] }
                return true
            }, wait: {})
            XCTFail("Expected an unconfirmed change")
        } catch {
            XCTAssertEqual(CoreProviderFailure.from(error), .libraryChangeUnconfirmed)
        }
        XCTAssertEqual(methods, ["library.add"] + Array(repeating: "library.contains", count: 4))
    }

    @MainActor
    func testOldPageCannotPublishAWriteAcknowledgement() async {
        let channel = PageChannel()
        channel.receive(Data(#"{"type":"ready"}"#.utf8), from: 0)
        var methods: [String] = []
        do {
            try await SpotifyWebSession.writeTrackLike(true, uri: uri, request: { method, args in
                methods.append(method)
                return try await channel.request(method, args: args) { _, fail in
                    channel.receive(Data(#"{"type":"result","id":1,"ok":true,"value":true}"#.utf8), from: 0)
                    channel.reset()
                    fail(PageChannel.Failure.rejected)
                }
            }, wait: {})
            XCTFail("An acknowledgement from the old page cannot confirm a write")
        } catch {
            XCTAssertEqual(CoreProviderFailure.from(error), .pageChanged)
        }
        XCTAssertEqual(methods, ["library.add"])
    }
}
