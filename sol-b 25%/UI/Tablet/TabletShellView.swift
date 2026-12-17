// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Unified iPad shell coordinating all three Looks (Astral Basic, Starry Night, Squared) over
/// one stable set of per-tab `AstralNavigationHost` instances and one `AppRouter` presentation
/// owner (`IPAD-SPEC.md` §2–§5).
@MainActor
struct TabletShellView<Destination: View>: View {
    let metrics: TabletWindowMetrics
    private let destination: @MainActor (AppRoute) -> Destination

    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @StateObject private var keyboardObserver: TabletKeyboardObserver
    @State private var squaredFoldState = TabletSquaredFoldState()
    @State private var squaredOpenProgress: CGFloat = 0
    @State private var isDraggingSquaredPlayer: Bool = false

    init(
        metrics: TabletWindowMetrics,
        @ViewBuilder destination: @escaping @MainActor (AppRoute) -> Destination
    ) {
        self.metrics = metrics
        self.destination = destination
        self._keyboardObserver = StateObject(wrappedValue: TabletKeyboardObserver())
    }

    // MARK: - Derived State & Metrics

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var activeTint: Color {
        if lookStore.activeLook == .squared, let track = playback.currentTrack {
            return Color.liftedAccent(fromHex: track.accentHex)
        }
        return tokens.accent
    }

    private var hasBasicOrStarryTrack: Bool {
        guard let track = playback.currentTrack else { return false }
        return !track.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var hasSquaredTrack: Bool {
        guard let track = playback.currentTrack else { return false }
        return !track.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !track.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var starrySidebarVeil: Color {
        reduceTransparency ? .clear : Color(hex: 0x0A1422, alpha: 0.38)
    }

    private var usesFloatingGlassTabletLook: Bool {
        lookStore.activeLook == .squared || lookStore.activeLook == .liquidMusic
    }

    private var usesImmersiveTabletLook: Bool {
        lookStore.activeLook == .starryNight
            || lookStore.activeLook == .astralInteractive
            || lookStore.activeLook == .glassify
    }

    private var usesClassicTabletLook: Bool {
        lookStore.activeLook == .basic
            || lookStore.activeLook == .spotifusion
            || lookStore.activeLook == .cupertino
    }

    /// Bottom scroll clearance added inside page ScrollViews above the system bottom safe area
    /// (avoids double-counting `metrics.safeAreaBottom`).
    private var pageBottomClearance: CGFloat {
        switch lookStore.activeLook {
        case .basic, .spotifusion, .cupertino:
            guard hasBasicOrStarryTrack else { return 0 }
            return dynamicTypeSize.isAccessibilitySize ? 124 : 66
        case .starryNight, .astralInteractive, .glassify:
            let totalAllowance = metrics.starryBottomContentAllowance(hasMiniPlayer: hasBasicOrStarryTrack)
            let aboveSafeArea = max(0, totalAllowance - metrics.safeAreaBottom)
            let axExtra: CGFloat = (dynamicTypeSize.isAccessibilitySize
                && (hasBasicOrStarryTrack || metrics.usesImmersiveOneRowFallback)) ? 56 : 0
            return aboveSafeArea + axExtra
        case .squared, .liquidMusic:
            return metrics.squaredBottomContentClearanceAboveSafeArea(
                hasPlayer: hasSquaredTrack,
                isAccessibilitySize: dynamicTypeSize.isAccessibilitySize,
                isKeyboardVisible: keyboardObserver.isKeyboardVisible
            )
        }
    }

    private var isPlayerBlockingUnderlyingContent: Bool {
        if router.isNowPlayingPresented {
            return true
        }
        return usesFloatingGlassTabletLook && squaredOpenProgress > 0.05
    }

    private var squaredChromeOpacity: Double {
        Double(min(max(1.0 - (squaredOpenProgress * 2.2), 0), 1))
    }

    private var squaredDragTravel: CGFloat {
        max(metrics.windowHeight - 48, 240)
    }

    private var basicOpenAnimation: Animation? {
        reduceMotion ? nil : .timingCurve(0.2, 0.0, 0.0, 1.0, duration: 0.38)
    }

    private var basicCloseAnimation: Animation? {
        reduceMotion ? nil : .timingCurve(0.4, 0.0, 1.0, 1.0, duration: 0.30)
    }

    private var squaredSettleAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.88)
    }

