// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
//
// LibraryStore binds the Library tab and Liked Songs screen to Codex's Round 1 Core library API:
// `libraryCapabilities`, `libraryCollections(kind:offset:limit:)`, and `likedTracks(offset:limit:)`.
// All tasks and cached pages are cancelled and cleared whenever the active `AstralCoreService` changes
// or the user signs out. Release builds never fall back to mock/sample library entries.

import Combine
import Foundation
import SwiftUI

/// Exhaustive UI guidance mapped from `CoreProviderFailure` (no `default:` branches).
enum CoreFailureAction: Equatable {
    case signIn
    case unsupported
    case refreshMembership
    case retry
}

extension CoreProviderFailure {
    var uiAction: CoreFailureAction {
        switch self {
        case .signInRequired:
            return .signIn
        case .libraryUnavailable:
            return .unsupported
        case .libraryChangeUnconfirmed:
            return .refreshMembership
        case .offline,
             .pageLoadFailed,
             .pageLoadTimedOut,
             .bridgeUnavailable,
             .pageChanged,
             .timedOut,
             .permissionDenied,
             .rateLimited,
             .invalidRequest,
             .invalidResponse,
             .providerRejected,
             .libraryBusy,
             .http:
            return .retry
        case .playback(let playbackFailure):
            switch playbackFailure {
            case .invalidIndex,
                 .unavailable,
                 .wrongProvider,
                 .busy,
                 .ended,
                 .loadingFailed,
                 .playerUnavailable:
                return .retry
            }
        }
    }

    var uiDisplayMessage: String {
        if let description = errorDescription, !description.isEmpty {
            return description
        }
        switch self {
        case .signInRequired:
            return "Sign in to your music provider again."
        case .offline:
            return "You are offline. Check your connection and try again."
        case .pageLoadFailed:
            return "The provider page could not load. Try again."
        case .pageLoadTimedOut:
            return "The provider page took too long to load. Try again."
        case .bridgeUnavailable:
            return "Astral could not connect to the provider's web player. Try again."
        case .pageChanged:
            return "The provider page changed. Try again."
        case .timedOut:
            return "The music provider took too long to respond. Try again."
        case .permissionDenied:
            return "Your account cannot access this item."
        case .rateLimited:
            return "The provider is busy. Wait a moment and try again."
        case .invalidRequest:
            return "Choose an item or page supported by the current provider."
        case .invalidResponse:
            return "The provider returned an unreadable response. Try again."
        case .providerRejected:
            return "The music provider could not complete this action. Try again."
        case .libraryUnavailable:
            return "The provider's library is unavailable in this session."
        case .libraryBusy:
            return "A change to this track is already in progress."
        case .libraryChangeUnconfirmed:
            return "Spotify did not confirm the change. Refresh the track's saved status before trying again."
        case .http(let status):
            return "The music service returned HTTP \(status)."
        case .playback(let playbackFailure):
            switch playbackFailure {
            case .invalidIndex:
                return "Choose an available position in the queue."
            case .unavailable:
                return "This track is unavailable."
            case .wrongProvider:
                return "Choose a track from the current provider."
            case .busy:
                return "A playback change is already in progress."
            case .ended:
                return "There are no more playable tracks in this queue."
            case .loadingFailed:
                return "The audio could not be loaded. Try playing the track again."
            case .playerUnavailable:
                return "The provider player is unavailable. Open its page and try again."
            }
        }
    }
}

@MainActor
final class LibraryStore: ObservableObject {
    struct CollectionFeedState: Equatable {
        var items: [LibraryEntryItem] = []
        var totalCount: Int? = nil
        var nextOffset: Int? = nil
        var hasLoadedInitial: Bool = false
        var isLoadingInitial: Bool = false
        var isLoadingMore: Bool = false
        var error: CoreProviderFailure? = nil
        var refreshError: CoreProviderFailure? = nil
        var loadMoreError: CoreProviderFailure? = nil

        var canLoadMore: Bool {
            nextOffset != nil && !isLoadingInitial && !isLoadingMore
        }
    }

