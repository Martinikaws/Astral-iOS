// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI

@MainActor
struct MainShellView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var catalog: CatalogStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var squaredStage: SquaredPlayerStage = .collapsed

    private var floatingChromeInsetHeight: CGFloat {
        if dynamicTypeSize.isAccessibilitySize {
            return playback.currentTrack != nil ? 192 : 104
        }
        return playback.currentTrack != nil ? 144 : 76
    }

    private var tabSelectionBinding: Binding<AppTab> {
        Binding(
            get: { router.selectedTab },
            set: { router.selectTab($0) }
        )
    }

    var body: some View {
        Group {
            if lookStore.tokens.usesFloatingGlassChrome {
                squaredShellView
            } else {
                standardTabShellView
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            PlaybackErrorBanner()
        }
        .onChange(of: lookStore.activeLook) { _ in
            if squaredStage != .collapsed {
                squaredStage = .collapsed
                router.isNowPlayingPresented = false
            }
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
                NavigationStack(path: $router.homePath) {
                    HomeView()
                        .navigationDestination(for: AppRoute.self) { route in
                            destinationView(for: route)
                                .toolbarColorScheme(.dark, for: .navigationBar)
                        }
                        .toolbarColorScheme(.dark, for: .navigationBar)
                }
            }

            squaredTabStack(for: .search) {
                NavigationStack(path: $router.searchPath) {
                    SearchView()
                        .navigationDestination(for: AppRoute.self) { route in
                            destinationView(for: route)
                                .toolbarColorScheme(.dark, for: .navigationBar)
                        }
                        .toolbarColorScheme(.dark, for: .navigationBar)
                }
            }

            squaredTabStack(for: .library) {
                NavigationStack(path: $router.libraryPath) {
                    LibraryView()
                        .navigationDestination(for: AppRoute.self) { route in
                            destinationView(for: route)
                                .toolbarColorScheme(.dark, for: .navigationBar)
                        }
                        .toolbarColorScheme(.dark, for: .navigationBar)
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
            NavigationStack(path: $router.homePath) {
                HomeView()
                    .navigationDestination(for: AppRoute.self) { route in
                        destinationView(for: route)
                            .toolbarColorScheme(.dark, for: .navigationBar)
                    }
                    .toolbarColorScheme(.dark, for: .navigationBar)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                MiniPlayerBar()
            }
            .toolbarColorScheme(.dark, for: .navigationBar, .tabBar)
            .toolbarBackground(lookStore.tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency), for: .tabBar)
            .toolbarBackground(.visible, for: .tabBar)
            .tabItem {
                Label(AppTab.home.title, systemImage: AppTab.home.systemImage)
                    .accessibilityLabel(AppTab.home.title)
            }
            .tag(AppTab.home)

            NavigationStack(path: $router.searchPath) {
                SearchView()
                    .navigationDestination(for: AppRoute.self) { route in
                        destinationView(for: route)
                            .toolbarColorScheme(.dark, for: .navigationBar)
                    }
                    .toolbarColorScheme(.dark, for: .navigationBar)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                MiniPlayerBar()
            }
            .toolbarColorScheme(.dark, for: .navigationBar, .tabBar)
            .toolbarBackground(lookStore.tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency), for: .tabBar)
            .toolbarBackground(.visible, for: .tabBar)
            .tabItem {
                Label(AppTab.search.title, systemImage: AppTab.search.systemImage)
                    .accessibilityLabel(AppTab.search.title)
            }
            .tag(AppTab.search)

            NavigationStack(path: $router.libraryPath) {
                LibraryView()
                    .navigationDestination(for: AppRoute.self) { route in
                        destinationView(for: route)
                            .toolbarColorScheme(.dark, for: .navigationBar)
                    }
                    .toolbarColorScheme(.dark, for: .navigationBar)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                MiniPlayerBar()
            }
            .toolbarColorScheme(.dark, for: .navigationBar, .tabBar)
            .toolbarBackground(lookStore.tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency), for: .tabBar)
            .toolbarBackground(.visible, for: .tabBar)
            .tabItem {
                Label(AppTab.library.title, systemImage: AppTab.library.systemImage)
                    .accessibilityLabel(AppTab.library.title)
            }
            .tag(AppTab.library)
        }
        .tint(lookStore.tokens.accent)
        .fullScreenCover(isPresented: $router.isNowPlayingPresented) {
            NowPlayingSheetView()
                .environmentObject(router)
                .environmentObject(playback)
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
            SimpleDestinationView(
                title: "Liked Songs",
                subtitle: "Songs you have hearted in Astral",
                tracks: playback.likedTracks,
                accentHex: 0x3B5998
            )
        case .downloads:
            SimpleDestinationView(
                title: "Downloads",
                subtitle: catalog.isMock ? "Offline sample tracks" : "Offline playback is not available yet",
                tracks: catalog.isMock ? Array(MockCatalog.tracks.prefix(3)) : [],
                accentHex: 0x1F6F54
            )
        case .recentlyPlayed:
            SimpleDestinationView(
                title: "Recently Played",
                subtitle: "Played in this session",
                tracks: catalog.isMock ? MockCatalog.tracks : playback.recentlyPlayed,
                accentHex: 0x4A3F6B
            )
        case .settings:
            SettingsView()
        }
    }
}
