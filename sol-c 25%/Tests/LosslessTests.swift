// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)

import XCTest
@testable import AstralLossless

final class LosslessTests: XCTestCase {
    func testRegistryAesGcmRoundTripAndCaching() async throws {
        let registryJSON = """
        {
          "tidal": { "stream": ["https://t1.example.com/", "https://t2.example.com"] },
          "amazon": { "antra": "https://amz.example.com/" }
        }
        """
        let encryptedBlob = try LosslessRegistry.encryptRegistryBlob(Data(registryJSON.utf8))
        let decrypted = try LosslessRegistry.decryptRegistryBlob(encryptedBlob)
        let snapshot = try LosslessRegistry.parseRegistryJSON(decrypted)

        XCTAssertEqual(snapshot.tidalStreamEndpoints, ["https://t1.example.com", "https://t2.example.com"])
        XCTAssertEqual(snapshot.amazonEndpoints, ["https://amz.example.com"])

        let client = StubLosslessHTTPClient { _ in
            LosslessHTTPResponse(statusCode: 200, body: Data(encryptedBlob.utf8))
        }
        let registry = LosslessRegistry(httpClient: client)
        let tidal = await registry.tidalEndpoints()
        XCTAssertEqual(tidal.first, "https://t1.example.com")
        XCTAssertTrue(tidal.contains("https://tidal.anandserver.cfd"))
    }

    func testMatcherFlacHeaderInspectionAndDashRemux() {
        let hits = [
            LosslessTidalHit(id: "1", title: "Starlight (Live)", artist: "Astral", durationSec: 210, isrc: "WRONG"),
            LosslessTidalHit(id: "2", title: "Starlight", artist: "Astral", durationSec: 181, isrc: "USRC17607839"),
        ]
        let picked = LosslessMatcher.pickTidalHit(
            from: hits,
            info: LosslessTrackInfo(title: "Starlight", artist: "Astral", durationSec: 180, isrc: "usrc17607839")
        )
        XCTAssertEqual(picked?.id, "2")

        // Construct a synthetic 42-byte FLAC header: sampleRate=44100 (0x0AC44), totalSamples=44100*200=8_820_000.
        var head = Data(repeating: 0, count: 42)
        head[0] = 0x66; head[1] = 0x4C; head[2] = 0x61; head[3] = 0x43 // "fLaC"
        let sr: UInt64 = 44_100
        let totalSamples: UInt64 = 44_100 * 200
        let packed: UInt64 = (sr << 44) | totalSamples
        for i in 0..<8 {
            head[18 + i] = UInt8((packed >> UInt64((7 - i) * 8)) & 0xFF)
        }
        XCTAssertEqual(FlacHeaderInspector.durationSeconds(from: head), 200)
        XCTAssertTrue(FlacHeaderInspector.isFullTrack(actualSeconds: 200, expectedSeconds: 202))
        XCTAssertFalse(FlacHeaderInspector.isFullTrack(actualSeconds: 30, expectedSeconds: 200))

        // Synthetic DASH init segment with dfLa box + media segment with mdat box.
        let fakeStreamInfo = Data(repeating: 0xAB, count: 34)
        var initSeg = Data([0x64, 0x66, 0x4C, 0x61, 0, 0, 0, 0, 0x80, 0, 0, 34])
        initSeg.append(fakeStreamInfo)
        XCTAssertEqual(FlacHeaderInspector.streamInfoFromInitSegment(initSeg), fakeStreamInfo)

        let rawFrame = Data([0xFF, 0xF8, 0x11, 0x22])
        var mdatSeg = Data([0, 0, 0, 12, 0x6D, 0x64, 0x61, 0x74])
        mdatSeg.append(rawFrame)
        let remuxed = FlacHeaderInspector.remuxToFlac(streamInfo: fakeStreamInfo, mediaSegments: [mdatSeg])
        XCTAssertEqual(remuxed.prefix(4), Data("fLaC".utf8))
        XCTAssertEqual(remuxed.suffix(4), rawFrame)

        let mpd = """
        <MPD><SegmentTemplate initialization="https://cdn.test/init.mp4" media="https://cdn.test/seg-$Number$.m4s" startNumber="1"><SegmentTimeline><S d="4000" r="2"/></SegmentTimeline></SegmentTemplate></MPD>
        """
        let plan = TidalManifestParser.parseDashPlan(from: mpd)
        XCTAssertEqual(plan?.segmentCount, 3)
        XCTAssertEqual(plan?.segmentURLs(), [
            "https://cdn.test/seg-1.m4s",
            "https://cdn.test/seg-2.m4s",
            "https://cdn.test/seg-3.m4s",
        ])
    }
}

private final class StubLosslessHTTPClient: LosslessHTTPClient, @unchecked Sendable {
    private let responder: (URL) throws -> LosslessHTTPResponse
    init(responder: @escaping (URL) throws -> LosslessHTTPResponse) {
        self.responder = responder
    }
    func get(url: URL, headers: [String: String]) async throws -> LosslessHTTPResponse {
        try responder(url)
    }
}