    struct LikedSongsFeedState: Equatable {
        var tracks: [TrackItem] = []
        var totalCount: Int? = nil
        var nextOffset: Int? = nil
        var hasLoadedInitial: Bool = false
        var isLoadingInitial: Bool = false
        var isLoadingMore: Bool = false
        var error: CoreProviderFailure? = nil
        var refreshError: CoreProviderFailure? = nil
        var loadMoreError: CoreProviderFailure? = nil

        var canLoadMore: Bool {
            nextOffset != nil && !isLoadingInitial && !isLoadingMore
        }
    }

    @Published private(set) var attachGeneration: Int = 0
    @Published private(set) var canReadLibrary: Bool = false
    @Published private(set) var canWriteTrackLikes: Bool = false
    @Published private(set) var providerName: String = "your music service"
    @Published private(set) var signInState: AstralCoreService.SignInState = .idle
    @Published private(set) var collectionFeeds: [LibraryFilter: CollectionFeedState] = [:]
    @Published private(set) var likedSongsFeed = LikedSongsFeedState()

    /// Invoked whenever Liked Songs pages load so `PlaybackStore` can mark loaded songs as known liked.
    var onLikedTracksLoaded: (@MainActor ([TrackItem]) -> Void)?
    /// Invoked when a full Liked Songs refresh completes (all pages loaded, `nextOffset == nil`)
    /// so `PlaybackStore` can clear tracks that were unliked externally.
    var onLikedTracksCompleteRefresh: (@MainActor (Set<String>) -> Void)?

    private struct LikeMutationRecord {
        let track: TrackItem
        let isLiked: Bool
        let version: Int
    }

    private let registry: CatalogRegistry
    private var core: AstralCoreService?
    private var signInObservation: AnyCancellable?
    private var collectionTasks: [LibraryFilter: Task<Void, Never>] = [:]
    private var likedSongsTask: Task<Void, Never>?
    private var collectionRequestTokens: [LibraryFilter: Int] = [:]
    private var likedSongsRequestToken: Int = 0
    private var likedSongsMutationVersion: Int = 0
    private var recentLikeMutations: [String: LikeMutationRecord] = [:]

    private static let pageSize = 30
    private static let maxConsecutiveEmptyPages = 5

    init(registry: CatalogRegistry? = nil) {
        self.registry = registry ?? CatalogRegistry()
    }

    /// Mock-backed store for SwiftUI previews and tests only.
    static func preview() -> LibraryStore {
        LibraryStore()
    }

    // MARK: - Mode & Capabilities

    /// True only in DEBUG builds with no core attached (previews, tests, and debug offline preview).
    /// Release builds never expose sample library entries.
    var isMock: Bool {
        #if DEBUG
        return core == nil
        #else
        return false
        #endif
    }

    func isFilterSupported(_ filter: LibraryFilter) -> Bool {
        if isMock { return true }
        guard canReadLibrary else { return false }
        switch filter {
        case .all, .playlists, .albums:
            return true
        case .artists:
            return false
        }
    }

    func collectionFeed(for filter: LibraryFilter) -> CollectionFeedState {
        collectionFeeds[filter] ?? CollectionFeedState()
    }

    // MARK: - Core Lifecycle

    func attach(core newCore: AstralCoreService?) {
        if core === newCore { return }
        cancelAllTasks()
        signInObservation = nil
        clearFeeds()

        core = newCore
        attachGeneration &+= 1

        guard let newCore else {
            canReadLibrary = false
            canWriteTrackLikes = false
            providerName = "your music service"
            signInState = .idle
            return
        }

        let capabilities = newCore.libraryCapabilities
        canReadLibrary = capabilities.canRead
        canWriteTrackLikes = capabilities.canWriteTrackLikes
        providerName = Self.displayName(for: newCore.provider)
        signInState = newCore.signInState

        signInObservation = newCore.$signInState.sink { [weak self, weak newCore] state in
            Task { @MainActor [weak self, weak newCore] in
                guard let self, let newCore, self.core === newCore else { return }
                self.signInState = state
            }
        }
    }

    /// Cancels all in-flight library requests and clears all cached pages (used on sign-out).
    func clearAll() {
        cancelAllTasks()
        clearFeeds()
    }

