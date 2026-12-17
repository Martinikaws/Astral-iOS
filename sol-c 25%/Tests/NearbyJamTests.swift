// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)

import XCTest
@testable import AstralNearby

final class NearbyJamTests: XCTestCase {
    func testTokenExtractionMatchesAndroidPatterns() {
        XCTAssertEqual(
            NearbyJamPayload.token(from: "https://spotify.link/socialsession/abc_123-XYZ?si=foo"),
            "abc_123-XYZ"
        )
        XCTAssertEqual(
            NearbyJamPayload.token(from: "spotify:socialsession:token99"),
            "token99"
        )
        XCTAssertEqual(
            NearbyJamPayload.token(from: "  rawToken_01  "),
            "rawToken_01"
        )
        XCTAssertNil(NearbyJamPayload.token(from: ""))
        XCTAssertNil(NearbyJamPayload.token(from: "bad token with spaces"))
        XCTAssertNil(NearbyJamPayload.token(from: String(repeating: "a", count: 129)))
        XCTAssertEqual(
            NearbyJamPayload.token(from: String(repeating: "a", count: 128))?.count,
            128
        )
    }

    func testInlineAdvertisementRoundTripAndSizeLimit() {
        // 3 header bytes + 4 token bytes + 3 name bytes = 10 <= 13 bytes
        let small = JamInvitation(token: "ab12", hostName: "Sam")
        let encoded = NearbyJamPayload.encodeInline(small)
        XCTAssertNotNil(encoded)
        XCTAssertEqual(encoded?.count, 10)
        XCTAssertEqual(encoded.flatMap(NearbyJamPayload.decodeAdvertisement), .inline(small))

        // 3 header bytes + 11 token bytes = 14 > 13 bytes -> does not fit inline
        let tooLarge = JamInvitation(token: "12345678901", hostName: nil)
        XCTAssertNil(NearbyJamPayload.encodeInline(tooLarge))
    }

    func testReferenceAndGATTReadWireCompatibilityWithAndroid() {
        let refId: Int64 = 0x0102030405060708
        let refBytes = NearbyJamPayload.encodeReference(refId)
        XCTAssertEqual(
            Array(refBytes),
            [0x02, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08]
        )
        XCTAssertEqual(NearbyJamPayload.decodeAdvertisement(refBytes), .reference(refId))

        // Negative Int64 round-trip (two's complement big-endian, matching Java ByteBuffer.putLong)
        let negId: Int64 = -0x0102030405060708
        let negBytes = NearbyJamPayload.encodeReference(negId)
        XCTAssertEqual(NearbyJamPayload.decodeAdvertisement(negBytes), .reference(negId))

        let invitation = JamInvitation(token: "long_jam_token_1234567890", hostName: "Alex's Room")
        guard let readRecord = NearbyJamPayload.encodeRead(id: refId, invitation: invitation) else {
            return XCTFail("Expected read record to encode")
        }

        XCTAssertEqual(NearbyJamPayload.decodeRead(expectedId: refId, data: readRecord), invitation)
        XCTAssertNil(NearbyJamPayload.decodeRead(expectedId: refId + 1, data: readRecord))

        let anyIdDecoded = NearbyJamPayload.decodeReadAnyId(readRecord)
        XCTAssertEqual(anyIdDecoded?.id, refId)
        XCTAssertEqual(anyIdDecoded?.invitation, invitation)
    }

    func testHostNameTruncationSanitizationAndInvalidUTF8Rejection() {
        let longName = String(repeating: "é", count: 30)
        let inv = JamInvitation(token: "tok1", hostName: longName)
        let record = NearbyJamPayload.encodeRead(id: 42, invitation: inv)
        let decoded = record.flatMap { NearbyJamPayload.decodeRead(expectedId: 42, data: $0) }
        XCTAssertEqual(decoded?.hostName?.unicodeScalars.count, 24)

        // Control characters stripped and whitespace trimmed
        let ctrlInv = JamInvitation(token: "tok2", hostName: " \u{0007}Host\u{001B}Name\n ")
        let ctrlRecord = NearbyJamPayload.encodeRead(id: 7, invitation: ctrlInv)
        let ctrlDecoded = ctrlRecord.flatMap { NearbyJamPayload.decodeRead(expectedId: 7, data: $0) }
        XCTAssertEqual(ctrlDecoded?.hostName, "HostName")

        // Malformed UTF-8 bytes in host name must be rejected
        var bad = Data([NearbyJamConstants.inlineTag, 2, 2])
        bad.append(contentsOf: [0x61, 0x62]) // "ab"
        bad.append(contentsOf: [0xFF, 0xFE]) // invalid UTF-8
        XCTAssertNil(NearbyJamPayload.decodeAdvertisement(bad))
    }

    func testHostTrackerExpiryCapAndDeduplication() {
        var tracker = NearbyJamHostTracker(expirySeconds: 12.0, maxHosts: 3)
        let k1 = NearbySightingKey.advertisement(.reference(1))
        let k2 = NearbySightingKey.advertisement(.reference(2))
        let k3 = NearbySightingKey.advertisement(.reference(3))
        let k4 = NearbySightingKey.advertisement(.reference(4))

        tracker.record(key: k1, invitation: JamInvitation(token: "t1", hostName: "A"), at: 10)
        tracker.record(key: k2, invitation: JamInvitation(token: "t2", hostName: "B"), at: 12)
        // Duplicate token under different key deduplicates in `hosts`
        tracker.record(key: k3, invitation: JamInvitation(token: "t1", hostName: "A-dup"), at: 14)
        XCTAssertEqual(tracker.hosts.map(\.token), ["t1", "t2"])

        // Touch k1 so k2 is now oldest, then insert k4 -> k2 evicted
        XCTAssertTrue(tracker.touch(key: k1, at: 16))
        tracker.record(key: k4, invitation: JamInvitation(token: "t4", hostName: "D"), at: 17)
        XCTAssertEqual(tracker.hosts.map(\.token), ["t1", "t4"])

        // Expire entries older than 30 - 12 = 18 -> all expire
        XCTAssertTrue(tracker.expire(at: 30))
        XCTAssertTrue(tracker.hosts.isEmpty)
    }

    func testGATTReadBufferSlicing() {
        let payload = Data([1, 2, 3, 4, 5, 6, 7])
        XCTAssertEqual(NearbyJamGATTReadBuffer.slice(payload, offset: 0, maxChunk: 3), .data(Data([1, 2, 3])))
        XCTAssertEqual(NearbyJamGATTReadBuffer.slice(payload, offset: 3, maxChunk: 3), .data(Data([4, 5, 6])))
        XCTAssertEqual(NearbyJamGATTReadBuffer.slice(payload, offset: 6, maxChunk: 3), .data(Data([7])))
        XCTAssertEqual(NearbyJamGATTReadBuffer.slice(payload, offset: 7, maxChunk: 3), .data(Data()))
        XCTAssertEqual(NearbyJamGATTReadBuffer.slice(payload, offset: -1, maxChunk: 3), .invalidOffset)
        XCTAssertEqual(NearbyJamGATTReadBuffer.slice(payload, offset: 8, maxChunk: 3), .invalidOffset)
    }

    func testInteroperabilityFlagsAreHonest() {
        XCTAssertTrue(NearbyJamInteroperability.androidHostToIOSGuestSupported)
        XCTAssertTrue(NearbyJamInteroperability.iosHostToIOSGuestSupported)
        XCTAssertFalse(NearbyJamInteroperability.iosHostToAndroidV1113GuestSupported)
    }
}
