// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import XCTest
@testable import AstralUILogic

final class Round3UILogicTests: XCTestCase {
    func testBareTrackIDExtractsSpotifyAndYouTubeIDsAndRejectsUnsafe() {
        XCTAssertEqual(
            DownloadTrackIDLogic.bareTrackID(from: "spotify:track:4uLU6hMCjMI75M1A2tKUQC"),
            "4uLU6hMCjMI75M1A2tKUQC"
        )
        XCTAssertEqual(
            DownloadTrackIDLogic.bareTrackID(from: "ytmusic:track:dQw4w9WgXcQ"),
            "dQw4w9WgXcQ"
        )
        XCTAssertEqual(
            DownloadTrackIDLogic.bareTrackID(from: "spotify:episode:512ojhOuo1ktJprKbVcKyQ"),
            "512ojhOuo1ktJprKbVcKyQ"
        )
        XCTAssertEqual(
            DownloadTrackIDLogic.bareTrackID(from: "abc_123-XYZ"),
            "abc_123-XYZ"
        )
        XCTAssertNil(DownloadTrackIDLogic.bareTrackID(from: "local:file:song1"))
        XCTAssertNil(DownloadTrackIDLogic.bareTrackID(from: "../escape"))
        XCTAssertNil(DownloadTrackIDLogic.bareTrackID(from: ""))
        XCTAssertNil(DownloadTrackIDLogic.bareTrackID(from: String(repeating: "a", count: 65)))
    }

    func testDownloadToolbarStateAndFormatting() {
        let empty = DownloadToolbarState(states: [])
        XCTAssertFalse(empty.canPauseAll)
        XCTAssertFalse(empty.canResumeAll)
        XCTAssertFalse(empty.canClearFinished)

        let mixed = DownloadToolbarState(states: [.running, .paused, .done])
        XCTAssertTrue(mixed.canPauseAll)
        XCTAssertTrue(mixed.canResumeAll)
        XCTAssertTrue(mixed.canClearFinished)

        XCTAssertEqual(
            DownloadFormattingLogic.statusLabel(for: .running, progress: 0.426, errorMessage: nil),
            "Downloading 43%"
        )
        XCTAssertEqual(
            DownloadFormattingLogic.statusLabel(for: .running, progress: -1, errorMessage: nil),
            "Preparing download…"
        )
        XCTAssertEqual(
            DownloadFormattingLogic.statusLabel(for: .failed, progress: -1, errorMessage: "No source"),
            "No source"
        )
        XCTAssertEqual(DownloadFormattingLogic.formatByteCount(0), "0 KB")
        XCTAssertEqual(DownloadFormattingLogic.formatByteCount(512_000), "500 KB")
        XCTAssertEqual(DownloadFormattingLogic.formatByteCount(5 * 1024 * 1024), "5.0 MB")
    }

    func testSponsorBlockToastFormatting() {
        XCTAssertEqual(SponsorBlockToastLogic.skippedMessage(for: "sponsor"), "Skipped: Sponsor")
        XCTAssertEqual(SponsorBlockToastLogic.skippedMessage(for: "selfpromo"), "Skipped: Self-Promotion")
        XCTAssertEqual(SponsorBlockToastLogic.skippedMessage(for: "intro"), "Skipped: Intro")
        XCTAssertEqual(SponsorBlockToastLogic.skippedMessage(for: "outro"), "Skipped: Outro")
        XCTAssertEqual(SponsorBlockToastLogic.skippedMessage(for: "interaction"), "Skipped: Interaction Reminder")
        XCTAssertEqual(SponsorBlockToastLogic.skippedMessage(for: "music_offtopic"), "Skipped: Music Offtopic")
    }

    func testLyricToolsOffsetClampingAndShareText() {
        XCTAssertEqual(LyricToolsLogic.adjustedOffsetMs(4_900, delta: 250), 5_000)
        XCTAssertEqual(LyricToolsLogic.adjustedOffsetMs(-4_900, delta: -250), -5_000)
        XCTAssertEqual(LyricToolsLogic.effectivePositionMs(playbackMs: 1_000, offsetMs: -2_000), 0)
        XCTAssertEqual(LyricToolsLogic.effectivePositionMs(playbackMs: 1_000, offsetMs: 500), 1_500)
        XCTAssertEqual(LyricToolsLogic.formatOffset(0), "0.00 s")
        XCTAssertEqual(LyricToolsLogic.formatOffset(750), "+0.75 s")
        XCTAssertEqual(LyricToolsLogic.formatOffset(-1_250), "-1.25 s")

        let shared = LyricToolsLogic.shareText(
            title: "Starlight",
            artist: "Astral",
            lines: ["  First line ", "", "Second line"]
        )
        XCTAssertEqual(shared, "Starlight — Astral\n\nFirst line\nSecond line")
        XCTAssertEqual(LyricToolsLogic.shareText(title: "Empty", artist: "Artist", lines: ["  "]), "")
    }

    func testLocalAudioFilesMetadataAndExtensions() {
        XCTAssertTrue(LocalAudioFilesLogic.isSupportedAudioExtension("FLAC"))
        XCTAssertTrue(LocalAudioFilesLogic.isSupportedAudioExtension("m4a"))
        XCTAssertFalse(LocalAudioFilesLogic.isSupportedAudioExtension("txt"))

        let pair = LocalAudioFilesLogic.fallbackMetadata(fromFileName: "Daft Punk - Voyager.flac")
        XCTAssertEqual(pair.artist, "Daft Punk")
        XCTAssertEqual(pair.title, "Voyager")

        let single = LocalAudioFilesLogic.fallbackMetadata(fromFileName: "my_demo_track.mp3")
        XCTAssertEqual(single.artist, "Local File")
        XCTAssertEqual(single.title, "my demo track")
    }

    func testRecapPeriodDisplayLogic() {
        XCTAssertEqual(RecapPeriodDisplayLogic.shortTitle(for: "week"), "Week")
        XCTAssertEqual(RecapPeriodDisplayLogic.sectionTitle(for: "week"), "This Week")
        XCTAssertEqual(RecapPeriodDisplayLogic.shortTitle(for: "allTime"), "All Time")
        XCTAssertEqual(RecapPeriodDisplayLogic.sectionTitle(for: "allTime"), "All Time")
    }
}