    private func cancelAllTasks() {
        for task in collectionTasks.values {
            task.cancel()
        }
        collectionTasks.removeAll()
        likedSongsTask?.cancel()
        likedSongsTask = nil
        for filter in LibraryFilter.allCases {
            collectionRequestTokens[filter, default: 0] &+= 1
        }
        likedSongsRequestToken &+= 1
    }

    private func clearFeeds() {
        collectionFeeds = [:]
        likedSongsFeed = LikedSongsFeedState()
        likedSongsMutationVersion = 0
        recentLikeMutations.removeAll()
    }

    // MARK: - Saved Albums & Playlists Paging

    func loadCollectionsIfNeeded(filter: LibraryFilter) {
        guard !isMock, isFilterSupported(filter) else { return }
        let state = collectionFeed(for: filter)
        guard !state.hasLoadedInitial, !state.isLoadingInitial else { return }
        loadCollections(filter: filter, reset: true)
    }

    func refreshCollections(filter: LibraryFilter) async {
        guard !isMock, isFilterSupported(filter) else { return }
        let task = startCollectionsFetch(filter: filter, reset: true)
        await task?.value
    }

    func loadCollections(filter: LibraryFilter, reset: Bool) {
        guard !isMock, isFilterSupported(filter) else { return }
        _ = startCollectionsFetch(filter: filter, reset: reset)
    }

    func loadMoreCollections(filter: LibraryFilter) {
        guard !isMock, isFilterSupported(filter) else { return }
        let state = collectionFeed(for: filter)
        guard state.nextOffset != nil, !state.isLoadingInitial, !state.isLoadingMore else { return }
        _ = startCollectionsFetch(filter: filter, reset: false)
    }

    @discardableResult
    private func startCollectionsFetch(filter: LibraryFilter, reset: Bool) -> Task<Void, Never>? {
        guard let core, canReadLibrary else { return nil }
        guard let coreKindQuery = Self.coreCollectionKind(for: filter) else { return nil }

        let startingOffset: Int
        var currentState = collectionFeed(for: filter)
        if reset {
            startingOffset = 0
            collectionTasks[filter]?.cancel()
            currentState.isLoadingInitial = true
            currentState.isLoadingMore = false
            currentState.error = nil
            currentState.refreshError = nil
            currentState.loadMoreError = nil
        } else {
            guard let nextOffset = currentState.nextOffset,
                  !currentState.isLoadingInitial,
                  !currentState.isLoadingMore else {
                return nil
            }
            startingOffset = nextOffset
            currentState.isLoadingMore = true
            currentState.loadMoreError = nil
        }

        collectionRequestTokens[filter, default: 0] &+= 1
        let token = collectionRequestTokens[filter, default: 0]
        collectionFeeds[filter] = currentState

        let task = Task { @MainActor [weak self, weak core] in
            guard let self, let core else { return }
            await self.fetchCollectionsPages(
                core: core,
                filter: filter,
                kind: coreKindQuery.kind,
                startingOffset: startingOffset,
                reset: reset,
                token: token
            )
        }
        collectionTasks[filter] = task
        return task
    }

