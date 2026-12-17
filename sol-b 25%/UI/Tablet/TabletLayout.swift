// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Material / Android window width classes: compact (< 600 pt), medium (600..<840 pt), expanded (>= 840 pt).
enum TabletWidthClass: String, Equatable, Hashable, Sendable {
    case compact
    case medium
    case expanded
}

/// Material / Android window height classes: compact (< 480 pt), medium (480..<900 pt), expanded (>= 900 pt).
enum TabletHeightClass: String, Equatable, Hashable, Sendable {
    case compact
    case medium
    case expanded
}

/// Pure, side-effect-free iPad window classification, layout geometry, and grid formulas matching
/// Android's `WindowSize.kt` and `IPAD-SPEC.md` (§1–§4).
struct TabletWindowMetrics: Equatable, Hashable, Sendable {
    let isPadIdiom: Bool
    let windowWidth: CGFloat
    let windowHeight: CGFloat
    let safeAreaLeading: CGFloat
    let safeAreaTrailing: CGFloat
    let safeAreaTop: CGFloat
    let safeAreaBottom: CGFloat

    init(
        isPadIdiom: Bool,
        windowWidth: CGFloat,
        windowHeight: CGFloat,
        safeAreaLeading: CGFloat = 0,
        safeAreaTrailing: CGFloat = 0,
        safeAreaTop: CGFloat = 0,
        safeAreaBottom: CGFloat = 0
    ) {
        self.isPadIdiom = isPadIdiom
        self.windowWidth = Self.clampedDimension(windowWidth)
        self.windowHeight = Self.clampedDimension(windowHeight)
        self.safeAreaLeading = Self.clampedDimension(safeAreaLeading)
        self.safeAreaTrailing = Self.clampedDimension(safeAreaTrailing)
        self.safeAreaTop = Self.clampedDimension(safeAreaTop)
        self.safeAreaBottom = Self.clampedDimension(safeAreaBottom)
    }

    static let phoneFallback = TabletWindowMetrics(
        isPadIdiom: false,
        windowWidth: 390,
        windowHeight: 844
    )

    @MainActor
    static var currentDeviceIsPad: Bool {
        #if canImport(UIKit)
        UIDevice.current.userInterfaceIdiom == .pad
        #else
        false
        #endif
    }

    @MainActor
    static func from(
        safeGeometry: GeometryProxy,
        isPadIdiom: Bool? = nil
    ) -> TabletWindowMetrics {
        let resolvedIsPadIdiom = isPadIdiom ?? Self.currentDeviceIsPad
        let insets = safeGeometry.safeAreaInsets
        let leading = clampedDimension(insets.leading)
        let trailing = clampedDimension(insets.trailing)
        let top = clampedDimension(insets.top)
        let bottom = clampedDimension(insets.bottom)
        let safeWidth = clampedDimension(safeGeometry.size.width)
        let safeHeight = clampedDimension(safeGeometry.size.height)

        return TabletWindowMetrics(
            isPadIdiom: resolvedIsPadIdiom,
            windowWidth: safeWidth + leading + trailing,
            windowHeight: safeHeight + top + bottom,
            safeAreaLeading: leading,
            safeAreaTrailing: trailing,
            safeAreaTop: top,
            safeAreaBottom: bottom
        )
    }

    // MARK: - Size Classes & Window Classification

    var widthClass: TabletWidthClass {
        if windowWidth < 600 {
            return .compact
        } else if windowWidth < 840 {
            return .medium
        } else {
            return .expanded
        }
    }

    var heightClass: TabletHeightClass {
        if windowHeight < 480 {
            return .compact
        } else if windowHeight < 900 {
            return .medium
        } else {
            return .expanded
        }
    }

    var isLarge: Bool {
        widthClass != .compact && heightClass != .compact
    }

    var isExpanded: Bool {
        isLarge && widthClass == .expanded
    }

    var isTwoPane: Bool {
        isLarge && (windowWidth > windowHeight || widthClass == .expanded)
    }

    var isShortAndWide: Bool {
        heightClass == .compact && widthClass != .compact
    }

    var isPortraitPhone: Bool {
        widthClass == .compact && windowHeight >= windowWidth
    }

    // MARK: - Shell & Navigation Modes (iPad Idiom Gated)

    var isSquaredLandscape: Bool {
        isPadIdiom && windowWidth > windowHeight
    }

    var usesTabletChrome: Bool {
        isPadIdiom && (isLarge || isShortAndWide)
    }

    var usesClassicNavigationRail: Bool {
        isPadIdiom && (isLarge || isShortAndWide)
    }

    var usesImmersiveSideNavigation: Bool {
        isPadIdiom && isLarge
    }

    var usesImmersiveOneRowFallback: Bool {
        isPadIdiom && !isLarge && isShortAndWide
    }

