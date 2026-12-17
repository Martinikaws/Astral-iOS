// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: data/preferences/*, data/AppStorage.kt (cache size),
// data/DataSaver.kt (switch), data/local/LibraryOrder.kt (sort/order),
// automix/AutoMix.kt (settings keys), and pass/PassAndroid.kt (preference filter/export).

import Combine
import Foundation

// MARK: - Preference Suites & Pass Interop Types

/// Logical preference buckets matching Android `SharedPreferences` file names so
/// cross-device `:pass` export/import payloads remain compatible between Android and iOS.
public enum PreferenceSuite: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case settingsPrefs = "settings_prefs"
    case myspotiPrefs = "myspoti_prefs"
    case losslessPref = "LosslessPref"
    case equalizerPrefs = "equalizer_prefs"
    case audioEffects = "audio_effects"
    case sponsorBlock = "sponsorblock"
    case libraryPrefs = "library_prefs"
    case libraryOrder = "library_order"
    case podcastState = "podcast_state"
    case hiddenSongs = "HiddenSongs"
    case recentItems = "RecentItems"
    case libraryCache = "LibraryCache"
    case libraryOutbox = "library_outbox"

    /// Whether this suite is included in cross-device `:pass` exports (mirrors `PassAndroid.sent`).
    public var isExportableInPass: Bool {
        switch self {
        case .recentItems, .libraryOutbox, .libraryCache:
            return false
        default:
            return true
        }
    }

    /// Keys within a suite that stay device-local and are never overwritten by `:pass` import
    /// (mirrors `PassAndroid.OWN_KEYS`).
    public var deviceLocalKeys: Set<String> {
        switch self {
        case .myspotiPrefs:
            return ["SetupDone", "LoggedIn", "active_storage_account"]
        default:
            return []
        }
    }
}

/// Typed preference value matching Android `PassPref(t, v, set)` JSON wire format.
public enum PassPrefValue: Equatable, Sendable {
    case bool(Bool)
    case int(Int)
    case int64(Int64)
    case float(Float)
    case string(String)
    case stringSet([String])

    public var typeTag: String {
        switch self {
        case .bool: return "b"
        case .int: return "i"
        case .int64: return "l"
        case .float: return "f"
        case .string: return "s"
        case .stringSet: return "ss"
        }
    }
}

extension PassPrefValue: Codable {
    private enum CodingKeys: String, CodingKey {
        case t
        case v
        case set
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let tag = try c.decode(String.self, forKey: .t)
        let raw = (try? c.decodeIfPresent(String.self, forKey: .v)) ?? ""
        switch tag {
        case "b":
            self = .bool(raw.lowercased() == "true")
        case "i":
            guard let parsed = Int(raw) else {
                throw DecodingError.dataCorruptedError(forKey: .v, in: c, debugDescription: "Invalid Int: \(raw)")
            }
            self = .int(parsed)
        case "l":
            guard let parsed = Int64(raw) else {
                throw DecodingError.dataCorruptedError(forKey: .v, in: c, debugDescription: "Invalid Int64: \(raw)")
            }
            self = .int64(parsed)
        case "f":
            guard let parsed = Float(raw) else {
                throw DecodingError.dataCorruptedError(forKey: .v, in: c, debugDescription: "Invalid Float: \(raw)")
            }
            self = .float(parsed)
        case "s":
            self = .string(raw)
        case "ss":
            let items = (try? c.decodeIfPresent([String].self, forKey: .set)) ?? []
            self = .stringSet(items)
        default:
            throw DecodingError.dataCorruptedError(forKey: .t, in: c, debugDescription: "Unknown PassPref type tag: \(tag)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(typeTag, forKey: .t)
        switch self {
        case .bool(let v):
            try c.encode(v ? "true" : "false", forKey: .v)
        case .int(let v):
            try c.encode(String(v), forKey: .v)
        case .int64(let v):
            try c.encode(String(v), forKey: .v)
        case .float(let v):
            try c.encode(String(v), forKey: .v)
        case .string(let v):
            try c.encode(v, forKey: .v)
        case .stringSet(let items):
            try c.encode(items, forKey: .set)
        }
    }
}

// MARK: - Low-Level Key-Value PreferenceStore Protocol

/// Thread-safe suite-scoped key-value persistence backing `AppSettings` and feature modules.
public protocol PreferenceStore: AnyObject, Sendable {
    func bool(forKey key: String, in suite: PreferenceSuite, default defaultValue: Bool) -> Bool
    func setBool(_ value: Bool, forKey key: String, in suite: PreferenceSuite)

    func int(forKey key: String, in suite: PreferenceSuite, default defaultValue: Int) -> Int
    func setInt(_ value: Int, forKey key: String, in suite: PreferenceSuite)

    func int64(forKey key: String, in suite: PreferenceSuite, default defaultValue: Int64) -> Int64
    func setInt64(_ value: Int64, forKey key: String, in suite: PreferenceSuite)

    func float(forKey key: String, in suite: PreferenceSuite, default defaultValue: Float) -> Float
    func setFloat(_ value: Float, forKey key: String, in suite: PreferenceSuite)

    func string(forKey key: String, in suite: PreferenceSuite) -> String?
    func setString(_ value: String?, forKey key: String, in suite: PreferenceSuite)

    func stringSet(forKey key: String, in suite: PreferenceSuite) -> Set<String>
    func setStringSet(_ value: Set<String>, forKey key: String, in suite: PreferenceSuite)

    func contains(key: String, in suite: PreferenceSuite) -> Bool
    func removeValue(forKey key: String, in suite: PreferenceSuite)
    func allValues(in suite: PreferenceSuite) -> [String: PassPrefValue]
    func removeAll(in suite: PreferenceSuite)
}

/// Default profile identifier matching Android `AccountList.DEFAULT_PROFILE`.
public enum ProfileScope {
    public static let defaultProfile = "Default"
}

public extension PreferenceStore {
    /// Computes a per-account key (`base` for Default profile, else `base@profile`),
    /// matching Android `ProfilePrefs.key`.
    func scopedKey(_ base: String, profile: String) -> String {
        let trimmed = profile.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == ProfileScope.defaultProfile {
            return base
        }
        return "\(base)@\(trimmed)"
    }

    /// Reads a profile-scoped string, falling back to the base (Default account) key if unset.
    func profileString(forKey base: String, profile: String, in suite: PreferenceSuite) -> String? {
        let k = scopedKey(base, profile: profile)
        if k != base, contains(key: k, in: suite) {
            return string(forKey: k, in: suite)
        }
        return string(forKey: base, in: suite)
    }

    /// Reads a profile-scoped Bool, falling back to the base (Default account) key if unset.
    func profileBool(forKey base: String, profile: String, in suite: PreferenceSuite, default defaultValue: Bool) -> Bool {
        let k = scopedKey(base, profile: profile)
        if k != base, contains(key: k, in: suite) {
            return bool(forKey: k, in: suite, default: defaultValue)
        }
        return bool(forKey: base, in: suite, default: defaultValue)
    }

    /// Exports all transferable suites and keys as an Android-compatible `:pass` `prefs` dictionary.
    func exportTransferablePreferences() -> [String: [String: PassPrefValue]] {
        var result: [String: [String: PassPrefValue]] = [:]
        for suite in PreferenceSuite.allCases where suite.isExportableInPass {
            let localKeys = suite.deviceLocalKeys
            let filtered = allValues(in: suite).filter { !localKeys.contains($0.key) }
            if !filtered.isEmpty {
                result[suite.rawValue] = filtered
            }
        }
        return result
    }