    private func fetchCollectionsPages(
        core: AstralCoreService,
        filter: LibraryFilter,
        kind: CatalogCollection.Kind?,
        startingOffset: Int,
        reset: Bool,
        token: Int,
        canRetryInterrupted: Bool = true
    ) async {
        var existingItems = reset ? [] : collectionFeed(for: filter).items
        var seenIDs = Set(existingItems.map(\.id))
        var totalCount: Int? = reset ? nil : collectionFeed(for: filter).totalCount
        var currentOffset = startingOffset
        var finalNextOffset: Int? = nil
        var emptyPagesSkipped = 0

        do {
            while true {
                try Task.checkCancellation()
                guard self.core === core, self.collectionRequestTokens[filter] == token else { return }

                let page = try await core.libraryCollections(
                    kind: kind,
                    offset: currentOffset,
                    limit: Self.pageSize
                )

                try Task.checkCancellation()
                guard self.core === core, self.collectionRequestTokens[filter] == token else { return }

                let collections = page.items.map(\.collection)
                registry.register(collections)

                var added = 0
                for item in page.items {
                    guard seenIDs.insert(item.collection.uri).inserted else { continue }
                    existingItems.append(Self.mapLibraryCollection(item))
                    added += 1
                }

                if let count = page.totalCount {
                    totalCount = count
                }

                let nextOffset: Int?
                if let candidate = page.nextOffset, candidate > currentOffset {
                    nextOffset = candidate
                } else {
                    nextOffset = nil
                }
                finalNextOffset = nextOffset

                // Spotify may return rows outside albums/playlists, producing an empty mapped page
                // with a non-nil nextOffset. Advance automatically up to a bounded cap.
                if added == 0, let next = nextOffset, emptyPagesSkipped < Self.maxConsecutiveEmptyPages {
                    emptyPagesSkipped += 1
                    currentOffset = next
                    continue
                }
                break
            }

            guard !Task.isCancelled, self.core === core, self.collectionRequestTokens[filter] == token else { return }
            var updated = collectionFeed(for: filter)
            updated.items = existingItems
            updated.totalCount = totalCount
            updated.nextOffset = finalNextOffset
            updated.hasLoadedInitial = true
            updated.isLoadingInitial = false
            updated.isLoadingMore = false
            updated.error = nil
            updated.refreshError = nil
            updated.loadMoreError = nil
            collectionFeeds[filter] = updated
        } catch {
            guard !Task.isCancelled, self.core === core, self.collectionRequestTokens[filter] == token else { return }
            if error is CancellationError, canRetryInterrupted {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, self.core === core, self.collectionRequestTokens[filter] == token else { return }
                await fetchCollectionsPages(
                    core: core,
                    filter: filter,
                    kind: kind,
                    startingOffset: startingOffset,
                    reset: reset,
                    token: token,
                    canRetryInterrupted: false
                )
                return
            }
            var updated = collectionFeed(for: filter)
            updated.isLoadingInitial = false
            updated.isLoadingMore = false
            let resolvedFailure: CoreProviderFailure? = CoreProviderFailure.from(error)
                ?? (error is CancellationError ? .pageChanged : nil)
            if let failure = resolvedFailure {
                if reset {
                    if updated.items.isEmpty {
                        updated.error = failure
                    } else {
                        updated.refreshError = failure
                    }
                } else {
                    updated.loadMoreError = failure
                }
            }
            collectionFeeds[filter] = updated
        }
    }

    // MARK: - Liked Songs Paging

    func loadLikedSongsIfNeeded() {
        guard !isMock, canReadLibrary else { return }
        guard !likedSongsFeed.hasLoadedInitial, !likedSongsFeed.isLoadingInitial else { return }
        loadLikedSongs(reset: true)
    }

    func refreshLikedSongs() async {
        guard !isMock, canReadLibrary else { return }
        let task = startLikedSongsFetch(reset: true)
        await task?.value
    }

    func loadLikedSongs(reset: Bool) {
        guard !isMock, canReadLibrary else { return }
        _ = startLikedSongsFetch(reset: reset)
    }

    func loadMoreLikedTracks() {
        guard !isMock, canReadLibrary else { return }
        guard likedSongsFeed.nextOffset != nil,
              !likedSongsFeed.isLoadingInitial,
              !likedSongsFeed.isLoadingMore else {
            return
        }
        _ = startLikedSongsFetch(reset: false)
    }

    @discardableResult
    private func startLikedSongsFetch(reset: Bool) -> Task<Void, Never>? {
        guard let core, canReadLibrary else { return nil }

        let startingOffset: Int
        if reset {
            startingOffset = 0
            likedSongsTask?.cancel()
            likedSongsFeed.isLoadingInitial = true
            likedSongsFeed.isLoadingMore = false
            likedSongsFeed.error = nil
            likedSongsFeed.refreshError = nil
            likedSongsFeed.loadMoreError = nil
        } else {
            guard let nextOffset = likedSongsFeed.nextOffset,
                  !likedSongsFeed.isLoadingInitial,
                  !likedSongsFeed.isLoadingMore else {
                return nil
            }
            startingOffset = nextOffset
            likedSongsFeed.isLoadingMore = true
            likedSongsFeed.loadMoreError = nil
        }

        likedSongsRequestToken &+= 1
        let token = likedSongsRequestToken

        let task = Task { @MainActor [weak self, weak core] in
            guard let self, let core else { return }
            await self.fetchLikedTracksPages(
                core: core,
                startingOffset: startingOffset,
                reset: reset,
                token: token
            )
        }
        likedSongsTask = task
        return task
    }

