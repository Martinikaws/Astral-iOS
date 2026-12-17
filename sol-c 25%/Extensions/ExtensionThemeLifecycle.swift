// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: base/extensions/UiStyle.kt and app/extensions/ExtensionLook.kt.
// iOS 15.0+ / macOS 12+ compatible (Foundation + Combine only; UI layer converts ARGB UInt32 to SwiftUI Color).

import Combine
import Foundation

// MARK: - UI Parts & Theme Style Schema

/// Named UI elements that a custom theme (`ui.style`) is allowed to hide.
/// Mirrors Android `UiPart` (`FEED-EXTENSIONS.md` §6).
public enum ExtensionUIPart: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case homeDJ = "home.dj"
    case playerLyricsCard = "player.lyrics-card"
    case playerSource = "player.source"
    case playerCapsule = "player.capsule"
}

/// Declarative theme configuration embedded in `manifest.json` under `"ui"`.
/// Nothing is drawn by extension code: the app validates and applies these tokens natively
/// and suspends them whenever a `ProtectedSurfaceGuard` token (sign-in, consent, auth) is active.
public struct ExtensionUIStyle: Codable, Equatable, Sendable {
    public static let accentKey = "accent"
    public static let backgroundKey = "background"
    public static let surfaceKey = "surface"
    public static let knownColorKeys: Set<String> = [accentKey, backgroundKey, surfaceKey]

    public static let navOrderKey = "nav"
    public static let validNavTabs: [String] = ["home", "search", "library"]

    public static let textSelectorKey = "text"
    public static let scalePropertyKey = "scale"
    public static let minTextScale: Double = 0.85
    public static let maxTextScale: Double = 1.30

    public static let homeBlocksKey = "home"
    public static let maxHideParts = 20
    /// Brighter than this relative luminance (0.0 = black, 1.0 = white), a background or surface
    /// would make Astral's white foreground text unreadable and is ignored.
    public static let maxBackgroundLuminance: Double = 0.2

    /// Color overrides keyed by `"accent"`, `"background"`, `"surface"` (`#RRGGBB` or `#AARRGGBB`).
    public let colors: [String: String]
    /// UI part keys to hide (see `ExtensionUIPart`).
    public let hide: [String]
    /// Element ordering overrides (currently `"nav": ["home", "search", "library"]`).
    public let order: [String: [String]]
    /// Numeric style properties per selector (currently `styles["text"]["scale"]`).
    public let textScale: Double?
    /// Raw unknown selector/property keys preserved for author warnings without breaking decoding.
    public let unknownStyleSelectors: [String]
    public let unknownTextProperties: [String]
    /// Optional raw JSON string for `blocks.home` (validated separately as a JSON array/object).
    public let homeBlocksJSON: String?
    /// Unknown block placement keys preserved for author warnings.
    public let unknownBlockPlaces: [String]

    private enum CodingKeys: String, CodingKey {
        case colors, hide, order, styles, blocks
    }

    public init(
        colors: [String: String] = [:],
        hide: [String] = [],
        order: [String: [String]] = [:],
        textScale: Double? = nil,
        unknownStyleSelectors: [String] = [],
        unknownTextProperties: [String] = [],
        homeBlocksJSON: String? = nil,
        unknownBlockPlaces: [String] = []
    ) {
        self.colors = colors
        self.hide = hide
        self.order = order
        self.textScale = textScale
        self.unknownStyleSelectors = unknownStyleSelectors
        self.unknownTextProperties = unknownTextProperties
        self.homeBlocksJSON = homeBlocksJSON
        self.unknownBlockPlaces = unknownBlockPlaces
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.colors = (try c.decodeIfPresent([String: String].self, forKey: .colors)) ?? [:]
        self.hide = (try c.decodeIfPresent([String].self, forKey: .hide)) ?? []
        self.order = (try c.decodeIfPresent([String: [String]].self, forKey: .order)) ?? [:]

        // Decode `styles` permissively so newer selectors/properties don't fail older apps.
        var parsedScale: Double?
        var extraSelectors: [String] = []
        var extraTextProps: [String] = []
        if let rawStyles = try c.decodeIfPresent([String: [String: ExtensionJSONValue]].self, forKey: .styles) {
            for (selector, props) in rawStyles {
                if selector == Self.textSelectorKey {
                    for (prop, val) in props {
                        if prop == Self.scalePropertyKey {
                            parsedScale = val.doubleValue
                        } else {
                            extraTextProps.append(prop)
                        }
                    }
                } else {
                    extraSelectors.append(selector)
                }
            }
        }
        self.textScale = parsedScale
        self.unknownStyleSelectors = extraSelectors.sorted()
        self.unknownTextProperties = extraTextProps.sorted()

        var parsedHomeJSON: String?
        var extraBlockPlaces: [String] = []
        if let rawBlocks = try c.decodeIfPresent([String: ExtensionJSONValue].self, forKey: .blocks) {
            for (place, val) in rawBlocks {
                if place == Self.homeBlocksKey {
                    if let data = try? JSONEncoder().encode(val) {
                        parsedHomeJSON = String(decoding: data, as: UTF8.self)
                    }
                } else {
                    extraBlockPlaces.append(place)
                }
            }
        }
        self.homeBlocksJSON = parsedHomeJSON
        self.unknownBlockPlaces = extraBlockPlaces.sorted()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if !colors.isEmpty { try c.encode(colors, forKey: .colors) }
        if !hide.isEmpty { try c.encode(hide, forKey: .hide) }
        if !order.isEmpty { try c.encode(order, forKey: .order) }
        if let textScale {
            try c.encode([Self.textSelectorKey: [Self.scalePropertyKey: textScale]], forKey: .styles)
        }
        if let homeBlocksJSON,
           let data = homeBlocksJSON.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(ExtensionJSONValue.self, from: data) {
            try c.encode([Self.homeBlocksKey: decoded], forKey: .blocks)
        }
    }