    /// Applies an imported `:pass` `prefs` dictionary, skipping unknown suites, non-exportable suites,
    /// and device-local keys.
    func applyTransferablePreferences(_ incoming: [String: [String: PassPrefValue]]) {
        for (suiteName, entries) in incoming {
            guard let suite = PreferenceSuite(rawValue: suiteName), suite.isExportableInPass else {
                continue
            }
            let localKeys = suite.deviceLocalKeys
            for (key, value) in entries where !localKeys.contains(key) {
                switch value {
                case .bool(let v): setBool(v, forKey: key, in: suite)
                case .int(let v): setInt(v, forKey: key, in: suite)
                case .int64(let v): setInt64(v, forKey: key, in: suite)
                case .float(let v): setFloat(v, forKey: key, in: suite)
                case .string(let v): setString(v, forKey: key, in: suite)
                case .stringSet(let v): setStringSet(Set(v), forKey: key, in: suite)
                }
            }
        }
    }
}

// MARK: - UserDefaults Implementation

/// `PreferenceStore` backed by `UserDefaults`, tracking exact value type tags per suite so
/// `allValues(in:)` preserves `b`/`i`/`l`/`f`/`s`/`ss` distinctions for `:pass` export.
public final class UserDefaultsPreferenceStore: PreferenceStore, @unchecked Sendable {
    private let defaults: UserDefaults
    private let keyPrefix: String
    private let lock = NSLock()

    public init(userDefaults: UserDefaults = .standard, keyPrefix: String = "astral.pref") {
        self.defaults = userDefaults
        self.keyPrefix = keyPrefix
    }

    private func storageKey(_ key: String, in suite: PreferenceSuite) -> String {
        "\(keyPrefix).\(suite.rawValue).\(key)"
    }

    private func typeRegistryKey(for suite: PreferenceSuite) -> String {
        "\(keyPrefix).__types.\(suite.rawValue)"
    }

    private func readTypeRegistryLocked(for suite: PreferenceSuite) -> [String: String] {
        (defaults.dictionary(forKey: typeRegistryKey(for: suite)) as? [String: String]) ?? [:]
    }

    private func recordTypeLocked(_ tag: String?, forKey key: String, in suite: PreferenceSuite) {
        var registry = readTypeRegistryLocked(for: suite)
        if let tag {
            registry[key] = tag
        } else {
            registry.removeValue(forKey: key)
        }
        defaults.set(registry, forKey: typeRegistryKey(for: suite))
    }

    public func bool(forKey key: String, in suite: PreferenceSuite, default defaultValue: Bool) -> Bool {
        lock.withSync {
            let fullKey = storageKey(key, in: suite)
            guard defaults.object(forKey: fullKey) != nil else { return defaultValue }
            return defaults.bool(forKey: fullKey)
        }
    }

    public func setBool(_ value: Bool, forKey key: String, in suite: PreferenceSuite) {
        lock.withSync {
            defaults.set(value, forKey: storageKey(key, in: suite))
            recordTypeLocked("b", forKey: key, in: suite)
        }
    }

    public func int(forKey key: String, in suite: PreferenceSuite, default defaultValue: Int) -> Int {
        lock.withSync {
            let fullKey = storageKey(key, in: suite)
            guard let number = defaults.object(forKey: fullKey) as? NSNumber else { return defaultValue }
            return number.intValue
        }
    }

    public func setInt(_ value: Int, forKey key: String, in suite: PreferenceSuite) {
        lock.withSync {
            defaults.set(value, forKey: storageKey(key, in: suite))
            recordTypeLocked("i", forKey: key, in: suite)
        }
    }

    public func int64(forKey key: String, in suite: PreferenceSuite, default defaultValue: Int64) -> Int64 {
        lock.withSync {
            let fullKey = storageKey(key, in: suite)
            guard let number = defaults.object(forKey: fullKey) as? NSNumber else { return defaultValue }
            return number.int64Value
        }
    }

    public func setInt64(_ value: Int64, forKey key: String, in suite: PreferenceSuite) {
        lock.withSync {
            defaults.set(NSNumber(value: value), forKey: storageKey(key, in: suite))
            recordTypeLocked("l", forKey: key, in: suite)
        }
    }

    public func float(forKey key: String, in suite: PreferenceSuite, default defaultValue: Float) -> Float {
        lock.withSync {
            let fullKey = storageKey(key, in: suite)
            guard let number = defaults.object(forKey: fullKey) as? NSNumber else { return defaultValue }
            return number.floatValue
        }
    }

    public func setFloat(_ value: Float, forKey key: String, in suite: PreferenceSuite) {
        lock.withSync {
            defaults.set(value, forKey: storageKey(key, in: suite))
            recordTypeLocked("f", forKey: key, in: suite)
        }
    }

    public func string(forKey key: String, in suite: PreferenceSuite) -> String? {
        lock.withSync {
            defaults.string(forKey: storageKey(key, in: suite))
        }
    }

    public func setString(_ value: String?, forKey key: String, in suite: PreferenceSuite) {
        lock.withSync {
            let fullKey = storageKey(key, in: suite)
            if let value {
                defaults.set(value, forKey: fullKey)
                recordTypeLocked("s", forKey: key, in: suite)
            } else {
                defaults.removeObject(forKey: fullKey)
                recordTypeLocked(nil, forKey: key, in: suite)
            }
        }
    }

    public func stringSet(forKey key: String, in suite: PreferenceSuite) -> Set<String> {
        lock.withSync {
            let array = defaults.stringArray(forKey: storageKey(key, in: suite)) ?? []
            return Set(array)
        }
    }

    public func setStringSet(_ value: Set<String>, forKey key: String, in suite: PreferenceSuite) {
        lock.withSync {
            defaults.set(Array(value).sorted(), forKey: storageKey(key, in: suite))
            recordTypeLocked("ss", forKey: key, in: suite)
        }
    }

    public func contains(key: String, in suite: PreferenceSuite) -> Bool {
        lock.withSync {
            defaults.object(forKey: storageKey(key, in: suite)) != nil
        }
    }

    public func removeValue(forKey key: String, in suite: PreferenceSuite) {
        lock.withSync {
            defaults.removeObject(forKey: storageKey(key, in: suite))
            recordTypeLocked(nil, forKey: key, in: suite)
        }
    }

    public func allValues(in suite: PreferenceSuite) -> [String: PassPrefValue] {
        lock.withSync {
            let registry = readTypeRegistryLocked(for: suite)
            var result: [String: PassPrefValue] = [:]
            for (key, tag) in registry {
                let fullKey = storageKey(key, in: suite)
                guard defaults.object(forKey: fullKey) != nil else { continue }
                switch tag {
                case "b":
                    result[key] = .bool(defaults.bool(forKey: fullKey))
                case "i":
                    if let num = defaults.object(forKey: fullKey) as? NSNumber {
                        result[key] = .int(num.intValue)
                    }
                case "l":
                    if let num = defaults.object(forKey: fullKey) as? NSNumber {
                        result[key] = .int64(num.int64Value)
                    }
                case "f":
                    if let num = defaults.object(forKey: fullKey) as? NSNumber {
                        result[key] = .float(num.floatValue)
                    }
                case "s":
                    if let s = defaults.string(forKey: fullKey) {
                        result[key] = .string(s)
                    }
                case "ss":
                    if let arr = defaults.stringArray(forKey: fullKey) {
                        result[key] = .stringSet(arr)
                    }
                default:
                    break
                }
            }
            return result
        }
    }