    private func fetchLikedTracksPages(
        core: AstralCoreService,
        startingOffset: Int,
        reset: Bool,
        token: Int,
        canRetryInterrupted: Bool = true
    ) async {
        let startMutationVersion = likedSongsMutationVersion
        var existingTracks = reset ? [] : likedSongsFeed.tracks
        var seenIDs = Set(existingTracks.map(\.id))
        var newlyLoadedTracks: [TrackItem] = []
        var totalCount: Int? = reset ? nil : likedSongsFeed.totalCount
        var currentOffset = startingOffset
        var finalNextOffset: Int? = nil
        var emptyPagesSkipped = 0

        do {
            while true {
                try Task.checkCancellation()
                guard self.core === core, self.likedSongsRequestToken == token else { return }

                let page = try await core.likedTracks(offset: currentOffset, limit: Self.pageSize)

                try Task.checkCancellation()
                guard self.core === core, self.likedSongsRequestToken == token else { return }

                let songs = page.items.map(\.song)
                registry.register(songs)

                var added = 0
                for item in page.items {
                    let mapped = Self.mapLibraryTrack(item)
                    guard seenIDs.insert(mapped.id).inserted else { continue }
                    existingTracks.append(mapped)
                    newlyLoadedTracks.append(mapped)
                    added += 1
                }

                if let count = page.totalCount {
                    totalCount = count
                }

                let nextOffset: Int?
                if let candidate = page.nextOffset, candidate > currentOffset {
                    nextOffset = candidate
                } else {
                    nextOffset = nil
                }
                finalNextOffset = nextOffset

                if added == 0, let next = nextOffset, emptyPagesSkipped < Self.maxConsecutiveEmptyPages {
                    emptyPagesSkipped += 1
                    currentOffset = next
                    continue
                }
                break
            }

            guard !Task.isCancelled, self.core === core, self.likedSongsRequestToken == token else { return }

            // Re-apply any confirmed like/unlike mutations that occurred while this page fetch was in flight.
            if likedSongsMutationVersion != startMutationVersion {
                let concurrentMutations = recentLikeMutations.values
                    .filter { $0.version > startMutationVersion }
                    .sorted { $0.version < $1.version }
                for mutation in concurrentMutations {
                    if mutation.isLiked {
                        if !existingTracks.contains(where: { $0.id == mutation.track.id }) {
                            existingTracks.insert(mutation.track, at: 0)
                            newlyLoadedTracks.append(mutation.track)
                            if let count = totalCount {
                                totalCount = count + 1
                            }
                            if let next = finalNextOffset {
                                finalNextOffset = next + 1
                            }
                        }
                    } else {
                        let beforeCount = existingTracks.count
                        existingTracks.removeAll { $0.id == mutation.track.id }
                        newlyLoadedTracks.removeAll { $0.id == mutation.track.id }
                        if existingTracks.count < beforeCount {
                            if let count = totalCount {
                                totalCount = max(0, count - 1)
                            }
                            if let next = finalNextOffset {
                                finalNextOffset = max(0, next - 1)
                            }
                        }
                    }
                }
            }

            likedSongsFeed.tracks = existingTracks
            likedSongsFeed.totalCount = totalCount
            likedSongsFeed.nextOffset = finalNextOffset
            likedSongsFeed.hasLoadedInitial = true
            likedSongsFeed.isLoadingInitial = false
            likedSongsFeed.isLoadingMore = false
            likedSongsFeed.error = nil
            likedSongsFeed.refreshError = nil
            likedSongsFeed.loadMoreError = nil

            if !newlyLoadedTracks.isEmpty {
                onLikedTracksLoaded?(newlyLoadedTracks)
            }
            if reset && finalNextOffset == nil {
                onLikedTracksCompleteRefresh?(Set(existingTracks.map(\.id)))
            }
        } catch {
            guard !Task.isCancelled, self.core === core, self.likedSongsRequestToken == token else { return }
            if error is CancellationError, canRetryInterrupted {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, self.core === core, self.likedSongsRequestToken == token else { return }
                await fetchLikedTracksPages(
                    core: core,
                    startingOffset: startingOffset,
                    reset: reset,
                    token: token,
                    canRetryInterrupted: false
                )
                return
            }
            likedSongsFeed.isLoadingInitial = false
            likedSongsFeed.isLoadingMore = false
            let resolvedFailure: CoreProviderFailure? = CoreProviderFailure.from(error)
                ?? (error is CancellationError ? .pageChanged : nil)
            if let failure = resolvedFailure {
                if reset {
                    if likedSongsFeed.tracks.isEmpty {
                        likedSongsFeed.error = failure
                    } else {
                        likedSongsFeed.refreshError = failure
                    }
                } else {
                    likedSongsFeed.loadMoreError = failure
                }
            }
        }
    }

