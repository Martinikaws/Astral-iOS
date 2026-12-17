// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Local mock UI types pending shared interface confirmation from orchestrator.

import Combine
import Foundation
import SwiftUI

enum AppTab: String, CaseIterable, Identifiable, Hashable {
    case home
    case search
    case library
    case modules

    var id: String { rawValue }

    static func visibleTabs(modulesEnabled: Bool) -> [AppTab] {
        modulesEnabled ? [.home, .search, .library, .modules] : [.home, .search, .library]
    }

    var title: String {
        switch self {
        case .home:
            return "Home"
        case .search:
            return "Search"
        case .library:
            return "Library"
        case .modules:
            return "Modules"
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
        case .modules:
            return "sparkles.tv"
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
    case userProfile(userID: String?)
    case friendActivity
    case recentlyPlayed
    case settings
    case modules
    case extensionsAndThemes
    case about
    case licenses
    case whatsNew
    case logbook
}

@MainActor
final class AppRouter: ObservableObject {
    @Published var selectedTab: AppTab = .home
    @Published var homePath: [AppRoute] = []
    @Published var searchPath: [AppRoute] = []
    @Published var libraryPath: [AppRoute] = []
    @Published var modulesPath: [AppRoute] = []
    @Published var isNowPlayingPresented: Bool = false
    @Published var isJamSheetPresented: Bool = false
    @Published var isDevicesSheetPresented: Bool = false
    @Published var isSourceDiagnosticsPresented: Bool = false
    @Published var homeScrollToTopToken: Int = 0
    @Published var searchScrollToTopToken: Int = 0
    @Published var libraryScrollToTopToken: Int = 0
    @Published var modulesScrollToTopToken: Int = 0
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
            case .modules:
                if !modulesPath.isEmpty {
                    popToRoot(tab: .modules)
                } else {
                    modulesScrollToTopToken &+= 1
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
                } else if look != .squared && look != .liquidMusic {
                    homeScrollToTopToken &+= 1
                }
            case .search:
                if !searchPath.isEmpty {
                    popToRoot(tab: .search)
                } else if look != .squared && look != .liquidMusic {
                    searchFocusToken &+= 1
                }
            case .library:
                if !libraryPath.isEmpty {
                    popToRoot(tab: .library)
                } else if look != .squared && look != .liquidMusic {
                    libraryScrollToTopToken &+= 1
                }
            case .modules:
                if !modulesPath.isEmpty {
                    popToRoot(tab: .modules)
                } else if look != .squared && look != .liquidMusic {
                    modulesScrollToTopToken &+= 1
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
        case .modules:
            modulesPath.append(route)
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
        case .modules:
            modulesPath = []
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
        isJamSheetPresented = false
        isDevicesSheetPresented = false
        isSourceDiagnosticsPresented = false
        homePath = []
        searchPath = []
        libraryPath = []
        modulesPath = []
        homeScrollToTopToken = 0
        searchScrollToTopToken = 0
        libraryScrollToTopToken = 0
        modulesScrollToTopToken = 0
        searchFocusToken = 0
    }

    func handleInboundURL(
        _ url: URL,
        session: SessionStore,
        playback: PlaybackStore,
        jam: JamStore,
        onPassInvite: (@MainActor (PassInvite) -> Void)? = nil
    ) {
        if let passInvite = PassInvite.parse(url.absoluteString) {
            onPassInvite?(passInvite)
            return
        }
        guard let target = InboundLinkParser.parse(url) else { return }
        switch target {
        case .album(let uri):
            push(.collection(id: uri, title: "Album", subtitle: "", kind: .album, accentHex: 0x2A6F97))
        case .playlist(let uri):
            push(.collection(id: uri, title: "Playlist", subtitle: "", kind: .playlist, accentHex: 0x2B5B6C))
        case .artist(let uri):
            push(.artist(id: uri, name: "Artist", accentHex: 0x3B5998))
        case .show(let uri):
            push(.podcastShow(id: uri, title: "Podcast", publisher: "", accentHex: 0x5B3A70))
        case .episode(let uri):
            guard let core = session.core else { return }
            Task { @MainActor in
                if let ep = try? await core.podcastEpisode(uri: uri) {
                    try? await core.playEpisode(ep, resume: true)
                }
            }
        case .track(let uri):
            guard let core = session.core else { return }
            let song = CatalogSong(uri: uri, title: "Track", artists: [], milliseconds: 0, playable: true)
            playback.registry.register([song])
            Task { @MainActor in
                try? await core.play(song)
            }
        case .profile(let userID):
            push(.userProfile(userID: userID))
        case .jamInvite(let token, _):
            isJamSheetPresented = true
            Task { @MainActor in
                await jam.joinJam(inviteInput: token)
            }
        }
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