    public var isEmpty: Bool {
        colors.isEmpty
            && hide.isEmpty
            && order.isEmpty
            && textScale == nil
            && unknownStyleSelectors.isEmpty
            && homeBlocksJSON == nil
            && unknownBlockPlaces.isEmpty
    }

    /// Blocking validation problems (empty = valid for installation).
    public func problems() -> [String] {
        var issues: [String] = []
        if isEmpty {
            issues.append("ui: nothing to change (colors, hide, order, styles or blocks)")
        }
        for (key, value) in colors where Self.knownColorKeys.contains(key) {
            if Self.parseARGB(value) == nil {
                issues.append("ui.colors.\(key) \"\(value)\": expected #RRGGBB or #AARRGGBB")
            }
        }
        if hide.count > Self.maxHideParts {
            issues.append("ui.hide: \(Self.maxHideParts) parts at most")
        }
        if let tabs = order[Self.navOrderKey] {
            if tabs.count != Self.validNavTabs.count || Set(tabs) != Set(Self.validNavTabs) {
                issues.append("ui.order.nav: must contain each of \(Self.validNavTabs.joined(separator: ", ")) once")
            }
        }
        if let scale = textScale {
            if !scale.isFinite || scale < Self.minTextScale || scale > Self.maxTextScale {
                issues.append("ui.styles.text.scale: must be between \(Self.minTextScale) and \(Self.maxTextScale)")
            }
        }
        if let homeBlocksJSON {
            if let data = homeBlocksJSON.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data),
               obj is [Any] {
                // Valid JSON array of native blocks.
            } else {
                issues.append("ui.blocks.home: must be a JSON array of blocks")
            }
        }
        return issues
    }

    /// Non-blocking author warnings for unknown keys or ignored colors (never refuses installation).
    public func warnings() -> [String] {
        var list: [String] = []
        for key in colors.keys.sorted() where !Self.knownColorKeys.contains(key) {
            list.append("ui.colors.\(key): unknown color key, ignored")
        }
        for (key, value) in colors where key == Self.backgroundKey || key == Self.surfaceKey {
            if let argb = Self.parseARGB(value) {
                if (argb >> 24) != 0xFF {
                    list.append("ui.colors.\(key): must be opaque (#RRGGBB or #FF...), ignored")
                } else if Self.relativeLuminance(argb: argb) > Self.maxBackgroundLuminance {
                    list.append("ui.colors.\(key): too bright for white text (luminance > \(Self.maxBackgroundLuminance)), ignored")
                }
            }
        }
        for part in hide where ExtensionUIPart(rawValue: part) == nil {
            list.append("ui.hide \"\(part)\": unknown part, ignored")
        }
        for key in order.keys.sorted() where key != Self.navOrderKey {
            list.append("ui.order.\(key): unknown order target, ignored")
        }
        for sel in unknownStyleSelectors {
            list.append("ui.styles.\(sel): unknown selector, ignored")
        }
        for prop in unknownTextProperties {
            list.append("ui.styles.text.\(prop): unknown property, ignored")
        }
        for place in unknownBlockPlaces {
            list.append("ui.blocks.\(place): unknown place, ignored")
        }
        return list
    }

    // MARK: - Color Parsing & WCAG Luminance

    /// Parses `#RRGGBB` (opaque alpha `0xFF`) or `#AARRGGBB` into an ARGB `UInt32`.
    public static func parseARGB(_ text: String) -> UInt32? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("#") else { return nil }
        let hex = String(trimmed.dropFirst())
        guard hex.count == 6 || hex.count == 8,
              hex.unicodeScalars.allSatisfy({
                  ($0.value >= 48 && $0.value <= 57)
                      || ($0.value >= 65 && $0.value <= 70)
                      || ($0.value >= 97 && $0.value <= 102)
              }),
              let raw = UInt32(hex, radix: 16) else {
            return nil
        }
        return hex.count == 6 ? (0xFF00_0000 | raw) : raw
    }

    /// Relative WCAG luminance of an ARGB color (`0.0` black to `1.0` white), matching Android `UiStyle.luminance`.
    public static func relativeLuminance(argb: UInt32) -> Double {
        func linearize(_ channel: UInt32) -> Double {
            let c = Double(channel & 0xFF) / 255.0
            return c <= 0.03928 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
        }
        let r = linearize(argb >> 16)
        let g = linearize(argb >> 8)
        let b = linearize(argb)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }
}

