// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI

// MARK: - Tab Order & Glyph Helpers

enum TabletDockTabOrder {
    static func tabs(for look: AstralLookID, modulesEnabled: Bool = false) -> [AppTab] {
        var base: [AppTab]
        switch look {
        case .basic, .spotifusion, .cupertino:
            base = [.home, .search, .library]
        case .starryNight, .astralInteractive, .glassify:
            base = [.home, .library, .search]
        case .squared, .liquidMusic:
            base = [.home, .search, .library]
        }
        if modulesEnabled {
            base.append(.modules)
        }
        return base
    }

    static func squaredGlyph(for tab: AppTab) -> String {
        switch tab {
        case .home:
            return "house.fill"
        case .search:
            return "magnifyingglass"
        case .library:
            return "music.note.list"
        case .modules:
            return "sparkles.tv"
        }
    }
}

private extension View {
    @ViewBuilder
    func tabletPointerHoverHighlight() -> some View {
        #if os(iOS)
        self.hoverEffect(.highlight)
        #else
        self
        #endif
    }
}

// MARK: - Astral Basic Navigation Rail (88 pt leading)

@MainActor
struct TabletBasicNavigationRail: View {
    let selectedTab: AppTab
    let onSelectTab: @MainActor (AppTab) -> Void

    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(
        selectedTab: AppTab,
        onSelectTab: @escaping @MainActor (AppTab) -> Void
    ) {
        self.selectedTab = selectedTab
        self.onSelectTab = onSelectTab
    }

