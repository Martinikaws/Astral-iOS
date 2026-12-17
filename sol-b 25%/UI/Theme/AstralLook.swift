// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Combine
import Foundation
import SwiftUI

enum AstralLookID: String, CaseIterable, Identifiable, Hashable {
    case basic
    case starryNight
    case squared
    case astralInteractive
    case spotifusion
    case glassify
    case liquidMusic
    case cupertino

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .basic:
            return "Astral Basic"
        case .starryNight:
            return "Starry Night"
        case .squared:
            return "Squared"
        case .astralInteractive:
            return "Astral Interactive"
        case .spotifusion:
            return "Spotifusion"
        case .glassify:
            return "Glassify"
        case .liquidMusic:
            return "LiquidMusic"
        case .cupertino:
            return "Cupertino"
        }
    }

    var summary: String {
        switch self {
        case .basic:
            return "Classic deep midnight blue surfaces with warm starlight accents."
        case .starryNight:
            return "Animated starfield sky, translucent navy veil, faint gold hairlines, and light titles."
        case .squared:
            return "Floating glass tab bar, ambient artwork backdrop, and drag-to-expand multi-stage player."
        case .astralInteractive:
            return "Luminous deep-cosmos glass surfaces with arctic cyan highlights and ambient depth."
        case .spotifusion:
            return "Crisp dark charcoal cards with vibrant emerald accents and bold editorial contrast."
        case .glassify:
            return "Layered frosted-glass panes, specular hairlines, and cool ice-blue illumination."
        case .liquidMusic:
            return "Fluid indigo-plum ambient wash, floating glass chrome, and soft rose-violet accents."
        case .cupertino:
            return "Clean native obsidian surfaces, crisp coral highlights, and grouped Apple-style chrome."
        }
    }

    var isImplemented: Bool { true }

    /// Maps to Agy2's persistent `AppLook` enum for `:pass` transfer and `AppSettings` sync.
    var appLook: AppLook {
        switch self {
        case .basic: return .classic
        case .astralInteractive: return .immersive
        case .spotifusion: return .spotifusion
        case .glassify: return .glassify
        case .liquidMusic: return .liquidMusic
        case .starryNight: return .starryNight
        case .cupertino: return .cupertino
        case .squared: return .squared
        }
    }

    init(appLook: AppLook) {
        switch appLook {
        case .classic: self = .basic
        case .immersive: self = .astralInteractive
        case .spotifusion: self = .spotifusion
        case .glassify: self = .glassify
        case .liquidMusic: self = .liquidMusic
        case .starryNight: self = .starryNight
        case .cupertino: self = .cupertino
        case .squared: self = .squared
        }
    }
}

struct AstralLookTokens {
    let background: Color
    let skyTop: Color
    let skyBottom: Color
    let pageVeil: Color
    let surface: Color
    let elevatedSurface: Color
    let chromeSurface: Color
    let opaqueSurface: Color
    let opaqueElevatedSurface: Color
    let opaqueChromeSurface: Color
    let accent: Color
    let onAccent: Color
    let primaryText: Color
    let secondaryText: Color
    let hairline: Color
    let showsCardHairline: Bool
    let usesStarfieldBackdrop: Bool
    let usesAmbientArtworkBackdrop: Bool
    let usesFloatingGlassChrome: Bool
    let titleWeight: Font.Weight
    let titleTracking: CGFloat
    let cardCornerRadius: CGFloat
    let controlCornerRadius: CGFloat
    let chromeCornerRadius: CGFloat
    let spacingSmall: CGFloat
    let spacingMedium: CGFloat
    let spacingLarge: CGFloat

