// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: data/preferences/EqCurveBook.kt, EqualizerPref.kt,
// AudioEffectsPref.kt, and di/EqualizerProcessor.kt (EqBands) / SpatialProcessor.kt (Spatial).
// Uses PreferenceSuite.equalizerPrefs ("equalizer_prefs") and PreferenceSuite.audioEffects ("audio_effects")
// for full cross-device :pass compatibility.

import Combine
import Foundation

// MARK: - Band & Spatial Constants (mirrors Android EqBands & Spatial)

public enum EqBands {
    /// Center frequencies in Hz: band 0 is a low shelf, band 9 is a high shelf, 1..8 are peaking bells.
    public static let frequencies: [Float] = [
        31, 62, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000,
    ]
    public static let count = 10
    public static let minDB: Float = -12.0
    public static let maxDB: Float = 12.0
    public static let preampMinDB: Float = -12.0
    public static let preampMaxDB: Float = 12.0
    public static let settledDB: Float = 0.01
}

public enum SpatialBounds {
    public static let minWidth: Float = 1.1
    public static let maxWidth: Float = 2.5
    public static let defaultWidth: Float = 1.6
}

// MARK: - Equalizer Presets & Curve Book (mirrors EqPreset, EqCurve, EqCurveBook, EqCodec)

/// Built-in 10-band equalizer curves with headroom preamp values (exact Android `EqPreset` raw names).
public enum EqPreset: String, CaseIterable, Codable, Equatable, Sendable {
    case flat = "FLAT"
    case bassBoost = "BASS_BOOST"
    case bassCut = "BASS_CUT"
    case trebleBoost = "TREBLE_BOOST"
    case trebleCut = "TREBLE_CUT"
    case vocal = "VOCAL"
    case rock = "ROCK"
    case pop = "POP"
    case jazz = "JAZZ"
    case classical = "CLASSICAL"
    case electronic = "ELECTRONIC"
    case hipHop = "HIP_HOP"
    case acoustic = "ACOUSTIC"
    case spokenWord = "SPOKEN_WORD"
    case custom = "CUSTOM"

    public var gains: [Float] {
        switch self {
        case .flat:       return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .bassBoost:  return [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]
        case .bassCut:    return [-6, -5, -4, -2, 0, 0, 0, 0, 0, 0]
        case .trebleBoost:return [0, 0, 0, 0, 0, 1, 2, 4, 5, 6]
        case .trebleCut:  return [0, 0, 0, 0, 0, -1, -2, -4, -5, -6]
        case .vocal:      return [-2, -2, -1, 0, 2, 4, 4, 2, 0, -1]
        case .rock:       return [5, 4, 2, -1, -2, -1, 1, 3, 4, 5]
        case .pop:        return [-1, 1, 3, 4, 3, 0, -1, -1, 1, 2]
        case .jazz:       return [3, 2, 1, 2, -1, -1, 0, 1, 2, 3]
        case .classical:  return [3, 2, 1, 0, 0, 0, -1, -1, 1, 2]
        case .electronic: return [5, 4, 1, 0, -2, 1, 0, 1, 4, 5]
        case .hipHop:     return [5, 4, 2, 3, -1, -1, 1, -1, 2, 3]
        case .acoustic:   return [4, 4, 3, 1, 2, 1, 3, 3, 3, 2]
        case .spokenWord: return [-4, -3, 0, 1, 3, 4, 4, 3, 1, -2]
        case .custom:     return Array(repeating: 0, count: EqBands.count)
        }
    }

    public var preamp: Float {
        switch self {
        case .flat, .bassCut, .trebleCut, .custom: return 0
        case .bassBoost, .trebleBoost:             return -5
        case .vocal, .pop, .spokenWord:            return -3
        case .rock, .electronic, .hipHop, .acoustic: return -4
        case .jazz, .classical:                    return -2
        }
    }
}