    public func removeAll(in suite: PreferenceSuite) {
        lock.withSync {
            let registry = readTypeRegistryLocked(for: suite)
            for key in registry.keys {
                defaults.removeObject(forKey: storageKey(key, in: suite))
            }
            defaults.removeObject(forKey: typeRegistryKey(for: suite))
        }
    }
}

// MARK: - In-Memory Implementation (Tests & Previews)

/// Thread-safe in-memory `PreferenceStore` for unit tests and SwiftUI previews.
public final class InMemoryPreferenceStore: PreferenceStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [PreferenceSuite: [String: PassPrefValue]] = [:]

    public init() {}

    public func bool(forKey key: String, in suite: PreferenceSuite, default defaultValue: Bool) -> Bool {
        lock.withSync {
            guard case .bool(let v) = storage[suite]?[key] else { return defaultValue }
            return v
        }
    }

    public func setBool(_ value: Bool, forKey key: String, in suite: PreferenceSuite) {
        lock.withSync { storage[suite, default: [:]][key] = .bool(value) }
    }

    public func int(forKey key: String, in suite: PreferenceSuite, default defaultValue: Int) -> Int {
        lock.withSync {
            guard case .int(let v) = storage[suite]?[key] else { return defaultValue }
            return v
        }
    }

    public func setInt(_ value: Int, forKey key: String, in suite: PreferenceSuite) {
        lock.withSync { storage[suite, default: [:]][key] = .int(value) }
    }

    public func int64(forKey key: String, in suite: PreferenceSuite, default defaultValue: Int64) -> Int64 {
        lock.withSync {
            guard case .int64(let v) = storage[suite]?[key] else { return defaultValue }
            return v
        }
    }

    public func setInt64(_ value: Int64, forKey key: String, in suite: PreferenceSuite) {
        lock.withSync { storage[suite, default: [:]][key] = .int64(value) }
    }

    public func float(forKey key: String, in suite: PreferenceSuite, default defaultValue: Float) -> Float {
        lock.withSync {
            guard case .float(let v) = storage[suite]?[key] else { return defaultValue }
            return v
        }
    }

    public func setFloat(_ value: Float, forKey key: String, in suite: PreferenceSuite) {
        lock.withSync { storage[suite, default: [:]][key] = .float(value) }
    }

    public func string(forKey key: String, in suite: PreferenceSuite) -> String? {
        lock.withSync {
            guard case .string(let v) = storage[suite]?[key] else { return nil }
            return v
        }
    }

    public func setString(_ value: String?, forKey key: String, in suite: PreferenceSuite) {
        lock.withSync {
            if let value {
                storage[suite, default: [:]][key] = .string(value)
            } else {
                storage[suite]?.removeValue(forKey: key)
            }
        }
    }

    public func stringSet(forKey key: String, in suite: PreferenceSuite) -> Set<String> {
        lock.withSync {
            guard case .stringSet(let arr) = storage[suite]?[key] else { return [] }
            return Set(arr)
        }
    }

    public func setStringSet(_ value: Set<String>, forKey key: String, in suite: PreferenceSuite) {
        lock.withSync { storage[suite, default: [:]][key] = .stringSet(Array(value).sorted()) }
    }

    public func contains(key: String, in suite: PreferenceSuite) -> Bool {
        lock.withSync { storage[suite]?[key] != nil }
    }

    public func removeValue(forKey key: String, in suite: PreferenceSuite) {
        lock.withSync { _ = storage[suite]?.removeValue(forKey: key) }
    }

    public func allValues(in suite: PreferenceSuite) -> [String: PassPrefValue] {
        lock.withSync { storage[suite] ?? [:] }
    }

    public func removeAll(in suite: PreferenceSuite) {
        lock.withSync { _ = storage.removeValue(forKey: suite) }
    }
}

// MARK: - Typed Setting Models (Mirrors Android data/preferences/*)

/// Unified app Looks (mirrors Android `LookPref.Look`).
public enum AppLook: String, CaseIterable, Codable, Equatable, Sendable {
    case classic = "CLASSIC"
    case immersive = "IMMERSIVE"
    case spotifusion = "SPOTIFUSION"
    case glassify = "GLASSIFY"
    case liquidMusic = "LIQUID_MUSIC"
    case starryNight = "STARRY_NIGHT"
    case cupertino = "CUPERTINO"
    case squared = "SQUARED"

    public var key: String {
        switch self {
        case .classic: return "classic"
        case .immersive: return "immersive"
        case .spotifusion: return "spotifusion"
        case .glassify: return "glassify"
        case .liquidMusic: return "liquid_music"
        case .starryNight: return "starry_night"
        case .cupertino: return "cupertino"
        case .squared: return "squared"
        }
    }

    public var isImmersive: Bool {
        switch self {
        case .immersive, .glassify, .liquidMusic, .starryNight, .cupertino, .squared:
            return true
        case .classic, .spotifusion:
            return false
        }
    }

    public static func fromKey(_ raw: String?) -> AppLook {
        guard let raw else { return .classic }
        let norm = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch norm {
        case "classic", "astral_basic", "orpheon_basic": return .classic
        case "immersive", "astral_interactive", "orpheon_glass": return .immersive
        case "spotifusion", "spotifusion_1_1": return .spotifusion
        case "glassify": return .glassify
        case "liquid_music", "liquidmusic": return .liquidMusic
        case "starry_night", "starrynight": return .starryNight
        case "cupertino", "apple_music_style": return .cupertino
        case "squared": return .squared
        default:
            return Self.allCases.first { $0.rawValue.lowercased() == norm || $0.key == norm } ?? .classic
        }
    }
}

public enum PageStyle: String, CaseIterable, Codable, Equatable, Sendable {
    case orpheonBasic = "ORPHEON_BASIC"
    case orpheonGlass = "ORPHEON_GLASS"
    case spotifusion = "SPOTIFUSION"

    public static func forLook(_ look: AppLook) -> PageStyle {
        switch look {
        case .classic: return .orpheonBasic
        case .spotifusion: return .spotifusion
        case .immersive, .glassify, .liquidMusic, .starryNight, .cupertino, .squared:
            return .orpheonGlass
        }
    }
}

/// User-selectable visual performance tier override (mirrors Android `PerformanceOverride`).
public enum VisualPerformanceOverride: String, CaseIterable, Codable, Equatable, Sendable {
    case auto = "auto"
    case full = "full"
    case reduced = "reduced"

    public static func of(_ raw: String?) -> VisualPerformanceOverride {
        guard let raw else { return .auto }
        return VisualPerformanceOverride(rawValue: raw.lowercased()) ?? .auto
    }
}

public enum AstralThemeMode: String, CaseIterable, Codable, Equatable, Sendable {
    case starryNight = "STARRY_NIGHT"
    case glassify = "GLASSIFY"
    case liquidMusic = "LIQUID_MUSIC"

    public static func synced(from look: AppLook) -> AstralThemeMode {
        switch look {
        case .glassify: return .glassify
        case .liquidMusic, .cupertino, .squared: return .liquidMusic
        case .classic, .immersive, .spotifusion, .starryNight: return .starryNight
        }
    }
}

public enum SpicyThemePreset: String, CaseIterable, Codable, Equatable, Sendable {
    case astralDefault = "ASTRAL_DEFAULT"
    case starryGold = "STARRY_GOLD"
    case neonRose = "NEON_ROSE"
    case midnightCyan = "MIDNIGHT_CYAN"
    case sunsetAmber = "SUNSET_AMBER"
    case monochromeFrost = "MONOCHROME_FROST"
}

public enum SpicyBackgroundType: String, CaseIterable, Codable, Equatable, Sendable {
    case `default` = "default"
    case legacy = "legacy"
    case auto = "auto"
    case artistHeader = "artist_header"
    case coverArt = "cover_art"
    case color = "color"
    case custom = "custom"
}

public struct SpicyBackgroundSettings: Equatable, Sendable {
    public static let defaultDynamicBlur = 60
    public static let maxDynamicBlur = 100
    public static let defaultImageBlur = 20
    public static let maxImageBlur = 67
    public static let defaultCustomColor: UInt32 = 0xFF1B1B2F

