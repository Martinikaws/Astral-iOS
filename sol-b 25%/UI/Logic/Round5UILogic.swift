// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Pure Round 5 UI logic (Foundation-only, iOS 15+ / macOS 12+ SwiftPM testable):
// - Visual performance tier & thermal/low-power pacing
// - Accent color presets & WCAG luminance contrast helper
// - App typography style enum
// - Custom Theme JSON schema, hex parsing & validation
// - Logbook line parser & level/category/search filter
// - What's New release catalog
// - Visualizer Modules catalog & playback-synced pulse math

import Foundation

// MARK: - Visual Performance Tier & Thermal Pacing

public enum VisualPerformanceSetting: String, CaseIterable, Codable, Equatable, Sendable {
    case auto = "auto"
    case full = "full"
    case reduced = "reduced"

    public var displayName: String {
        switch self {
        case .auto: return "Auto"
        case .full: return "Full"
        case .reduced: return "Reduced"
        }
    }

    public var subtitle: String {
        switch self {
        case .auto: return "Adapts frame rate and ambient effects to Low Power Mode and device thermals."
        case .full: return "Always runs full 30 fps starfield, ambient glow, and visualizer animations."
        case .reduced: return "Lowers ambient frame rate and disables heavy motion to save battery."
        }
    }
}

public enum DeviceThermalLevel: Int, Comparable, Equatable, Sendable {
    case nominal = 0
    case fair = 1
    case serious = 2
    case critical = 3

    public static func < (lhs: DeviceThermalLevel, rhs: DeviceThermalLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public struct VisualPerformanceProfile: Equatable, Sendable {
    public let isReduced: Bool
    public let targetFPS: Double
    public let allowsShootingStars: Bool
    public let allowsAmbientDrift: Bool

    public var frameInterval: TimeInterval {
        1.0 / max(1.0, targetFPS)
    }

    public init(
        isReduced: Bool,
        targetFPS: Double,
        allowsShootingStars: Bool,
        allowsAmbientDrift: Bool
    ) {
        self.isReduced = isReduced
        self.targetFPS = targetFPS
        self.allowsShootingStars = allowsShootingStars
        self.allowsAmbientDrift = allowsAmbientDrift
    }
}

public enum VisualPerformanceLogic {
    /// Resolves the effective animation cadence and visual feature flags.
    /// `reduceMotion` always wins for accessibility.
    public static func resolve(
        override: VisualPerformanceSetting,
        isLowPowerMode: Bool,
        thermal: DeviceThermalLevel,
        reduceMotion: Bool
    ) -> VisualPerformanceProfile {
        if reduceMotion {
            return VisualPerformanceProfile(
                isReduced: true,
                targetFPS: 1.0,
                allowsShootingStars: false,
                allowsAmbientDrift: false
            )
        }

        switch override {
        case .reduced:
            return VisualPerformanceProfile(
                isReduced: true,
                targetFPS: 10.0,
                allowsShootingStars: false,
                allowsAmbientDrift: false
            )
        case .full:
            // Still protect hardware under critical thermal throttling.
            if thermal == .critical {
                return VisualPerformanceProfile(
                    isReduced: true,
                    targetFPS: 12.0,
                    allowsShootingStars: false,
                    allowsAmbientDrift: true
                )
            }
            return VisualPerformanceProfile(
                isReduced: false,
                targetFPS: 30.0,
                allowsShootingStars: true,
                allowsAmbientDrift: true
            )
        case .auto:
            if isLowPowerMode || thermal >= .serious {
                return VisualPerformanceProfile(
                    isReduced: true,
                    targetFPS: 10.0,
                    allowsShootingStars: false,
                    allowsAmbientDrift: false
                )
            }
            if thermal == .fair {
                return VisualPerformanceProfile(
                    isReduced: false,
                    targetFPS: 20.0,
                    allowsShootingStars: true,
                    allowsAmbientDrift: true
                )
            }
            return VisualPerformanceProfile(
                isReduced: false,
                targetFPS: 30.0,
                allowsShootingStars: true,
                allowsAmbientDrift: true
            )
        }
    }
}

// MARK: - Accent Color Presets & Typography

public struct AccentColorPreset: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let accentHex: UInt32
    public let onAccentHex: UInt32

    public init(id: String, name: String, accentHex: UInt32, onAccentHex: UInt32) {
        self.id = id
        self.name = name
        self.accentHex = accentHex
        self.onAccentHex = onAccentHex
    }

    public static let lookDefaultID = "look_default"

    public static let presets: [AccentColorPreset] = [
        AccentColorPreset(id: "starlight", name: "Starlight Gold", accentHex: 0xFFF3C4, onAccentHex: 0x0A1422),
        AccentColorPreset(id: "nebula_violet", name: "Nebula Violet", accentHex: 0x9B82F3, onAccentHex: 0x0B0D10),
        AccentColorPreset(id: "emerald_pulse", name: "Emerald Pulse", accentHex: 0x1ED760, onAccentHex: 0x08140C),
        AccentColorPreset(id: "arctic_cyan", name: "Arctic Cyan", accentHex: 0x5CE1E6, onAccentHex: 0x07151A),
        AccentColorPreset(id: "coral_rose", name: "Coral Rose", accentHex: 0xFA2D48, onAccentHex: 0xFFFFFF),
        AccentColorPreset(id: "solar_amber", name: "Solar Amber", accentHex: 0xFFB347, onAccentHex: 0x171005),
        AccentColorPreset(id: "ice_blue", name: "Ice Blue", accentHex: 0x7AB8FF, onAccentHex: 0x08121E)
    ]

    public static func preset(forID id: String) -> AccentColorPreset? {
        presets.first { $0.id == id }
    }
}

public enum AppFontStyle: String, CaseIterable, Identifiable, Codable, Equatable, Sendable {
    case `default` = "default"
    case rounded = "rounded"
    case serif = "serif"
    case monospaced = "monospaced"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .default: return "System Sans"
        case .rounded: return "Rounded"
        case .serif: return "Editorial Serif"
        case .monospaced: return "Monospace"
        }
    }
}