/// Active equalizer tuning snapshot passed to an audio stage (immutable value type).
public struct EqTuning: Equatable, Sendable {
    public let gainsDB: [Float]
    public let preampDB: Float

    public var isFlat: Bool {
        abs(preampDB) < EqBands.settledDB && gainsDB.allSatisfy { abs($0) < EqBands.settledDB }
    }

    public init(gainsDB: [Float], preampDB: Float) {
        self.gainsDB = (0..<EqBands.count).map { idx in
            let v = idx < gainsDB.count ? gainsDB[idx] : 0
            return min(max(v.isFinite ? v : 0, EqBands.minDB), EqBands.maxDB)
        }
        let p = preampDB.isFinite ? preampDB : 0
        self.preampDB = min(max(p, EqBands.preampMinDB), EqBands.preampMaxDB)
    }
}

/// One output route's equalizer curve (immutable).
public struct EqCurve: Codable, Equatable, Sendable {
    public static let flatGains: [Float] = Array(repeating: 0, count: EqBands.count)

    public let enabled: Bool
    public let preset: EqPreset
    public let customGains: [Float]
    public let customPreamp: Float

    /// Active 10-band gains in dB (preset's or user's custom gains).
    public var gains: [Float] {
        preset == .custom ? customGains : preset.gains
    }

    /// Active preamp in dB.
    public var preamp: Float {
        preset == .custom ? customPreamp : preset.preamp
    }

    public var isFlat: Bool {
        preamp == 0 && gains.allSatisfy { $0 == 0 }
    }

    public var tuning: EqTuning? {
        enabled ? EqTuning(gainsDB: gains, preampDB: preamp) : nil
    }

    public init(
        enabled: Bool = false,
        preset: EqPreset = .flat,
        customGains: [Float] = EqCurve.flatGains,
        customPreamp: Float = 0
    ) {
        self.enabled = enabled
        self.preset = preset
        self.customGains = (0..<EqBands.count).map { idx in
            let v = idx < customGains.count ? customGains[idx] : 0
            return min(max(v.isFinite ? v : 0, EqBands.minDB), EqBands.maxDB)
        }
        let p = customPreamp.isFinite ? customPreamp : 0
        self.customPreamp = min(max(p, EqBands.preampMinDB), EqBands.preampMaxDB)
    }

    public func withEnabled(_ on: Bool) -> EqCurve {
        EqCurve(enabled: on, preset: preset, customGains: customGains, customPreamp: customPreamp)
    }

    public func withGain(band: Int, db: Float) -> EqCurve {
        guard (0..<EqBands.count).contains(band) else { return self }
        var updated = gains
        let clamped = min(max(db.isFinite ? db : 0, EqBands.minDB), EqBands.maxDB)
        updated[band] = clamped
        return EqCurve(enabled: enabled, preset: .custom, customGains: updated, customPreamp: preamp)
    }

    public func withPreamp(_ db: Float) -> EqCurve {
        let clamped = min(max(db.isFinite ? db : 0, EqBands.preampMinDB), EqBands.preampMaxDB)
        return EqCurve(enabled: enabled, preset: .custom, customGains: gains, customPreamp: clamped)
    }

    public func withPreset(_ value: EqPreset) -> EqCurve {
        EqCurve(enabled: enabled, preset: value, customGains: customGains, customPreamp: customPreamp)
    }

    public func withCurve(gains newGains: [Float], preamp newPreamp: Float) -> EqCurve {
        EqCurve(enabled: enabled, preset: .custom, customGains: newGains, customPreamp: newPreamp)
    }

    public func reset() -> EqCurve {
        EqCurve(enabled: enabled)
    }

    public func matches(_ other: [Float]) -> Bool {
        let active = gains
        guard active.count == other.count else { return false }
        return zip(active, other).allSatisfy { abs($0 - $1) < 0.05 }
    }
}