    public var renderer: Bool
    public var type: SpicyBackgroundType
    public var dynamicBlur: Int
    public var imageBlur: Int
    public var still: Bool
    public var beatReactive: Bool
    public var customColor: UInt32

    public var activeBlur: Int {
        type == .default ? dynamicBlur : imageBlur
    }

    public var maxBlur: Int {
        type == .default ? Self.maxDynamicBlur : Self.maxImageBlur
    }

    public init(
        renderer: Bool = true,
        type: SpicyBackgroundType = .default,
        dynamicBlur: Int = SpicyBackgroundSettings.defaultDynamicBlur,
        imageBlur: Int = SpicyBackgroundSettings.defaultImageBlur,
        still: Bool = false,
        beatReactive: Bool = false,
        customColor: UInt32 = SpicyBackgroundSettings.defaultCustomColor
    ) {
        self.renderer = renderer
        self.type = type
        self.dynamicBlur = min(max(dynamicBlur, 0), Self.maxDynamicBlur)
        self.imageBlur = min(max(imageBlur, 0), Self.maxImageBlur)
        self.still = still
        self.beatReactive = beatReactive
        self.customColor = customColor | 0xFF000000
    }
}

public enum StreamingQuality: String, CaseIterable, Codable, Equatable, Sendable {
    case auto = "auto"
    case low = "low"
    case normal = "normal"
    case high = "high"
    case veryHigh = "very_high"

    public static func of(_ level: String?) -> StreamingQuality {
        guard let level else { return .auto }
        return StreamingQuality(rawValue: level) ?? .auto
    }
}

public enum DownloadQuality: String, CaseIterable, Codable, Equatable, Sendable {
    case off = "OFF"
    case small = "SMALL"
    case cd = "CD"
    case hiRes = "HI_RES"
    case ask = "ASK"
}

public enum TransitionMode: String, CaseIterable, Codable, Equatable, Sendable {
    case off = "OFF"
    case crossfade = "CROSSFADE"
    case automix = "AUTOMIX"
}

public enum ScreenOrientationMode: String, CaseIterable, Codable, Equatable, Sendable {
    case portrait = "portrait"
    case auto = "auto"
    case landscape = "landscape"
}

public enum LibrarySortOrder: String, CaseIterable, Codable, Equatable, Sendable {
    case custom = "CUSTOM"
    case recents = "RECENTS"
    case recentlyAdded = "RECENTLY_ADDED"
    case alphabetical = "ALPHABETICAL"
    case creator = "CREATOR"
}

public struct SponsorBlockSettings: Equatable, Sendable {
    public var enabled: Bool
    public var sponsor: Bool
    public var selfPromo: Bool
    public var introOutro: Bool
    public var interaction: Bool

    public var activeCategories: Set<String> {
        guard enabled else { return [] }
        var categories: Set<String> = []
        if sponsor { categories.insert("sponsor") }
        if selfPromo { categories.insert("selfpromo") }
        if introOutro {
            categories.insert("intro")
            categories.insert("outro")
        }
        if interaction { categories.insert("interaction") }
        return categories
    }

    public init(
        enabled: Bool = false,
        sponsor: Bool = true,
        selfPromo: Bool = false,
        introOutro: Bool = false,
        interaction: Bool = false
    ) {
        self.enabled = enabled
        self.sponsor = sponsor
        self.selfPromo = selfPromo
        self.introOutro = introOutro
        self.interaction = interaction
    }
}

public enum LyricsSourceCatalog {
    public static let defaultOn: [String] = ["unison", "lrcmux"]
    public static let optIn: [String] = ["qq", "kuwo", "rmm"]
    public static let all: [String] = defaultOn + optIn
}

/// Hidden song metadata stored under `HiddenSongs.songs` (matches Android JSON keys, including
/// optional 30-day snooze timestamp `until` in epoch milliseconds; `0` means permanently hidden).
public struct HiddenSong: Codable, Equatable, Identifiable, Sendable {
    public static let thirtyDaysMs: Int64 = 30 * 24 * 60 * 60 * 1_000

    public let id: String
    public let title: String
    public let artist: String
    public let cover: String
    public let snoozedUntilMs: Int64

    /// Returns `true` when this entry is permanently hidden (`snoozedUntilMs == 0`) or its snooze
    /// window has not yet expired at `nowMs`.
    public func isActive(atMs nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> Bool {
        snoozedUntilMs == 0 || nowMs < snoozedUntilMs
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case artist
        case cover
        case snoozedUntilMs = "until"
    }

    public init(
        id: String,
        title: String,
        artist: String,
        cover: String = "",
        snoozedUntilMs: Int64 = 0
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.cover = cover
        self.snoozedUntilMs = max(0, snoozedUntilMs)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        self.artist = (try? c.decodeIfPresent(String.self, forKey: .artist)) ?? ""
        self.cover = (try? c.decodeIfPresent(String.self, forKey: .cover)) ?? ""
        self.snoozedUntilMs = max(0, (try? c.decodeIfPresent(Int64.self, forKey: .snoozedUntilMs)) ?? 0)
    }
}

/// Recent search entry stored under `RecentItems.items` (matches Android `RecentItem` JSON keys).
public struct RecentSearchItem: Codable, Equatable, Sendable {
    public let type: String // "song" | "artist" | "album" | "show"
    public let key: String
    public let name: String
    public let singer: String
    public let image: String
    public let songId: Int
    public let songAlbum: String
    public let songUrl: String
    public let spotifyTrackId: String
    public let explicit: Bool
    public let durationMs: Int

    private enum CodingKeys: String, CodingKey {
        case type
        case key
        case name
        case singer
        case image
        case songId
        case songAlbum
        case songUrl
        case spotifyTrackId
        case explicit
        case durationMs
    }

    public init(
        type: String,
        key: String,
        name: String,
        singer: String = "",
        image: String = "",
        songId: Int = -1,
        songAlbum: String = "",
        songUrl: String = "",
        spotifyTrackId: String = "",
        explicit: Bool = false,
        durationMs: Int = 0
    ) {
        self.type = type
        self.key = key
        self.name = name
        self.singer = singer
        self.image = image
        self.songId = songId
        self.songAlbum = songAlbum
        self.songUrl = songUrl
        self.spotifyTrackId = spotifyTrackId
        self.explicit = explicit
        self.durationMs = durationMs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.type = (try? c.decodeIfPresent(String.self, forKey: .type)) ?? ""
        self.key = try c.decode(String.self, forKey: .key)
        self.name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        self.singer = (try? c.decodeIfPresent(String.self, forKey: .singer)) ?? ""
        self.image = (try? c.decodeIfPresent(String.self, forKey: .image)) ?? ""
        self.songId = (try? c.decodeIfPresent(Int.self, forKey: .songId)) ?? -1
        self.songAlbum = (try? c.decodeIfPresent(String.self, forKey: .songAlbum)) ?? ""
        self.songUrl = (try? c.decodeIfPresent(String.self, forKey: .songUrl)) ?? ""
        self.spotifyTrackId = (try? c.decodeIfPresent(String.self, forKey: .spotifyTrackId)) ?? ""
        self.explicit = (try? c.decodeIfPresent(Bool.self, forKey: .explicit)) ?? false
        self.durationMs = (try? c.decodeIfPresent(Int.self, forKey: .durationMs)) ?? 0
    }
}

// MARK: - Reactive Typed Settings Facade (AppSettings)

/// Typed, reactive settings manager backed by any `PreferenceStore`.
/// Preserves Android suite and key names for 1:1 cross-device `:pass` compatibility.
public final class AppSettings: ObservableObject, @unchecked Sendable {
    public let objectWillChange = ObservableObjectPublisher()