// MARK: - Custom Themes (JSON Schema & Validation)

public struct CustomThemeDefinition: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let author: String
    public let version: String
    public let backgroundHex: String
    public let surfaceHex: String
    public let elevatedSurfaceHex: String?
    public let accentHex: String
    public let onAccentHex: String?
    public let primaryTextHex: String?
    public let secondaryTextHex: String?
    public let hairlineHex: String?
    public let cardCornerRadius: Double?
    public let usesStarfield: Bool?
    public let usesAmbientGlow: Bool?
    public let usesFloatingGlass: Bool?

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        author = try values.decodeIfPresent(String.self, forKey: .author) ?? ""
        version = try values.decodeIfPresent(String.self, forKey: .version) ?? "1.0"
        backgroundHex = try values.decode(String.self, forKey: .backgroundHex)
        surfaceHex = try values.decode(String.self, forKey: .surfaceHex)
        elevatedSurfaceHex = try values.decodeIfPresent(String.self, forKey: .elevatedSurfaceHex)
        accentHex = try values.decode(String.self, forKey: .accentHex)
        onAccentHex = try values.decodeIfPresent(String.self, forKey: .onAccentHex)
        primaryTextHex = try values.decodeIfPresent(String.self, forKey: .primaryTextHex)
        secondaryTextHex = try values.decodeIfPresent(String.self, forKey: .secondaryTextHex)
        hairlineHex = try values.decodeIfPresent(String.self, forKey: .hairlineHex)
        cardCornerRadius = try values.decodeIfPresent(Double.self, forKey: .cardCornerRadius)
        usesStarfield = try values.decodeIfPresent(Bool.self, forKey: .usesStarfield)
        usesAmbientGlow = try values.decodeIfPresent(Bool.self, forKey: .usesAmbientGlow)
        usesFloatingGlass = try values.decodeIfPresent(Bool.self, forKey: .usesFloatingGlass)
    }

    public init(
        id: String,
        name: String,
        author: String = "",
        version: String = "1.0",
        backgroundHex: String,
        surfaceHex: String,
        elevatedSurfaceHex: String? = nil,
        accentHex: String,
        onAccentHex: String? = nil,
        primaryTextHex: String? = nil,
        secondaryTextHex: String? = nil,
        hairlineHex: String? = nil,
        cardCornerRadius: Double? = nil,
        usesStarfield: Bool? = nil,
        usesAmbientGlow: Bool? = nil,
        usesFloatingGlass: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.author = author
        self.version = version
        self.backgroundHex = backgroundHex
        self.surfaceHex = surfaceHex
        self.elevatedSurfaceHex = elevatedSurfaceHex
        self.accentHex = accentHex
        self.onAccentHex = onAccentHex
        self.primaryTextHex = primaryTextHex
        self.secondaryTextHex = secondaryTextHex
        self.hairlineHex = hairlineHex
        self.cardCornerRadius = cardCornerRadius
        self.usesStarfield = usesStarfield
        self.usesAmbientGlow = usesAmbientGlow
        self.usesFloatingGlass = usesFloatingGlass
    }
}