/// A listener-saved custom equalizer preset.
public struct EqUserPreset: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let gains: [Float]
    public let preamp: Float

    public init(id: String = UUID().uuidString, name: String, gains: [Float], preamp: Float) {
        self.id = id
        self.name = name
        self.gains = (0..<EqBands.count).map { idx in
            let v = idx < gains.count ? gains[idx] : 0
            return min(max(v.isFinite ? v : 0, EqBands.minDB), EqBands.maxDB)
        }
        let p = preamp.isFinite ? preamp : 0
        self.preamp = min(max(p, EqBands.preampMinDB), EqBands.preampMaxDB)
    }
}

/// Immutable per-output-route equalizer curve map: outputs without their own override inherit `defaultCurve`.
public struct EqCurveBook: Equatable, Sendable {
    public let defaultCurve: EqCurve
    public let overrides: [String: EqCurve]

    public var keys: Set<String> { Set(overrides.keys) }

    public init(defaultCurve: EqCurve = EqCurve(), overrides: [String: EqCurve] = [:]) {
        self.defaultCurve = defaultCurve
        self.overrides = overrides
    }

    public func curve(for key: String) -> EqCurve {
        overrides[key] ?? defaultCurve
    }

    public func hasOwn(key: String) -> Bool {
        overrides[key] != nil
    }

    public func editing(key: String, _ change: (EqCurve) -> EqCurve) -> EqCurveBook {
        let before = curve(for: key)
        let after = change(before)
        if after == before { return self }
        var next = overrides
        next[key] = after
        return EqCurveBook(defaultCurve: defaultCurve, overrides: next)
    }

    public func forgetting(key: String) -> EqCurveBook {
        guard overrides[key] != nil else { return self }
        var next = overrides
        next.removeValue(forKey: key)
        return EqCurveBook(defaultCurve: defaultCurve, overrides: next)
    }
}

/// Tab-separated, percent-encoded line codec compatible with Android `EqCodec`.
public enum EqCodec {
    private static let allowedChars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._*"))

    public static func encodeOverrides(_ map: [String: EqCurve]) -> String {
        map.keys.sorted().map { key in
            let c = map[key]!
            let gainsText = c.customGains.map { formatFloat($0) }.joined(separator: ",")
            return [
                encodeField(key),
                c.enabled ? "1" : "0",
                c.preset.rawValue,
                formatFloat(c.customPreamp),
                gainsText,
            ].joined(separator: "\t")
        }.joined(separator: "\n")
    }

    public static func decodeOverrides(_ text: String?) -> [String: EqCurve] {
        guard let text, !text.isEmpty else { return [:] }
        var out: [String: EqCurve] = [:]
        for line in text.components(separatedBy: .newlines) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 5 else { continue }
            let key = decodeField(fields[0])
            guard !key.isEmpty,
                  let preset = EqPreset(rawValue: fields[2]),
                  let preamp = Float(fields[3]), preamp.isFinite,
                  let gains = decodeGains(fields[4]) else {
                continue
            }
            out[key] = EqCurve(
                enabled: fields[1] == "1",
                preset: preset,
                customGains: gains,
                customPreamp: preamp
            )
        }
        return out
    }

    public static func encodeNames(_ map: [String: String]) -> String {
        map.keys.sorted().map { key in
            "\(encodeField(key))\t\(encodeField(map[key] ?? ""))"
        }.joined(separator: "\n")
    }

    public static func decodeNames(_ text: String?) -> [String: String] {
        guard let text, !text.isEmpty else { return [:] }
        var out: [String: String] = [:]
        for line in text.components(separatedBy: .newlines) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 2 else { continue }
            let key = decodeField(fields[0])
            guard !key.isEmpty else { continue }
            out[key] = decodeField(fields[1])
        }
        return out
    }

    public static func encodePresets(_ list: [EqUserPreset]) -> String {
        list.map { p in
            [
                encodeField(p.id),
                encodeField(p.name),
                formatFloat(p.preamp),
                p.gains.map { formatFloat($0) }.joined(separator: ","),
            ].joined(separator: "\t")
        }.joined(separator: "\n")
    }

    public static func decodePresets(_ text: String?) -> [EqUserPreset] {
        guard let text, !text.isEmpty else { return [] }
        var out: [EqUserPreset] = []
        for line in text.components(separatedBy: .newlines) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 4 else { continue }
            let id = decodeField(fields[0])
            guard !id.isEmpty,
                  let preamp = Float(fields[2]), preamp.isFinite,
                  let gains = decodeGains(fields[3]) else {
                continue
            }
            out.append(EqUserPreset(id: id, name: decodeField(fields[1]), gains: gains, preamp: preamp))
        }
        return out
    }

    private static func decodeGains(_ text: String) -> [Float]? {
        let parts = text.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == EqBands.count else { return nil }
        var values: [Float] = []
        values.reserveCapacity(EqBands.count)
        for part in parts {
            guard let v = Float(part), v.isFinite else { return nil }
            values.append(min(max(v, EqBands.minDB), EqBands.maxDB))
        }
        return values
    }

    private static func formatFloat(_ value: Float) -> String {
        String(value)
    }

    private static func encodeField(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: allowedChars) ?? ""
    }

    private static func decodeField(_ value: String) -> String {
        value.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? ""
    }
}