    public static let maxCrossfadeSeconds = 12
    public static let spotifyAutoMixFallbackFadeSeconds = 3
    public static let mediaCacheChoicesMB: [Int] = [64, 256, 512, 1024]
    public static let defaultMediaCacheMB = 256
    public static let maxRecentSearchItems = 20
    public static let libraryOrderRootLevel = "root"
    private static let libraryOrderSeparator = "\u{001F}"

    public let store: PreferenceStore

    /// Active account profile name for per-account `ProfilePrefs` keys (e.g. `"Default"` or profile ID).
    public var activeProfile: String {
        didSet {
            if activeProfile != oldValue {
                notifyChange()
            }
        }
    }

    public init(
        store: PreferenceStore = UserDefaultsPreferenceStore(),
        activeProfile: String = "Default"
    ) {
        self.store = store
        self.activeProfile = activeProfile
    }

    // MARK: - Look, Theme & Display

    public var look: AppLook {
        get { AppLook.fromKey(store.string(forKey: "look", in: .settingsPrefs)) }
        set {
            store.setString(newValue.rawValue, forKey: "look", in: .settingsPrefs)
            // Keep PageStyle override cleared and theme mode aligned, matching Android LookPref.set.
            store.removeValue(forKey: "page_style", in: .settingsPrefs)
            store.setBool(false, forKey: "page_style_override", in: .settingsPrefs)
            store.setString(AstralThemeMode.synced(from: newValue).rawValue, forKey: "astral_theme_mode", in: .settingsPrefs)
            notifyChange()
        }
    }

    public var lookChosen: Bool {
        get { store.bool(forKey: "look_chosen", in: .settingsPrefs, default: false) }
        set {
            store.setBool(newValue, forKey: "look_chosen", in: .settingsPrefs)
            if newValue {
                store.setBool(true, forKey: "look_offered", in: .settingsPrefs)
            }
            notifyChange()
        }
    }

    public var lookOffered: Bool {
        get { store.bool(forKey: "look_offered", in: .settingsPrefs, default: false) }
        set {
            store.setBool(newValue, forKey: "look_offered", in: .settingsPrefs)
            notifyChange()
        }
    }

    /// Follows `look` automatically unless overridden explicitly.
    public var pageStyle: PageStyle {
        get {
            if store.bool(forKey: "page_style_override", in: .settingsPrefs, default: false),
               let raw = store.string(forKey: "page_style", in: .settingsPrefs),
               let parsed = PageStyle(rawValue: raw) {
                return parsed
            }
            return PageStyle.forLook(look)
        }
        set {
            store.setString(newValue.rawValue, forKey: "page_style", in: .settingsPrefs)
            store.setBool(true, forKey: "page_style_override", in: .settingsPrefs)
            notifyChange()
        }
    }

    public func clearPageStyleOverride() {
        store.removeValue(forKey: "page_style", in: .settingsPrefs)
        store.setBool(false, forKey: "page_style_override", in: .settingsPrefs)
        notifyChange()
    }

    public var astralThemeMode: AstralThemeMode {
        get {
            store.string(forKey: "astral_theme_mode", in: .settingsPrefs)
                .flatMap(AstralThemeMode.init(rawValue:)) ?? .starryNight
        }
        set {
            store.setString(newValue.rawValue, forKey: "astral_theme_mode", in: .settingsPrefs)
            notifyChange()
        }
    }

    public var liquidGlassRefraction: Bool {
        get { store.bool(forKey: "liquid_music_refraction", in: .settingsPrefs, default: true) }
        set {
            store.setBool(newValue, forKey: "liquid_music_refraction", in: .settingsPrefs)
            notifyChange()
        }
    }

    public var spicyThemePreset: SpicyThemePreset {
        get {
            store.string(forKey: "spicy_theme_preset", in: .settingsPrefs)
                .flatMap(SpicyThemePreset.init(rawValue:)) ?? .astralDefault
        }
        set {
            store.setString(newValue.rawValue, forKey: "spicy_theme_preset", in: .settingsPrefs)
            notifyChange()
        }
    }

    /// Extra "stars behind any Look" switch (off by default).
    public var starryNightExtra: Bool {
        get { store.bool(forKey: "starry_night_enabled", in: .settingsPrefs, default: false) }
        set {
            store.setBool(newValue, forKey: "starry_night_enabled", in: .settingsPrefs)
            notifyChange()
        }
    }

    /// Whether Starry Night stars should render (true when `look == .starryNight` or `starryNightExtra` is on).
    public var starryNightEffective: Bool {
        starryNightExtra || look == .starryNight
    }

    public var starryNightShootingStars: Bool {
        get { store.bool(forKey: "starry_night_shooting_stars", in: .settingsPrefs, default: true) }
        set {
            store.setBool(newValue, forKey: "starry_night_shooting_stars", in: .settingsPrefs)
            notifyChange()
        }
    }

    public var liquidGlass: Bool {
        get { store.bool(forKey: "immersive_liquid_glass", in: .settingsPrefs, default: false) }
        set {
            store.setBool(newValue, forKey: "immersive_liquid_glass", in: .settingsPrefs)
            notifyChange()
        }
    }

    public var solidNavBar: Bool {
        get { store.bool(forKey: "solid_nav_bar", in: .settingsPrefs, default: false) }
        set {
            store.setBool(newValue, forKey: "solid_nav_bar", in: .settingsPrefs)
            notifyChange()
        }
    }

    public var systemFont: Bool {
        get { store.bool(forKey: "system_font", in: .settingsPrefs, default: false) }
        set {
            store.setBool(newValue, forKey: "system_font", in: .settingsPrefs)
            notifyChange()
        }
    }

    /// Visual performance override (`auto` / `full` / `reduced`, mirrors Android `PerformanceSettings`).
    public var visualPerformanceOverride: VisualPerformanceOverride {
        get { VisualPerformanceOverride.of(store.string(forKey: "perf_override", in: .settingsPrefs)) }
        set {
            store.setString(newValue.rawValue, forKey: "perf_override", in: .settingsPrefs)
            notifyChange()
        }
    }

    public var modulesTabEnabled: Bool {
        get { store.bool(forKey: "modules_tab_enabled", in: .settingsPrefs, default: false) }
        set {
            store.setBool(newValue, forKey: "modules_tab_enabled", in: .settingsPrefs)
            notifyChange()
        }
    }

    public var orientationMode: ScreenOrientationMode {
        get {
            store.string(forKey: "screen_orientation", in: .settingsPrefs)
                .flatMap(ScreenOrientationMode.init(rawValue:)) ?? .portrait
        }
        set {
            store.setString(newValue.rawValue, forKey: "screen_orientation", in: .settingsPrefs)
            notifyChange()
        }
    }

    public var playerLyricsCard: Bool {
        get { store.bool(forKey: "player_lyrics_card", in: .settingsPrefs, default: true) }
        set { store.setBool(newValue, forKey: "player_lyrics_card", in: .settingsPrefs); notifyChange() }
    }

    public var playerSourceLine: Bool {
        get { store.bool(forKey: "player_source_line", in: .settingsPrefs, default: true) }
        set { store.setBool(newValue, forKey: "player_source_line", in: .settingsPrefs); notifyChange() }
    }

    public var playerCapsule: Bool {
        get { store.bool(forKey: "immersive_player_capsule", in: .settingsPrefs, default: true) }
        set { store.setBool(newValue, forKey: "immersive_player_capsule", in: .settingsPrefs); notifyChange() }
    }