    static let basic = AstralLookTokens(
        background: Color(hex: 0x0A1422),
        skyTop: Color(hex: 0x0A1422),
        skyBottom: Color(hex: 0x0A1422),
        pageVeil: .clear,
        surface: Color(hex: 0x152238),
        elevatedSurface: Color(hex: 0x1D2E4A),
        chromeSurface: Color(hex: 0x152238),
        opaqueSurface: Color(hex: 0x152238),
        opaqueElevatedSurface: Color(hex: 0x1D2E4A),
        opaqueChromeSurface: Color(hex: 0x152238),
        accent: Color(hex: 0xFFF3C4),
        onAccent: Color(hex: 0x0A1422),
        primaryText: .white,
        secondaryText: Color(hex: 0xADB5BD),
        hairline: Color.white.opacity(0.12),
        showsCardHairline: false,
        usesStarfieldBackdrop: false,
        usesAmbientArtworkBackdrop: false,
        usesFloatingGlassChrome: false,
        titleWeight: .bold,
        titleTracking: 0,
        cardCornerRadius: 14,
        controlCornerRadius: 14,
        chromeCornerRadius: 14,
        spacingSmall: 8,
        spacingMedium: 16,
        spacingLarge: 24
    )

    static let starryNight = AstralLookTokens(
        background: Color(hex: 0x0A1422),
        skyTop: Color(hex: 0x000000),
        skyBottom: Color(hex: 0x142B44),
        pageVeil: Color(hex: 0x0A1422, alpha: 0.34),
        surface: Color(hex: 0x152238, alpha: 0.85),
        elevatedSurface: Color(hex: 0x1E3250, alpha: 0.90),
        chromeSurface: Color(hex: 0x152238, alpha: 0.88),
        opaqueSurface: Color(hex: 0x152238),
        opaqueElevatedSurface: Color(hex: 0x1E3250),
        opaqueChromeSurface: Color(hex: 0x152238),
        accent: Color(hex: 0xFFF3C4),
        onAccent: Color(hex: 0x0A1422),
        primaryText: .white,
        secondaryText: Color(hex: 0xADB5BD),
        hairline: Color(hex: 0xFFF3C4, alpha: 0.16),
        showsCardHairline: true,
        usesStarfieldBackdrop: true,
        usesAmbientArtworkBackdrop: false,
        usesFloatingGlassChrome: false,
        titleWeight: .light,
        titleTracking: 0.6,
        cardCornerRadius: 14,
        controlCornerRadius: 14,
        chromeCornerRadius: 22,
        spacingSmall: 8,
        spacingMedium: 16,
        spacingLarge: 24
    )

    static let squared = AstralLookTokens(
        background: Color(hex: 0x0D0E11),
        skyTop: Color(hex: 0x161822),
        skyBottom: Color(hex: 0x0B0D10),
        pageVeil: Color(hex: 0x0D0E11, alpha: 0.28),
        surface: Color.white.opacity(0.10),
        elevatedSurface: Color.white.opacity(0.16),
        chromeSurface: Color(hex: 0x1A1C22, alpha: 0.82),
        opaqueSurface: Color(hex: 0x1C1F27),
        opaqueElevatedSurface: Color(hex: 0x282C36),
        opaqueChromeSurface: Color(hex: 0x181A20),
        accent: Color(hex: 0x9B82F3),
        onAccent: Color(hex: 0x0B0D10),
        primaryText: Color(hex: 0xF7F8FA),
        secondaryText: Color(hex: 0xF7F8FA, alpha: 0.66),
        hairline: Color.white.opacity(0.16),
        showsCardHairline: true,
        usesStarfieldBackdrop: false,
        usesAmbientArtworkBackdrop: true,
        usesFloatingGlassChrome: true,
        titleWeight: .semibold,
        titleTracking: -0.2,
        cardCornerRadius: 16,
        controlCornerRadius: 12,
        chromeCornerRadius: 28,
        spacingSmall: 8,
        spacingMedium: 16,
        spacingLarge: 24
    )

    static let astralInteractive = AstralLookTokens(
        background: Color(hex: 0x07111C),
        skyTop: Color(hex: 0x040B14),
        skyBottom: Color(hex: 0x10253A),
        pageVeil: Color(hex: 0x07111C, alpha: 0.30),
        surface: Color(hex: 0x12263A, alpha: 0.78),
        elevatedSurface: Color(hex: 0x1A344F, alpha: 0.86),
        chromeSurface: Color(hex: 0x0E1E2E, alpha: 0.86),
        opaqueSurface: Color(hex: 0x12263A),
        opaqueElevatedSurface: Color(hex: 0x1A344F),
        opaqueChromeSurface: Color(hex: 0x0E1E2E),
        accent: Color(hex: 0x5CE1E6),
        onAccent: Color(hex: 0x07151A),
        primaryText: Color(hex: 0xF4FAFF),
        secondaryText: Color(hex: 0xA8C3D6),
        hairline: Color(hex: 0x5CE1E6, alpha: 0.20),
        showsCardHairline: true,
        usesStarfieldBackdrop: false,
        usesAmbientArtworkBackdrop: true,
        usesFloatingGlassChrome: false,
        titleWeight: .medium,
        titleTracking: 0.3,
        cardCornerRadius: 16,
        controlCornerRadius: 14,
        chromeCornerRadius: 20,
        spacingSmall: 8,
        spacingMedium: 16,
        spacingLarge: 24
    )