/// Minimal `Codable` JSON value helper for forward-compatible decoding of `ui.styles` and `ui.blocks`.
public enum ExtensionJSONValue: Codable, Equatable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: ExtensionJSONValue])
    case array([ExtensionJSONValue])
    case null

    public var doubleValue: Double? {
        if case .number(let n) = self { return n }
        return nil
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? container.decode(Double.self) {
            self = .number(n)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let arr = try? container.decode([ExtensionJSONValue].self) {
            self = .array(arr)
        } else if let obj = try? container.decode([String: ExtensionJSONValue].self) {
            self = .object(obj)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let s): try container.encode(s)
        case .number(let n): try container.encode(n)
        case .bool(let b): try container.encode(b)
        case .object(let obj): try container.encode(obj)
        case .array(let arr): try container.encode(arr)
        case .null: try container.encodeNil()
        }
    }
}

// MARK: - Applied Look Composition

/// Effective merged styling produced by enabled `ui.style` extensions (or a live preview).
/// For colors, navOrder, and textScale, the first extension in priority order that sets a valid
/// value wins. Hidden parts union together. Home blocks preserve extension order.
public struct AppliedExtensionLook: Equatable, Sendable {
    public struct HomeBlockBundle: Equatable, Sendable {
        public let extensionId: String
        public let blocksJSON: String

        public init(extensionId: String, blocksJSON: String) {
            self.extensionId = extensionId
            self.blocksJSON = blocksJSON
        }
    }

    public static let none = AppliedExtensionLook()

    /// Validated ARGB colors keyed by `"accent"`, `"background"`, `"surface"`.
    public let colors: [String: UInt32]
    /// Union of hidden UI parts.
    public let hidden: Set<ExtensionUIPart>
    /// Custom tab order (`["home", "search", "library"]` permutation), or `nil` for default.
    public let navOrder: [String]?
    /// Text scale override (`0.85 ... 1.30`), or `nil` for default (`1.0`).
    public let textScale: Double?
    /// Home blocks contributed by enabled themes, in priority order.
    public let homeBlocks: [HomeBlockBundle]

    public var accentARGB: UInt32? { colors[ExtensionUIStyle.accentKey] }
    public var backgroundARGB: UInt32? { colors[ExtensionUIStyle.backgroundKey] }
    public var surfaceARGB: UInt32? { colors[ExtensionUIStyle.surfaceKey] }
    public var isEmpty: Bool { self == .none }

    public init(
        colors: [String: UInt32] = [:],
        hidden: Set<ExtensionUIPart> = [],
        navOrder: [String]? = nil,
        textScale: Double? = nil,
        homeBlocks: [HomeBlockBundle] = []
    ) {
        self.colors = colors
        self.hidden = hidden
        self.navOrder = navOrder
        self.textScale = textScale
        self.homeBlocks = homeBlocks
    }

    public func hides(_ part: ExtensionUIPart) -> Bool {
        hidden.contains(part)
    }

