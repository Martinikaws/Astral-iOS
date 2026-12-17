// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
//
// Pure, Foundation-only adaptive window & Squared dock geometry calculator matching
// `TabletLayout.swift`, `IPAD-SPEC.md`, and Android v1.1.13 (`SquaredTabletDock.kt`,
// `SquaredShell.kt`, `SquaredPlayerScreen.kt`). Unit-tested via `sol-b 25%/Package.swift`.

import Foundation

enum AdaptiveWidthClass: String, Equatable, Hashable, Sendable {
    case compact
    case medium
    case expanded
}

enum AdaptiveHeightClass: String, Equatable, Hashable, Sendable {
    case compact
    case medium
    case expanded
}

enum SquaredDockPresentation: Equatable, Sendable {
    /// Large window (`>= 600 × 480`) with tabs 40% share >= 240 pt: 40/60 side-by-side row (or centered idle).
    case largeSplit(tabsWidth: Double)
    /// Large window (`>= 600 × 480`) with tabs 40% share < 240 pt: stacked player (<= 640) over tabs (<= 320), no folding.
    case largeStacked
    /// Compact or short-and-wide fallback: regular folding bar.
    case compactFolding
}

struct AdaptiveWindowCalculator: Equatable, Hashable, Sendable {
    static let squaredHorizontalMargin: Double = 16
    static let squaredTabletDockGap: Double = 8
    static let squaredMinSplitTabsWidth: Double = 240
    static let squaredNavRowHeight: Double = 61
    static let squaredTabletMiniPlayerHeight: Double = 64
    static let squaredClearanceScrollBreath: Double = 16
    static let squaredSleeveCompactThreshold: Double = 276
    static let starryThreePaneThreshold: Double = 1100

    let isPadIdiom: Bool
    let windowWidth: Double
    let windowHeight: Double
    let safeAreaLeading: Double
    let safeAreaTrailing: Double

    init(
        isPadIdiom: Bool,
        windowWidth: Double,
        windowHeight: Double,
        safeAreaLeading: Double = 0,
        safeAreaTrailing: Double = 0
    ) {
        self.isPadIdiom = isPadIdiom
        self.windowWidth = windowWidth.isFinite ? max(0, windowWidth) : 0
        self.windowHeight = windowHeight.isFinite ? max(0, windowHeight) : 0
        self.safeAreaLeading = safeAreaLeading.isFinite ? max(0, safeAreaLeading) : 0
        self.safeAreaTrailing = safeAreaTrailing.isFinite ? max(0, safeAreaTrailing) : 0
    }

    var widthClass: AdaptiveWidthClass {
        if windowWidth < 600 { return .compact }
        if windowWidth < 840 { return .medium }
        return .expanded
    }

    var heightClass: AdaptiveHeightClass {
        if windowHeight < 480 { return .compact }
        if windowHeight < 900 { return .medium }
        return .expanded
    }

    var isLarge: Bool {
        widthClass != .compact && heightClass != .compact
    }

    var isExpanded: Bool {
        isLarge && widthClass == .expanded
    }

    var isShortAndWide: Bool {
        heightClass == .compact && widthClass != .compact
    }

    var usesTabletShell: Bool {
        isPadIdiom && (isLarge || isShortAndWide)
    }

    var usesSquaredTabletDock: Bool {
        isPadIdiom && isLarge
    }

    var squaredDockAvailableWidth: Double {
        max(0, windowWidth - safeAreaLeading - safeAreaTrailing - (2 * Self.squaredHorizontalMargin))
    }

    var squaredSplitTabsWidth: Double {
        max(0, (squaredDockAvailableWidth - Self.squaredTabletDockGap) * 0.4)
    }

    var squaredDockPresentation: SquaredDockPresentation {
        guard usesSquaredTabletDock else { return .compactFolding }
        let tabsWidth = squaredSplitTabsWidth
        if tabsWidth >= Self.squaredMinSplitTabsWidth {
            return .largeSplit(tabsWidth: tabsWidth)
        }
        return .largeStacked
    }

    var squaredScrollFoldingEnabled: Bool {
        !usesSquaredTabletDock
    }

    func squaredBottomClearance(hasPlayer: Bool, isAccessibilitySize: Bool, isKeyboardVisible: Bool) -> Double {
        if isKeyboardVisible { return 0 }
        switch squaredDockPresentation {
        case .largeSplit:
            let tabsH = isAccessibilitySize ? 84.0 : Self.squaredNavRowHeight
            let playerH = isAccessibilitySize ? 116.0 : Self.squaredTabletMiniPlayerHeight
            let contentH = hasPlayer ? max(tabsH, playerH) : tabsH
            return contentH + Self.squaredTabletDockGap + Self.squaredClearanceScrollBreath
        case .largeStacked:
            let tabsH = isAccessibilitySize ? 84.0 : Self.squaredNavRowHeight
            let playerH = isAccessibilitySize ? 116.0 : Self.squaredTabletMiniPlayerHeight
            let contentH = hasPlayer ? (tabsH + Self.squaredTabletDockGap + playerH) : tabsH
            return contentH + Self.squaredTabletDockGap + Self.squaredClearanceScrollBreath
        case .compactFolding:
            if hasPlayer {
                return isAccessibilitySize ? 236 : 151
            }
            return isAccessibilitySize ? 112 : 81
        }
    }

    static func placesShuffleRepeatOverSleeve(sleeveSide: Double) -> Bool {
        sleeveSide >= squaredSleeveCompactThreshold
    }

    func isStarryThreePane(playerBoxWidth: Double) -> Bool {
        isPadIdiom && isLarge && playerBoxWidth >= Self.starryThreePaneThreshold
    }
}
