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
    case recentlyPlayed
    case settings
}

@MainActor
final class AppRouter: ObservableObject {
    @Published var selectedTab: AppTab = .home
    @Published var homePath = NavigationPath()
    @Published var searchPath = NavigationPath()
    @Published var libraryPath = NavigationPath()
    @Published var isNowPlayingPresented: Bool = false
    @Published var homeScrollToTopToken: Int = 0
    @Published var searchScrollToTopToken: Int = 0
    @Published var libraryScrollToTopToken: Int = 0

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
            homePath = NavigationPath()
        case .search:
            searchPath = NavigationPath()
        case .library:
            libraryPath = NavigationPath()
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
        homePath = NavigationPath()
        searchPath = NavigationPath()
        libraryPath = NavigationPath()
        homeScrollToTopToken = 0
        searchScrollToTopToken = 0
        libraryScrollToTopToken = 0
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

@MainActor
final class SessionStore: ObservableObject {
    enum AuthStage: Hashable {
        case welcome
        case signedIn
    }

    @Published var authStage: AuthStage = .welcome
    @Published var selectedProvider: AccountProvider = .spotify
    @Published var currentAccount: AccountSummary?

    func signIn(provider: AccountProvider) {
        selectedProvider = provider
        switch provider {
        case .spotify:
            currentAccount = AccountSummary(
                id: "astral:account:spotify",
                displayName: "Astral Listener",
                handle: "@astral.spotify",
                provider: .spotify,
                planLabel: "Spotify (Mock)"
            )
        case .ytMusic:
            currentAccount = AccountSummary(
                id: "astral:account:ytmusic",
                displayName: "Astral Listener",
                handle: "@astral.ytmusic",
                provider: .ytMusic,
                planLabel: "YouTube Music (Mock)"
            )
        case .none:
            currentAccount = AccountSummary(
                id: "astral:account:offline",
                displayName: "Guest Explorer",
                handle: "@local",
                provider: .none,
                planLabel: "Offline Mode"
            )
        }
        authStage = .signedIn
    }

    func signOut() {
        currentAccount = nil
        authStage = .welcome
    }
}

@MainActor
final class PlaybackStore: ObservableObject {
    @Published var currentTrack: TrackItem?
    @Published var isPlaying: Bool = false
    @Published var isShuffled: Bool = false
    @Published var repeatMode: RepeatMode = .off
    @Published var likedTrackIDs: Set<String> = ["astral:track:1", "astral:track:3"]
    @Published var currentTimeSeconds: Double = 42
    @Published var queue: [TrackItem] = MockCatalog.tracks
    @Published var playbackSpeed: PodcastPlaybackSpeed = .x1_0
    @Published var sleepTimer: SleepTimerOption = .off
    @Published var savedEpisodeIDs: Set<String> = ["astral:episode:1"]

    init(initialTrack: TrackItem? = MockCatalog.tracks.first) {
        self.currentTrack = initialTrack
        if let initialTrack {
            self.currentTimeSeconds = min(42, Double(max(0, initialTrack.durationSeconds)))
        } else {
            self.currentTimeSeconds = 0
        }
    }

    var isCurrentTrackLiked: Bool {
        guard let currentTrack else { return false }
        return likedTrackIDs.contains(currentTrack.id)
    }

    var isCurrentItemPodcast: Bool {
        currentTrack?.isPodcastEpisode == true
    }

    var isCurrentEpisodeSaved: Bool {
        guard let currentTrack else { return false }
        return savedEpisodeIDs.contains(currentTrack.id)
    }

    var durationSeconds: Double {
        Double(max(0, currentTrack?.durationSeconds ?? 0))
    }

    func play(_ track: TrackItem, queue: [TrackItem]? = nil) {
        if let queue, !queue.isEmpty {
            var seenIDs = Set<String>()
            self.queue = queue.filter { seenIDs.insert($0.id).inserted }
        } else if self.queue.isEmpty {
            self.queue = [track]
        }
        currentTrack = track
        currentTimeSeconds = 0
        isPlaying = true
    }

    func togglePlayPause() {
        if currentTrack == nil {
            guard let fallback = queue.first ?? MockCatalog.tracks.first else {
                return
            }
            currentTrack = fallback
            currentTimeSeconds = 0
        } else if !isPlaying && durationSeconds > 0 && currentTimeSeconds >= durationSeconds {
            currentTimeSeconds = 0
        }
        isPlaying.toggle()
    }

    func nextTrack() {
        guard !queue.isEmpty else { return }

        if isShuffled, queue.count > 1 {
            let candidates = queue.filter { $0.id != currentTrack?.id }
            if let next = candidates.randomElement() {
                currentTrack = next
                currentTimeSeconds = 0
                return
            }
        }

        if let currentTrack,
           let currentIndex = queue.firstIndex(where: { $0.id == currentTrack.id }) {
            let nextIndex = (currentIndex + 1) % queue.count
            self.currentTrack = queue[nextIndex]
        } else {
            self.currentTrack = queue[0]
        }
        currentTimeSeconds = 0
    }

    func previousTrack() {
        if currentTimeSeconds > 3 {
            currentTimeSeconds = 0
            return
        }

        guard !queue.isEmpty else {
            currentTimeSeconds = 0
            return
        }

        if let currentTrack,
           let currentIndex = queue.firstIndex(where: { $0.id == currentTrack.id }) {
            let previousIndex = (currentIndex - 1 + queue.count) % queue.count
            self.currentTrack = queue[previousIndex]
        } else {
            self.currentTrack = queue[0]
        }
        currentTimeSeconds = 0
    }