    private var tokens: AstralLookTokens { lookStore.tokens }
    private var tabs: [AppTab] { TabletDockTabOrder.tabs(for: .basic) }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                ScrollView(.vertical, showsIndicators: false) {
                    railStack
                }
            } else {
                railStack
            }
        }
        .frame(width: TabletWindowMetrics.basicRailWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(
            tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency)
                .ignoresSafeArea(edges: [.vertical, .leading])
        )
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(tokens.hairline)
                .frame(width: 1)
                .ignoresSafeArea(edges: .vertical)
        }
    }

    private var railStack: some View {
        VStack(spacing: 12) {
            ForEach(tabs, id: \.self) { tab in
                railTabButton(for: tab)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 24)
        .padding(.horizontal, 4)
        .padding(.bottom, 12)
    }

    private func railTabButton(for tab: AppTab) -> some View {
        let isSelected = selectedTab == tab
        let tint = isSelected ? tokens.primaryText : tokens.secondaryText

        return Button {
            onSelectTab(tab)
        } label: {
            VStack(spacing: 4) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 22, weight: isSelected ? .semibold : .regular))
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)

                Text(tab.title)
                    .font(
                        dynamicTypeSize.isAccessibilitySize
                            ? .caption2.weight(.medium)
                            : .system(size: 11, weight: .medium)
                    )
                    .tracking(0.2)
                    .lineLimit(1)
                    .minimumScaleFactor(8.0 / 11.0)
            }
            .foregroundColor(tint)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 72)
            .contentShape(RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .tabletPointerHoverHighlight()
        .accessibilityLabel(tab.title)
        .accessibilityHint(
            isSelected
                ? (tab == .search
                    ? "Current tab. Tap to return to Search or focus the search field."
                    : "Current tab. Tap to return to top.")
                : "Switches to the \(tab.title) tab"
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Starry Night Sidebar (96 pt column / 80 pt frosted panel)

private struct StarryInteractiveTabButtonStyle: ButtonStyle {
    let isSelected: Bool
    let isHovered: Bool
    let cornerRadius: CGFloat
    let reduceTransparency: Bool
    let tokens: AstralLookTokens

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return configuration.label
            .background {
                ZStack {
                    if isSelected {
                        shape.fill(
                            reduceTransparency
                                ? tokens.resolvedElevatedSurface(reduceTransparency: true)
                                : Color.white.opacity(0.12)
                        )
                    }

                    if isHovered {
                        shape.fill(Color.white.opacity(0.10))
                    }

                    if configuration.isPressed {
                        shape.fill(Color.white.opacity(0.18))
                    }
                }
            }
            .contentShape(shape)
    }
}

@MainActor
private struct StarrySidebarTabButton: View {
    let tab: AppTab
    let isSelected: Bool
    let tokens: AstralLookTokens
    let reduceTransparency: Bool
    let onSelect: @MainActor () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isHovered: Bool = false

    var body: some View {
        Button {
            onSelect()
        } label: {
            VStack(spacing: 3) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 19, weight: isSelected ? .semibold : .regular))
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)

                Text(tab.title)
                    .font(
                        dynamicTypeSize.isAccessibilitySize
                            ? .caption2.weight(.medium)
                            : .system(size: 10, weight: .medium)
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundColor(isSelected ? tokens.accent : tokens.primaryText.opacity(0.65))
            .frame(maxWidth: .infinity)
            .frame(minHeight: 64)
            .padding(.horizontal, 2)
        }
        .buttonStyle(
            StarryInteractiveTabButtonStyle(
                isSelected: isSelected,
                isHovered: isHovered,
                cornerRadius: tokens.controlCornerRadius,
                reduceTransparency: reduceTransparency,
                tokens: tokens
            )
        )
        .onHover { hovering in
            isHovered = hovering
        }
        .tabletPointerHoverHighlight()
        .accessibilityLabel(tab.title)
        .accessibilityHint(
            isSelected
                ? (tab == .search
                    ? "Current tab. Tap to return to Search or focus the search field."
                    : "Current tab. Tap to return to top.")
                : "Switches to the \(tab.title) tab"
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

@MainActor
struct TabletStarrySidebarView: View {
    let selectedTab: AppTab
    let columnVeil: Color
    let onSelectTab: @MainActor (AppTab) -> Void

    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(
        selectedTab: AppTab,
        columnVeil: Color = .clear,
        onSelectTab: @escaping @MainActor (AppTab) -> Void
    ) {
        self.selectedTab = selectedTab
        self.columnVeil = columnVeil
        self.onSelectTab = onSelectTab
    }

    private var tokens: AstralLookTokens { lookStore.tokens }
    private var tabs: [AppTab] { TabletDockTabOrder.tabs(for: .starryNight) }

    private var panelShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)

            panelView

            Spacer(minLength: 0)
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.vertical, 12)
        .frame(width: TabletWindowMetrics.starrySidebarColumnWidth)
        .frame(maxHeight: .infinity)
        .background(
            columnVeil
                .ignoresSafeArea(edges: [.vertical, .leading])
        )
    }

    private var panelView: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                ScrollView(.vertical, showsIndicators: false) {
                    tabStack
                }
            } else {
                tabStack
            }
        }
        .padding(6)
        .frame(width: TabletWindowMetrics.starrySidebarPanelWidth)
        .background {
            ZStack {
                if reduceTransparency {
                    panelShape
                        .fill(tokens.resolvedChromeSurface(reduceTransparency: true))
                } else {
                    panelShape
                        .fill(.ultraThinMaterial)

                    panelShape
                        .fill(Color(hex: 0x152238, alpha: 0.70))
                }
            }
        }
        .clipShape(panelShape)
        .overlay(
            panelShape
                .stroke(tokens.hairline, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.28), radius: 14, x: 0, y: 6)
    }

    private var tabStack: some View {
        VStack(spacing: 4) {
            ForEach(tabs, id: \.self) { tab in
                StarrySidebarTabButton(
                    tab: tab,
                    isSelected: selectedTab == tab,
                    tokens: tokens,
                    reduceTransparency: reduceTransparency
                ) {
                    onSelectTab(tab)
                }
            }
        }
    }
}

// MARK: - Starry Night Bottom Chrome (Large Window & Short-and-Wide One-Row Fallback)

@MainActor
private struct StarryCompactHorizontalTabButton: View {
    let tab: AppTab
    let isSelected: Bool
    let tokens: AstralLookTokens
    let reduceTransparency: Bool
    let onSelect: @MainActor () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isHovered: Bool = false

