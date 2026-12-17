// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: SwiftPM unit tests for Round 5 pure UI logic (`AstralUILogic`).

import Foundation
import XCTest
@testable import AstralUILogic

final class Round5UILogicTests: XCTestCase {
    // MARK: - Visual Performance Pacing

    func testVisualPerformanceReduceMotionAlwaysWins() {
        let profile = VisualPerformanceLogic.resolve(
            override: .full,
            isLowPowerMode: false,
            thermal: .nominal,
            reduceMotion: true
        )
        XCTAssertTrue(profile.isReduced)
        XCTAssertFalse(profile.allowsShootingStars)
        XCTAssertFalse(profile.allowsAmbientDrift)
        XCTAssertEqual(profile.targetFPS, 1.0)
    }

    func testVisualPerformanceAutoAdaptsToLowPowerAndThermals() {
        let nominal = VisualPerformanceLogic.resolve(
            override: .auto,
            isLowPowerMode: false,
            thermal: .nominal,
            reduceMotion: false
        )
        XCTAssertFalse(nominal.isReduced)
        XCTAssertEqual(nominal.targetFPS, 30.0)
        XCTAssertTrue(nominal.allowsShootingStars)

        let fair = VisualPerformanceLogic.resolve(
            override: .auto,
            isLowPowerMode: false,
            thermal: .fair,
            reduceMotion: false
        )
        XCTAssertFalse(fair.isReduced)
        XCTAssertEqual(fair.targetFPS, 20.0)

        let serious = VisualPerformanceLogic.resolve(
            override: .auto,
            isLowPowerMode: false,
            thermal: .serious,
            reduceMotion: false
        )
        XCTAssertTrue(serious.isReduced)
        XCTAssertFalse(serious.allowsShootingStars)

        let lowPower = VisualPerformanceLogic.resolve(
            override: .auto,
            isLowPowerMode: true,
            thermal: .nominal,
            reduceMotion: false
        )
        XCTAssertTrue(lowPower.isReduced)
        XCTAssertEqual(lowPower.targetFPS, 10.0)
    }

    func testVisualPerformanceFullStillProtectsCriticalThermals() {
        let critical = VisualPerformanceLogic.resolve(
            override: .full,
            isLowPowerMode: false,
            thermal: .critical,
            reduceMotion: false
        )
        XCTAssertTrue(critical.isReduced)
        XCTAssertEqual(critical.targetFPS, 12.0)
    }

    // MARK: - Custom Theme Parsing & Validation

    func testCustomThemeParsesValidJSONAndClampsRadius() throws {
        let json = """
        {
          "id": "midnight-nebula",
          "name": "Midnight Nebula",
          "author": "Astral Tester",
          "version": "1.2",
          "backgroundHex": "#080C18",
          "surfaceHex": "#CC121B2E",
          "accentHex": "#5CE1E6",
          "cardCornerRadius": 99.0,
          "usesStarfield": true
        }
        """
        let theme = try CustomThemeParser.parse(data: Data(json.utf8))
        XCTAssertEqual(theme.id, "midnight-nebula")
        XCTAssertEqual(theme.name, "Midnight Nebula")
        XCTAssertEqual(theme.cardCornerRadius, 32.0)
        XCTAssertEqual(theme.usesStarfield, true)

        let bg = CustomThemeParser.parseHexColor(theme.backgroundHex)
        XCTAssertEqual(bg?.rgb, 0x080C18)
        XCTAssertEqual(bg?.alpha ?? 0, 1.0, accuracy: 0.001)

        let surf = CustomThemeParser.parseHexColor(theme.surfaceHex)
        XCTAssertEqual(surf?.rgb, 0x121B2E)
        XCTAssertEqual(surf?.alpha ?? 0, Double(0xCC) / 255.0, accuracy: 0.001)
    }

    func testCustomThemeRejectsMalformedHexAndOversizedPayload() {
        let badHex = """
        {
          "id": "bad",
          "name": "Bad Theme",
          "backgroundHex": "not-a-color",
          "surfaceHex": "#112233",
          "accentHex": "#FFFFFF"
        }
        """
        XCTAssertThrowsError(try CustomThemeParser.parse(data: Data(badHex.utf8))) { error in
            XCTAssertEqual(
                error as? CustomThemeParseError,
                .invalidHexColor(field: "backgroundHex", value: "not-a-color")
            )
        }

        let huge = Data(repeating: 0x20, count: CustomThemeParser.maxThemeBytes + 1)
        XCTAssertThrowsError(try CustomThemeParser.parse(data: huge)) { error in
            XCTAssertEqual(error as? CustomThemeParseError, .fileTooLarge)
        }
    }

    func testContrastingForegroundHexChoosesDarkOnLightAndLightOnDark() {
        XCTAssertEqual(CustomThemeParser.contrastingForegroundHex(forRGB: 0xFFF3C4), 0x0A1422)
        XCTAssertEqual(CustomThemeParser.contrastingForegroundHex(forRGB: 0x0A1422), 0xFFFFFF)
    }

    // MARK: - Logbook Parser & Filter

    func testLogbookParsesAndFiltersLines() {
        let lines = [
            "2026-12-16T19:00:00Z [INFO] [app] App launched v0.1.0",
            "2026-12-16T19:00:05Z [WARN] [signin] Cookie refresh slow",
            "2026-12-16T19:00:10Z [ERROR] [playback] Track unavailable"
        ]
        let entries = LogbookLogic.parse(lines: lines)
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries[0].level, .info)
        XCTAssertEqual(entries[0].category, "app")
        XCTAssertEqual(entries[1].level, .warning)
        XCTAssertEqual(entries[2].level, .error)
        XCTAssertEqual(entries[2].message, "Track unavailable")

        let errorsOnly = LogbookLogic.filter(entries: entries, severity: .error, searchQuery: "")
        XCTAssertEqual(errorsOnly.count, 1)
        XCTAssertEqual(errorsOnly.first?.category, "playback")

        let searchHit = LogbookLogic.filter(entries: entries, severity: .all, searchQuery: "cookie")
        XCTAssertEqual(searchHit.count, 1)
        XCTAssertEqual(searchHit.first?.level, .warning)
    }

    // MARK: - Visualizer Pulse & Bars

    func testVisualizerPulseAndBarsRespectPausedAndReduceMotion() {
        let pausedPulse = VisualizerPulseLogic.pulseAmplitude(
            playbackSeconds: 12.5,
            isPlaying: false,
            reduceMotion: false
        )
        XCTAssertEqual(pausedPulse, 0.18, accuracy: 0.001)

        let activePulse = VisualizerPulseLogic.pulseAmplitude(
            playbackSeconds: 12.0,
            isPlaying: true,
            reduceMotion: false
        )
        XCTAssertGreaterThanOrEqual(activePulse, 0.22)
        XCTAssertLessThanOrEqual(activePulse, 1.0)

        let bars = VisualizerPulseLogic.barLevels(
            count: 12,
            playbackSeconds: 4.2,
            isPlaying: true,
            reduceMotion: false
        )
        XCTAssertEqual(bars.count, 12)
        XCTAssertTrue(bars.allSatisfy { $0 >= 0.12 && $0 <= 1.0 })
    }

    // MARK: - Catalog Sanity

    func testWhatsNewAndAccentPresetsAreNonEmpty() {
        XCTAssertFalse(WhatsNewCatalog.entries.isEmpty)
        XCTAssertFalse(AccentColorPreset.presets.isEmpty)
        XCTAssertNotNil(AccentColorPreset.preset(forID: "starlight"))
    }
}