    private var squaredScrollHandler: (@MainActor (CGFloat, Bool) -> Void)? {
        guard usesFloatingGlassTabletLook, !metrics.usesSquaredTabletDock else { return nil }
        return { deltaY, isAtTop in
            squaredFoldState.handleVerticalScrollDelta(deltaY, isAtTop: isAtTop)
        }
    }

    private var canUseSpacebarPlayPauseShortcut: Bool {
        guard !keyboardObserver.isKeyboardVisible else { return false }
        if router.isNowPlayingPresented {
            return true
        }
        return router.selectedTab != .search || !router.searchPath.isEmpty
    }

    // MARK: - Body

    var body: some View {
        ZStack {
            AstralLookBackdrop()

            // Stable HStack: leading rail (Basic/Starry) + page area keeping identical structural
            // identity across rotation, split-screen resize, and live Look switches.
            HStack(spacing: 0) {
                leadingDockColumn

                pageArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .allowsHitTesting(!isPlayerBlockingUnderlyingContent)
            .accessibilityHidden(isPlayerBlockingUnderlyingContent)

            // Squared / LiquidMusic floating glass bottom dock (full-window width over the page)
            if usesFloatingGlassTabletLook {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)

                    TabletSquaredDockView(
                        selectedTab: router.selectedTab,
                        isFolded: !metrics.usesSquaredTabletDock && squaredFoldState.isFolded,
                        isKeyboardVisible: keyboardObserver.isKeyboardVisible,
                        onSelectTab: { tab in handleDockTabSelect(tab) },
                        onExpandFold: { squaredFoldState.expand() },
                        onOpenPlayer: { openNowPlaying() },
                        onMiniPlayerVerticalDragChanged: { dy in
                            handleSquaredMiniPlayerDragChanged(dy)
                        },
                        onMiniPlayerVerticalDragEnded: { dy, predictedDY in
                            handleSquaredMiniPlayerDragEnded(dy: dy, predictedDY: predictedDY)
                        }
                    )
                    .opacity(squaredChromeOpacity)
                    .allowsHitTesting(squaredOpenProgress < 0.05 && !router.isNowPlayingPresented)
                    .accessibilityHidden(isPlayerBlockingUnderlyingContent)
                }
                .ignoresSafeArea(.keyboard, edges: .bottom)
                .zIndex(2)
            }

            // Full-window Now Playing overlay (covers rail, page, and bottom chrome)
            nowPlayingOverlayLayer
                .zIndex(5)
        }
        .background(keyboardShortcutLayer)
        .tint(activeTint)
        .onAppear {
            squaredOpenProgress = (usesFloatingGlassTabletLook && router.isNowPlayingPresented) ? 1.0 : 0.0
        }
        .onChange(of: router.isNowPlayingPresented) { isPresented in
            if isPresented {
                dismissKeyboard()
                squaredFoldState.expand()
            }
            if usesFloatingGlassTabletLook && !isDraggingSquaredPlayer {
                animateSquaredProgress(to: isPresented ? 1.0 : 0.0)
            }
        }
        .onChange(of: lookStore.activeLook) { newLook in
            squaredFoldState.expand()
            isDraggingSquaredPlayer = false
            let isFloating = newLook == .squared || newLook == .liquidMusic
            squaredOpenProgress = (isFloating && router.isNowPlayingPresented) ? 1.0 : 0.0
        }
        .onChange(of: router.selectedTab) { _ in
            squaredFoldState.expand()
        }
        .onChange(of: router.homePath.count) { _ in
            squaredFoldState.expand()
        }
        .onChange(of: router.searchPath.count) { _ in
            squaredFoldState.expand()
        }
        .onChange(of: router.libraryPath.count) { _ in
            squaredFoldState.expand()
        }
        .onChange(of: metrics.usesSquaredTabletDock) { usesLargeDock in
            if usesLargeDock {
                squaredFoldState.expand()
            }
        }
    }

    // MARK: - Leading Dock Column

    @ViewBuilder
    private var leadingDockColumn: some View {
        if usesClassicTabletLook && metrics.usesClassicNavigationRail {
            TabletBasicNavigationRail(
                selectedTab: router.selectedTab,
                onSelectTab: { tab in handleDockTabSelect(tab) }
            )
        } else if usesImmersiveTabletLook && metrics.usesImmersiveSideNavigation {
            TabletStarrySidebarView(
                selectedTab: router.selectedTab,
                columnVeil: starrySidebarVeil,
                onSelectTab: { tab in handleDockTabSelect(tab) }
            )
        }
    }

    // MARK: - Stable Page Area & Per-Look Page Bottom Chrome

    private var pageArea: some View {
        ZStack(alignment: .bottom) {
            tabContentStack
                .environment(\.tabletPageBottomClearance, pageBottomClearance)
                .environment(\.tabletSearchFocusToken, router.searchFocusToken)
                .environment(\.tabletVerticalScrollHandler, squaredScrollHandler)

            if usesClassicTabletLook {
                TabletBasicMiniPlayerView(onOpenPlayer: { openNowPlaying() })
                    .ignoresSafeArea(.keyboard, edges: .bottom)
                    .zIndex(2)
            } else if usesImmersiveTabletLook {
                TabletStarryBottomChromeView(
                    metrics: metrics,
                    selectedTab: router.selectedTab,
                    isKeyboardVisible: keyboardObserver.isKeyboardVisible,
                    onSelectTab: { tab in handleDockTabSelect(tab) },
                    onOpenPlayer: { openNowPlaying() }
                )
                .ignoresSafeArea(.keyboard, edges: .bottom)
                .zIndex(2)
            }
        }
    }

    private var tabContentStack: some View {
        ZStack {
            tabHost(for: .home) {
                AstralNavigationHost(path: $router.homePath) {
                    HomeView()
                        .astralDarkNavigationBar()
                } destination: { route in
                    destination(route)
                }
            }

            tabHost(for: .search) {
                AstralNavigationHost(path: $router.searchPath) {
                    SearchView()
                        .astralDarkNavigationBar()
                } destination: { route in
                    destination(route)
                }
            }

            tabHost(for: .library) {
                AstralNavigationHost(path: $router.libraryPath) {
                    LibraryView()
                        .astralDarkNavigationBar()
                } destination: { route in
                    destination(route)
                }
            }

            tabHost(for: .modules) {
                AstralNavigationHost(path: $router.modulesPath) {
                    ModulesView()
                        .astralDarkNavigationBar()
                } destination: { route in
                    destination(route)
                }
            }
        }
    }

    private func tabHost<Content: View>(
        for tab: AppTab,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let isSelected = router.selectedTab == tab
        return content()
            .opacity(isSelected ? 1 : 0)
            .allowsHitTesting(isSelected)
            .accessibilityHidden(!isSelected)
            .zIndex(isSelected ? 1 : 0)
    }

    // MARK: - Now Playing Full-Window Overlay Layer

    @ViewBuilder
    private var nowPlayingOverlayLayer: some View {
        if usesFloatingGlassTabletLook {
            if router.isNowPlayingPresented || squaredOpenProgress > 0.001 {
                TabletSquaredNowPlayingView(
                    openProgress: squaredOpenProgress,
                    onDismiss: { closeNowPlaying() },
                    onDragChanged: { dy in
                        handleSquaredPlayerDragChanged(dy)
                    },
                    onDragEnded: { dy, predictedDY in
                        handleSquaredPlayerDragEnded(dy: dy, predictedDY: predictedDY)
                    },
                    onOpenShow: { details in
                        openPodcastShow(details)
                    }
                )
                .opacity(Double(min(max(squaredOpenProgress * 1.4, 0), 1)))
                .allowsHitTesting(router.isNowPlayingPresented || squaredOpenProgress > 0.25)
                .accessibilityHidden(!router.isNowPlayingPresented && squaredOpenProgress <= 0.25)
                .transition(.opacity)
            }
        } else if router.isNowPlayingPresented {
            TabletNowPlayingView(
                onDismiss: { closeNowPlaying() },
                onOpenShow: { details in
                    openPodcastShow(details)
                }
            )
            .transition(reduceMotion ? .opacity : .move(edge: .bottom))
        }
    }

    // MARK: - Actions & Transitions

    private func handleDockTabSelect(_ tab: AppTab) {
        squaredFoldState.expand()
        if usesFloatingGlassTabletLook && (router.isNowPlayingPresented || squaredOpenProgress > 0) {
            isDraggingSquaredPlayer = false
            animateSquaredProgress(to: 0)
        }
        router.selectTabletTab(tab, for: lookStore.activeLook)
    }

    private func openNowPlaying() {
        dismissKeyboard()
        squaredFoldState.expand()

        if usesFloatingGlassTabletLook {
            isDraggingSquaredPlayer = false
            setSquaredPresentation(isOpen: true)
        } else if let animation = basicOpenAnimation {
            withAnimation(animation) {
                router.openNowPlaying()
            }
        } else {
            router.openNowPlaying()
        }
    }

    private func closeNowPlaying() {
        if usesFloatingGlassTabletLook {
            isDraggingSquaredPlayer = false
            setSquaredPresentation(isOpen: false)
        } else if let animation = basicCloseAnimation {
            withAnimation(animation) {
                router.closeNowPlaying()
            }
        } else {
            router.closeNowPlaying()
        }
    }

    private func openPodcastShow(_ details: PodcastEpisodeDetails) {
        closeNowPlaying()
        router.push(
            .collection(
                id: details.showID,
                title: details.showName,
                subtitle: "Podcast Show",
                kind: .playlist,
                accentHex: details.track.accentHex,
                artworkURL: details.track.artworkURL
            )
        )
    }

    private func setSquaredPresentation(isOpen: Bool) {
        let target: CGFloat = isOpen ? 1.0 : 0.0
        if let animation = squaredSettleAnimation {
            withAnimation(animation) {
                if isOpen {
                    router.openNowPlaying()
                } else {
                    router.closeNowPlaying()
                }
                squaredOpenProgress = target
            }
        } else {
            if isOpen {
                router.openNowPlaying()
            } else {
                router.closeNowPlaying()
            }
            squaredOpenProgress = target
        }
    }

    private func animateSquaredProgress(to target: CGFloat) {
        if let animation = squaredSettleAnimation {
            withAnimation(animation) {
                squaredOpenProgress = target
            }
        } else {
            squaredOpenProgress = target
        }
    }

    private func handleSquaredMiniPlayerDragChanged(_ dy: CGFloat) {
        guard usesFloatingGlassTabletLook else { return }
        if !isDraggingSquaredPlayer {
            dismissKeyboard()
            isDraggingSquaredPlayer = true
        }
        let progress = min(max(-dy / squaredDragTravel, 0), 1)
        squaredOpenProgress = progress
    }

    private func handleSquaredMiniPlayerDragEnded(dy: CGFloat, predictedDY: CGFloat) {
        guard usesFloatingGlassTabletLook else { return }
        isDraggingSquaredPlayer = false

        let progress = min(max(-dy / squaredDragTravel, 0), 1)
        let velocityThrow = predictedDY - dy
        let shouldOpen = velocityThrow < -120 || (velocityThrow <= 120 && progress > 0.4)

        if shouldOpen {
            squaredFoldState.expand()
        }
        setSquaredPresentation(isOpen: shouldOpen)
    }

    private func handleSquaredPlayerDragChanged(_ dy: CGFloat) {
        guard usesFloatingGlassTabletLook else { return }
        isDraggingSquaredPlayer = true
        let progress = min(max(1.0 - (max(0, dy) / squaredDragTravel), 0), 1)
        squaredOpenProgress = progress
    }

    private func handleSquaredPlayerDragEnded(dy: CGFloat, predictedDY: CGFloat) {
        guard usesFloatingGlassTabletLook else { return }
        isDraggingSquaredPlayer = false

        let progress = min(max(1.0 - (max(0, dy) / squaredDragTravel), 0), 1)
        let velocityThrow = predictedDY - dy
        let shouldClose = velocityThrow > 120 || (velocityThrow >= -120 && progress < 0.6)

        setSquaredPresentation(isOpen: !shouldClose)
    }

    private func dismissKeyboard() {
        #if canImport(UIKit)
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
        #endif
    }

    // MARK: - iPad Hardware Keyboard Shortcuts

    private var keyboardShortcutLayer: some View {
        ZStack {
            if canUseSpacebarPlayPauseShortcut {
                Button("Play or Pause") {
                    guard playback.currentTrack != nil, !playback.isAdPlaying else { return }
                    playback.togglePlayPause()
                }
                .keyboardShortcut(.space, modifiers: [])
            }

            Button("Seek Backward 10 Seconds") {
                guard playback.currentTrack != nil, !playback.isAdPlaying else { return }
                playback.skipBackward(seconds: 10)
            }
            .keyboardShortcut(.leftArrow, modifiers: .control)

            Button("Seek Forward 10 Seconds") {
                guard playback.currentTrack != nil, !playback.isAdPlaying else { return }
                playback.skipForward(seconds: 10)
            }
            .keyboardShortcut(.rightArrow, modifiers: .control)

            if router.isNowPlayingPresented {
                Button("Dismiss Now Playing") {
                    closeNowPlaying()
                }
                .keyboardShortcut(.escape, modifiers: [])
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