// MARK: - EqualizerPref (ObservableObject backed by PreferenceSuite.equalizerPrefs)

/// Reactive equalizer, playback speed, silence-skip, and spatial-width settings model
/// persisting to Android-compatible `equalizer_prefs` keys.
@MainActor
public final class EqualizerPref: ObservableObject {
    public static let speeds: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
    public static let defaultRouteKey = "speaker"

    private static let keyCurves = "eq_curves"
    private static let keyNames = "eq_names"
    private static let keyUserPresets = "eq_user_presets"

    public let store: PreferenceStore
    private let onSpeedChanged: ((Float) -> Void)?
    private let onTuningChanged: ((EqTuning?, Float?) -> Void)?

    @Published public private(set) var book: EqCurveBook
    @Published public private(set) var outputNames: [String: String]
    @Published public private(set) var userPresets: [EqUserPreset]
    @Published public private(set) var routeKey: String
    @Published public private(set) var speed: Float
    @Published public private(set) var skipSilence: Bool
    @Published public private(set) var spatial: Bool
    @Published public private(set) var spatialWidth: Float

    public var currentCurve: EqCurve { book.curve(for: routeKey) }
    public var enabled: Bool { currentCurve.enabled }
    public var preset: EqPreset { currentCurve.preset }
    public var gains: [Float] { currentCurve.gains }
    public var preamp: Float { currentCurve.preamp }
    public var activeTuning: EqTuning? { currentCurve.tuning }
    public var activeSpatialWidth: Float? { spatial ? spatialWidth : nil }

