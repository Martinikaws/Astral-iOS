// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import XCTest
@testable import AstralUILogic

final class Round4UILogicTests: XCTestCase {
    private let validID = "4cOdK2wGLETKBW3PvgPWqT"

    func testInboundLinkParserAcceptsSpotifyURIsAndWebURLs() {
        XCTAssertEqual(
            InboundLinkParser.parse(text: "spotify:track:\(validID)"),
            .track(uri: "spotify:track:\(validID)")
        )
        XCTAssertEqual(
            InboundLinkParser.parse(text: "https://open.spotify.com/intl-de/album/\(validID)?si=abc123"),
            .album(uri: "spotify:album:\(validID)")
        )
        XCTAssertEqual(
            InboundLinkParser.parse(text: "https://open.spotify.com/show/\(validID)"),
            .show(uri: "spotify:show:\(validID)")
        )
        XCTAssertEqual(
            InboundLinkParser.parse(text: "https://open.spotify.com/episode/\(validID)"),
            .episode(uri: "spotify:episode:\(validID)")
        )
        XCTAssertEqual(
            InboundLinkParser.parse(text: "https://open.spotify.com/user/astral_listener.1"),
            .profile(userID: "astral_listener.1")
        )
    }

    func testInboundLinkParserAcceptsJamInvitesAndRejectsUnsafeURLs() {
        let jamURL = URL(string: "https://open.spotify.com/socialsession/abcDEF123_456-xyz")!
        XCTAssertEqual(
            InboundLinkParser.parse(jamURL),
            .jamInvite(token: "abcDEF123_456-xyz", rawURL: jamURL)
        )
        XCTAssertEqual(
            InboundLinkParser.extractJamInviteToken(from: "spotify:socialsession:tok_987654321"),
            "tok_987654321"
        )
        XCTAssertEqual(
            InboundLinkParser.extractJamInviteToken(from: "astral://jam/tok_987654321"),
            "tok_987654321"
        )

        // Reject HTTP, userinfo, short/malformed base62 IDs, and unknown hosts.
        XCTAssertNil(InboundLinkParser.parse(text: "http://open.spotify.com/track/\(validID)"))
        XCTAssertNil(InboundLinkParser.parse(text: "https://user:pass@open.spotify.com/track/\(validID)"))
        XCTAssertNil(InboundLinkParser.parse(text: "https://evil.example/track/\(validID)"))
        XCTAssertNil(InboundLinkParser.parse(text: "spotify:track:short"))
        XCTAssertNil(InboundLinkParser.extractJamInviteToken(from: "bad token with spaces"))
    }

    func testCanonicalShareURL() {
        XCTAssertEqual(
            InboundLinkParser.canonicalShareURL(forSpotifyURI: "spotify:track:\(validID)")?.absoluteString,
            "https://open.spotify.com/track/\(validID)"
        )
        XCTAssertEqual(
            InboundLinkParser.canonicalShareURL(forSpotifyURI: "spotify:playlist:\(validID)")?.absoluteString,
            "https://open.spotify.com/playlist/\(validID)"
        )
        XCTAssertNil(InboundLinkParser.canonicalShareURL(forSpotifyURI: "ytmusic:track:abc"))
    }

    func testJamSortingAndPermissions() {
        let members = [
            JamParticipantDescriptor(id: "2", displayName: "Zara", isHost: false),
            JamParticipantDescriptor(id: "3", displayName: "Alex", isHost: false),
            JamParticipantDescriptor(id: "1", displayName: "Mina", isHost: true, isCurrentUser: true),
        ]
        let sorted = JamUILogic.sortParticipants(members)
        XCTAssertEqual(sorted.map(\.id), ["1", "3", "2"])

        XCTAssertTrue(JamUILogic.canStartJam(availability: .available))
        XCTAssertFalse(JamUILogic.canStartJam(availability: .restrictedFreeAccount))
        XCTAssertFalse(JamUILogic.canStartJam(availability: .unsupportedProvider))

        XCTAssertTrue(JamUILogic.canControlPlayback(isHost: true, allowGuestControls: false))
        XCTAssertFalse(JamUILogic.canControlPlayback(isHost: false, allowGuestControls: false))
        XCTAssertTrue(JamUILogic.canControlPlayback(isHost: false, allowGuestControls: true))

        XCTAssertTrue(JamUILogic.canRemoveParticipant(actorIsHost: true, target: members[0]))
        XCTAssertFalse(JamUILogic.canRemoveParticipant(actorIsHost: true, target: members[2]))
        XCTAssertFalse(JamUILogic.canRemoveParticipant(actorIsHost: false, target: members[0]))
    }

    func testConnectDeviceSortingAndStaleProtection() {
        let devices = [
            ConnectDeviceDescriptor(id: "c", name: "Studio Speaker", category: .speaker, isActive: false, isLocalDevice: false, supportsVolume: true, volumePercent: 40),
            ConnectDeviceDescriptor(id: "b", name: "This iPhone", category: .smartphone, isActive: false, isLocalDevice: true, supportsVolume: true, volumePercent: 50),
            ConnectDeviceDescriptor(id: "a", name: "Living Room TV", category: .tv, isActive: true, isLocalDevice: false, supportsVolume: false, volumePercent: nil),
        ]
        let sorted = ConnectUILogic.sortDevices(devices)
        XCTAssertEqual(sorted.map(\.id), ["a", "b", "c"])

        XCTAssertFalse(ConnectUILogic.shouldAcceptSnapshot(
            responseGeneration: 2,
            latestGeneration: 3,
            pendingTransferDeviceID: nil,
            snapshotActiveDeviceID: "a"
        ))
        XCTAssertFalse(ConnectUILogic.shouldAcceptSnapshot(
            responseGeneration: 3,
            latestGeneration: 3,
            pendingTransferDeviceID: "c",
            snapshotActiveDeviceID: "a"
        ))
        XCTAssertTrue(ConnectUILogic.shouldAcceptSnapshot(
            responseGeneration: 3,
            latestGeneration: 3,
            pendingTransferDeviceID: "c",
            snapshotActiveDeviceID: "c"
        ))
        XCTAssertEqual(ConnectUILogic.clampVolumePercent(-10), 0)
        XCTAssertEqual(ConnectUILogic.clampVolumePercent(145), 100)
    }

    func testFriendActivityRelativeTimeAndDiagnosticsLabels() {
        let now: Int64 = 1_700_000_000_000
        XCTAssertEqual(FriendActivityUILogic.formatRelativeTime(timestampMs: now - 30_000, nowMs: now), "Just now")
        XCTAssertEqual(FriendActivityUILogic.formatRelativeTime(timestampMs: now - 5 * 60_000, nowMs: now), "5m")
        XCTAssertEqual(FriendActivityUILogic.formatRelativeTime(timestampMs: now - 3 * 3_600_000, nowMs: now), "3h")
        XCTAssertEqual(FriendActivityUILogic.formatRelativeTime(timestampMs: now - 2 * 86_400_000, nowMs: now), "2d")

        XCTAssertEqual(PlaybackDiagnosticsLogic.sourceDisplayName(rawSource: "provider"), "Provider Web Player")
        XCTAssertEqual(PlaybackDiagnosticsLogic.qualityDisplayName(rawQuality: "very_high"), "Very High")
        XCTAssertEqual(PlaybackDiagnosticsLogic.formatEpisodeSpeed(1.25), "1.25x")
        XCTAssertEqual(PlaybackDiagnosticsLogic.formatEpisodeSpeed(1.0), "1x")
    }
}