public enum CustomThemeParseError: LocalizedError, Equatable, Sendable {
    case fileTooLarge
    case invalidJSON(String)
    case missingRequiredField(String)
    case invalidHexColor(field: String, value: String)

    public var errorDescription: String? {
        switch self {
        case .fileTooLarge:
            return "Theme file exceeds the 256 KB size limit."
        case .invalidJSON(let detail):
            return "Could not parse theme JSON: \(detail)"
        case .missingRequiredField(let field):
            return "Theme is missing required field \"\(field)\"."
        case .invalidHexColor(let field, let value):
            return "Theme field \"\(field)\" has invalid hex color \"\(value)\"."
        }
    }
}

public enum CustomThemeParser {
    public static let maxThemeBytes: Int = 256 * 1024

    /// Parses `#RRGGBB` or `RRGGBB` (or `#AARRGGBB` -> rgb + alpha) into `(rgb: UInt32, alpha: Double)`.
    public static func parseHexColor(_ raw: String) -> (rgb: UInt32, alpha: Double)? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        guard cleaned.count == 6 || cleaned.count == 8,
              let value = UInt32(cleaned, radix: 16) else {
            return nil
        }
        if cleaned.count == 6 {
            return (rgb: value, alpha: 1.0)
        }
        let alpha = Double((value >> 24) & 0xFF) / 255.0
        let rgb = value & 0x00FFFFFF
        return (rgb: rgb, alpha: alpha)
    }

    /// Computes accessible dark or light foreground hex (`0x0A1422` or `0xFFFFFF`) for an RGB background hex.
    public static func contrastingForegroundHex(forRGB rgb: UInt32) -> UInt32 {
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        func linear(_ c: Double) -> Double {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        return luminance > 0.42 ? 0x0A1422 : 0xFFFFFF
    }

    /// Parses and validates a Custom Theme JSON payload.
    public static func parse(data: Data) throws -> CustomThemeDefinition {
        guard data.count <= maxThemeBytes else {
            throw CustomThemeParseError.fileTooLarge
        }
        let decoded: CustomThemeDefinition
        do {
            decoded = try JSONDecoder().decode(CustomThemeDefinition.self, from: data)
        } catch {
            throw CustomThemeParseError.invalidJSON(error.localizedDescription)
        }

        let cleanID = decoded.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanID.isEmpty, cleanID.count <= 64 else {
            throw CustomThemeParseError.missingRequiredField("id")
        }
        let cleanName = decoded.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, cleanName.count <= 64 else {
            throw CustomThemeParseError.missingRequiredField("name")
        }

        guard parseHexColor(decoded.backgroundHex) != nil else {
            throw CustomThemeParseError.invalidHexColor(field: "backgroundHex", value: decoded.backgroundHex)
        }
        guard parseHexColor(decoded.surfaceHex) != nil else {
            throw CustomThemeParseError.invalidHexColor(field: "surfaceHex", value: decoded.surfaceHex)
        }
        guard parseHexColor(decoded.accentHex) != nil else {
            throw CustomThemeParseError.invalidHexColor(field: "accentHex", value: decoded.accentHex)
        }

        let optionalHexFields: [(String, String?)] = [
            ("elevatedSurfaceHex", decoded.elevatedSurfaceHex),
            ("onAccentHex", decoded.onAccentHex),
            ("primaryTextHex", decoded.primaryTextHex),
            ("secondaryTextHex", decoded.secondaryTextHex),
            ("hairlineHex", decoded.hairlineHex)
        ]
        for (field, maybeValue) in optionalHexFields {
            if let value = maybeValue, !value.isEmpty, parseHexColor(value) == nil {
                throw CustomThemeParseError.invalidHexColor(field: field, value: value)
            }
        }

        return CustomThemeDefinition(
            id: cleanID,
            name: cleanName,
            author: String(decoded.author.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64)),
            version: decoded.version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "1.0"
                : String(decoded.version.prefix(24)),
            backgroundHex: decoded.backgroundHex,
            surfaceHex: decoded.surfaceHex,
            elevatedSurfaceHex: decoded.elevatedSurfaceHex,
            accentHex: decoded.accentHex,
            onAccentHex: decoded.onAccentHex,
            primaryTextHex: decoded.primaryTextHex,
            secondaryTextHex: decoded.secondaryTextHex,
            hairlineHex: decoded.hairlineHex,
            cardCornerRadius: decoded.cardCornerRadius.map { min(max($0, 4.0), 32.0) },
            usesStarfield: decoded.usesStarfield,
            usesAmbientGlow: decoded.usesAmbientGlow,
            usesFloatingGlass: decoded.usesFloatingGlass
        )
    }
}