    public var playerModes: Bool {
        get { store.bool(forKey: "immersive_player_modes", in: .settingsPrefs, default: false) }
        set { store.setBool(newValue, forKey: "immersive_player_modes", in: .settingsPrefs); notifyChange() }
    }

    public var playerVolume: Bool {
        get { store.bool(forKey: "immersive_player_volume", in: .settingsPrefs, default: true) }
        set { store.setBool(newValue, forKey: "immersive_player_volume", in: .settingsPrefs); notifyChange() }
    }

    public var hideDj: Bool {
        get { store.bool(forKey: "hide_dj", in: .settingsPrefs, default: false) }
        set { store.setBool(newValue, forKey: "hide_dj", in: .settingsPrefs); notifyChange() }
    }

    public var songPip: Bool {
        get { store.bool(forKey: "song_pip", in: .settingsPrefs, default: false) }
        set { store.setBool(newValue, forKey: "song_pip", in: .settingsPrefs); notifyChange() }
    }

    // MARK: - Playback, Transitions, AutoMix & Canvas

    public var autoplaySimilar: Bool {
        get { store.bool(forKey: "autoplay_similar", in: .settingsPrefs, default: true) }
        set { store.setBool(newValue, forKey: "autoplay_similar", in: .settingsPrefs); notifyChange() }
    }

    public var appShuffle: Bool {
        get { store.bool(forKey: "myspoti_shuffle", in: .settingsPrefs, default: true) }
        set { store.setBool(newValue, forKey: "myspoti_shuffle", in: .settingsPrefs); notifyChange() }
    }

    public var crossfadeSeconds: Int {
        get {
            let v = store.int(forKey: "crossfade_seconds", in: .settingsPrefs, default: 0)
            return min(max(v, 0), Self.maxCrossfadeSeconds)
        }
        set {
            let clamped = min(max(newValue, 0), Self.maxCrossfadeSeconds)
            store.setInt(clamped, forKey: "crossfade_seconds", in: .settingsPrefs)
            notifyChange()
        }
    }

    public var automixEnabled: Bool {
        get { store.bool(forKey: "automix_on", in: .myspotiPrefs, default: false) }
        set { store.setBool(newValue, forKey: "automix_on", in: .myspotiPrefs); notifyChange() }
    }

    /// Unified transition mode over `automixEnabled` and `crossfadeSeconds` (mirrors `TransitionPref`).
    public var transitionMode: TransitionMode {
        get {
            if automixEnabled { return .automix }
            if crossfadeSeconds > 0 { return .crossfade }
            return .off
        }
        set {
            let wantsAutoMix = (newValue == .automix)
            store.setBool(wantsAutoMix, forKey: "automix_on", in: .myspotiPrefs)
            switch newValue {
            case .off:
                store.setInt(0, forKey: "crossfade_seconds", in: .settingsPrefs)
            case .crossfade:
                if crossfadeSeconds == 0 {
                    store.setInt(6, forKey: "crossfade_seconds", in: .settingsPrefs)
                }
            case .automix:
                break
            }
            notifyChange()
        }
    }

    /// AutoMix Next behavior: 0 = cut, 1 = quick mix, 2 = full beat-matched mix (default).
    public var automixNextStyle: Int {
        get {
            if store.contains(key: "automix_next_style", in: .myspotiPrefs) {
                return min(max(store.int(forKey: "automix_next_style", in: .myspotiPrefs, default: 2), 0), 2)
            }
            return store.bool(forKey: "automix_on_next", in: .myspotiPrefs, default: true) ? 2 : 0
        }
        set {
            store.setInt(min(max(newValue, 0), 2), forKey: "automix_next_style", in: .myspotiPrefs)
            notifyChange()
        }
    }

    public var automixAlbumOrder: Bool {
        get { store.bool(forKey: "automix_album_order", in: .myspotiPrefs, default: true) }
        set { store.setBool(newValue, forKey: "automix_album_order", in: .myspotiPrefs); notifyChange() }
    }

    public var automixShowInPlayer: Bool {
        get { store.bool(forKey: "automix_show", in: .myspotiPrefs, default: true) }
        set { store.setBool(newValue, forKey: "automix_show", in: .myspotiPrefs); notifyChange() }
    }

    public var musicVideoEnabled: Bool {
        get { store.bool(forKey: "music_video_enabled", in: .settingsPrefs, default: true) }
        set { store.setBool(newValue, forKey: "music_video_enabled", in: .settingsPrefs); notifyChange() }
    }

    public var canvasBackground: Bool {
        get { store.bool(forKey: "canvas_background", in: .settingsPrefs, default: true) }
        set { store.setBool(newValue, forKey: "canvas_background", in: .settingsPrefs); notifyChange() }
    }

    public var canvasBlur: Int {
        get { min(max(store.int(forKey: "canvas_blur", in: .settingsPrefs, default: 0), 0), 100) }
        set { store.setInt(min(max(newValue, 0), 100), forKey: "canvas_blur", in: .settingsPrefs); notifyChange() }
    }

    public var canvasBehindLyrics: Bool {
        get { store.bool(forKey: "canvas_behind_lyrics", in: .settingsPrefs, default: true) }
        set { store.setBool(newValue, forKey: "canvas_behind_lyrics", in: .settingsPrefs); notifyChange() }
    }

    public var canvasWifiOnly: Bool {
        get { store.bool(forKey: "canvas_wifi_only", in: .settingsPrefs, default: false) }
        set { store.setBool(newValue, forKey: "canvas_wifi_only", in: .settingsPrefs); notifyChange() }
    }

    public var dataSaverEnabled: Bool {
        get { store.bool(forKey: "DataSaver", in: .myspotiPrefs, default: false) }
        set { store.setBool(newValue, forKey: "DataSaver", in: .myspotiPrefs); notifyChange() }
    }

    // MARK: - Quality, Lossless & Downloads (ProfilePrefs-scoped where applicable)

    public func streamingQuality(cellular: Bool = false) -> StreamingQuality {
        let wifi = store.profileString(forKey: "streaming_quality", profile: activeProfile, in: .settingsPrefs)
        if cellular {
            let cell = store.profileString(forKey: "streaming_quality_cellular", profile: activeProfile, in: .settingsPrefs)
            return StreamingQuality.of(cell ?? wifi)
        }
        return StreamingQuality.of(wifi)
    }

    public func setStreamingQuality(_ quality: StreamingQuality, cellular: Bool = false) {
        let baseKey = cellular ? "streaming_quality_cellular" : "streaming_quality"
        let scoped = store.scopedKey(baseKey, profile: activeProfile)
        store.setString(quality.rawValue, forKey: scoped, in: .settingsPrefs)
        notifyChange()
    }

    public var qualityChosen: Bool {
        get { store.bool(forKey: "quality_chosen", in: .settingsPrefs, default: false) }
        set { store.setBool(newValue, forKey: "quality_chosen", in: .settingsPrefs); notifyChange() }
    }

    public var losslessEnabled: Bool {
        get { store.bool(forKey: "enabled", in: .losslessPref, default: true) }
        set { store.setBool(newValue, forKey: "enabled", in: .losslessPref); notifyChange() }
    }