    var body: some View {
        Button {
            onSelect()
        } label: {
            VStack(spacing: 2) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 17, weight: isSelected ? .semibold : .regular))
                    .frame(width: 22, height: 22)
                    .accessibilityHidden(true)

                Text(tab.title)
                    .font(
                        dynamicTypeSize.isAccessibilitySize
                            ? .caption2.weight(.medium)
                            : .system(size: 10, weight: .medium)
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundColor(isSelected ? tokens.accent : tokens.primaryText.opacity(0.65))
            .frame(minWidth: 56, minHeight: 44)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
        }
        .buttonStyle(
            StarryInteractiveTabButtonStyle(
                isSelected: isSelected,
                isHovered: isHovered,
                cornerRadius: 20,
                reduceTransparency: reduceTransparency,
                tokens: tokens
            )
        )
        .onHover { hovering in
            isHovered = hovering
        }
        .tabletPointerHoverHighlight()
        .accessibilityLabel(tab.title)
        .accessibilityHint(
            isSelected
                ? (tab == .search
                    ? "Current tab. Tap to return to Search or focus the search field."
                    : "Current tab. Tap to return to top.")
                : "Switches to the \(tab.title) tab"
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Bottom chrome for Starry Night on iPad:
/// - On large windows (`metrics.usesImmersiveSideNavigation`), centers the mini player at up to 560 pt.
/// - On short-and-wide windows (`metrics.usesImmersiveOneRowFallback`), places a compact frosted tab
///   bar and the mini player side-by-side in one bottom row with an 8 pt gap.
///
/// Expects to sit within standard safe-area layout so bottom padding adds only the delta above
/// `metrics.safeAreaBottom`, yielding an exact total clearance of `max(safeAreaBottom, 15) + 2`
/// without double-counting the system home-indicator inset.
@MainActor
struct TabletStarryBottomChromeView: View {
    let metrics: TabletWindowMetrics
    let selectedTab: AppTab
    let isKeyboardVisible: Bool
    let onSelectTab: @MainActor (AppTab) -> Void
    let onOpenPlayer: @MainActor () -> Void

    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(
        metrics: TabletWindowMetrics,
        selectedTab: AppTab,
        isKeyboardVisible: Bool,
        onSelectTab: @escaping @MainActor (AppTab) -> Void,
        onOpenPlayer: @escaping @MainActor () -> Void
    ) {
        self.metrics = metrics
        self.selectedTab = selectedTab
        self.isKeyboardVisible = isKeyboardVisible
        self.onSelectTab = onSelectTab
        self.onOpenPlayer = onOpenPlayer
    }

    private var tokens: AstralLookTokens { lookStore.tokens }
    private var tabs: [AppTab] { TabletDockTabOrder.tabs(for: .starryNight) }

    private var hasActiveTrack: Bool {
        guard let track = playback.currentTrack else { return false }
        return !track.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Extra padding above the system bottom safe area so total physical bottom clearance equals
    /// `max(metrics.safeAreaBottom, TabletWindowMetrics.starryNavigationInsetFloor) + 2`.
    private var bottomPaddingAboveSafeArea: CGFloat {
        max(0, TabletWindowMetrics.starryNavigationInsetFloor - metrics.safeAreaBottom) + 2
    }

    private var tabBarShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 28, style: .continuous)
    }

    var body: some View {
        if isKeyboardVisible {
            EmptyView()
        } else if metrics.usesImmersiveSideNavigation {
            if hasActiveTrack {
                TabletStarryMiniPlayerView(onOpenPlayer: onOpenPlayer)
                    .frame(maxWidth: TabletWindowMetrics.maxStarryMiniPlayerWidth)
                    .padding(.horizontal, 14)
                    .padding(.bottom, bottomPaddingAboveSafeArea)
                    .frame(maxWidth: .infinity)
            } else {
                EmptyView()
            }
        } else if metrics.usesImmersiveOneRowFallback {
            HStack(spacing: 8) {
                compactHorizontalTabBar

                if hasActiveTrack {
                    TabletStarryMiniPlayerView(onOpenPlayer: onOpenPlayer)
                        .frame(maxWidth: TabletWindowMetrics.maxStarryMiniPlayerWidth)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, bottomPaddingAboveSafeArea)
            .frame(maxWidth: .infinity)
        } else {
            EmptyView()
        }
    }

    private var compactHorizontalTabBar: some View {
        HStack(spacing: 4) {
            ForEach(tabs, id: \.self) { tab in
                StarryCompactHorizontalTabButton(
                    tab: tab,
                    isSelected: selectedTab == tab,
                    tokens: tokens,
                    reduceTransparency: reduceTransparency
                ) {
                    onSelectTab(tab)
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .frame(minHeight: 56)
        .background {
            ZStack {
                if reduceTransparency {
                    tabBarShape
                        .fill(tokens.resolvedChromeSurface(reduceTransparency: true))
                } else {
                    tabBarShape
                        .fill(.ultraThinMaterial)

                    tabBarShape
                        .fill(Color(hex: 0x152238, alpha: 0.72))
                }
            }
        }
        .clipShape(tabBarShape)
        .overlay(
            tabBarShape
                .stroke(tokens.hairline, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.28), radius: 12, x: 0, y: 6)
    }
}

// MARK: - Squared Tablet Floating Glass Dock

private struct TabletSquaredTabBarWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

@MainActor
struct TabletSquaredDockView: View {
    let selectedTab: AppTab
    let isFolded: Bool
    let isKeyboardVisible: Bool
    let onSelectTab: @MainActor (AppTab) -> Void
    let onExpandFold: @MainActor () -> Void
    let onOpenPlayer: @MainActor () -> Void
    let onMiniPlayerVerticalDragChanged: @MainActor (CGFloat) -> Void
    let onMiniPlayerVerticalDragEnded: @MainActor (CGFloat, CGFloat) -> Void

    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.layoutDirection) private var layoutDirection

    @Namespace private var puckNamespace
    @State private var tabBarWidth: CGFloat = 0
    @State private var draggedTab: AppTab? = nil

    init(
        selectedTab: AppTab,
        isFolded: Bool,
        isKeyboardVisible: Bool,
        onSelectTab: @escaping @MainActor (AppTab) -> Void,
        onExpandFold: @escaping @MainActor () -> Void,
        onOpenPlayer: @escaping @MainActor () -> Void,
        onMiniPlayerVerticalDragChanged: @escaping @MainActor (CGFloat) -> Void = { _ in },
        onMiniPlayerVerticalDragEnded: @escaping @MainActor (CGFloat, CGFloat) -> Void = { _, _ in }
    ) {
        self.selectedTab = selectedTab
        self.isFolded = isFolded
        self.isKeyboardVisible = isKeyboardVisible
        self.onSelectTab = onSelectTab
        self.onExpandFold = onExpandFold
        self.onOpenPlayer = onOpenPlayer
        self.onMiniPlayerVerticalDragChanged = onMiniPlayerVerticalDragChanged
        self.onMiniPlayerVerticalDragEnded = onMiniPlayerVerticalDragEnded
    }

    private var tokens: AstralLookTokens { lookStore.tokens }
    private var tabs: [AppTab] { TabletDockTabOrder.tabs(for: .squared) }

    private var activeTrack: TrackItem? {
        playback.currentTrack.flatMap { track in
            let hasTitle = !track.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasID = !track.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return (hasTitle || hasID) ? track : nil
        }
    }

    private var foldAnimation: Animation? {
        reduceMotion ? nil : .timingCurve(0.2, 0.0, 0.0, 1.0, duration: 0.32)
    }

    private var puckAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82)
    }

    private var highlightedTab: AppTab {
        draggedTab ?? selectedTab
    }

    private var trailingShortcutTab: AppTab {
        tabs.last ?? .library
    }

    var body: some View {
        if isKeyboardVisible {
            EmptyView()
        } else {
            Group {
                if tabletMetrics.usesSquaredTabletDock {
                    tabletLargeDock
                } else if isFolded {
                    foldedDock
                } else {
                    unfoldedDock
                }
            }
            .padding(.horizontal, TabletWindowMetrics.squaredDockHorizontalMargin)
            .padding(.bottom, TabletWindowMetrics.squaredDockBottomOffset)
            .animation(
                tabletMetrics.usesSquaredTabletDock ? nil : foldAnimation,
                value: isFolded
            )
        }
    }

    /// Android v1.1.13 `SquaredTabletDock.kt`:
    /// - When the tabs' 40% share is >= 240 pt, lay out tabs (40%) and player (60%) side by side
    ///   with an 8 pt gap, or center the tabs pill when idle.
    /// - Below the 240 pt fit cutoff in a large window, stack player (capped at 640 pt) over tabs
    ///   (capped at 320 pt) with an 8 pt gap, still without scroll folding.
    @ViewBuilder
    private var tabletLargeDock: some View {
        if tabletMetrics.usesSquaredSplitDock {
            let tabsWidth = tabletMetrics.squaredSplitTabsWidth
            if let track = activeTrack {
                HStack(alignment: .center, spacing: TabletWindowMetrics.squaredTabletDockGap) {
                    unfoldedTabBar
                        .frame(width: tabsWidth)

                    TabletSquaredMiniPlayerView(
                        track: track,
                        isFolded: false,
                        isTabletDock: true,
                        onTapOpen: onOpenPlayer,
                        onVerticalDragChanged: onMiniPlayerVerticalDragChanged,
                        onVerticalDragEnded: onMiniPlayerVerticalDragEnded
                    )
                    .frame(maxWidth: .infinity)
                }
                .frame(maxWidth: .infinity)
            } else {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)

                    unfoldedTabBar
                        .frame(width: tabsWidth)

                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity)
            }
        } else {
            VStack(alignment: .center, spacing: TabletWindowMetrics.squaredTabletDockGap) {
                if let track = activeTrack {
                    TabletSquaredMiniPlayerView(
                        track: track,
                        isFolded: false,
                        isTabletDock: true,
                        onTapOpen: onOpenPlayer,
                        onVerticalDragChanged: onMiniPlayerVerticalDragChanged,
                        onVerticalDragEnded: onMiniPlayerVerticalDragEnded
                    )
                    .frame(maxWidth: TabletWindowMetrics.squaredStackedPlayerMaxWidth)
                }

                unfoldedTabBar
                    .frame(maxWidth: TabletWindowMetrics.squaredStackedTabsMaxWidth)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var unfoldedDock: some View {
        VStack(spacing: TabletWindowMetrics.squaredAccessoryGap) {
            if let track = activeTrack {
                TabletSquaredMiniPlayerView(
                    track: track,
                    isFolded: false,
                    onTapOpen: onOpenPlayer,
                    onVerticalDragChanged: onMiniPlayerVerticalDragChanged,
                    onVerticalDragEnded: onMiniPlayerVerticalDragEnded
                )
            }

            unfoldedTabBar
        }
    }

    private var unfoldedTabBar: some View {
        HStack(spacing: 0) {
            ForEach(tabs, id: \.self) { tab in
                unfoldedTabButton(for: tab)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
        .frame(
            minHeight: TabletWindowMetrics.squaredNavRowHeight,
            maxHeight: dynamicTypeSize.isAccessibilitySize ? nil : TabletWindowMetrics.squaredNavRowHeight
        )
        .background {
            ZStack {
                if reduceTransparency {
                    Capsule()
                        .fill(tokens.resolvedChromeSurface(reduceTransparency: true))
                } else {
                    Capsule()
                        .fill(.ultraThinMaterial)

                    Capsule()
                        .fill(Color(hex: 0x161822, alpha: 0.48))
                }
            }
        }
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .stroke(tokens.hairline, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.36), radius: 16, x: 0, y: 8)
        .background(
            GeometryReader { geometry in
                Color.clear
                    .preference(
                        key: TabletSquaredTabBarWidthKey.self,
                        value: geometry.size.width
                    )
            }
        )
        .onPreferenceChange(TabletSquaredTabBarWidthKey.self) { width in
            if width > 0, width != tabBarWidth {
                tabBarWidth = width
            }
        }
        .simultaneousGesture(puckDragGesture)
        .animation(puckAnimation, value: highlightedTab)
    }

    private func unfoldedTabButton(for tab: AppTab) -> some View {
        let isHighlighted = highlightedTab == tab
        let isSelected = selectedTab == tab

        return Button {
            onSelectTab(tab)
        } label: {
            VStack(spacing: 2) {
                Image(systemName: TabletDockTabOrder.squaredGlyph(for: tab))
                    .font(.system(size: 19, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .accessibilityHidden(true)

                Text(tab.title)
                    .font(
                        dynamicTypeSize.isAccessibilitySize
                            ? .caption2.weight(.bold)
                            : .system(size: 9, weight: .bold)
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundColor(isHighlighted ? tokens.primaryText : tokens.secondaryText)
            .frame(
                maxWidth: .infinity,
                minHeight: TabletWindowMetrics.squaredNavRowHeight - 8,
                maxHeight: dynamicTypeSize.isAccessibilitySize ? nil : .infinity
            )
            .background {
                if isHighlighted {
                    activePuck
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .tabletPointerHoverHighlight()
        .accessibilityLabel(tab.title)
        .accessibilityHint(
            isSelected
                ? "Current tab. Tap to return to the \(tab.title) root."
                : "Switches to the \(tab.title) tab"
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var activePuck: some View {
        let puck = Capsule()
            .fill(
                reduceTransparency
                    ? tokens.resolvedElevatedSurface(reduceTransparency: true)
                    : Color.white.opacity(0.16)
            )
            .overlay(
                Capsule()
                    .stroke(Color.white.opacity(0.22), lineWidth: 1)
            )

        if reduceMotion {
            puck
        } else {
            puck.matchedGeometryEffect(id: "tabletSquaredActiveTabPuck", in: puckNamespace)
        }
    }

    private var puckDragGesture: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .local)
            .onChanged { value in
                let isHorizontal = abs(value.translation.width) >= abs(value.translation.height)
                guard isHorizontal || draggedTab != nil else { return }
                guard let target = tab(atLocationX: value.location.x) else { return }

                if draggedTab != target {
                    draggedTab = target
                }
                if target != selectedTab {
                    onSelectTab(target)
                }
            }
            .onEnded { value in
                guard let previousDraggedTab = draggedTab else { return }
                let finalTarget = tab(atLocationX: value.location.x) ?? previousDraggedTab
                draggedTab = nil
                if finalTarget != selectedTab {
                    onSelectTab(finalTarget)
                }
            }
    }

    private func tab(atLocationX x: CGFloat) -> AppTab? {
        guard !tabs.isEmpty, tabBarWidth > 8 else { return nil }
        let usableWidth = tabBarWidth - 8
        let clampedX = min(max(x - 4, 0), usableWidth - 0.001)
        let normalized = clampedX / usableWidth
        let effectiveFraction = layoutDirection == .rightToLeft ? (1 - normalized) : normalized
        let index = min(max(Int(effectiveFraction * CGFloat(tabs.count)), 0), tabs.count - 1)
        return tabs[index]
    }

    private var foldedDock: some View {
        let circleSize = activeTrack != nil
            ? TabletWindowMetrics.squaredFoldedCircleWithPlayer
            : TabletWindowMetrics.squaredFoldedCircleWithoutPlayer
        let shortcutTab = trailingShortcutTab
        let isShortcutSelected = selectedTab == shortcutTab

        return HStack(spacing: TabletWindowMetrics.squaredAccessoryGap) {
            Button {
                onExpandFold()
            } label: {
                glassCircle(
                    systemImage: TabletDockTabOrder.squaredGlyph(for: selectedTab),
                    diameter: circleSize,
                    tint: tokens.primaryText
                )
            }
            .buttonStyle(.plain)
            .tabletPointerHoverHighlight()
            .accessibilityLabel("\(selectedTab.title) tab")
            .accessibilityHint("Expands the navigation bar")

            if let track = activeTrack {
                TabletSquaredMiniPlayerView(
                    track: track,
                    isFolded: true,
                    onTapOpen: onOpenPlayer,
                    onVerticalDragChanged: onMiniPlayerVerticalDragChanged,
                    onVerticalDragEnded: onMiniPlayerVerticalDragEnded
                )
                .frame(maxWidth: .infinity)
            } else {
                Spacer(minLength: 0)
            }

            Button {
                onSelectTab(shortcutTab)
            } label: {
                glassCircle(
                    systemImage: TabletDockTabOrder.squaredGlyph(for: shortcutTab),
                    diameter: circleSize,
                    tint: isShortcutSelected ? tokens.primaryText : tokens.secondaryText
                )
            }
            .buttonStyle(.plain)
            .tabletPointerHoverHighlight()
            .accessibilityLabel(shortcutTab.title)
            .accessibilityHint(
                isShortcutSelected
                    ? "Current tab. Tap to return to the \(shortcutTab.title) root."
                    : "Switches to the \(shortcutTab.title) tab"
            )
            .accessibilityAddTraits(isShortcutSelected ? .isSelected : [])
        }
    }

    private func glassCircle(
        systemImage: String,
        diameter: CGFloat,
        tint: Color
    ) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: diameter <= 48 ? 18 : 20, weight: .semibold))
            .foregroundColor(tint)
            .frame(width: diameter, height: diameter)
            .background {
                ZStack {
                    if reduceTransparency {
                        Circle()
                            .fill(tokens.resolvedChromeSurface(reduceTransparency: true))
                    } else {
                        Circle()
                            .fill(.ultraThinMaterial)

                        Circle()
                            .fill(Color(hex: 0x161822, alpha: 0.48))
                    }
                }
            }
            .clipShape(Circle())
            .overlay(
                Circle()
                    .stroke(tokens.hairline, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.32), radius: 12, x: 0, y: 6)
            .contentShape(Circle())
            .accessibilityHidden(true)
    }
}

// MARK: - Squared Dock Scroll Fold Hysteresis (32 pt)

/// Pure fold-state controller implementing Android's 32 pt vertical scroll hysteresis for the
/// Squared floating dock (`ImmersiveChrome.kt`).
///
/// Convention for `deltaY`: positive values indicate scrolling down toward later content
/// (collapsing the dock); negative values indicate scrolling up toward the top or pulling down
/// at the top (expanding the dock).
struct TabletSquaredFoldState: Equatable, Sendable {
    static let foldThreshold: CGFloat = 32

    var isFolded: Bool = false
    private var accumulatedDelta: CGFloat = 0

    mutating func handleVerticalScrollDelta(_ deltaY: CGFloat, isAtTop: Bool) {
        guard deltaY.isFinite else { return }

        if isAtTop && deltaY < 0 {
            isFolded = false
            accumulatedDelta = 0
            return
        }

        guard deltaY != 0 else { return }

        if (accumulatedDelta > 0 && deltaY < 0) || (accumulatedDelta < 0 && deltaY > 0) {
            accumulatedDelta = 0
        }

        accumulatedDelta += deltaY

        if !isFolded {
            if accumulatedDelta >= Self.foldThreshold {
                isFolded = true
                accumulatedDelta = 0
            } else if accumulatedDelta < 0 {
                accumulatedDelta = 0
            }
        } else {
            if accumulatedDelta <= -Self.foldThreshold {
                isFolded = false
                accumulatedDelta = 0
            } else if accumulatedDelta > 0 {
                accumulatedDelta = 0
            }
        }
    }

    mutating func expand() {
        isFolded = false
        accumulatedDelta = 0
    }
}