    /// Composes `looks` in priority order (first valid value wins per key; invalid/bright backgrounds skipped).
    public static func compose(_ looks: [(extensionId: String, style: ExtensionUIStyle)]) -> AppliedExtensionLook {
        var colors: [String: UInt32] = [:]
        var hidden: Set<ExtensionUIPart> = []
        var navOrder: [String]?
        var textScale: Double?
        var homeBlocks: [HomeBlockBundle] = []

        for (id, ui) in looks {
            for key in [ExtensionUIStyle.accentKey, ExtensionUIStyle.backgroundKey, ExtensionUIStyle.surfaceKey] {
                guard colors[key] == nil, let raw = ui.colors[key],
                      let argb = ExtensionUIStyle.parseARGB(raw) else {
                    continue
                }
                if key != ExtensionUIStyle.accentKey {
                    let isOpaque = (argb >> 24) == 0xFF
                    let isDarkEnough = ExtensionUIStyle.relativeLuminance(argb: argb) <= ExtensionUIStyle.maxBackgroundLuminance
                    guard isOpaque && isDarkEnough else { continue }
                }
                colors[key] = argb
            }

            for rawPart in ui.hide {
                if let part = ExtensionUIPart(rawValue: rawPart) {
                    hidden.insert(part)
                }
            }

            if navOrder == nil, let tabs = ui.order[ExtensionUIStyle.navOrderKey],
               tabs.count == ExtensionUIStyle.validNavTabs.count,
               Set(tabs) == Set(ExtensionUIStyle.validNavTabs) {
                navOrder = tabs
            }

            if textScale == nil, let scale = ui.textScale,
               scale.isFinite,
               scale >= ExtensionUIStyle.minTextScale,
               scale <= ExtensionUIStyle.maxTextScale {
                textScale = scale
            }

            if let json = ui.homeBlocksJSON, !json.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                homeBlocks.append(HomeBlockBundle(extensionId: id, blocksJSON: json))
            }
        }

        return AppliedExtensionLook(
            colors: colors,
            hidden: hidden,
            navOrder: navOrder,
            textScale: textScale,
            homeBlocks: homeBlocks
        )
    }
}

// MARK: - Protected Surface Guard & Theme Lifecycle Coordinator

/// Token representing an active protected surface (provider sign-in sheet, extension permission
/// consent dialog, or Pass confirmation). Releasing the token restores custom theming.
public struct ProtectedSurfaceToken: Equatable, Hashable, Sendable {
    public let id: UUID
    public let surfaceName: String

    public init(id: UUID = UUID(), surfaceName: String) {
        self.id = id
        self.surfaceName = surfaceName
    }
}

/// Tracks whether any protected surface is currently visible so custom themes cannot spoof
/// or obscure sign-in, permission consent, or security prompts.
@MainActor
public final class ProtectedSurfaceGuard: ObservableObject {
    @Published public private(set) var activeSurfaces: Set<ProtectedSurfaceToken> = []

    public var isProtected: Bool { !activeSurfaces.isEmpty }

    public init() {}

    @discardableResult
    public func enter(_ surfaceName: String) -> ProtectedSurfaceToken {
        let token = ProtectedSurfaceToken(surfaceName: surfaceName)
        activeSurfaces.insert(token)
        return token
    }

    public func leave(_ token: ProtectedSurfaceToken) {
        activeSurfaces.remove(token)
    }

    public func clearAll() {
        activeSurfaces.removeAll()
    }
}

/// Owns live custom theme resolution, preview override, and protected-surface shielding.
/// UI (`LookStore` / `AstralLookTokens`) observes `effectiveLook` and `isShielded`.
@MainActor
public final class ExtensionThemeCoordinator: ObservableObject {
    @Published public private(set) var installedLook: AppliedExtensionLook = .none
    @Published public private(set) var previewingThemeId: String?
    @Published public private(set) var previewLook: AppliedExtensionLook?
    @Published public private(set) var isShielded: Bool = false

    /// What the UI should actually apply right now: `.none` whenever a protected surface is active,
    /// otherwise the active preview theme if previewing, otherwise the composed installed themes.
    public var effectiveLook: AppliedExtensionLook {
        if isShielded || surfaceGuard.isProtected { return .none }
        return previewLook ?? installedLook
    }

    public let surfaceGuard: ProtectedSurfaceGuard
    private var cancellables: Set<AnyCancellable> = []

    public init(surfaceGuard: ProtectedSurfaceGuard? = nil) {
        let surfaceGuard = surfaceGuard ?? ProtectedSurfaceGuard()
        self.surfaceGuard = surfaceGuard
        self.isShielded = surfaceGuard.isProtected

        surfaceGuard.$activeSurfaces
            .map { !$0.isEmpty }
            .removeDuplicates()
            .sink { [weak self] shielded in
                self?.isShielded = shielded
            }
            .store(in: &cancellables)
    }

    /// Updates the composed look from the currently enabled `ui.style` extensions in priority order.
    public func updateInstalledThemes(_ themes: [(extensionId: String, style: ExtensionUIStyle)]) {
        let next = AppliedExtensionLook.compose(themes)
        if installedLook != next {
            installedLook = next
        }
    }

    /// Starts a live non-destructive preview of a candidate theme before installation or activation.
    public func beginPreview(extensionId: String, style: ExtensionUIStyle) {
        previewingThemeId = extensionId
        previewLook = AppliedExtensionLook.compose([(extensionId: extensionId, style: style)])
    }

    /// Ends the active theme preview and returns to `installedLook`.
    public func endPreview() {
        previewingThemeId = nil
        previewLook = nil
    }
}
