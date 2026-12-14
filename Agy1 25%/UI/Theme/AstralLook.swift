// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Local mock UI types pending shared interface confirmation from orchestrator.

import Combine
import Foundation
import SwiftUI

enum AstralLookID: String, CaseIterable, Identifiable, Hashable {
    case basic
    case starryNight
    case squared

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .basic:
            return "Astral Basic"
        case .starryNight:
            return "Starry Night"
        case .squared:
            return "Squared"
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
        }
    }

    var isImplemented: Bool {
        switch self {
        case .basic, .starryNight, .squared:
            return true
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

    // TODO (audit M-4): back this with Agy2's AppSettings.look (AppLook raw values CLASSIC / STARRY_NIGHT /
    // SQUARED) through a mapper in Contracts.swift. Until then the choice is kept under a UI-only key.
    private static let storageKey = "astral.ui.look"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let raw = defaults.string(forKey: Self.storageKey),
           let stored = AstralLookID(rawValue: raw),
           stored.isImplemented {
            activeLook = stored
        }
    }

    var tokens: AstralLookTokens {
        switch activeLook {
        case .basic:
            return .basic
        case .starryNight:
            return .starryNight
        case .squared:
            return .squared
        }
    }

    func selectLook(_ look: AstralLookID) {
        guard look.isImplemented else { return }
        activeLook = look
        defaults.set(look.rawValue, forKey: Self.storageKey)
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