    public var downloadQuality: DownloadQuality {
        get {
            let enabled = store.profileBool(forKey: "enabled", profile: activeProfile, in: .losslessPref, default: true)
            if !enabled { return .off }
            if store.profileBool(forKey: "ask_each_time", profile: activeProfile, in: .losslessPref, default: false) {
                return .ask
            }
            if store.profileBool(forKey: "small_aac", profile: activeProfile, in: .losslessPref, default: false) {
                return .small
            }
            if store.profileBool(forKey: "hires_24bit", profile: activeProfile, in: .losslessPref, default: false) {
                return .hiRes
            }
            return .cd
        }
        set {
            store.setBool(newValue != .off, forKey: store.scopedKey("enabled", profile: activeProfile), in: .losslessPref)
            store.setBool(newValue == .hiRes, forKey: store.scopedKey("hires_24bit", profile: activeProfile), in: .losslessPref)
            store.setBool(newValue == .small, forKey: store.scopedKey("small_aac", profile: activeProfile), in: .losslessPref)
            store.setBool(newValue == .ask, forKey: store.scopedKey("ask_each_time", profile: activeProfile), in: .losslessPref)
            notifyChange()
        }
    }

    // MARK: - Lyrics & Spicy Lyrics Settings

    public var lyricsWordSync: Bool {
        get { store.bool(forKey: "lyrics_word_sync", in: .settingsPrefs, default: true) }
        set { store.setBool(newValue, forKey: "lyrics_word_sync", in: .settingsPrefs); notifyChange() }
    }

    public var lyricsExtraSources: Bool {
        get { store.bool(forKey: "lyrics_extra_sources", in: .settingsPrefs, default: true) }
        set { store.setBool(newValue, forKey: "lyrics_extra_sources", in: .settingsPrefs); notifyChange() }
    }

    public var isLyricsExtraSourcesExplicitlyOff: Bool {
        store.contains(key: "lyrics_extra_sources", in: .settingsPrefs)
            && !store.bool(forKey: "lyrics_extra_sources", in: .settingsPrefs, default: false)
    }

    public var lyricsRomanization: Bool {
        get { store.bool(forKey: "lyrics_romanization", in: .settingsPrefs, default: false) }
        set { store.setBool(newValue, forKey: "lyrics_romanization", in: .settingsPrefs); notifyChange() }
    }

    public var lyricsKeepScreenOn: Bool {
        get { store.bool(forKey: "lyrics_keep_screen_on", in: .settingsPrefs, default: true) }
        set { store.setBool(newValue, forKey: "lyrics_keep_screen_on", in: .settingsPrefs); notifyChange() }
    }

    public var lyricsOfflineDownload: Bool {
        get { store.bool(forKey: "download_lyrics", in: .settingsPrefs, default: true) }
        set { store.setBool(newValue, forKey: "download_lyrics", in: .settingsPrefs); notifyChange() }
    }

    public var lyricTranslateLang: String {
        get { store.string(forKey: "lyric_translate_lang", in: .settingsPrefs) ?? "" }
        set {
            store.setString(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "lyric_translate_lang", in: .settingsPrefs)
            notifyChange()
        }
    }

    public var geniusEnabled: Bool {
        get { store.bool(forKey: "genius", in: .settingsPrefs, default: true) }
        set { store.setBool(newValue, forKey: "genius", in: .settingsPrefs); notifyChange() }
    }

    public func isLyricsSourceEnabled(_ sourceId: String) -> Bool {
        let defaultValue = LyricsSourceCatalog.defaultOn.contains(sourceId)
        return store.bool(forKey: "lyrics_source_\(sourceId)", in: .settingsPrefs, default: defaultValue)
    }

    public func setLyricsSourceEnabled(_ enabled: Bool, for sourceId: String) {
        store.setBool(enabled, forKey: "lyrics_source_\(sourceId)", in: .settingsPrefs)
        notifyChange()
    }

    public func isLyricsSourceNoticeSeen(_ sourceId: String) -> Bool {
        store.bool(forKey: "lyrics_source_\(sourceId)_notice_seen", in: .settingsPrefs, default: false)
    }

    public func markLyricsSourceNoticeSeen(_ sourceId: String) {
        store.setBool(true, forKey: "lyrics_source_\(sourceId)_notice_seen", in: .settingsPrefs)
        notifyChange()
    }

    public var spicyBackground: SpicyBackgroundSettings {
        get {
            let rawType = store.string(forKey: "spicy_background_type", in: .settingsPrefs)
            let type = rawType.flatMap(SpicyBackgroundType.init(rawValue:)) ?? .default
            let rawColor = store.int(
                forKey: "spicy_background_color",
                in: .settingsPrefs,
                default: Int(Int32(bitPattern: SpicyBackgroundSettings.defaultCustomColor))
            )
            return SpicyBackgroundSettings(
                renderer: store.bool(forKey: "spicy_renderer", in: .settingsPrefs, default: true),
                type: type,
                dynamicBlur: store.int(
                    forKey: "spicy_background_dynamic_blur",
                    in: .settingsPrefs,
                    default: SpicyBackgroundSettings.defaultDynamicBlur
                ),
                imageBlur: store.int(
                    forKey: "spicy_background_image_blur",
                    in: .settingsPrefs,
                    default: SpicyBackgroundSettings.defaultImageBlur
                ),
                still: store.bool(forKey: "spicy_background_still", in: .settingsPrefs, default: false),
                beatReactive: store.bool(forKey: "spicy_background_beat", in: .settingsPrefs, default: false),
                customColor: UInt32(bitPattern: Int32(truncatingIfNeeded: rawColor)) | 0xFF000000
            )
        }
        set {
            store.setBool(newValue.renderer, forKey: "spicy_renderer", in: .settingsPrefs)
            store.setString(newValue.type.rawValue, forKey: "spicy_background_type", in: .settingsPrefs)
            store.setInt(newValue.dynamicBlur, forKey: "spicy_background_dynamic_blur", in: .settingsPrefs)
            store.setInt(newValue.imageBlur, forKey: "spicy_background_image_blur", in: .settingsPrefs)
            store.setBool(newValue.still, forKey: "spicy_background_still", in: .settingsPrefs)
            store.setBool(newValue.beatReactive, forKey: "spicy_background_beat", in: .settingsPrefs)
            store.setInt(Int(Int32(bitPattern: newValue.customColor | 0xFF000000)), forKey: "spicy_background_color", in: .settingsPrefs)
            notifyChange()
        }
    }

    // MARK: - Storage & Library

    public var mediaCacheMB: Int {
        get {
            let stored = store.int(forKey: "media_cache_mb", in: .myspotiPrefs, default: Self.defaultMediaCacheMB)
            return Self.mediaCacheChoicesMB.contains(stored) ? stored : Self.defaultMediaCacheMB
        }
        set {
            let valid = Self.mediaCacheChoicesMB.contains(newValue) ? newValue : Self.defaultMediaCacheMB
            store.setInt(valid, forKey: "media_cache_mb", in: .myspotiPrefs)
            notifyChange()
        }
    }

    public var mediaCacheLimitBytes: Int64 {
        Int64(mediaCacheMB) * 1024 * 1024
    }

    public var libraryGridView: Bool {
        get { store.bool(forKey: "library_grid_view", in: .settingsPrefs, default: false) }
        set { store.setBool(newValue, forKey: "library_grid_view", in: .settingsPrefs); notifyChange() }
    }

    public var localFilesShown: Bool {
        get { store.bool(forKey: "local_files_shown", in: .libraryPrefs, default: true) }
        set { store.setBool(newValue, forKey: "local_files_shown", in: .libraryPrefs); notifyChange() }
    }

    public var librarySortOrder: LibrarySortOrder {
        get {
            store.string(forKey: "sort", in: .libraryOrder)
                .flatMap(LibrarySortOrder.init(rawValue:)) ?? .custom
        }
        set {
            store.setString(newValue.rawValue, forKey: "sort", in: .libraryOrder)
            notifyChange()
        }
    }