    var usesImmersiveChromeInOneRow: Bool {
        isPadIdiom && (isExpanded || isShortAndWide)
    }

    var usesTabletPageAdaptations: Bool {
        isPadIdiom && (isLarge || isShortAndWide)
    }

    /// Android v1.1.13 `SquaredShell.kt:163`: the large-window Squared dock is active only when
    /// `windowWidth >= 600` and `windowHeight >= 480` (`isLarge`), disabling scroll folding even
    /// in its stacked narrow fallback. Shorter/smaller windows use the regular folding bar.
    var usesSquaredTabletDock: Bool {
        isPadIdiom && isLarge
    }

    /// Available horizontal width inside the Squared dock after system horizontal safe areas and
    /// `16 pt` side margins (`SquaredTabletDock.kt:42-44`).
    var squaredDockAvailableWidth: CGFloat {
        max(0, windowWidth - safeAreaLeading - safeAreaTrailing - (2 * Self.squaredDockHorizontalMargin))
    }

    /// 40% share of the Squared dock width after the `8 pt` inter-pill gap (`SquaredTabletDock.kt:32`).
    var squaredSplitTabsWidth: CGFloat {
        max(0, (squaredDockAvailableWidth - Self.squaredTabletDockGap) * 0.4)
    }

    /// Side-by-side 40/60 Squared dock is used only in a large window when the tabs' share is
    /// at least `240 pt` (`SquaredTabletDock.kt:29,70`).
    var usesSquaredSplitDock: Bool {
        usesSquaredTabletDock && squaredSplitTabsWidth >= Self.squaredTabletMinSplitTabsWidth
    }

    /// Bottom scroll clearance above `safeAreaBottom` for Squared pages (`SquaredTabletDock.kt:34-54`,
    /// `SquaredShell.kt:231-241`), using the exact same `240 pt` split cutoff as the dock itself.
    func squaredBottomContentClearanceAboveSafeArea(
        hasPlayer: Bool,
        isAccessibilitySize: Bool,
        isKeyboardVisible: Bool
    ) -> CGFloat {
        if isKeyboardVisible {
            return 0
        }
        if usesSquaredTabletDock {
            let tabsHeight: CGFloat = isAccessibilitySize ? 84 : Self.squaredNavRowHeight
            let playerHeight: CGFloat = isAccessibilitySize ? 116 : Self.squaredTabletMiniPlayerHeight
            let contentHeight: CGFloat
            if !hasPlayer {
                contentHeight = tabsHeight
            } else if usesSquaredSplitDock {
                contentHeight = max(tabsHeight, playerHeight)
            } else {
                contentHeight = tabsHeight + Self.squaredTabletDockGap + playerHeight
            }
            return contentHeight + Self.squaredTabletDockGap + Self.squaredTabletClearanceScrollBreath
        } else {
            if hasPlayer {
                return isAccessibilitySize ? 236 : 151
            }
            return isAccessibilitySize ? 112 : 81
        }
    }

    func usesTabletShell(for look: AstralLookID) -> Bool {
        _ = look
        return usesTabletChrome
    }

    func leadingDockWidth(for look: AstralLookID) -> CGFloat {
        switch look {
        case .basic, .spotifusion, .cupertino:
            return usesClassicNavigationRail ? Self.basicRailWidth : 0
        case .starryNight, .astralInteractive, .glassify:
            return usesImmersiveSideNavigation ? Self.starrySidebarColumnWidth : 0
        case .squared, .liquidMusic:
            return 0
        }
    }

    func pageContentWidth(for look: AstralLookID) -> CGFloat {
        max(0, windowWidth - leadingDockWidth(for: look))
    }

    // MARK: - Player Geometry Helpers

    func playerSideBySide(
        boxWidth: CGFloat,
        boxHeight: CGFloat,
        minWidth: CGFloat = 0
    ) -> Bool {
        isPadIdiom && !isPortraitPhone && (isTwoPane || (boxWidth > minWidth && boxWidth > boxHeight))
    }

    func isBasicPlayerTwoPane(boxWidth: CGFloat, boxHeight: CGFloat) -> Bool {
        playerSideBySide(boxWidth: boxWidth, boxHeight: boxHeight, minWidth: 600)
    }

    func basicPlayerPaneWidth(playerWidth: CGFloat) -> CGFloat {
        let width = Self.clampedDimension(playerWidth)
        return min(max((width - Self.basicPlayerPaneGap) / 2, 0), Self.basicPlayerPaneMaxWidth)
    }

    func isBasicPlayerShort(height: CGFloat) -> Bool {
        height < 640
    }

    func basicLyricsPeekHeight(playerHeight: CGFloat) -> CGFloat {
        isBasicPlayerShort(height: playerHeight) ? 40 : 65
    }