    public init(
        store: PreferenceStore,
        initialRouteKey: String = EqualizerPref.defaultRouteKey,
        onSpeedChanged: ((Float) -> Void)? = nil,
        onTuningChanged: ((EqTuning?, Float?) -> Void)? = nil
    ) {
        self.store = store
        self.onSpeedChanged = onSpeedChanged
        self.onTuningChanged = onTuningChanged
        self.routeKey = initialRouteKey

        let legacyPreset = store.string(forKey: "preset", in: .equalizerPrefs)
            .flatMap(EqPreset.init(rawValue:)) ?? .flat
        let legacyGains = (0..<EqBands.count).map { idx in
            store.float(forKey: "gain\(idx)", in: .equalizerPrefs, default: 0)
        }
        let defaultCurve = EqCurve(
            enabled: store.bool(forKey: "enabled", in: .equalizerPrefs, default: false),
            preset: legacyPreset,
            customGains: legacyGains,
            customPreamp: store.float(forKey: "preamp", in: .equalizerPrefs, default: 0)
        )
        self.book = EqCurveBook(
            defaultCurve: defaultCurve,
            overrides: EqCodec.decodeOverrides(store.string(forKey: Self.keyCurves, in: .equalizerPrefs))
        )
        self.outputNames = EqCodec.decodeNames(store.string(forKey: Self.keyNames, in: .equalizerPrefs))
        self.userPresets = EqCodec.decodePresets(store.string(forKey: Self.keyUserPresets, in: .equalizerPrefs))

        let savedSpeed = store.float(forKey: "speed", in: .equalizerPrefs, default: 1.0)
        self.speed = min(max(savedSpeed.isFinite ? savedSpeed : 1.0, 0.5), 2.0)
        self.skipSilence = store.bool(forKey: "skip_silence", in: .equalizerPrefs, default: false)
        self.spatial = store.bool(forKey: "spatial", in: .equalizerPrefs, default: false)

        let savedWidth = store.float(forKey: "spatial_width", in: .equalizerPrefs, default: SpatialBounds.defaultWidth)
        self.spatialWidth = min(max(savedWidth.isFinite ? savedWidth : SpatialBounds.defaultWidth, SpatialBounds.minWidth), SpatialBounds.maxWidth)
    }

    public func curve(for key: String) -> EqCurve {
        book.curve(for: key)
    }

    public func knownOutputs() -> [String] {
        var seen: Set<String> = []
        var ordered: [String] = []
        for candidate in [routeKey] + outputNames.keys.sorted() + book.keys.sorted() {
            if seen.insert(candidate).inserted {
                ordered.append(candidate)
            }
        }
        return ordered
    }

    public func noteRoute(key: String, displayName: String = "") {
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty && outputNames[key] != trimmedName {
            outputNames[key] = trimmedName
            store.setString(EqCodec.encodeNames(outputNames), forKey: Self.keyNames, in: .equalizerPrefs)
        }
        routeKey = key
        pushTuning()
    }

    public func setEnabled(_ on: Bool, forRoute key: String? = nil) {
        edit(routeKey: key ?? routeKey, save: true) { $0.withEnabled(on) }
    }

    public func setPreset(_ value: EqPreset, forRoute key: String? = nil) {
        edit(routeKey: key ?? routeKey, save: true) { $0.withPreset(value) }
    }

    public func setGain(band: Int, db: Float, forRoute key: String? = nil, save: Bool = true) {
        edit(routeKey: key ?? routeKey, save: save) { $0.withGain(band: band, db: db) }
    }

    public func setPreamp(_ db: Float, forRoute key: String? = nil, save: Bool = true) {
        edit(routeKey: key ?? routeKey, save: save) { $0.withPreamp(db) }
    }

    public func applyCurve(gains: [Float], preamp: Float, forRoute key: String? = nil) {
        edit(routeKey: key ?? routeKey, save: true) { $0.withCurve(gains: gains, preamp: preamp) }
    }

    public func reset(forRoute key: String? = nil) {
        edit(routeKey: key ?? routeKey, save: true) { $0.reset() }
    }

    public func forgetRoute(_ key: String) {
        let next = book.forgetting(key: key)
        guard next != book else { return }
        book = next
        if key == routeKey { pushTuning() }
        saveOverrides()
    }

    public func saveOverrides() {
        store.setString(EqCodec.encodeOverrides(book.overrides), forKey: Self.keyCurves, in: .equalizerPrefs)
    }