    static let spotifusion = AstralLookTokens(
        background: Color(hex: 0x101113),
        skyTop: Color(hex: 0x101113),
        skyBottom: Color(hex: 0x101113),
        pageVeil: .clear,
        surface: Color(hex: 0x1B1D20),
        elevatedSurface: Color(hex: 0x26292E),
        chromeSurface: Color(hex: 0x16181A),
        opaqueSurface: Color(hex: 0x1B1D20),
        opaqueElevatedSurface: Color(hex: 0x26292E),
        opaqueChromeSurface: Color(hex: 0x16181A),
        accent: Color(hex: 0x1ED760),
        onAccent: Color(hex: 0x08140C),
        primaryText: Color(hex: 0xFFFFFF),
        secondaryText: Color(hex: 0xB3B7BC),
        hairline: Color.white.opacity(0.09),
        showsCardHairline: false,
        usesStarfieldBackdrop: false,
        usesAmbientArtworkBackdrop: false,
        usesFloatingGlassChrome: false,
        titleWeight: .bold,
        titleTracking: -0.3,
        cardCornerRadius: 10,
        controlCornerRadius: 20,
        chromeCornerRadius: 14,
        spacingSmall: 8,
        spacingMedium: 16,
        spacingLarge: 24
    )

    static let glassify = AstralLookTokens(
        background: Color(hex: 0x0B101A),
        skyTop: Color(hex: 0x101A2C),
        skyBottom: Color(hex: 0x070B12),
        pageVeil: Color(hex: 0x0B101A, alpha: 0.24),
        surface: Color.white.opacity(0.11),
        elevatedSurface: Color.white.opacity(0.18),
        chromeSurface: Color(hex: 0x162033, alpha: 0.78),
        opaqueSurface: Color(hex: 0x182235),
        opaqueElevatedSurface: Color(hex: 0x22304A),
        opaqueChromeSurface: Color(hex: 0x141C2B),
        accent: Color(hex: 0x7AB8FF),
        onAccent: Color(hex: 0x08121E),
        primaryText: Color(hex: 0xF5F9FF),
        secondaryText: Color(hex: 0xC2D4EC, alpha: 0.78),
        hairline: Color.white.opacity(0.22),
        showsCardHairline: true,
        usesStarfieldBackdrop: false,
        usesAmbientArtworkBackdrop: true,
        usesFloatingGlassChrome: false,
        titleWeight: .semibold,
        titleTracking: 0.1,
        cardCornerRadius: 18,
        controlCornerRadius: 16,
        chromeCornerRadius: 24,
        spacingSmall: 8,
        spacingMedium: 16,
        spacingLarge: 24
    )

    static let liquidMusic = AstralLookTokens(
        background: Color(hex: 0x0E0A16),
        skyTop: Color(hex: 0x1B112B),
        skyBottom: Color(hex: 0x0A0812),
        pageVeil: Color(hex: 0x0E0A16, alpha: 0.25),
        surface: Color.white.opacity(0.11),
        elevatedSurface: Color.white.opacity(0.18),
        chromeSurface: Color(hex: 0x1B1426, alpha: 0.80),
        opaqueSurface: Color(hex: 0x1F182D),
        opaqueElevatedSurface: Color(hex: 0x2C223F),
        opaqueChromeSurface: Color(hex: 0x181224),
        accent: Color(hex: 0xF284B6),
        onAccent: Color(hex: 0x190912),
        primaryText: Color(hex: 0xFCF7FF),
        secondaryText: Color(hex: 0xDECBE8, alpha: 0.74),
        hairline: Color.white.opacity(0.20),
        showsCardHairline: true,
        usesStarfieldBackdrop: false,
        usesAmbientArtworkBackdrop: true,
        usesFloatingGlassChrome: true,
        titleWeight: .semibold,
        titleTracking: -0.1,
        cardCornerRadius: 20,
        controlCornerRadius: 18,
        chromeCornerRadius: 30,
        spacingSmall: 8,
        spacingMedium: 16,
        spacingLarge: 24
    )