// MARK: - Logbook Parser & Filter

public enum LogbookSeverity: String, CaseIterable, Equatable, Sendable {
    case all = "ALL"
    case info = "INFO"
    case warning = "WARN"
    case error = "ERROR"

    public var displayName: String {
        switch self {
        case .all: return "All"
        case .info: return "Info"
        case .warning: return "Warn"
        case .error: return "Error"
        }
    }
}

public struct LogbookEntry: Identifiable, Equatable, Sendable {
    public let id: Int
    public let timestamp: String
    public let level: LogbookSeverity
    public let category: String
    public let message: String
    public let rawLine: String

    public init(
        id: Int,
        timestamp: String,
        level: LogbookSeverity,
        category: String,
        message: String,
        rawLine: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.category = category
        self.message = message
        self.rawLine = rawLine
    }
}

public enum LogbookLogic {
    /// Parses lines formatted by `AppLogStore` (`<ISO8601> [LEVEL] [category] message`).
    public static func parse(lines: [String]) -> [LogbookEntry] {
        var result: [LogbookEntry] = []
        result.reserveCapacity(lines.count)
        for (idx, raw) in lines.enumerated() {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            result.append(parseLine(trimmed, id: idx))
        }
        return result
    }

    public static func parseLine(_ line: String, id: Int) -> LogbookEntry {
        // Expected: "2026-12-16T19:30:00Z [INFO] [app] App launched..."
        guard let firstOpen = line.firstIndex(of: "["),
              let firstClose = line[firstOpen...].firstIndex(of: "]") else {
            return LogbookEntry(
                id: id,
                timestamp: "",
                level: .info,
                category: "app",
                message: line,
                rawLine: line
            )
        }

        let timestamp = String(line[..<firstOpen]).trimmingCharacters(in: .whitespaces)
        let levelRaw = String(line[line.index(after: firstOpen)..<firstClose]).uppercased()
        let level = LogbookSeverity(rawValue: levelRaw) ?? .info

        let afterFirst = line.index(after: firstClose)
        if afterFirst < line.endIndex,
           let secondOpen = line[afterFirst...].firstIndex(of: "["),
           let secondClose = line[secondOpen...].firstIndex(of: "]") {
            let category = String(line[line.index(after: secondOpen)..<secondClose])
            let msgStart = line.index(after: secondClose)
            let message = msgStart < line.endIndex
                ? String(line[msgStart...]).trimmingCharacters(in: .whitespaces)
                : ""
            return LogbookEntry(
                id: id,
                timestamp: timestamp,
                level: level,
                category: category.isEmpty ? "app" : category,
                message: message,
                rawLine: line
            )
        }

        let remainder = afterFirst < line.endIndex
            ? String(line[afterFirst...]).trimmingCharacters(in: .whitespaces)
            : ""
        return LogbookEntry(
            id: id,
            timestamp: timestamp,
            level: level,
            category: "app",
            message: remainder,
            rawLine: line
        )
    }