    func isStarryPlayerTwoPane(boxWidth: CGFloat, boxHeight: CGFloat) -> Bool {
        playerSideBySide(boxWidth: boxWidth, boxHeight: boxHeight, minWidth: 0)
    }

    func isStarryPlayerThreePane(boxWidth: CGFloat) -> Bool {
        isPadIdiom && isLarge && boxWidth >= Self.starryThreePaneThreshold
    }

    func starryShowsVolumeInTwoPane(rightColumnHeight: CGFloat) -> Bool {
        rightColumnHeight >= 400
    }

    func isPodcastPlayerSideBySide(boxWidth: CGFloat, boxHeight: CGFloat) -> Bool {
        isPadIdiom && !isPortraitPhone && (isTwoPane || boxWidth > boxHeight)
    }

    // MARK: - Grid & Page Formulas

    static func columns(in width: CGFloat, phone: Int, cell: CGFloat = 180) -> Int {
        let minimum = max(1, phone)
        let maximum = minimum * 4
        guard width.isFinite, cell.isFinite, width > 0, cell > 0 else {
            return minimum
        }
        let floored = (width / cell).rounded(.down)
        if floored >= CGFloat(maximum) {
            return maximum
        }
        if floored <= CGFloat(minimum) {
            return minimum
        }
        return Int(floored)
    }

    func columns(phone: Int, cell: CGFloat = 180) -> Int {
        guard isPadIdiom else { return max(1, phone) }
        return Self.columns(in: windowWidth, phone: phone, cell: cell)
    }

    func homeShortcutColumns(for width: CGFloat? = nil) -> Int {
        guard isPadIdiom else { return 2 }
        return Self.columns(in: width ?? windowWidth, phone: 2, cell: 280)
    }

    func searchCategoryColumns(for listWidth: CGFloat) -> Int {
        guard isPadIdiom else { return 2 }
        return Self.columns(in: listWidth, phone: 2, cell: 220)
    }

    func libraryGridColumns(for width: CGFloat? = nil) -> Int {
        guard isPadIdiom else { return 3 }
        return Self.columns(in: width ?? windowWidth, phone: 3, cell: 170)
    }

    func squaredQuickPicksColumnWidth(for width: CGFloat? = nil) -> CGFloat {
        min(max((width ?? windowWidth) - 44, 0), 400)
    }

    func basicCollectionCoverSide(contentWidth: CGFloat) -> CGFloat {
        min(max(contentWidth * 0.66, 0), max(windowHeight * 0.4, 0), 360)
    }

    func basicCollectionActionsAlongsideMetadata(contentWidth: CGFloat) -> Bool {
        (contentWidth - basicCollectionCoverSide(contentWidth: contentWidth) - 24) >= 380
    }

    func immersiveCollectionCoverSide(pageWidth: CGFloat, pageHeight: CGFloat) -> CGFloat {
        let width = Self.clampedDimension(pageWidth)
        let height = Self.clampedDimension(pageHeight)
        if isLarge {
            return min(width * 0.76, height * 0.4, 400)
        } else {
            return min(width * 0.76, height * 0.5)
        }
    }

    func immersiveArtistHeroMaxHeight(measuredHeight: CGFloat) -> CGFloat {
        let clamped = Self.clampedDimension(measuredHeight)
        return usesTabletPageAdaptations ? clamped * 0.45 : clamped
    }

    var effectiveStarryBottomInset: CGFloat {
        max(safeAreaBottom, Self.starryNavigationInsetFloor)
    }

    func starryBottomContentAllowance(hasMiniPlayer: Bool) -> CGFloat {
        if usesImmersiveSideNavigation {
            return hasMiniPlayer ? (58 + effectiveStarryBottomInset + 12) : effectiveStarryBottomInset
        } else if usesImmersiveOneRowFallback {
            return 58 + effectiveStarryBottomInset + 12
        } else {
            return 0
        }
    }

    // MARK: - Layout Constants