    @discardableResult
    public func saveUserPreset(name: String, gains: [Float], preamp: Float) -> EqUserPreset? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let preset = EqUserPreset(name: clean, gains: gains, preamp: preamp)
        userPresets.append(preset)
        store.setString(EqCodec.encodePresets(userPresets), forKey: Self.keyUserPresets, in: .equalizerPrefs)
        return preset
    }

    public func deleteUserPreset(id: String) {
        let filtered = userPresets.filter { $0.id != id }
        guard filtered.count != userPresets.count else { return }
        userPresets = filtered
        store.setString(EqCodec.encodePresets(userPresets), forKey: Self.keyUserPresets, in: .equalizerPrefs)
    }

    public func setSpeed(_ value: Float) {
        let clamped = min(max(value.isFinite ? value : 1.0, 0.5), 2.0)
        speed = clamped
        store.setFloat(clamped, forKey: "speed", in: .equalizerPrefs)
        onSpeedChanged?(clamped)
    }

    public func setSkipSilence(_ on: Bool) {
        skipSilence = on
        store.setBool(on, forKey: "skip_silence", in: .equalizerPrefs)
    }

    public func setSpatial(_ on: Bool) {
        spatial = on
        store.setBool(on, forKey: "spatial", in: .equalizerPrefs)
        pushTuning()
    }

    public func setSpatialWidth(_ value: Float, save: Bool = true) {
        let clamped = min(max(value.isFinite ? value : SpatialBounds.defaultWidth, SpatialBounds.minWidth), SpatialBounds.maxWidth)
        spatialWidth = clamped
        pushTuning()
        if save {
            store.setFloat(clamped, forKey: "spatial_width", in: .equalizerPrefs)
        }
    }

    private func edit(routeKey targetKey: String, save: Bool, _ transform: (EqCurve) -> EqCurve) {
        let next = book.editing(key: targetKey, transform)
        guard next != book else { return }
        book = next
        if targetKey == routeKey { pushTuning() }
        if save { saveOverrides() }
    }

    private func pushTuning() {
        onTuningChanged?(activeTuning, activeSpatialWidth)
    }
}

// MARK: - AudioEffectsPref (mirrors EffectPreset, BuiltInEffectPresets, AudioEffectsModel)

/// Named speed / pitch / reverb / karaoke combination matching Android `EffectPreset` JSON wire format.
public struct EffectPreset: Codable, Equatable, Identifiable, Sendable {
    public static let matchTolerance: Float = 0.005

    public let id: String
    public let name: String
    public let speed: Float
    public let pitch: Float
    public let reverb: Float
    public let karaoke: Float
    public let builtIn: Bool

    private enum CodingKeys: String, CodingKey {
        case id, name, speed, pitch, reverb, karaoke, builtIn
    }

    public init(
        id: String,
        name: String,
        speed: Float,
        pitch: Float,
        reverb: Float = 0,
        karaoke: Float = 0,
        builtIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.speed = speed
        self.pitch = pitch
        self.reverb = reverb
        self.karaoke = karaoke
        self.builtIn = builtIn
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.speed = try c.decode(Float.self, forKey: .speed)
        self.pitch = try c.decode(Float.self, forKey: .pitch)
        self.reverb = (try c.decodeIfPresent(Float.self, forKey: .reverb)) ?? 0
        self.karaoke = (try c.decodeIfPresent(Float.self, forKey: .karaoke)) ?? 0
        self.builtIn = (try c.decodeIfPresent(Bool.self, forKey: .builtIn)) ?? false
    }

    public func matches(speed: Float, pitch: Float, reverb: Float, karaoke: Float) -> Bool {
        abs(self.speed - speed) < Self.matchTolerance
            && abs(self.pitch - pitch) < Self.matchTolerance
            && abs(self.reverb - reverb) < Self.matchTolerance
            && abs(self.karaoke - karaoke) < Self.matchTolerance
    }
}

/// Callback sink notified whenever live audio effect values change.
@MainActor
public protocol AudioEffectsSink: AnyObject {
    func audioEffectsDidChangeSpeed(_ speed: Float)
    func audioEffectsDidChange(speed: Float, pitch: Float, reverb: Float, karaoke: Float)
}

