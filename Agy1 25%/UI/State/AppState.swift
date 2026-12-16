// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Local mock UI types pending shared interface confirmation from orchestrator.

import Combine
import Foundation
import SwiftUI

enum AppTab: String, CaseIterable, Identifiable, Hashable {
    case home
    case search
    case library

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home:
            return "Home"
        case .search:
            return "Search"
        case .library:
            return "Library"
        }
    }

    var systemImage: String {
        switch self {
        case .home:
            return "house.fill"
        case .search:
            return "magnifyingglass"
        case .library:
            return "books.vertical.fill"
        }
    }
}

enum AppRoute: Hashable {
    case collection(id: String, title: String, subtitle: String, kind: MediaKind, accentHex: UInt32, artworkURL: URL? = nil)
    case artist(id: String, name: String, accentHex: UInt32, artworkURL: URL? = nil)
    case category(id: String, title: String, accentHex: UInt32, artworkURL: URL? = nil)
    case likedSongs
    case downloads
    case localFiles
    case recap
    case liveRadio
    case radio(seedURI: String, title: String, accentHex: UInt32, artworkURL: URL? = nil)
    case podcastShow(id: String, title: String, publisher: String, accentHex: UInt32, artworkURL: URL? = nil)
    case recentlyPlayed
    case settings
}

@MainActor
final class AppRouter: ObservableObject {
    @Published var selectedTab: AppTab = .home
    @Published var homePath: [AppRoute] = []
    @Published var searchPath: [AppRoute] = []
    @Published var libraryPath: [AppRoute] = []
    @Published var isNowPlayingPresented: Bool = false
    @Published var homeScrollToTopToken: Int = 0
    @Published var searchScrollToTopToken: Int = 0
    @Published var libraryScrollToTopToken: Int = 0
    @Published var searchFocusToken: Int = 0

    func selectTab(_ tab: AppTab) {
        if tab == selectedTab {
            switch tab {
            case .home:
                if !homePath.isEmpty {
                    popToRoot(tab: .home)
                } else {
                    homeScrollToTopToken &+= 1
                }
            case .search:
                if !searchPath.isEmpty {
                    popToRoot(tab: .search)
                } else {
                    searchScrollToTopToken &+= 1
                }
            case .library:
                if !libraryPath.isEmpty {
                    popToRoot(tab: .library)
                } else {
                    libraryScrollToTopToken &+= 1
                }
            }
        } else {
            selectedTab = tab
        }
    }

    /// Tablet dock navigation matching Android `IPAD-SPEC.md` §2 & §4:
    /// - Collapses an open Now Playing overlay when a dock tab is activated.
    /// - Re-tapping the selected tab pops a detail stack to its root in every Look.
    /// - Re-tapping an already-visible root scrolls Home/Library to top or focuses Search
    ///   in Astral Basic and Starry Night, while Squared leaves the root's scroll and focus intact.
    /// - Switching to Home from another tab opens Home at its root while retaining its scroll position.
    /// - Switching to Search or Library preserves their saved navigation stacks and local state.
    func selectTabletTab(_ tab: AppTab, for look: AstralLookID) {
        if isNowPlayingPresented {
            isNowPlayingPresented = false
        }

        if tab == selectedTab {
            switch tab {
            case .home:
                if !homePath.isEmpty {
                    popToRoot(tab: .home)
                } else if look != .squared {
                    homeScrollToTopToken &+= 1
                }
            case .search:
                if !searchPath.isEmpty {
                    popToRoot(tab: .search)
                } else if look != .squared {
                    searchFocusToken &+= 1
                }
            case .library:
                if !libraryPath.isEmpty {
                    popToRoot(tab: .library)
                } else if look != .squared {
                    libraryScrollToTopToken &+= 1
                }
            }
        } else {
            if tab == .home && !homePath.isEmpty {
                popToRoot(tab: .home)
            }
            selectedTab = tab
        }
    }

    func push(_ route: AppRoute) {
        if isNowPlayingPresented {
            isNowPlayingPresented = false
        }
        switch selectedTab {
        case .home:
            homePath.append(route)
        case .search:
            searchPath.append(route)
        case .library:
            libraryPath.append(route)
        }
    }

    func popToRoot(tab: AppTab) {
        switch tab {
        case .home:
            homePath = []
        case .search:
            searchPath = []
        case .library:
            libraryPath = []
        }
    }

    func openNowPlaying() {
        isNowPlayingPresented = true
    }

    func closeNowPlaying() {
        isNowPlayingPresented = false
    }

    func reset() {
        selectedTab = .home
        isNowPlayingPresented = false
        homePath = []
        searchPath = []
        libraryPath = []
        homeScrollToTopToken = 0
        searchScrollToTopToken = 0
        libraryScrollToTopToken = 0
        searchFocusToken = 0
    }

    func handleRoute(for card: MediaCardItem) {
        if card.id == "astral:collection:liked" {
            push(.likedSongs)
            return
        }
        switch card.kind {
        case .artist:
            push(.artist(id: card.id, name: card.title, accentHex: card.accentHex, artworkURL: card.artworkURL))
        case .category:
            push(.category(id: card.id, title: card.title, accentHex: card.accentHex, artworkURL: card.artworkURL))
        default:
            push(
                .collection(
                    id: card.id,
                    title: card.title,
                    subtitle: card.subtitle,
                    kind: card.kind,
                    accentHex: card.accentHex,
                    artworkURL: card.artworkURL
                )
            )
        }
    }
}