    static let maxPageWidth: CGFloat = 1040
    static let maxLyricsWidth: CGFloat = 640
    static let welcomeColumnWidth: CGFloat = 480
    static let setupColumnWidth: CGFloat = 560
    static let lookStepColumnWidth: CGFloat = 640
    static let largeBasicHomeCardSize: CGFloat = 184
    static let largeStarryShelfCardWidth: CGFloat = 176
    static let largeStarryHeroCardMaxWidth: CGFloat = 280
    static let maxBasicMiniPlayerWidth: CGFloat = 720
    static let maxStarryMiniPlayerWidth: CGFloat = 560
    static let basicRailWidth: CGFloat = 88
    static let starrySidebarColumnWidth: CGFloat = 96
    static let starrySidebarPanelWidth: CGFloat = 80
    static let starryNavigationInsetFloor: CGFloat = 15
    static let squaredDockHorizontalMargin: CGFloat = 16
    static let squaredDockBottomOffset: CGFloat = 8
    static let squaredTabletDockGap: CGFloat = 8
    static let squaredTabletMinSplitTabsWidth: CGFloat = 240
    static let squaredStackedPlayerMaxWidth: CGFloat = 640
    static let squaredStackedTabsMaxWidth: CGFloat = 320
    static let squaredTabletMiniPlayerHeight: CGFloat = 64
    static let squaredTabletClearanceScrollBreath: CGFloat = 16
    static let squaredNavRowHeight: CGFloat = 61
    static let squaredAccessoryGap: CGFloat = 14
    static let squaredFoldedCircleWithPlayer: CGFloat = 48
    static let squaredFoldedCircleWithoutPlayer: CGFloat = 61
    static let squaredSleeveCompactThreshold: CGFloat = 276
    static let basicPlayerColumnMaxWidth: CGFloat = 520
    static let basicPlayerPaneMaxWidth: CGFloat = 560
    static let basicPlayerPaneGap: CGFloat = 72
    static let starryPlayerColumnMaxWidth: CGFloat = 560
    static let starryThreePaneThreshold: CGFloat = 1100
    static let squaredLandscapeLeftWeight: CGFloat = 0.85
    static let squaredLandscapeRightWeight: CGFloat = 1.4
    static let squaredLandscapePaneGap: CGFloat = 24
    static let squaredLandscapeScrubberMaxWidth: CGFloat = 420

    private static func clampedDimension(_ value: CGFloat) -> CGFloat {
        value.isFinite ? max(0, value) : 0
    }
}

// MARK: - SwiftUI Environment Support

private struct TabletWindowMetricsEnvironmentKey: EnvironmentKey {
    static let defaultValue = TabletWindowMetrics.phoneFallback
}

extension EnvironmentValues {
    var tabletMetrics: TabletWindowMetrics {
        get { self[TabletWindowMetricsEnvironmentKey.self] }
        set { self[TabletWindowMetricsEnvironmentKey.self] = newValue }
    }
}

private struct TabletWindowMetricsPreferenceKey: PreferenceKey {
    static let defaultValue: TabletWindowMetrics? = nil

    static func reduce(value: inout TabletWindowMetrics?, nextValue: () -> TabletWindowMetrics?) {
        if let next = nextValue() {
            value = next
        }
    }
}

/// Measures the stable root window outside keyboard-driven layout changes and publishes
/// `TabletWindowMetrics` both to its content closure and via `\.tabletMetrics`, while
/// preserving normal keyboard safe-area avoidance for all descendant views.
@MainActor
struct TabletWindowMetricsReader<Content: View>: View {
    private let isPadIdiomOverride: Bool?
    private let content: @MainActor (TabletWindowMetrics) -> Content
    @State private var measuredMetrics: TabletWindowMetrics?

    init(
        isPadIdiom: Bool? = nil,
        @ViewBuilder content: @escaping @MainActor (TabletWindowMetrics) -> Content
    ) {
        self.isPadIdiomOverride = isPadIdiom
        self.content = content
    }

    private var resolvedIsPadIdiom: Bool {
        isPadIdiomOverride ?? TabletWindowMetrics.currentDeviceIsPad
    }

    private var initialFallbackMetrics: TabletWindowMetrics {
        guard resolvedIsPadIdiom else {
            return .phoneFallback
        }
        #if canImport(UIKit)
        let screenSize = UIScreen.main.bounds.size
        #else
        let screenSize = CGSize(width: 1024, height: 768)
        #endif
        return TabletWindowMetrics(
            isPadIdiom: true,
            windowWidth: screenSize.width,
            windowHeight: screenSize.height
        )
    }

    private var resolvedMetrics: TabletWindowMetrics {
        measuredMetrics ?? initialFallbackMetrics
    }

    var body: some View {
        let isPad = resolvedIsPadIdiom
        let metrics = resolvedMetrics

        ZStack {
            GeometryReader { geometry in
                Color.clear
                    .preference(
                        key: TabletWindowMetricsPreferenceKey.self,
                        value: TabletWindowMetrics.from(
                            safeGeometry: geometry,
                            isPadIdiom: isPad
                        )
                    )
            }
            .ignoresSafeArea(.keyboard)
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            content(metrics)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .environment(\.tabletMetrics, metrics)
        }
        .onPreferenceChange(TabletWindowMetricsPreferenceKey.self) { newMetrics in
            if let newMetrics = newMetrics,
               newMetrics.windowWidth > 0,
               newMetrics.windowHeight > 0,
               newMetrics != measuredMetrics {
                measuredMetrics = newMetrics
            }
        }
    }
}
