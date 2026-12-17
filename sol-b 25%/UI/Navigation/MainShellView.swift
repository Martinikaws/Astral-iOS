// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI

@MainActor
struct MainShellView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var catalog: CatalogStore
    @EnvironmentObject private var lookStore: LookStore
    @EnvironmentObject private var storage: AppStorageStore
    @EnvironmentObject private var sponsorToast: SponsorBlockToastStore
    @EnvironmentObject private var lyricTools: LyricToolsStore
    @EnvironmentObject private var jamStore: JamStore
    @EnvironmentObject private var nearbyJamStore: NearbyJamStore
    @EnvironmentObject private var connectStore: ConnectStore
    @EnvironmentObject private var socialStore: SocialStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var squaredStage: SquaredPlayerStage = .collapsed

    private var floatingChromeInsetHeight: CGFloat {
        let hasMiniPlayer = playback.currentTrack != nil || !playback.queue.isEmpty
        if dynamicTypeSize.isAccessibilitySize {
            return hasMiniPlayer ? 256 : 112
        }
        return hasMiniPlayer ? 144 : 76
    }

    private var tabSelectionBinding: Binding<AppTab> {
        Binding(
            get: { router.selectedTab },
            set: { router.selectTab($0) }
        )
    }

    var body: some View {
        TabletWindowMetricsReader { metrics in
            let useTabletShell = metrics.usesTabletShell(for: lookStore.activeLook)
            Group {
                if useTabletShell {
                    TabletShellView(metrics: metrics) { route in
                        destinationView(for: route)
                            .astralDarkNavigationBar()
                    }
                } else {
                    phoneShellView
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    PlaybackErrorBanner()
                    LibraryFeedbackBannerView(onSignIn: { session.returnToSignIn() })
                    SponsorBlockToastBanner()
                }
            }
            .onChange(of: useTabletShell) { isTablet in
                if !isTablet && lookStore.tokens.usesFloatingGlassChrome {
                    squaredStage = router.isNowPlayingPresented ? .expanded : .collapsed
                } else if isTablet && lookStore.tokens.usesFloatingGlassChrome {
                    let wasPresented = squaredStage != .collapsed
                    if router.isNowPlayingPresented != wasPresented {
                        router.isNowPlayingPresented = wasPresented
                    }
                }
            }
            .onChange(of: squaredStage) { newStage in
                if !useTabletShell && lookStore.tokens.usesFloatingGlassChrome {
                    let isPresented = newStage != .collapsed
                    if router.isNowPlayingPresented != isPresented {
                        router.isNowPlayingPresented = isPresented
                    }
                }
            }
        }
        .onChange(of: lookStore.activeLook) { _ in
            if squaredStage != .collapsed {
                squaredStage = .collapsed
                router.isNowPlayingPresented = false
            }
        }
    }

    @ViewBuilder
    private var phoneShellView: some View {
        if lookStore.tokens.usesFloatingGlassChrome {
            squaredShellView
        } else {
            standardTabShellView
        }
    }

    private var squaredShellView: some View {
        ZStack {
            activeSquaredTabStack
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    Color.clear
                        .frame(height: floatingChromeInsetHeight)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .allowsHitTesting(squaredStage == .collapsed)
                .accessibilityHidden(squaredStage != .collapsed)

            SquaredPlayerOverlayView(stage: $squaredStage)
                .ignoresSafeArea(.keyboard, edges: .bottom)
        }
        .tint(
            playback.currentTrack.map { Color.liftedAccent(fromHex: $0.accentHex) }
                ?? lookStore.tokens.accent
        )
    }

    private var activeSquaredTabStack: some View {
        ZStack {
            squaredTabStack(for: .home) {
                AstralNavigationHost(path: $router.homePath) {
                    HomeView()
                        .astralDarkNavigationBar()
                } destination: { route in
                    destinationView(for: route)
                        .astralDarkNavigationBar()
                }
            }

            squaredTabStack(for: .search) {
                AstralNavigationHost(path: $router.searchPath) {
                    SearchView()
                        .astralDarkNavigationBar()
                } destination: { route in
                    destinationView(for: route)
                        .astralDarkNavigationBar()
                }
            }

            squaredTabStack(for: .library) {
                AstralNavigationHost(path: $router.libraryPath) {
                    LibraryView()
                        .astralDarkNavigationBar()
                } destination: { route in
                    destinationView(for: route)
                        .astralDarkNavigationBar()
                }
            }

            if storage.settings.modulesTabEnabled {
                squaredTabStack(for: .modules) {
                    AstralNavigationHost(path: $router.modulesPath) {
                        ModulesView()
                            .astralDarkNavigationBar()
                    } destination: { route in
                        destinationView(for: route)
                            .astralDarkNavigationBar()
                    }
                }
            }
        }
    }

    private func squaredTabStack<Content: View>(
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

    private var standardTabShellView: some View {
        TabView(selection: tabSelectionBinding) {
            AstralNavigationHost(path: $router.homePath) {
                HomeView()
                    .astralDarkNavigationBar()
            } destination: { route in
                destinationView(for: route)
                    .astralDarkNavigationBar()
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                MiniPlayerBar()
            }
            .astralDarkTabBarChrome(background: lookStore.tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency))
            .tabItem {
                Label(AppTab.home.title, systemImage: AppTab.home.systemImage)
                    .accessibilityLabel(AppTab.home.title)
            }
            .tag(AppTab.home)

            AstralNavigationHost(path: $router.searchPath) {
                SearchView()
                    .astralDarkNavigationBar()
            } destination: { route in
                destinationView(for: route)
                    .astralDarkNavigationBar()
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                MiniPlayerBar()
            }
            .astralDarkTabBarChrome(background: lookStore.tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency))
            .tabItem {
                Label(AppTab.search.title, systemImage: AppTab.search.systemImage)
                    .accessibilityLabel(AppTab.search.title)
            }
            .tag(AppTab.search)

            AstralNavigationHost(path: $router.libraryPath) {
                LibraryView()
                    .astralDarkNavigationBar()
            } destination: { route in
                destinationView(for: route)
                    .astralDarkNavigationBar()
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                MiniPlayerBar()
            }
            .astralDarkTabBarChrome(background: lookStore.tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency))
            .tabItem {
                Label(AppTab.library.title, systemImage: AppTab.library.systemImage)
                    .accessibilityLabel(AppTab.library.title)
            }
            .tag(AppTab.library)

            if storage.settings.modulesTabEnabled {
                AstralNavigationHost(path: $router.modulesPath) {
                    ModulesView()
                        .astralDarkNavigationBar()
                } destination: { route in
                    destinationView(for: route)
                        .astralDarkNavigationBar()
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    MiniPlayerBar()
                }
                .astralDarkTabBarChrome(background: lookStore.tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency))
                .tabItem {
                    Label(AppTab.modules.title, systemImage: AppTab.modules.systemImage)
                        .accessibilityLabel(AppTab.modules.title)
                }
                .tag(AppTab.modules)
            }
        }
        .tint(lookStore.tokens.accent)
        .fullScreenCover(isPresented: $router.isNowPlayingPresented) {
            NowPlayingSheetView()
                .environmentObject(router)
                .environmentObject(session)
                .environmentObject(playback)
                .environmentObject(lookStore)
                .environmentObject(storage)
                .environmentObject(sponsorToast)
                .environmentObject(lyricTools)
                .environmentObject(jamStore)
                .environmentObject(nearbyJamStore)
                .environmentObject(connectStore)
                .environmentObject(socialStore)
        }
        .sheet(isPresented: $router.isJamSheetPresented) {
            JamSheetView()
                .environmentObject(jamStore)
                .environmentObject(nearbyJamStore)
                .environmentObject(playback)
                .environmentObject(lookStore)
        }
        .sheet(isPresented: $router.isDevicesSheetPresented) {
            ConnectDevicesSheetView()
                .environmentObject(connectStore)
                .environmentObject(lookStore)
        }
        .sheet(isPresented: $router.isSourceDiagnosticsPresented) {
            SourceDiagnosticsSheetView()
                .environmentObject(playback)
                .environmentObject(storage)
                .environmentObject(lookStore)
        }
    }

    @ViewBuilder
    private func destinationView(for route: AppRoute) -> some View {
        switch route {
        case let .collection(id, title, subtitle, kind, accentHex, artworkURL):
            CollectionDetailView(
                collectionID: id,
                title: title,
                subtitle: subtitle,
                kind: kind,
                accentHex: accentHex,
                artworkURL: artworkURL
            )
        case let .artist(id, name, accentHex, artworkURL):
            ArtistDetailView(
                artistID: id,
                name: name,
                accentHex: accentHex,
                artworkURL: artworkURL
            )
        case let .category(id, title, accentHex, artworkURL):
            CategoryDetailView(
                categoryID: id,
                title: title,
                accentHex: accentHex,
                artworkURL: artworkURL
            )
        case .likedSongs:
            LikedSongsView()
        case .downloads:
            DownloadsView()
        case .localFiles:
            LocalFilesView()
        case .recap:
            RecapScreenView(history: storage.listenHistory)
        case .liveRadio:
            LiveRadioView()
        case let .radio(seedURI, title, accentHex, artworkURL):
            RadioRouteView(
                seedURI: seedURI,
                seedTitle: title,
                accentHex: accentHex,
                artworkURL: artworkURL
            )
        case let .podcastShow(id, title, publisher, accentHex, artworkURL):
            PodcastShowRouteView(
                showID: id,
                title: title,
                publisher: publisher,
                accentHex: accentHex,
                artworkURL: artworkURL
            )
        case let .userProfile(userID):
            UserProfileRouteView(userID: userID)
        case .friendActivity:
            FriendActivityRouteView()
        case .recentlyPlayed:
            SimpleDestinationView(
                title: "Recently Played",
                subtitle: "Played in this session",
                tracks: recentlyPlayedTracks,
                accentHex: 0x4A3F6B
            )
        case .settings:
            SettingsView()
        case .modules:
            ModulesView()
        case .extensionsAndThemes:
            ExtensionsAndThemesView()
        case .about:
            AboutView()
        case .licenses:
            LicensesView()
        case .whatsNew:
            WhatsNewView()
        case .logbook:
            LogbookView()
        }
    }

    private var recentlyPlayedTracks: [TrackItem] {
        #if DEBUG
        if catalog.isMock {
            return MockCatalog.tracks
        }
        #endif
        return playback.recentlyPlayed
    }
}