    public static func filter(
        entries: [LogbookEntry],
        severity: LogbookSeverity,
        searchQuery: String
    ) -> [LogbookEntry] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return entries.filter { entry in
            if severity != .all && entry.level != severity {
                return false
            }
            if !query.isEmpty {
                let matchesMessage = entry.message.lowercased().contains(query)
                let matchesCategory = entry.category.lowercased().contains(query)
                let matchesTimestamp = entry.timestamp.lowercased().contains(query)
                return matchesMessage || matchesCategory || matchesTimestamp
            }
            return true
        }
    }
}

// MARK: - Visualizer Modules Catalog

public enum VisualizerModuleKind: String, CaseIterable, Identifiable, Equatable, Sendable {
    case starfieldWarp = "starfield_warp"
    case pulseRings = "pulse_rings"
    case auroraWave = "aurora_wave"
    case spectrumBars = "spectrum_bars"
    case ambientGlow = "ambient_glow"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .starfieldWarp: return "Starfield Warp"
        case .pulseRings: return "Pulse Rings"
        case .auroraWave: return "Aurora Wave"
        case .spectrumBars: return "Spectrum Bars"
        case .ambientGlow: return "Ambient Glow"
        }
    }

    public var subtitle: String {
        switch self {
        case .starfieldWarp: return "Deep-space star drift paced to playback."
        case .pulseRings: return "Concentric rhythmic rings radiating from the cover."
        case .auroraWave: return "Layered translucent ribbons in your track accent."
        case .spectrumBars: return "Smooth procedural frequency bars synced to playback state."
        case .ambientGlow: return "Calm full-bleed cover glow for background listening."
        }
    }

    public var systemImage: String {
        switch self {
        case .starfieldWarp: return "sparkles"
        case .pulseRings: return "circle.circle"
        case .auroraWave: return "water.waves"
        case .spectrumBars: return "waveform"
        case .ambientGlow: return "sun.max.fill"
        }
    }
}

public enum VisualizerPulseLogic {
    /// Returns a smooth deterministic pulse amplitude in `0...1` driven by playback time.
    /// When paused or in Reduce Motion, returns a calm resting value (`0.18`).
    public static func pulseAmplitude(
        playbackSeconds: Double,
        isPlaying: Bool,
        reduceMotion: Bool,
        bpm: Double = 112.0
    ) -> Double {
        guard isPlaying, !reduceMotion, playbackSeconds.isFinite else {
            return 0.18
        }
        let beatsPerSecond = max(0.5, bpm / 60.0)
        let phase = (playbackSeconds * beatsPerSecond).truncatingRemainder(dividingBy: 1.0)
        let normalized = phase < 0 ? phase + 1.0 : phase
        // Sharp attack, smooth exponential decay.
        let shaped = pow(1.0 - normalized, 2.2)
        return 0.22 + 0.78 * shaped
    }