    static let cupertino = AstralLookTokens(
        background: Color(hex: 0x000000),
        skyTop: Color(hex: 0x0A0A0C),
        skyBottom: Color(hex: 0x000000),
        pageVeil: .clear,
        surface: Color(hex: 0x1C1C1E),
        elevatedSurface: Color(hex: 0x2C2C2E),
        chromeSurface: Color(hex: 0x161618, alpha: 0.94),
        opaqueSurface: Color(hex: 0x1C1C1E),
        opaqueElevatedSurface: Color(hex: 0x2C2C2E),
        opaqueChromeSurface: Color(hex: 0x161618),
        accent: Color(hex: 0xFA2D48),
        onAccent: Color.white,
        primaryText: Color.white,
        secondaryText: Color(hex: 0xAEAEB2),
        hairline: Color.white.opacity(0.14),
        showsCardHairline: true,
        usesStarfieldBackdrop: false,
        usesAmbientArtworkBackdrop: false,
        usesFloatingGlassChrome: false,
        titleWeight: .bold,
        titleTracking: -0.25,
        cardCornerRadius: 12,
        controlCornerRadius: 10,
        chromeCornerRadius: 16,
        spacingSmall: 8,
        spacingMedium: 16,
        spacingLarge: 24
    )

    func resolvedSurface(reduceTransparency: Bool) -> Color {
        reduceTransparency ? opaqueSurface : surface
    }

    func resolvedElevatedSurface(reduceTransparency: Bool) -> Color {
        reduceTransparency ? opaqueElevatedSurface : elevatedSurface
    }

    func resolvedChromeSurface(reduceTransparency: Bool) -> Color {
        reduceTransparency ? opaqueChromeSurface : chromeSurface
    }
}

@MainActor
final class LookStore: ObservableObject {
    @Published var activeLook: AstralLookID = .basic
    @Published var accentPresetID: String = AccentColorPreset.lookDefaultID
    @Published var amoledBlackEnabled: Bool = false
    @Published var fontStyle: AppFontStyle = .default
    @Published var starsOverlayEnabled: Bool = false
    @Published var shootingStarsEnabled: Bool = true
    @Published var glassIntensity: Double = 0.78
    @Published var coverGlowEnabled: Bool = true
    @Published var visualPerformanceOverride: VisualPerformanceOverride = .auto
    @Published var musicHapticsEnabled: Bool = false
    @Published var activeCustomTheme: CustomThemeDefinition?

    private static let lookKey = "astral.ui.look"
    private static let accentKey = "astral.ui.accentPreset"
    private static let amoledKey = "astral.ui.amoledBlack"
    private static let fontKey = "astral.ui.fontStyle"
    private static let glassIntensityKey = "astral.ui.glassIntensity"
    private static let coverGlowKey = "astral.ui.coverGlow"
    private static let hapticsKey = "astral.ui.musicHaptics"
    private static let customThemeKey = "astral.ui.activeCustomTheme"