/// Reactive audio effects model (speed, pitch, reverb, karaoke, built-in + custom presets)
/// persisting to Android-compatible `audio_effects` keys with load-before-write semantics.
@MainActor
public final class AudioEffectsPref: ObservableObject {
    public static let speedMin: Float = 0.5
    public static let speedMax: Float = 2.0
    public static let pitchMin: Float = 0.5
    public static let pitchMax: Float = 2.0

    public static let originalID = "original"
    public static let slowedID = "slowed"
    public static let spedUpID = "sped_up"

    public static let builtInPresets: [EffectPreset] = [
        EffectPreset(id: originalID, name: "Original", speed: 1.0, pitch: 1.0, reverb: 0.0, builtIn: true),
        EffectPreset(id: slowedID, name: "Slowed + Reverb", speed: 0.85, pitch: 0.92, reverb: 0.55, builtIn: true),
        EffectPreset(id: spedUpID, name: "Sped Up", speed: 1.25, pitch: 1.25, reverb: 0.0, builtIn: true),
    ]

    public static let keyPitch = "pitch"
    public static let keyReverb = "reverb"
    public static let keyKaraoke = "karaoke"
    public static let keyPresets = "presets"

    public let store: PreferenceStore
    public weak var sink: (any AudioEffectsSink)?

    @Published public private(set) var speed: Float
    @Published public private(set) var pitch: Float
    @Published public private(set) var reverb: Float
    @Published public private(set) var karaoke: Float
    @Published public private(set) var presets: [EffectPreset]

    private var customPresets: [EffectPreset]

    public var isOriginal: Bool {
        speed == 1.0 && pitch == 1.0 && reverb == 0.0 && karaoke == 0.0
    }

    public init(
        store: PreferenceStore,
        initialSpeed: Float? = nil,
        sink: (any AudioEffectsSink)? = nil
    ) {
        self.store = store
        self.sink = sink

        let resolvedSpeed = initialSpeed ?? store.float(forKey: "speed", in: .equalizerPrefs, default: 1.0)
        let loadedCustom = Self.loadCustomPresets(from: store)

        self.speed = Self.snap(resolvedSpeed, min: Self.speedMin, max: Self.speedMax)
        self.pitch = Self.snap(store.float(forKey: Self.keyPitch, in: .audioEffects, default: 1.0), min: Self.pitchMin, max: Self.pitchMax)
        self.reverb = Self.snap(store.float(forKey: Self.keyReverb, in: .audioEffects, default: 0.0), min: 0.0, max: 1.0)
        self.karaoke = Self.snap(store.float(forKey: Self.keyKaraoke, in: .audioEffects, default: 0.0), min: 0.0, max: 1.0)
        self.customPresets = loadedCustom
        self.presets = Self.builtInPresets + loadedCustom
    }

    /// Converts a pitch ratio (`0.5...2.0`) to semitones (`-12...+12`).
    public static func semitones(forPitch pitch: Float) -> Float {
        let safe = max(0.01, Double(pitch))
        return Float(12.0 * log(safe) / log(2.0))
    }

    public func setSpeed(_ value: Float) {
        update(speed: Self.snap(value, min: Self.speedMin, max: Self.speedMax))
    }

    public func setPitch(_ value: Float) {
        update(pitch: Self.snap(value, min: Self.pitchMin, max: Self.pitchMax))
    }

    public func setReverb(_ value: Float) {
        update(reverb: Self.snap(value, min: 0.0, max: 1.0))
    }

    public func setKaraoke(_ value: Float) {
        update(karaoke: Self.snap(value, min: 0.0, max: 1.0))
    }

    /// Updates `speed` from an external source (e.g. `EqualizerPref`) without echoing back to `sink`.
    public func noteSpeed(_ value: Float) {
        speed = Self.snap(value, min: Self.speedMin, max: Self.speedMax)
    }

