// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import SwiftUI

@MainActor
struct MainShellView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var playback: PlaybackStore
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
        .tint(lookStore.tokens.accent)
    }

    @ViewBuilder
    private var activeSquaredTabStack: some View {
        switch router.selectedTab {
        case .home:
            NavigationStack(path: $router.homePath) {
                HomeView()
                    .navigationDestination(for: AppRoute.self) { route in
                        destinationView(for: route)
                            .toolbarColorScheme(.dark, for: .navigationBar)
                    }
                    .toolbarColorScheme(.dark, for: .navigationBar)
            }
        case .search:
            NavigationStack(path: $router.searchPath) {
                SearchView()
                    .navigationDestination(for: AppRoute.self) { route in
                        destinationView(for: route)
                            .toolbarColorScheme(.dark, for: .navigationBar)
                    }
                    .toolbarColorScheme(.dark, for: .navigationBar)
            }
        case .library:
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
                subtitle: "Saved mock tracks",
                tracks: MockCatalog.tracks.filter { playback.isLiked($0) },
                accentHex: 0x3B5998
            )
        case .downloads:
            SimpleDestinationView(
                title: "Downloads",
                subtitle: "Offline mock tracks",
                tracks: Array(MockCatalog.tracks.prefix(3)),
                accentHex: 0x1F6F54
            )
        case .recentlyPlayed:
            SimpleDestinationView(
                title: "Recently Played",
                subtitle: "Recent listening history",
                tracks: MockCatalog.tracks,
                accentHex: 0x4A3F6B
            )
        case .settings:
            SettingsView()
        }
    }
}