    public func customLibraryOrder(level: String = AppSettings.libraryOrderRootLevel) -> [String] {
        guard let raw = store.string(forKey: "order:\(level)", in: .libraryOrder), !raw.isEmpty else {
            return []
        }
        return raw.components(separatedBy: Self.libraryOrderSeparator).filter { !$0.isEmpty }
    }

    public func saveCustomLibraryOrder(level: String = AppSettings.libraryOrderRootLevel, keys: [String]) {
        store.setString(keys.joined(separator: Self.libraryOrderSeparator), forKey: "order:\(level)", in: .libraryOrder)
        store.setString(LibrarySortOrder.custom.rawValue, forKey: "sort", in: .libraryOrder)
        notifyChange()
    }

    public func resetCustomLibraryOrder() {
        let keys = store.allValues(in: .libraryOrder).keys.filter { $0.hasPrefix("order:") }
        for key in keys {
            store.removeValue(forKey: key, in: .libraryOrder)
        }
        store.setString(LibrarySortOrder.custom.rawValue, forKey: "sort", in: .libraryOrder)
        notifyChange()
    }

    // MARK: - Hidden Songs & Recent Searches

    public var hiddenSongs: [HiddenSong] {
        activeHiddenSongs()
    }

    /// Returns all currently active hidden/snoozed songs at `nowMs`.
    public func activeHiddenSongs(atMs nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> [HiddenSong] {
        rawHiddenSongs().filter { $0.isActive(atMs: nowMs) }
    }

    public func isSongHidden(
        trackId: String,
        atMs nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> Bool {
        guard !trackId.isEmpty else { return false }
        return activeHiddenSongs(atMs: nowMs).contains { $0.id == trackId }
    }

    public func hideSong(_ song: HiddenSong) {
        guard !song.id.isEmpty else { return }
        var list = rawHiddenSongs().filter { $0.id != song.id }
        list.insert(song, at: 0)
        saveHiddenSongs(list)
    }

    /// Hides or 30-day snoozes a song, pruning any expired snoozes at `nowMs`.
    public func hideSong(
        id: String,
        title: String,
        artist: String,
        cover: String = "",
        snooze30Days: Bool,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        guard !id.isEmpty else { return }
        let until = snooze30Days ? (nowMs + HiddenSong.thirtyDaysMs) : 0
        let entry = HiddenSong(id: id, title: title, artist: artist, cover: cover, snoozedUntilMs: until)
        var list = activeHiddenSongs(atMs: nowMs).filter { $0.id != id }
        list.insert(entry, at: 0)
        saveHiddenSongs(list)
    }

    public func unhideSong(trackId: String) {
        saveHiddenSongs(rawHiddenSongs().filter { $0.id != trackId })
    }

    /// Removes expired 30-day snoozes from disk if any have elapsed at `nowMs`.
    public func pruneExpiredSnoozes(atMs nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) {
        let all = rawHiddenSongs()
        let active = all.filter { $0.isActive(atMs: nowMs) }
        if active.count != all.count {
            saveHiddenSongs(active)
        }
    }

    private func rawHiddenSongs() -> [HiddenSong] {
        guard let raw = store.string(forKey: "songs", in: .hiddenSongs),
              let data = raw.data(using: .utf8),
              let list = try? JSONDecoder().decode([HiddenSong].self, from: data) else {
            return []
        }
        return list
    }

    private func saveHiddenSongs(_ songs: [HiddenSong]) {
        guard let data = try? JSONEncoder().encode(songs),
              let text = String(data: data, encoding: .utf8) else { return }
        store.setString(text, forKey: "songs", in: .hiddenSongs)
        notifyChange()
    }

    public var recentSearchItems: [RecentSearchItem] {
        guard let raw = store.string(forKey: "items", in: .recentItems),
              let data = raw.data(using: .utf8),
              let list = try? JSONDecoder().decode([RecentSearchItem].self, from: data) else {
            return []
        }
        return list
    }

    public func addRecentSearchItem(_ item: RecentSearchItem) {
        var list = recentSearchItems.filter { !($0.type == item.type && $0.key == item.key) }
        list.insert(item, at: 0)
        if list.count > Self.maxRecentSearchItems {
            list = Array(list.prefix(Self.maxRecentSearchItems))
        }
        saveRecentSearchItems(list)
    }

    public func removeRecentSearchItem(type: String, key: String) {
        saveRecentSearchItems(recentSearchItems.filter { !($0.type == type && $0.key == key) })
    }

    public func clearRecentSearchItems() {
        store.removeValue(forKey: "items", in: .recentItems)
        notifyChange()
    }

    private func saveRecentSearchItems(_ items: [RecentSearchItem]) {
        guard let data = try? JSONEncoder().encode(items),
              let text = String(data: data, encoding: .utf8) else { return }
        store.setString(text, forKey: "items", in: .recentItems)
        notifyChange()
    }

    // MARK: - SponsorBlock

    public var sponsorBlock: SponsorBlockSettings {
        get {
            SponsorBlockSettings(
                enabled: store.bool(forKey: "on", in: .sponsorBlock, default: false),
                sponsor: store.bool(forKey: "sponsor", in: .sponsorBlock, default: true),
                selfPromo: store.bool(forKey: "selfpromo", in: .sponsorBlock, default: false),
                introOutro: store.bool(forKey: "intro_outro", in: .sponsorBlock, default: false),
                interaction: store.bool(forKey: "interaction", in: .sponsorBlock, default: false)
            )
        }
        set {
            store.setBool(newValue.enabled, forKey: "on", in: .sponsorBlock)
            store.setBool(newValue.sponsor, forKey: "sponsor", in: .sponsorBlock)
            store.setBool(newValue.selfPromo, forKey: "selfpromo", in: .sponsorBlock)
            store.setBool(newValue.introOutro, forKey: "intro_outro", in: .sponsorBlock)
            store.setBool(newValue.interaction, forKey: "interaction", in: .sponsorBlock)
            notifyChange()
        }
    }

    // MARK: - Account, Setup & Misc

    public var accountProvider: String {
        get { store.string(forKey: "account_provider", in: .settingsPrefs) ?? "spotify" }
        set { store.setString(newValue, forKey: "account_provider", in: .settingsPrefs); notifyChange() }
    }

    public var setupDone: Bool {
        get { store.bool(forKey: "SetupDone", in: .myspotiPrefs, default: false) }
        set { store.setBool(newValue, forKey: "SetupDone", in: .myspotiPrefs); notifyChange() }
    }

    public var autoUpdateCheck: Bool {
        get { store.bool(forKey: "auto_update_check", in: .settingsPrefs, default: true) }
        set { store.setBool(newValue, forKey: "auto_update_check", in: .settingsPrefs); notifyChange() }
    }

    public var connectMirror: Bool {
        get { store.bool(forKey: "connect_mirror", in: .settingsPrefs, default: false) }
        set { store.setBool(newValue, forKey: "connect_mirror", in: .settingsPrefs); notifyChange() }
    }

    public var transitionEditorEnabled: Bool {
        get { store.bool(forKey: "transition_editor_enabled", in: .myspotiPrefs, default: false) }
        set { store.setBool(newValue, forKey: "transition_editor_enabled", in: .myspotiPrefs); notifyChange() }
    }

    // MARK: - Cross-Device Pass Export / Import Helpers

    public func exportTransferablePreferences() -> [String: [String: PassPrefValue]] {
        store.exportTransferablePreferences()
    }

    public func applyTransferablePreferences(_ incoming: [String: [String: PassPrefValue]]) {
        store.applyTransferablePreferences(incoming)
        notifyChange()
    }

    public func notifyChange() {
        if Thread.isMainThread {
            objectWillChange.send()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.objectWillChange.send()
            }
        }
    }
}
