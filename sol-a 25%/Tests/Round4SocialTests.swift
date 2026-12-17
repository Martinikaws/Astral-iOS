// SPDX-License-Identifier: GPL-3.0-only
// Round 4 readers and Connect route state, from fixtures shaped like the v1.1.13 reference answers.
import Foundation
import XCTest
@testable import AstralCore

final class Round4SocialTests: XCTestCase {
    private func fixture(_ key: String) throws -> Any {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Round4Social", withExtension: "json",
                                                   subdirectory: "Fixtures"))
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? CatalogRead.Object)
        return try XCTUnwrap(root[key])
    }

    func testJamSessionReadsSnakeCaseAndFindsHostByOwnerID() throws {
        let session = try XCTUnwrap(SocialRead.jamSession(try fixture("sessionSnake"), me: "me.user"))
        XCTAssertEqual(session.id, "4f1c2a")
        XCTAssertEqual(session.joinToken, "JoinToken_9")
        XCTAssertFalse(session.isOwner)
        XCTAssertTrue(session.queueOnly)
        XCTAssertEqual(session.members.map(\.id), ["hostuser", "me.user", "dead03"])
        XCTAssertEqual(session.host?.name, "Host Person")
        XCTAssertEqual(session.members.map(\.isCurrentUser), [false, true, false])
        XCTAssertEqual(session.members[0].imageURL?.absoluteString, "https://i.scdn.co/image/host")
        XCTAssertNil(session.members[2].imageURL, "Only https avatars are shown")
        XCTAssertEqual(session.members[2].name, "dead03")
    }

    func testJamSessionReadsCamelCaseAndDropsUnsafeTokens() throws {
        let session = try XCTUnwrap(SocialRead.jamSession(try fixture("sessionCamel"), me: "me.user", ownerByDefault: true))
        XCTAssertEqual(session.id, "77aa")
        XCTAssertNil(session.joinToken)
        XCTAssertTrue(session.isOwner)
        XCTAssertFalse(session.queueOnly)
        XCTAssertEqual(session.members.map(\.isHost), [true, false])
        XCTAssertEqual(session.members.map(\.isCurrentUser), [true, false])
        XCTAssertNil(SocialRead.jamSession(["session_id": "../x"], me: nil))
        XCTAssertNil(SocialRead.jamSession(NSNull(), me: nil))
    }

    func testJamAvailabilityTrustsOnlyKnownAnswers() {
        XCTAssertEqual(SocialRead.jamAvailability(status: "ENABLED", premium: nil, supported: true), .available)
        XCTAssertEqual(SocialRead.jamAvailability(status: "RESTRICTED", premium: false, supported: true), .restrictedFreeAccount)
        XCTAssertEqual(SocialRead.jamAvailability(status: "RESTRICTED", premium: true, supported: true), .available)
        XCTAssertEqual(SocialRead.jamAvailability(status: "DISABLED", premium: nil, supported: true),
                       .unavailable(SocialRead.jamUnconfirmed))
        XCTAssertEqual(SocialRead.jamAvailability(status: nil, premium: true, supported: true),
                       .unavailable(SocialRead.jamUnconfirmed))
        if case .unavailable = SocialRead.jamAvailability(status: "ENABLED", premium: true, supported: false) {} else {
            XCTFail("A page without SocialConnectAPI never offers Jam")
        }
        XCTAssertEqual(SocialRead.premium(product: "FREE"), false)
        XCTAssertEqual(SocialRead.premium(product: "premium"), true)
        XCTAssertNil(SocialRead.premium(product: " "))
    }

    func testInviteURLKeepsSpotifyLinksOnly() {
        XCTAssertEqual(SocialRead.inviteURL(link: "https://spotify.link/abc", token: "tok")?.absoluteString,
                       "https://spotify.link/abc")
        XCTAssertEqual(SocialRead.inviteURL(link: "https://evil.example/abc", token: "tok")?.absoluteString,
                       "https://open.spotify.com/socialsession/tok")
        XCTAssertNil(SocialRead.inviteURL(link: nil, token: "a b"))
    }

    func testDevicesMapTypesAndVolumes() throws {
        let devices = try XCTUnwrap(SocialRead.devices(try fixture("devices")))
        XCTAssertEqual(devices.map(\.id), ["local01", "speaker01", "tv01", "big01"])
        XCTAssertEqual(devices.map { SocialRead.deviceKind($0.type) }, ["computer", "castAudio", "tv", "speaker"])
        XCTAssertEqual(devices.map { SocialRead.volumePercent($0.volume) }, [50, 26, nil, 50])
        XCTAssertEqual(devices.map(\.isLocal), [true, false, false, false])
        XCTAssertEqual(SocialRead.deviceKind("Automobile"), "car")
        XCTAssertEqual(SocialRead.deviceKind("Smartwatch"), "unknown")
        XCTAssertNil(SocialRead.devices(NSNull()))
    }

    func testBuddyListDropsRowsWithoutTrackAndSortsLatestFirst() throws {
        let rows = try XCTUnwrap(SocialRead.buddyList(try fixture("buddylist")))
        XCTAssertEqual(rows.map(\.userID), ["bob", "alice"])
        XCTAssertEqual(rows[0].userName, "bob")
        XCTAssertNil(rows[0].userImageURL)
        XCTAssertEqual(rows[0].artistName, "Artist B")
        XCTAssertEqual(rows[1].contextName, "Mix")
        XCTAssertEqual(rows[1].albumName, "Album A")
        XCTAssertEqual(rows[1].timestampMs, 1_700_000_000_000)
        XCTAssertNil(SocialRead.buddyList(["unexpected": true]))
    }

    func testProfileKeepsPlaylistsAndCounts() throws {
        let profile = try XCTUnwrap(SocialRead.profile(try fixture("profile"), id: "alice"))
        XCTAssertEqual(profile.name, "Alice")
        XCTAssertEqual(profile.followers, 1)
        XCTAssertEqual(profile.following, 12)
        XCTAssertEqual(profile.playlists.map(\.name), ["Road Trip"])
        XCTAssertNil(profile.plan)
    }

    func testIDValidation() {
        XCTAssertTrue(SocialRead.validID("Abc_123-x"))
        XCTAssertFalse(SocialRead.validID("a/b"))
        XCTAssertFalse(SocialRead.validID(""))
        XCTAssertTrue(SocialRead.validUserID("john.doe"))
        XCTAssertFalse(SocialRead.validUserID("../me?x"))
        XCTAssertFalse(SocialRead.validUserID(String(repeating: "a", count: 129)))
    }

    func testConnectRouteRejectsSnapshotsOlderThanTransferOrNewerRead() {
        let local = CoreConnectDevice(id: "local01", name: "Here", type: "Computer", isActive: true, isLocal: true, volume: nil)
        let speaker = CoreConnectDevice(id: "speaker01", name: "Kitchen", type: "Speaker", isActive: false, isLocal: false, volume: 0.2)
        var route = ConnectRoute()
        let first = route.begin()
        XCTAssertTrue(route.accept([local, speaker], from: first))

        // A read started before the transfer answers after it: the transfer's state stays.
        let late = route.begin()
        route.markActive("speaker01")
        XCTAssertFalse(route.accept([local, speaker], from: late))
        XCTAssertEqual(route.devices.first { $0.isActive }?.id, "speaker01")

        // Two reads: the older answer arriving last is dropped.
        let older = route.begin()
        let newer = route.begin()
        XCTAssertTrue(route.accept([speaker], from: newer))
        XCTAssertFalse(route.accept([local, speaker], from: older))
        XCTAssertEqual(route.devices.map(\.id), ["speaker01"])

        // An account change forgets the devices and any read in flight.
        let inFlight = route.begin()
        route.forget()
        XCTAssertFalse(route.accept([local], from: inFlight))
        XCTAssertTrue(route.devices.isEmpty)
    }
}