    /// Computes normalized bar heights (`0.12...1.0`) for `barCount` procedural spectrum bars.
    public static func barLevels(
        count: Int,
        playbackSeconds: Double,
        isPlaying: Bool,
        reduceMotion: Bool
    ) -> [Double] {
        guard count > 0 else { return [] }
        guard isPlaying, !reduceMotion, playbackSeconds.isFinite else {
            return (0..<count).map { idx in
                let center = Double(count - 1) / 2.0
                let dist = abs(Double(idx) - center) / max(1.0, center)
                return 0.15 + 0.15 * (1.0 - dist)
            }
        }
        return (0..<count).map { idx in
            let norm = Double(idx) / Double(max(1, count - 1))
            let wave1 = sin(playbackSeconds * 4.2 + norm * 5.0)
            let wave2 = cos(playbackSeconds * 2.7 - norm * 8.3)
            let combined = (wave1 * 0.6 + wave2 * 0.4 + 1.0) / 2.0
            return min(1.0, max(0.12, 0.14 + combined * 0.86))
        }
    }
}

// MARK: - What's New Catalog

public struct WhatsNewEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let version: String
    public let title: String
    public let highlights: [String]

    public init(id: String, version: String, title: String, highlights: [String]) {
        self.id = id
        self.version = version
        self.title = title
        self.highlights = highlights
    }
}

public enum WhatsNewCatalog {
    public static let entries: [WhatsNewEntry] = [
        WhatsNewEntry(
            id: "r5-customization",
            version: "Round 5 · Customization & Release",
            title: "All 8 Looks, Modules, Pass & Nearby Jam",
            highlights: [
                "Added Astral Interactive, Spotifusion, Glassify, LiquidMusic, and Cupertino Looks alongside Astral Basic, Starry Night, and Squared.",
                "Added Appearance controls: custom Accent presets, AMOLED pure black, Font styles, Stars over any Look, Glass intensity, Cover glow, and Visual Performance (Auto / Full / Reduced).",
                "Added the opt-in Modules tab with playback-synced visualizers and foreground music haptics on iPhone.",
                "Added Extensions & Custom Themes management with JSON theme import and live styling.",
                "Wired Pass LAN transfer (QR receive, link/QR send with confirmation) and opt-in Nearby Jam Bluetooth discovery/advertising.",
                "Added About, GPL-3.0 Licences viewer, What's New, and in-app Logbook."
            ]
        ),
        WhatsNewEntry(
            id: "r4-social-devices",
            version: "Round 4 · Social & Devices",
            title: "Jam, Spotify Connect, Profiles & Diagnostics",
            highlights: [
                "Added Spotify Jam hosting, invite links, QR sharing/scanning, and participant roster controls.",
                "Added Spotify Connect device list, playback transfer, remote volume, and native AirPlay/Bluetooth route picker.",
                "Added User Profiles, Friend Activity, inbound deep-link routing, and Source Diagnostics / Stats for Nerds."
            ]
        ),
        WhatsNewEntry(
            id: "r3-playback-depth",
            version: "Round 3 · Playback Depth & Offline",
            title: "Downloads, Local Files, Podcasts, Radio & Lyrics Tools",
            highlights: [
                "Added Downloads, Local Audio Files import, Listening Recap, Live Radio, and Podcast Show routes.",
                "Added Podcast SponsorBlock skipping with guarded Undo toast, Equalizer, and Transitions & AutoMix settings.",
                "Added Lyric timing offsets, keep-screen-on, and lyric sharing."
            ]
        )
    ]
}