    func isLiked(_ track: TrackItem) -> Bool {
        likedTrackIDs.contains(track.id)
    }

    func toggleLike(_ track: TrackItem) {
        if likedTrackIDs.contains(track.id) {
            likedTrackIDs.remove(track.id)
        } else {
            likedTrackIDs.insert(track.id)
        }
    }

    func toggleLikeCurrentTrack() {
        guard let currentTrack else { return }
        toggleLike(currentTrack)
    }

    func isEpisodeSaved(_ track: TrackItem) -> Bool {
        savedEpisodeIDs.contains(track.id)
    }

    func toggleSaveEpisode(_ track: TrackItem) {
        if savedEpisodeIDs.contains(track.id) {
            savedEpisodeIDs.remove(track.id)
        } else {
            savedEpisodeIDs.insert(track.id)
        }
    }

    func toggleSaveCurrentEpisode() {
        guard let currentTrack else { return }
        toggleSaveEpisode(currentTrack)
    }

    func skipForward(seconds: Double = 15) {
        guard seconds.isFinite else { return }
        seek(to: currentTimeSeconds + max(0, seconds))
    }

    func skipBackward(seconds: Double = 15) {
        guard seconds.isFinite else { return }
        seek(to: currentTimeSeconds - max(0, seconds))
    }

    func setPlaybackSpeed(_ speed: PodcastPlaybackSpeed) {
        playbackSpeed = speed
    }

    func setSleepTimer(_ option: SleepTimerOption) {
        sleepTimer = option
    }

    func toggleShuffle() {
        isShuffled.toggle()
    }

    func cycleRepeatMode() {
        repeatMode = repeatMode.next()
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        let upperBound = max(0, durationSeconds)
        currentTimeSeconds = min(max(0, seconds), upperBound)
    }

    func advancePlaybackClock(by deltaSeconds: Double) {
        guard isPlaying,
              deltaSeconds > 0,
              deltaSeconds.isFinite,
              let currentTrack,
              durationSeconds > 0 else {
            return
        }

        let rate = isCurrentItemPodcast ? playbackSpeed.rawValue : 1.0
        let nextTime = currentTimeSeconds + (deltaSeconds * rate)

        guard nextTime >= durationSeconds else {
            currentTimeSeconds = nextTime
            return
        }

        if isCurrentItemPodcast && sleepTimer == .endOfEpisode {
            currentTimeSeconds = durationSeconds
            isPlaying = false
            sleepTimer = .off
            return
        }

        switch repeatMode {
        case .track:
            currentTimeSeconds = 0
        case .context:
            if queue.isEmpty {
                currentTimeSeconds = 0
            } else {
                nextTrack()
            }
        case .off:
            let isLastInQueue: Bool = {
                guard let currentIndex = queue.firstIndex(where: { $0.id == currentTrack.id }) else {
                    return true
                }
                return currentIndex >= queue.count - 1
            }()

            if !isLastInQueue || (isShuffled && queue.count > 1) {
                nextTrack()
            } else {
                currentTimeSeconds = durationSeconds
                isPlaying = false
            }
        }
    }

    func moveQueueItems(from source: IndexSet, to destination: Int) {
        let validSource = IndexSet(source.filter { $0 >= 0 && $0 < queue.count })
        guard !validSource.isEmpty else { return }
        let clampedDestination = min(max(0, destination), queue.count)
        queue.move(fromOffsets: validSource, toOffset: clampedDestination)
    }

    func removeQueueItems(at offsets: IndexSet) {
        let validOffsets = IndexSet(offsets.filter { $0 >= 0 && $0 < queue.count })
        guard !validOffsets.isEmpty else { return }

        let removedCurrentIndex: Int? = currentTrack.flatMap { current in
            validOffsets.first { queue[$0].id == current.id }
        }

        queue.remove(atOffsets: validOffsets)

        if let removedCurrentIndex {
            if queue.isEmpty {
                currentTrack = nil
                isPlaying = false
                currentTimeSeconds = 0
            } else {
                let removedBeforeCurrent = validOffsets.filter { $0 < removedCurrentIndex }.count
                let nextIndex = min(max(0, removedCurrentIndex - removedBeforeCurrent), queue.count - 1)
                currentTrack = queue[nextIndex]
                currentTimeSeconds = 0
            }
        }
    }

    func removeQueueItem(id: String) {
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        removeQueueItems(at: IndexSet(integer: index))
    }

    func moveQueueItemUp(at index: Int) {
        guard index > 0 && index < queue.count else { return }
        queue.move(fromOffsets: IndexSet(integer: index), toOffset: index - 1)
    }

    func moveQueueItemDown(at index: Int) {
        guard index >= 0 && index + 1 < queue.count else { return }
        queue.move(fromOffsets: IndexSet(integer: index), toOffset: index + 2)
    }

    func playNext(_ track: TrackItem) {
        if currentTrack?.id == track.id {
            return
        }
        queue.removeAll { $0.id == track.id }
        if let currentTrack,
           let currentIndex = queue.firstIndex(where: { $0.id == currentTrack.id }) {
            queue.insert(track, at: currentIndex + 1)
        } else {
            queue.insert(track, at: 0)
        }
    }

    func addToQueue(_ track: TrackItem) {
        if currentTrack?.id == track.id {
            return
        }
        queue.removeAll { $0.id == track.id }
        queue.append(track)
    }
}