    /// Synchronizes the loaded Liked Songs page list after a confirmed like/unlike mutation.
    func applyConfirmedTrackLikeChange(track: TrackItem, isLiked: Bool) {
        guard !isMock, canReadLibrary else { return }
        likedSongsMutationVersion &+= 1
        recentLikeMutations[track.id] = LikeMutationRecord(
            track: track,
            isLiked: isLiked,
            version: likedSongsMutationVersion
        )
        if isLiked {
            guard likedSongsFeed.hasLoadedInitial else { return }
            let alreadyPresent = likedSongsFeed.tracks.contains { $0.id == track.id }
            if !alreadyPresent {
                likedSongsFeed.tracks.insert(track, at: 0)
                if let count = likedSongsFeed.totalCount {
                    likedSongsFeed.totalCount = count + 1
                }
                if let next = likedSongsFeed.nextOffset {
                    likedSongsFeed.nextOffset = next + 1
                }
            }
        } else {
            let previousCount = likedSongsFeed.tracks.count
            likedSongsFeed.tracks.removeAll { $0.id == track.id }
            if likedSongsFeed.tracks.count < previousCount {
                if let count = likedSongsFeed.totalCount {
                    likedSongsFeed.totalCount = max(0, count - 1)
                }
                if let next = likedSongsFeed.nextOffset {
                    likedSongsFeed.nextOffset = max(0, next - 1)
                }
            }
        }
    }

    // MARK: - Mapping Helpers

    private struct CoreCollectionQuery {
        let kind: CatalogCollection.Kind?
    }

    private static func coreCollectionKind(for filter: LibraryFilter) -> CoreCollectionQuery? {
        switch filter {
        case .all:
            return CoreCollectionQuery(kind: nil)
        case .playlists:
            return CoreCollectionQuery(kind: .playlist)
        case .albums:
            return CoreCollectionQuery(kind: .album)
        case .artists:
            return nil
        }
    }

    private static func displayName(for site: ProviderPage.Site) -> String {
        switch site {
        case .spotify:
            return "Spotify"
        case .youtubeMusic:
            return "YouTube Music"
        }
    }

    private static func mapLibraryCollection(_ item: LibraryCollection) -> LibraryEntryItem {
        let collection = item.collection
        let mediaKind: MediaKind
        let subtitle: String
        switch collection.kind {
        case .album:
            mediaKind = .album
            subtitle = "Album"
        case .playlist:
            mediaKind = .playlist
            subtitle = "Playlist"
        }
        return LibraryEntryItem(
            id: collection.uri,
            kind: mediaKind,
            title: collection.title,
            subtitle: subtitle,
            isPinned: false,
            accentHex: stableAccentHex(for: collection.uri),
            artworkURL: item.artworkURL
        )
    }

    private static func mapLibraryTrack(_ item: LibraryTrack) -> TrackItem {
        let base = TrackItem(item.song)
        return TrackItem(
            id: base.id,
            title: base.title,
            artistName: base.artistName,
            albumTitle: base.albumTitle,
            durationSeconds: base.durationSeconds,
            isExplicit: base.isExplicit,
            accentHex: base.accentHex,
            artworkURL: item.artworkURL ?? base.artworkURL
        )
    }

    private static func stableAccentHex(for key: String) -> UInt32 {
        var hash: UInt32 = 2166136261
        for byte in key.utf8 {
            hash = (hash ^ UInt32(byte)) &* 16777619
        }
        return hash & 0x00FF_FFFF
    }
}
