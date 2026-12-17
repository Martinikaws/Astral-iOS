// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)

import XCTest
@testable import AstralStorage

final class EqualizerAndAudioEffectsTests: XCTestCase {
    func testEqCurveBookAndCodecRoundTrip() {
        let book = EqCurveBook()
            .editing(key: "bt:AirPods Pro") { $0.withEnabled(true).withPreset(.rock) }
            .editing(key: "wired") { $0.withEnabled(true).withGain(band: 0, db: 7.5).withPreamp(-3.0) }

        XCTAssertTrue(book.hasOwn(key: "bt:AirPods Pro"))
        XCTAssertFalse(book.hasOwn(key: "speaker"))
        XCTAssertEqual(book.curve(for: "bt:AirPods Pro").preset, .rock)
        XCTAssertEqual(book.curve(for: "wired").preset, .custom)
        XCTAssertEqual(book.curve(for: "wired").gains[0], 7.5)
        XCTAssertEqual(book.curve(for: "wired").preamp, -3.0)

        let encoded = EqCodec.encodeOverrides(book.overrides)
        let decoded = EqCodec.decodeOverrides(encoded)
        XCTAssertEqual(decoded, book.overrides)

        // Android URLEncoder uses '+' for spaces — verify decoding parity.
        let androidNames = "bt%3AAirPods+Pro\tAirPods+Pro\n"
        XCTAssertEqual(EqCodec.decodeNames(androidNames), ["bt:AirPods Pro": "AirPods Pro"])

        let userPreset = EqUserPreset(id: "u1", name: "Warm Night", gains: [2, 1, 0, 0, 0, 0, -1, -1, 0, 1], preamp: -1.5)
        let encodedPresets = EqCodec.encodePresets([userPreset])
        XCTAssertEqual(EqCodec.decodePresets(encodedPresets), [userPreset])
    }

    @MainActor
    func testEqualizerPrefPerRoutePersistenceAndLegacyFallback() {
        let store = InMemoryPreferenceStore()
        store.setBool(true, forKey: "enabled", in: .equalizerPrefs)
        store.setString("BASS_BOOST", forKey: "preset", in: .equalizerPrefs)

        let eq = EqualizerPref(store: store, initialRouteKey: "speaker")
        // Inherits legacy curve for unseen routes.
        XCTAssertTrue(eq.enabled)
        XCTAssertEqual(eq.preset, .bassBoost)

        eq.noteRoute(key: "bt:WH1000XM5", displayName: "WH-1000XM5")
        eq.setPreset(.jazz)
        eq.setSpeed(1.25)
        eq.setSpatial(true)
        eq.setSpatialWidth(2.0)

        let reloaded = EqualizerPref(store: store, initialRouteKey: "bt:WH1000XM5")
        XCTAssertEqual(reloaded.preset, .jazz)
        XCTAssertEqual(reloaded.curve(for: "speaker").preset, .bassBoost)
        XCTAssertEqual(reloaded.speed, 1.25)
        XCTAssertTrue(reloaded.spatial)
        XCTAssertEqual(reloaded.spatialWidth, 2.0)
        XCTAssertEqual(reloaded.outputNames["bt:WH1000XM5"], "WH-1000XM5")
    }

    @MainActor
    func testAudioEffectsPrefSnappingPresetsAndMalformedEntryRecovery() {
        let store = InMemoryPreferenceStore()
        // Include one malformed element and one valid Android preset (omitting optional karaoke/builtIn).
        let rawPresets = """
        [
          {"id": "p1", "name": "Nightcore", "speed": 1.3, "pitch": 1.2},
          {"broken": true},
          {"id": "original", "name": "Spoofed", "speed": 2.0, "pitch": 2.0, "builtIn": true}
        ]
        """
        store.setString(rawPresets, forKey: AudioEffectsPref.keyPresets, in: .audioEffects)

        let fx = AudioEffectsPref(store: store, initialSpeed: 1.0)
        // 3 built-in + 1 valid custom (malformed & builtIn spoof skipped).
        XCTAssertEqual(fx.presets.count, 4)
        XCTAssertTrue(fx.applyPreset(id: AudioEffectsPref.slowedID))
        XCTAssertEqual(fx.speed, 0.85)
        XCTAssertEqual(fx.pitch, 0.92)
        XCTAssertEqual(fx.reverb, 0.55)

        let saved = fx.savePreset(name: "  My Vibe  ")
        XCTAssertEqual(saved.name, "My Vibe")
        XCTAssertEqual(fx.presets.count, 5)

        fx.deletePreset(id: AudioEffectsPref.originalID) // built-in cannot be deleted
        XCTAssertEqual(fx.presets.count, 5)
        fx.deletePreset(id: saved.id)
        XCTAssertEqual(fx.presets.count, 4)

        XCTAssertEqual(AudioEffectsPref.semitones(forPitch: 2.0), 12.0, accuracy: 0.001)
        XCTAssertEqual(AudioEffectsPref.semitones(forPitch: 0.5), -12.0, accuracy: 0.001)

        fx.reset()
        XCTAssertTrue(fx.isOriginal)
    }
}