    public func applyPreset(_ preset: EffectPreset) {
        update(
            speed: Self.snap(preset.speed, min: Self.speedMin, max: Self.speedMax),
            pitch: Self.snap(preset.pitch, min: Self.pitchMin, max: Self.pitchMax),
            reverb: Self.snap(preset.reverb, min: 0.0, max: 1.0),
            karaoke: Self.snap(preset.karaoke, min: 0.0, max: 1.0)
        )
    }

    @discardableResult
    public func applyPreset(id: String) -> Bool {
        guard let found = presets.first(where: { $0.id == id }) else { return false }
        applyPreset(found)
        return true
    }

    @discardableResult
    public func savePreset(name: String) -> EffectPreset {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = String((trimmed.isEmpty ? "Custom" : trimmed).prefix(40))
        let preset = EffectPreset(
            id: UUID().uuidString,
            name: label,
            speed: speed,
            pitch: pitch,
            reverb: reverb,
            karaoke: karaoke,
            builtIn: false
        )
        customPresets.append(preset)
        persistCustomPresets()
        return preset
    }

    public func deletePreset(id: String) {
        let filtered = customPresets.filter { $0.id != id }
        guard filtered.count != customPresets.count else { return }
        customPresets = filtered
        persistCustomPresets()
    }

    public func reset() {
        update(speed: 1.0, pitch: 1.0, reverb: 0.0, karaoke: 0.0)
    }

    private func update(
        speed newSpeed: Float? = nil,
        pitch newPitch: Float? = nil,
        reverb newReverb: Float? = nil,
        karaoke newKaraoke: Float? = nil
    ) {
        let targetSpeed = newSpeed ?? speed
        let targetPitch = newPitch ?? pitch
        let targetReverb = newReverb ?? reverb
        let targetKaraoke = newKaraoke ?? karaoke

        let speedChanged = targetSpeed != speed
        let pitchChanged = targetPitch != pitch
        let reverbChanged = targetReverb != reverb
        let karaokeChanged = targetKaraoke != karaoke
        guard speedChanged || pitchChanged || reverbChanged || karaokeChanged else { return }

        speed = targetSpeed
        pitch = targetPitch
        reverb = targetReverb
        karaoke = targetKaraoke

        if pitchChanged { store.setFloat(targetPitch, forKey: Self.keyPitch, in: .audioEffects) }
        if reverbChanged { store.setFloat(targetReverb, forKey: Self.keyReverb, in: .audioEffects) }
        if karaokeChanged { store.setFloat(targetKaraoke, forKey: Self.keyKaraoke, in: .audioEffects) }
        if speedChanged { sink?.audioEffectsDidChangeSpeed(targetSpeed) }
        sink?.audioEffectsDidChange(speed: targetSpeed, pitch: targetPitch, reverb: targetReverb, karaoke: targetKaraoke)
    }

    private func persistCustomPresets() {
        presets = Self.builtInPresets + customPresets
        if let data = try? JSONEncoder().encode(customPresets),
           let json = String(data: data, encoding: .utf8) {
            store.setString(json, forKey: Self.keyPresets, in: .audioEffects)
        }
    }

    private static func loadCustomPresets(from store: PreferenceStore) -> [EffectPreset] {
        guard let raw = store.string(forKey: keyPresets, in: .audioEffects),
              let data = raw.data(using: .utf8),
              let array = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else {
            return []
        }
        let decoder = JSONDecoder()
        return array.compactMap { element -> EffectPreset? in
            guard JSONSerialization.isValidJSONObject(element),
                  let entryData = try? JSONSerialization.data(withJSONObject: element),
                  let preset = try? decoder.decode(EffectPreset.self, from: entryData),
                  !preset.builtIn,
                  !preset.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            return preset
        }
    }

    private static func snap(_ value: Float, min lower: Float, max upper: Float) -> Float {
        let clamped = value.isFinite ? min(max(value, lower), upper) : lower
        return (clamped * 100.0).rounded() / 100.0
    }
}