    private let defaults: UserDefaults
    private weak var boundSettings: AppSettings?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let raw = defaults.string(forKey: Self.lookKey),
           let stored = AstralLookID(rawValue: raw) {
            activeLook = stored
        }
        if let storedAccent = defaults.string(forKey: Self.accentKey), !storedAccent.isEmpty {
            accentPresetID = storedAccent
        }
        amoledBlackEnabled = defaults.bool(forKey: Self.amoledKey)
        if let rawFont = defaults.string(forKey: Self.fontKey),
           let parsedFont = AppFontStyle(rawValue: rawFont) {
            fontStyle = parsedFont
        }
        if defaults.object(forKey: Self.glassIntensityKey) != nil {
            glassIntensity = min(max(defaults.double(forKey: Self.glassIntensityKey), 0.35), 1.0)
        }
        if defaults.object(forKey: Self.coverGlowKey) != nil {
            coverGlowEnabled = defaults.bool(forKey: Self.coverGlowKey)
        }
        musicHapticsEnabled = defaults.bool(forKey: Self.hapticsKey)
        if let data = defaults.data(forKey: Self.customThemeKey),
           let decoded = try? JSONDecoder().decode(CustomThemeDefinition.self, from: data) {
            activeCustomTheme = decoded
        }
    }

    /// Binds `LookStore` to `AppSettings` so Look, Starry Night overlay, and Visual Performance
    /// stay in sync with `:pass` transfers and `PreferenceStore`.
    func attach(settings: AppSettings) {
        boundSettings = settings
        reloadFromSettings()
    }

    func reloadFromSettings() {
        guard let settings = boundSettings else { return }
        if settings.lookChosen || defaults.string(forKey: Self.lookKey) == nil {
            activeLook = AstralLookID(appLook: settings.look)
        }
        starsOverlayEnabled = settings.starryNightExtra
        shootingStarsEnabled = settings.starryNightShootingStars
        visualPerformanceOverride = settings.visualPerformanceOverride
        if settings.systemFont && fontStyle == .default {
            fontStyle = .default
        }
    }

    var fontDesign: Font.Design {
        switch fontStyle {
        case .default: return .default
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        }
    }

    /// Resolves effective frame cadence and animation switches from user override, Low Power Mode,
    /// device thermals, and Reduce Motion.
    func effectiveVisualProfile(reduceMotion: Bool) -> VisualPerformanceProfile {
        let setting: VisualPerformanceSetting
        switch visualPerformanceOverride {
        case .auto: setting = .auto
        case .full: setting = .full
        case .reduced: setting = .reduced
        }
        let thermal: DeviceThermalLevel
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: thermal = .nominal
        case .fair: thermal = .fair
        case .serious: thermal = .serious
        case .critical: thermal = .critical
        @unknown default: thermal = .nominal
        }
        return VisualPerformanceLogic.resolve(
            override: setting,
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermal: thermal,
            reduceMotion: reduceMotion
        )
    }

    var baseTokens: AstralLookTokens {
        switch activeLook {
        case .basic: return .basic
        case .starryNight: return .starryNight
        case .squared: return .squared
        case .astralInteractive: return .astralInteractive
        case .spotifusion: return .spotifusion
        case .glassify: return .glassify
        case .liquidMusic: return .liquidMusic
        case .cupertino: return .cupertino
        }
    }

    var tokens: AstralLookTokens {
        var resolved = baseTokens

        if let theme = activeCustomTheme {
            resolved = apply(customTheme: theme, onto: resolved)
        }

        if accentPresetID != AccentColorPreset.lookDefaultID,
           let preset = AccentColorPreset.preset(forID: accentPresetID) {
            resolved = AstralLookTokens(
                background: resolved.background,
                skyTop: resolved.skyTop,
                skyBottom: resolved.skyBottom,
                pageVeil: resolved.pageVeil,
                surface: resolved.surface,
                elevatedSurface: resolved.elevatedSurface,
                chromeSurface: resolved.chromeSurface,
                opaqueSurface: resolved.opaqueSurface,
                opaqueElevatedSurface: resolved.opaqueElevatedSurface,
                opaqueChromeSurface: resolved.opaqueChromeSurface,
                accent: Color(hex: preset.accentHex),
                onAccent: Color(hex: preset.onAccentHex),
                primaryText: resolved.primaryText,
                secondaryText: resolved.secondaryText,
                hairline: resolved.hairline,
                showsCardHairline: resolved.showsCardHairline,
                usesStarfieldBackdrop: resolved.usesStarfieldBackdrop,
                usesAmbientArtworkBackdrop: resolved.usesAmbientArtworkBackdrop,
                usesFloatingGlassChrome: resolved.usesFloatingGlassChrome,
                titleWeight: resolved.titleWeight,
                titleTracking: resolved.titleTracking,
                cardCornerRadius: resolved.cardCornerRadius,
                controlCornerRadius: resolved.controlCornerRadius,
                chromeCornerRadius: resolved.chromeCornerRadius,
                spacingSmall: resolved.spacingSmall,
                spacingMedium: resolved.spacingMedium,
                spacingLarge: resolved.spacingLarge
            )
        }

        if amoledBlackEnabled {
            resolved = AstralLookTokens(
                background: .black,
                skyTop: .black,
                skyBottom: Color(hex: 0x05070B),
                pageVeil: Color.black.opacity(0.42),
                surface: Color(hex: 0x0D0E11, alpha: 0.92),
                elevatedSurface: Color(hex: 0x16181D, alpha: 0.96),
                chromeSurface: Color(hex: 0x0A0B0E, alpha: 0.94),
                opaqueSurface: Color(hex: 0x0D0E11),
                opaqueElevatedSurface: Color(hex: 0x16181D),
                opaqueChromeSurface: Color(hex: 0x0A0B0E),
                accent: resolved.accent,
                onAccent: resolved.onAccent,
                primaryText: resolved.primaryText,
                secondaryText: resolved.secondaryText,
                hairline: resolved.hairline,
                showsCardHairline: true,
                usesStarfieldBackdrop: resolved.usesStarfieldBackdrop,
                usesAmbientArtworkBackdrop: resolved.usesAmbientArtworkBackdrop,
                usesFloatingGlassChrome: resolved.usesFloatingGlassChrome,
                titleWeight: resolved.titleWeight,
                titleTracking: resolved.titleTracking,
                cardCornerRadius: resolved.cardCornerRadius,
                controlCornerRadius: resolved.controlCornerRadius,
                chromeCornerRadius: resolved.chromeCornerRadius,
                spacingSmall: resolved.spacingSmall,
                spacingMedium: resolved.spacingMedium,
                spacingLarge: resolved.spacingLarge
            )
        }

        return resolved
    }

    // MARK: - Mutators

    func selectLook(_ look: AstralLookID) {
        activeLook = look
        defaults.set(look.rawValue, forKey: Self.lookKey)
        boundSettings?.look = look.appLook
        boundSettings?.lookChosen = true
    }

    func selectAccentPreset(_ id: String) {
        accentPresetID = id
        defaults.set(id, forKey: Self.accentKey)
    }

    func setAmoledBlack(_ enabled: Bool) {
        amoledBlackEnabled = enabled
        defaults.set(enabled, forKey: Self.amoledKey)
    }

    func setFontStyle(_ style: AppFontStyle) {
        fontStyle = style
        defaults.set(style.rawValue, forKey: Self.fontKey)
        boundSettings?.systemFont = (style == .default)
    }

    func setStarsOverlay(_ enabled: Bool) {
        starsOverlayEnabled = enabled
        boundSettings?.starryNightExtra = enabled
    }

    func setShootingStars(_ enabled: Bool) {
        shootingStarsEnabled = enabled
        boundSettings?.starryNightShootingStars = enabled
    }

    func setGlassIntensity(_ value: Double) {
        let clamped = min(max(value, 0.35), 1.0)
        glassIntensity = clamped
        defaults.set(clamped, forKey: Self.glassIntensityKey)
    }

    func setCoverGlow(_ enabled: Bool) {
        coverGlowEnabled = enabled
        defaults.set(enabled, forKey: Self.coverGlowKey)
    }

    func setVisualPerformance(_ override: VisualPerformanceOverride) {
        visualPerformanceOverride = override
        boundSettings?.visualPerformanceOverride = override
    }

    func setMusicHaptics(_ enabled: Bool) {
        musicHapticsEnabled = enabled
        defaults.set(enabled, forKey: Self.hapticsKey)
    }

    func applyCustomTheme(_ theme: CustomThemeDefinition?) {
        activeCustomTheme = theme
        if let theme, let encoded = try? JSONEncoder().encode(theme) {
            defaults.set(encoded, forKey: Self.customThemeKey)
        } else {
            defaults.removeObject(forKey: Self.customThemeKey)
        }
    }

    private func apply(customTheme theme: CustomThemeDefinition, onto base: AstralLookTokens) -> AstralLookTokens {
        func color(_ raw: String?, fallback: Color) -> Color {
            guard let raw, let parsed = CustomThemeParser.parseHexColor(raw) else { return fallback }
            return Color(hex: parsed.rgb, alpha: parsed.alpha)
        }
        func opaqueColor(_ raw: String?, fallback: Color) -> Color {
            guard let raw, let parsed = CustomThemeParser.parseHexColor(raw) else { return fallback }
            return Color(hex: parsed.rgb, alpha: 1.0)
        }

        let bg = color(theme.backgroundHex, fallback: base.background)
        let surface = color(theme.surfaceHex, fallback: base.surface)
        let opaqueSurf = opaqueColor(theme.surfaceHex, fallback: base.opaqueSurface)
        let elevated = color(theme.elevatedSurfaceHex, fallback: surface)
        let opaqueElev = opaqueColor(theme.elevatedSurfaceHex, fallback: opaqueSurf)
        let accentParsed = CustomThemeParser.parseHexColor(theme.accentHex)
        let accent = accentParsed.map { Color(hex: $0.rgb, alpha: $0.alpha) } ?? base.accent
        let onAccent: Color
        if let customOn = theme.onAccentHex, let parsed = CustomThemeParser.parseHexColor(customOn) {
            onAccent = Color(hex: parsed.rgb, alpha: parsed.alpha)
        } else if let accentParsed {
            onAccent = Color(hex: CustomThemeParser.contrastingForegroundHex(forRGB: accentParsed.rgb))
        } else {
            onAccent = base.onAccent
        }

        let radius = theme.cardCornerRadius.map { CGFloat($0) } ?? base.cardCornerRadius

        return AstralLookTokens(
            background: bg,
            skyTop: bg,
            skyBottom: opaqueSurf,
            pageVeil: bg.opacity(0.30),
            surface: surface,
            elevatedSurface: elevated,
            chromeSurface: surface,
            opaqueSurface: opaqueSurf,
            opaqueElevatedSurface: opaqueElev,
            opaqueChromeSurface: opaqueSurf,
            accent: accent,
            onAccent: onAccent,
            primaryText: color(theme.primaryTextHex, fallback: base.primaryText),
            secondaryText: color(theme.secondaryTextHex, fallback: base.secondaryText),
            hairline: color(theme.hairlineHex, fallback: base.hairline),
            showsCardHairline: true,
            usesStarfieldBackdrop: theme.usesStarfield ?? base.usesStarfieldBackdrop,
            usesAmbientArtworkBackdrop: theme.usesAmbientGlow ?? base.usesAmbientArtworkBackdrop,
            usesFloatingGlassChrome: theme.usesFloatingGlass ?? base.usesFloatingGlassChrome,
            titleWeight: base.titleWeight,
            titleTracking: base.titleTracking,
            cardCornerRadius: radius,
            controlCornerRadius: max(8, radius - 2),
            chromeCornerRadius: base.chromeCornerRadius,
            spacingSmall: base.spacingSmall,
            spacingMedium: base.spacingMedium,
            spacingLarge: base.spacingLarge
        )
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let red = Double((hex >> 16) & 0xFF) / 255.0
        let green = Double((hex >> 8) & 0xFF) / 255.0
        let blue = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    static func liftedAccent(fromHex hex: UInt32) -> Color {
        let red = Double((hex >> 16) & 0xFF) / 255.0
        let green = Double((hex >> 8) & 0xFF) / 255.0
        let blue = Double(hex & 0xFF) / 255.0

        func linearize(_ channel: Double) -> Double {
            channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }

        let luminance = 0.2126 * linearize(red) + 0.7152 * linearize(green) + 0.0722 * linearize(blue)
        let targetLuminance = 0.38

        guard luminance < targetLuminance else {
            return Color(.sRGB, red: red, green: green, blue: blue, opacity: 1.0)
        }

        let deficit = (targetLuminance - luminance) / targetLuminance
        let lift = min(0.62, pow(deficit, 0.85) * 0.62)

        let liftedRed = red + (1.0 - red) * lift
        let liftedGreen = green + (1.0 - green) * lift
        let liftedBlue = blue + (1.0 - blue) * lift
        return Color(.sRGB, red: liftedRed, green: liftedGreen, blue: liftedBlue, opacity: 1.0)
    }
}
