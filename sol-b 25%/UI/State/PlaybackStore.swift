// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
//
// PlaybackStore is the one object every player view binds to. It has two modes:
//  - live: attached to Codex's AstralCoreService (queue, play/pause/seek/next/previous come from the core,
//    state is read back through PlaybackSnapshot via `core.playback`).
//  - local: no core attached. Only used by SwiftUI previews and tests (see `PlaybackStore.preview()`),
//    where the old deterministic mock clock keeps the screens animated.

import Combine
import Foundation
import SwiftUI

/// Remembers the core models behind the UI models, because `TrackItem(song)` and `MediaCardItem(collection)`
/// are lossy (the UI id is the provider URI, and the core needs the full `CatalogSong` / `CatalogCollection` back).
@MainActor
final class CatalogRegistry {
    private var songs: [String: CatalogSong] = [:]
    private var collections: [String: CatalogCollection] = [:]

    func register(_ list: [CatalogSong]) {
        for song in list {
            songs[song.uri] = song
        }
    }

    func register(_ list: [CatalogCollection]) {
        for collection in list {
            collections[collection.uri] = collection
        }
    }

    func song(for id: String) -> CatalogSong? {
        songs[id]
    }

    func collection(for id: String) -> CatalogCollection? {
        collections[id]
    }

    func clear() {
        songs.removeAll()
        collections.removeAll()
    }
}

/// Occurrence-unique queue row wrapper so playlists/queues with repeated track URIs
/// never collide in SwiftUI `ForEach` / `List` move and delete operations.
struct QueueEntryItem: Identifiable, Equatable {
    let id: String
    let index: Int
    let track: TrackItem
}

/// Per-track saved/liked status synchronized with Core (`isTrackLiked` / `setTrackLiked`).
enum TrackLikeStatus: Equatable {
    case unknown
    case checking
    case liked
    case notLiked
    case updating(targetLiked: Bool, previousLiked: Bool?)
    case unconfirmed(attemptedLiked: Bool)
}

/// Dismissible confirmation or error notice shown after a track like/unlike action.
struct LibraryFeedbackBanner: Equatable, Identifiable {
    enum Kind: Equatable {
        case confirmed
        case error
        case unconfirmed(track: TrackItem)
    }

    let id: UUID
    let kind: Kind
    let message: String
    let requiresSignIn: Bool

    init(
        id: UUID = UUID(),
        kind: Kind,
        message: String,
        requiresSignIn: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.message = message
        self.requiresSignIn = requiresSignIn
    }
}

/// Local protocol stub for Codex's upcoming Round 2 queue shuffle/repeat/Smart Shuffle API
/// (see `sol-a 25%/ROUND2-API-REQUESTS.md` §4).
@MainActor
protocol QueueModeServiceProtocol: AnyObject {
    var canShuffle: Bool { get }
    var canSmartShuffle: Bool { get }
    var canRepeat: Bool { get }
    func setShuffle(_ enabled: Bool, smart: Bool) async throws
    func setRepeatMode(_ mode: RepeatMode) async throws
}

@MainActor
final class PlaybackStore: ObservableObject {
    @Published var currentTrack: TrackItem?
    @Published var isPlaying: Bool = false
    @Published var isShuffled: Bool = false
    @Published var repeatMode: RepeatMode = .off
    @Published var likedTrackIDs: Set<String>
    @Published private(set) var trackLikeStates: [String: TrackLikeStatus] = [:]
    @Published var libraryFeedback: LibraryFeedbackBanner?
    @Published var currentTimeSeconds: Double = 0
    @Published var queue: [TrackItem]
    @Published private(set) var currentQueueIndex: Int?
    @Published private(set) var manualQueuedOccurrenceIDs: Set<String> = []

    /// Optional Round 2 queue mode provider (Codex hook).
    var queueModeService: (any QueueModeServiceProtocol)?
    @Published var playbackSpeed: PodcastPlaybackSpeed = .x1_0
    @Published var sleepTimer: SleepTimerOption = .off
    @Published var savedEpisodeIDs: Set<String>
    @Published private(set) var updatingEpisodeSaveIDs: Set<String> = []
    @Published private(set) var isUpdatingEpisodeSpeed: Bool = false
    @Published private(set) var isCurrentItemLiveRadio: Bool = false
    @Published private(set) var currentEpisodeShowURI: String?
    @Published private(set) var currentEpisodeShowName: String?
    @Published private(set) var currentEpisodeSummary: String?
    @Published private(set) var activePlaybackSource: CorePlaybackSource?
    @Published private(set) var availablePlaybackSources: [CorePlaybackSource] = []
    @Published private(set) var streamingQuality: CoreStreamingQuality = .auto
    @Published private(set) var qualityAccepted: Bool = false
    @Published private(set) var isSelectingSource: Bool = false
    @Published private(set) var playbackFailure: CoreProviderFailure?
    @Published private(set) var isBuffering: Bool = false
    @Published private(set) var isAdPlaying: Bool = false
    @Published private(set) var recentlyPlayed: [TrackItem] = []
    @Published private(set) var liveDurationSeconds: Double = 0
    @Published var errorMessage: String?

    /// Invoked after Core confirms a like/unlike mutation or membership refresh so `LibraryStore`
    /// can keep its Liked Songs page list in sync.
    var onConfirmedTrackLikeChange: (@MainActor (TrackItem, Bool) -> Void)?

    let registry: CatalogRegistry

    private var core: AstralCoreService?
    private var coreObservation: AnyCancellable?
    private var seekTask: Task<Void, Never>?
    private var likeTasks: [String: Task<Void, Never>] = [:]
    private var likeTaskTokens: [String: Int] = [:]
    private var episodeMetaTask: Task<Void, Never>?
    private var episodeSaveTasks: [String: Task<Void, Never>] = [:]
    private var feedbackDismissTask: Task<Void, Never>?
    private var seekHoldUntil: Date = .distantPast
    private var observedRevision: Int?
    private var lastSeenCoreError: String?
    private var likedTrackCache: [String: TrackItem] = [:]
    private var listenTracker: ListenSessionTracker?
    private var trackedListenTrackID: String?

    init(
        registry: CatalogRegistry? = nil,
        initialTrack: TrackItem? = nil,
        queue: [TrackItem] = [],
        likedTracks: [TrackItem] = [],
        savedEpisodeIDs: Set<String> = []
    ) {
        self.registry = registry ?? CatalogRegistry()
        self.currentTrack = initialTrack
        self.queue = queue
        if let initialTrack {
            self.currentQueueIndex = queue.firstIndex(where: { $0.id == initialTrack.id })
        }
        self.likedTrackIDs = Set(likedTracks.map(\.id))
        self.savedEpisodeIDs = savedEpisodeIDs
        for track in likedTracks {
            likedTrackCache[track.id] = track
        }
        if let initialTrack {
            self.currentTimeSeconds = min(42, Double(max(0, initialTrack.durationSeconds)))
        }
    }

    /// Mock-backed store for SwiftUI previews and tests only. Never used by the app target's `AstralApp`.
    static func preview() -> PlaybackStore {
        PlaybackStore(
            initialTrack: MockCatalog.tracks.first,
            queue: MockCatalog.tracks,
            likedTracks: MockCatalog.tracks.filter { ["astral:track:1", "astral:track:3"].contains($0.id) },
            savedEpisodeIDs: ["astral:episode:1"]
        )
    }

    // MARK: - Core attachment

    var isLive: Bool { core != nil }

    /// The core has no shuffle or repeat yet (Codex `AstralPlaybackQueue` plays in order and stops at the end).
    /// TODO: expose shuffle/repeat in the core, then drop this flag.
    var supportsShuffleRepeat: Bool {
        if !isLive { return true }
        return (queueModeService?.canShuffle ?? false) || (queueModeService?.canRepeat ?? false)
    }

    var supportsSmartShuffle: Bool {
        queueModeService?.canSmartShuffle ?? false
    }

    /// Invokes Codex's Round 2 Smart Shuffle hook when supported by the active provider.
    func toggleSmartShuffle() {
        guard let queueModeService, queueModeService.canSmartShuffle, !isAdPlaying else {
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await queueModeService.setShuffle(true, smart: true)
                self.isShuffled = true
            } catch {
                self.report(error)
            }
        }
    }

    /// Whether the active provider supports reading/writing track likes (`libraryCapabilities.canWriteTrackLikes`).
    /// Release builds without a core never expose local sample likes.
    var canToggleTrackLikes: Bool {
        if let core {
            return core.libraryCapabilities.canWriteTrackLikes
        }
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    func attach(core newCore: AstralCoreService?) {
        if core === newCore { return }
        coreObservation = nil
        seekTask?.cancel()
        seekTask = nil
        cancelLikeTasks()
        core = newCore
        observedRevision = nil
        resetPlaybackState()
        clearSessionState()
        guard let newCore else { return }
        coreObservation = newCore.objectWillChange.sink { [weak self] _ in
            // objectWillChange fires before the change lands, so read the core on the next main-actor turn.
            Task { @MainActor [weak self] in
                self?.syncFromCore()
            }
        }
        syncFromCore()
    }

    private func cancelLikeTasks() {
        for task in likeTasks.values {
            task.cancel()
        }
        likeTasks.removeAll()
        likeTaskTokens.removeAll()
        episodeMetaTask?.cancel()
        episodeMetaTask = nil
        for task in episodeSaveTasks.values {
            task.cancel()
        }
        episodeSaveTasks.removeAll()
        updatingEpisodeSaveIDs = []
        feedbackDismissTask?.cancel()
        feedbackDismissTask = nil
    }

    private func resetPlaybackState() {
        currentTrack = nil
        queue = []
        currentQueueIndex = nil
        manualQueuedOccurrenceIDs = []
        isPlaying = false
        isBuffering = false
        isAdPlaying = false
        isCurrentItemLiveRadio = false
        currentEpisodeShowURI = nil
        currentEpisodeShowName = nil
        currentEpisodeSummary = nil
        activePlaybackSource = nil
        availablePlaybackSources = []
        streamingQuality = .auto
        qualityAccepted = false
        isSelectingSource = false
        isUpdatingEpisodeSpeed = false
        playbackFailure = nil
        currentTimeSeconds = 0
        liveDurationSeconds = 0
        seekHoldUntil = .distantPast
    }

    private func clearSessionState() {
        cancelLikeTasks()
        recentlyPlayed = []
        likedTrackIDs = []
        trackLikeStates = [:]
        likedTrackCache = [:]
        libraryFeedback = nil
        savedEpisodeIDs = []
        errorMessage = nil
        lastSeenCoreError = nil
        registry.clear()
    }

    /// Stops playback and empties all per-session state (used on sign-out).
    func stopAndClear() {
        seekTask?.cancel()
        seekTask = nil
        listenTracker?.reset()
        trackedListenTrackID = nil
        core?.stop()
        resetPlaybackState()
        clearSessionState()
    }

    func attachListenTracker(_ tracker: ListenSessionTracker?) {
        listenTracker = tracker
        trackedListenTrackID = nil
    }

    var canStartRadio: Bool {
        guard let core else { return false }
        return core.provider == .spotify && core.signInState == .signedIn
    }

    func loadRadioTracks(seedURI: String) async throws -> [TrackItem] {
        guard let core else {
            throw CoreProviderFailure.signInRequired
        }
        let songs = try await core.radioTracks(seedURI: seedURI)
        registry.register(songs)
        return songs.map(TrackItem.init)
    }

    func setAutoplay(_ enabled: Bool) {
        guard let core else { return }
        try? core.setAutoplay(enabled)
    }

    func playDownloadedTrack(_ trackId: String) {
        guard let core else { return }
        Task { @MainActor in
            do {
                try await core.playDownloadedTrack(trackId)
            } catch {
                report(error)
            }
        }
    }

    func playLocalFile(track: TrackItem, fileURL: URL) {
        let song = CatalogSong(
            uri: track.id,
            title: track.title,
            artists: track.artistName.isEmpty ? [] : [track.artistName],
            milliseconds: Int64(max(0, track.durationSeconds)) * 1_000,
            playable: true,
            albumTitle: track.albumTitle,
            artworkURL: track.artworkURL,
            isExplicit: track.isExplicit
        )
        registry.register([song])
        if let core {
            Task { @MainActor in
                do {
                    try await core.play(song, authorizedURL: fileURL)
                } catch {
                    report(error)
                }
            }
        } else {
            play(track, queue: [track])
        }
    }

    private func updateListenSession(track: TrackItem?, isPlayingNow: Bool, isBufferingNow: Bool, isAdNow: Bool) {
        guard let listenTracker else { return }
        if isAdNow || track == nil {
            if trackedListenTrackID != nil {
                listenTracker.reset()
                trackedListenTrackID = nil
            }
            return
        }
        guard let track else { return }
        let activePlaying = isPlayingNow && !isBufferingNow
        if trackedListenTrackID != track.id {
            trackedListenTrackID = track.id
            let source: ListenSource
            if track.id.hasPrefix("local:file:") {
                source = .local
            } else if track.id.hasPrefix("ytmusic:") {
                source = .youtubeMusic
            } else {
                source = .spotify
            }
            let artists = track.artistName
                .components(separatedBy: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let meta = ListenSessionTracker.TrackMetadata(
                key: track.id,
                title: track.title,
                artist: track.artistName,
                album: track.albumTitle,
                cover: track.artworkURL?.absoluteString ?? "",
                source: source,
                artists: artists.isEmpty ? nil : artists
            )
            _ = listenTracker.beginTrack(meta, isPlaying: activePlaying)
        } else {
            _ = listenTracker.updatePlayback(isPlaying: activePlaying)
        }
    }

    func dismissError() {
        errorMessage = nil
        lastSeenCoreError = core?.playbackFailure?.uiDisplayMessage ?? core?.lastPlaybackError
    }

    func dismissLibraryFeedback() {
        feedbackDismissTask?.cancel()
        feedbackDismissTask = nil
        libraryFeedback = nil
    }

    private func syncFromCore() {
        guard let core else { return }
        if observedRevision != core.revision {
            observedRevision = core.revision
            seekTask?.cancel()
            seekTask = nil
            seekHoldUntil = .distantPast
        }

        let newQueue = core.queue.entries.map { TrackItem($0.song) }
        if newQueue != queue {
            queue = newQueue
        }

        if currentQueueIndex != core.queue.index {
            currentQueueIndex = core.queue.index
        }

        let newCurrent = core.queue.current.map { TrackItem($0.song) }
        let liveRadioNow = core.queue.current?.song.isLiveRadio == true
        if isCurrentItemLiveRadio != liveRadioNow {
            isCurrentItemLiveRadio = liveRadioNow
        }

        if newCurrent != currentTrack {
            currentTrack = newCurrent
            if let newCurrent {
                if newCurrent.isPodcastEpisode {
                    refreshCurrentEpisodeContext(for: newCurrent, core: core)
                } else {
                    episodeMetaTask?.cancel()
                    episodeMetaTask = nil
                    currentEpisodeShowURI = nil
                    currentEpisodeShowName = nil
                    currentEpisodeSummary = nil
                    ensureLikeStatusLoaded(for: newCurrent)
                }
            } else {
                episodeMetaTask?.cancel()
                episodeMetaTask = nil
                currentEpisodeShowURI = nil
                currentEpisodeShowName = nil
                currentEpisodeSummary = nil
            }
        }

        if let mappedSpeed = PodcastPlaybackSpeed.allCases.min(by: { abs($0.rawValue - core.episodeSpeed) < abs($1.rawValue - core.episodeSpeed) }),
           playbackSpeed != mappedSpeed, !isUpdatingEpisodeSpeed {
            playbackSpeed = mappedSpeed
        }
        if activePlaybackSource != core.activePlaybackSource {
            activePlaybackSource = core.activePlaybackSource
        }
        let nextAvailableSources = core.availablePlaybackSources
        if availablePlaybackSources != nextAvailableSources {
            availablePlaybackSources = nextAvailableSources
        }
        if streamingQuality != core.streamingQuality {
            streamingQuality = core.streamingQuality
        }
        if qualityAccepted != core.qualityAccepted {
            qualityAccepted = core.qualityAccepted
        }
        if playbackFailure != core.playbackFailure {
            playbackFailure = core.playbackFailure
        }

        if let snapshot: PlaybackSnapshot = core.playback {
            let playingNow = !snapshot.isPaused
            if isPlaying != playingNow { isPlaying = playingNow }
            if isBuffering != snapshot.isBuffering { isBuffering = snapshot.isBuffering }
            if isAdPlaying != snapshot.isAd { isAdPlaying = snapshot.isAd }
            if let newCurrent, playingNow, !snapshot.isBuffering, !snapshot.isAd,
               recentlyPlayed.first?.id != newCurrent.id {
                noteRecentlyPlayed(newCurrent)
            }
            updateListenSession(
                track: newCurrent,
                isPlayingNow: playingNow,
                isBufferingNow: snapshot.isBuffering,
                isAdNow: snapshot.isAd
            )

            let duration = snapshot.duration.isFinite ? max(0, snapshot.duration) : 0
            if liveDurationSeconds != duration { liveDurationSeconds = duration }

            if Date() >= seekHoldUntil, snapshot.position.isFinite {
                let upper = duration > 0 ? duration : snapshot.position
                currentTimeSeconds = min(max(0, snapshot.position), max(0, upper))
            }
        } else {
            if isPlaying { isPlaying = false }
            if isBuffering { isBuffering = false }
            if isAdPlaying { isAdPlaying = false }
            if currentTrack == nil {
                currentTimeSeconds = 0
                liveDurationSeconds = 0
            }
        }

        let coreError = core.playbackFailure?.uiDisplayMessage ?? core.lastPlaybackError
        if coreError != lastSeenCoreError {
            lastSeenCoreError = coreError
            if let coreError, !coreError.isEmpty {
                errorMessage = coreError
            }
        }
    }

    private func noteRecentlyPlayed(_ track: TrackItem) {
        recentlyPlayed.removeAll { $0.id == track.id }
        recentlyPlayed.insert(track, at: 0)
        if recentlyPlayed.count > 50 {
            recentlyPlayed.removeLast(recentlyPlayed.count - 50)
        }
    }

    private func report(_ error: Error) {
        guard let failure = CoreProviderFailure.from(error) else { return }
        let message = failure.uiDisplayMessage
        lastSeenCoreError = core?.playbackFailure?.uiDisplayMessage ?? core?.lastPlaybackError
        errorMessage = message
    }

    /// Runs one async core command and reads back the result while the same service is attached.
    private func runCore(_ operation: @escaping @MainActor (AstralCoreService) async throws -> Void) {
        guard let core else { return }
        Task { @MainActor [weak self] in
            guard self?.core === core else { return }
            do {
                try await operation(core)
            } catch {
                guard self?.core === core else { return }
                self?.report(error)
            }
            if self?.core === core { self?.syncFromCore() }
        }
    }

    // MARK: - State

    var isCurrentTrackLiked: Bool {
        guard let currentTrack else { return false }
        return isLiked(currentTrack)
    }

    var isCurrentTrackLikeInProgress: Bool {
        guard let currentTrack else { return false }
        return isLikeInProgress(currentTrack)
    }

    var isCurrentTrackLikeUnconfirmed: Bool {
        guard let currentTrack else { return false }
        return isLikeUnconfirmed(currentTrack)
    }

    var isCurrentItemPodcast: Bool {
        currentTrack?.isPodcastEpisode == true
    }

    var isCurrentEpisodeSaved: Bool {
        guard let currentTrack else { return false }
        return savedEpisodeIDs.contains(currentTrack.id)
    }

    var durationSeconds: Double {
        if isLive, liveDurationSeconds > 0 {
            return liveDurationSeconds
        }
        return Double(max(0, currentTrack?.durationSeconds ?? 0))
    }

    /// Liked tracks seen this session (the core has no library write yet; likes are local only).
    var likedTracks: [TrackItem] {
        likedTrackIDs
            .compactMap { likedTrackCache[$0] }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    /// Occurrence-unique queue rows safe for `ForEach` / `List` even when a playlist repeats a URI.
    var queueEntries: [QueueEntryItem] {
        var counts: [String: Int] = [:]
        var items: [QueueEntryItem] = []
        items.reserveCapacity(queue.count)
        for (index, track) in queue.enumerated() {
            let occurrence = counts[track.id, default: 0]
            counts[track.id] = occurrence + 1
            items.append(
                QueueEntryItem(
                    id: "\(track.id)#\(occurrence)",
                    index: index,
                    track: track
                )
            )
        }
        return items
    }

    // MARK: - Transport

    func playCollection(_ tracks: [TrackItem]) {
        guard let index = tracks.firstIndex(where: { !isLive || registry.song(for: $0.id)?.playable == true }) else {
            errorMessage = "This collection has no playable tracks."
            return
        }
        play(tracks[index], queue: tracks, startingAt: index)
    }

    func play(_ track: TrackItem, queue: [TrackItem]? = nil, startingAt requestedIndex: Int? = nil) {
        if let core {
            guard !core.isChangingTrack else { return }
            guard !isAdPlaying else { return }
            let list: [TrackItem]
            let desiredIndex: Int?
            if let queue, !queue.isEmpty {
                list = queue
                if let requestedIndex, queue.indices.contains(requestedIndex), queue[requestedIndex].id == track.id {
                    desiredIndex = requestedIndex
                } else {
                    desiredIndex = queue.firstIndex(where: { $0.id == track.id })
                }
            } else {
                list = [track]
                desiredIndex = 0
            }

            var songs: [CatalogSong] = []
            var mappedStartIndex: Int?
            for (index, item) in list.enumerated() {
                guard let song = registry.song(for: item.id) else { continue }
                if index == desiredIndex {
                    mappedStartIndex = songs.count
                }
                songs.append(song)
            }
            if mappedStartIndex == nil {
                mappedStartIndex = songs.firstIndex(where: { $0.uri == track.id })
            }
            if mappedStartIndex == nil, let directSong = registry.song(for: track.id) {
                songs = [directSong]
                mappedStartIndex = 0
            }
            guard let startIndex = mappedStartIndex else {
                errorMessage = "This item cannot be played."
                return
            }

            errorMessage = nil
            runCore { core in
                try await core.play(songs, startingAt: startIndex)
            }
            return
        }

        var seenIDs = Set<String>()
        let requested = (queue ?? []).filter { seenIDs.insert($0.id).inserted }
        if !requested.isEmpty {
            self.queue = requested
        } else if self.queue.isEmpty {
            self.queue = [track]
        }
        currentTrack = track
        currentQueueIndex = self.queue.firstIndex(where: { $0.id == track.id })
        currentTimeSeconds = 0
        isPlaying = true
    }

    func selectQueueItem(at index: Int) {
        guard queue.indices.contains(index) else { return }
        if let core {
            guard !isAdPlaying, !core.isChangingTrack else { return }
            errorMessage = nil
            runCore { core in
                try await core.select(at: index)
            }
            return
        }

        currentTrack = queue[index]
        currentQueueIndex = index
        currentTimeSeconds = 0
        isPlaying = true
    }

    func togglePlayPause() {
        if let core {
            guard currentTrack != nil || !queue.isEmpty, !isAdPlaying, !core.isChangingTrack else { return }
            runCore { core in try await core.togglePlayPause() }
            return
        }

        if currentTrack == nil {
            guard let fallback = queue.first else { return }
            currentTrack = fallback
            currentQueueIndex = 0
            currentTimeSeconds = 0
        } else if !isPlaying && durationSeconds > 0 && currentTimeSeconds >= durationSeconds {
            currentTimeSeconds = 0
        }
        isPlaying.toggle()
    }

    func nextTrack() {
        if let core {
            guard !isAdPlaying, !core.isChangingTrack, core.queue.nextIndex != nil else { return }
            runCore { core in try await core.next() }
            return
        }

        guard !queue.isEmpty else { return }

        if isShuffled, queue.count > 1 {
            let candidates = queue.indices.filter { queue[$0].id != currentTrack?.id }
            if let nextIndex = candidates.randomElement() {
                currentTrack = queue[nextIndex]
                currentQueueIndex = nextIndex
                currentTimeSeconds = 0
                return
            }
        }

        if let currentIndex = currentQueueIndex ?? currentTrack.flatMap({ current in
            queue.firstIndex(where: { $0.id == current.id })
        }) {
            let nextIndex = (currentIndex + 1) % queue.count
            self.currentTrack = queue[nextIndex]
            self.currentQueueIndex = nextIndex
        } else {
            self.currentTrack = queue[0]
            self.currentQueueIndex = 0
        }
        currentTimeSeconds = 0
    }

    func previousTrack() {
        if let core {
            guard !isAdPlaying, !core.isChangingTrack, core.queue.index != nil else { return }
            // The core restarts the track when more than three seconds have elapsed, like Android.
            runCore { core in try await core.previous() }
            return
        }

        if currentTimeSeconds > 3 {
            currentTimeSeconds = 0
            return
        }

        guard !queue.isEmpty else {
            currentTimeSeconds = 0
            return
        }

        if let currentIndex = currentQueueIndex ?? currentTrack.flatMap({ current in
            queue.firstIndex(where: { $0.id == current.id })
        }) {
            let previousIndex = (currentIndex - 1 + queue.count) % queue.count
            self.currentTrack = queue[previousIndex]
            self.currentQueueIndex = previousIndex
        } else {
            self.currentTrack = queue[0]
            self.currentQueueIndex = 0
        }
        currentTimeSeconds = 0
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite, !isCurrentItemLiveRadio else { return }
        if let core {
            guard observedRevision == core.revision, !isAdPlaying, !core.isChangingTrack,
                  core.playback?.isBuffering == false else { return }
        }
        let upperBound = max(0, durationSeconds)
        let target = min(max(0, seconds), upperBound)
        currentTimeSeconds = target

        guard let core, currentTrack != nil else { return }
        let revision = core.revision

        // The scrubber calls this on every drag change; only the last position reaches the core.
        seekHoldUntil = Date().addingTimeInterval(1.5)
        seekTask?.cancel()
        seekTask = Task { @MainActor [weak self, weak core] in
            do {
                try await Task.sleep(nanoseconds: 300_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled, let self, let core, self.core === core,
                  core.revision == revision else { return }
            do {
                try await core.seek(to: target)
            } catch {
                guard !Task.isCancelled, self.core === core, core.revision == revision else { return }
                self.report(error)
                self.seekHoldUntil = .distantPast
                self.syncFromCore()
                return
            }
            guard !Task.isCancelled, self.core === core, core.revision == revision else { return }
            self.seekHoldUntil = Date().addingTimeInterval(1.0)
            self.syncFromCore()
        }
    }

    func skipForward(seconds: Double = 15) {
        guard seconds.isFinite else { return }
        seek(to: currentTimeSeconds + max(0, seconds))
    }

    func skipBackward(seconds: Double = 15) {
        guard seconds.isFinite else { return }
        seek(to: currentTimeSeconds - max(0, seconds))
    }

    func toggleShuffle() {
        guard supportsShuffleRepeat else { return }
        isShuffled.toggle()
    }

    func cycleRepeatMode() {
        guard supportsShuffleRepeat else { return }
        repeatMode = repeatMode.next()
    }

    // MARK: - Likes (Core-backed in live mode; local only in DEBUG preview)

    func likeStatus(for track: TrackItem) -> TrackLikeStatus {
        guard isLive else {
            return likedTrackIDs.contains(track.id) ? .liked : .notLiked
        }
        if let state = trackLikeStates[track.id] {
            return state
        }
        return likedTrackIDs.contains(track.id) ? .liked : .unknown
    }

    func isLiked(_ track: TrackItem) -> Bool {
        guard isLive else {
            return likedTrackIDs.contains(track.id)
        }
        switch trackLikeStates[track.id] {
        case .liked:
            return true
        case .updating(_, let previousLiked):
            return previousLiked ?? likedTrackIDs.contains(track.id)
        case .notLiked:
            return false
        case .unknown, .checking, .unconfirmed, .none:
            return likedTrackIDs.contains(track.id)
        }
    }

    func isLikeInProgress(_ track: TrackItem) -> Bool {
        switch likeStatus(for: track) {
        case .checking, .updating:
            return true
        case .unknown, .liked, .notLiked, .unconfirmed:
            return false
        }
    }

    func isLikeUnconfirmed(_ track: TrackItem) -> Bool {
        if case .unconfirmed = likeStatus(for: track) {
            return true
        }
        return false
    }

    /// Records tracks loaded from `core.likedTracks(...)` as known liked without extra membership calls.
    func recordKnownLikedTracks(_ tracks: [TrackItem]) {
        guard isLive else { return }
        for track in tracks {
            likedTrackIDs.insert(track.id)
            likedTrackCache[track.id] = track
            switch trackLikeStates[track.id] {
            case .updating, .unconfirmed:
                break
            case .unknown, .checking, .liked, .notLiked, .none:
                trackLikeStates[track.id] = .liked
            }
        }
    }

    /// Reconciles cached positive memberships after a complete Liked Songs refresh (all pages loaded)
    /// so tracks removed externally on another client no longer stay marked as liked.
    func reconcileCompleteLikedTracks(_ likedIDs: Set<String>) {
        guard isLive else { return }
        let staleIDs = likedTrackIDs.subtracting(likedIDs)
        for id in staleIDs {
            switch trackLikeStates[id] {
            case .updating, .unconfirmed:
                continue
            case .unknown, .checking, .liked, .notLiked, .none:
                likedTrackIDs.remove(id)
                likedTrackCache[id] = nil
                trackLikeStates[id] = .notLiked
            }
        }
    }

    /// Reads current provider membership once if unknown (silent on failure).
    func ensureLikeStatusLoaded(for track: TrackItem) {
        guard let core, core.libraryCapabilities.canWriteTrackLikes, !track.isPodcastEpisode else { return }
        guard likeTasks[track.id] == nil else { return }
        switch trackLikeStates[track.id] {
        case .none, .unknown:
            break
        case .checking, .liked, .notLiked, .updating, .unconfirmed:
            return
        }
        refreshLikeStatus(for: track, announceResult: false)
    }

    /// Explicitly re-reads track membership from the provider (`isTrackLiked`), required to recover
    /// from `.libraryChangeUnconfirmed` before offering another write.
    func refreshLikeStatus(for track: TrackItem, announceResult: Bool = true) {
        guard let core, core.libraryCapabilities.canWriteTrackLikes, !track.isPodcastEpisode else { return }
        if likeTasks[track.id] != nil {
            switch trackLikeStates[track.id] {
            case .checking, .updating:
                return
            case .unknown, .liked, .notLiked, .unconfirmed, .none:
                break
            }
        }

        let previousStatus: TrackLikeStatus
        switch trackLikeStates[track.id] {
        case .liked:
            previousStatus = .liked
        case .notLiked:
            previousStatus = .notLiked
        case .unconfirmed(let attempted):
            previousStatus = .unconfirmed(attemptedLiked: attempted)
        case .unknown:
            previousStatus = .unknown
        case .checking, .updating, .none:
            previousStatus = likedTrackIDs.contains(track.id) ? .liked : .unknown
        }

        likeTasks[track.id]?.cancel()
        likeTaskTokens[track.id, default: 0] &+= 1
        let token = likeTaskTokens[track.id, default: 0]
        trackLikeStates[track.id] = .checking

        let task = Task { @MainActor [weak self, weak core] in
            guard let self, let core else { return }
            defer {
                if self.core === core, self.likeTaskTokens[track.id] == token {
                    self.likeTasks[track.id] = nil
                }
            }
            do {
                let isLiked = try await core.isTrackLiked(track.id)
                guard !Task.isCancelled, self.core === core, self.likeTaskTokens[track.id] == token else { return }
                self.recordObservedLikeState(isLiked, for: track)
                if announceResult {
                    self.presentLibraryFeedback(
                        LibraryFeedbackBanner(
                            kind: .confirmed,
                            message: isLiked
                                ? "\"\(track.title)\" is in Liked Songs."
                                : "\"\(track.title)\" is not in Liked Songs."
                        ),
                        autoDismiss: true
                    )
                }
            } catch {
                guard !Task.isCancelled, self.core === core, self.likeTaskTokens[track.id] == token else { return }
                self.trackLikeStates[track.id] = previousStatus
                guard let failure = CoreProviderFailure.from(error) else { return }
                if announceResult {
                    let bannerKind: LibraryFeedbackBanner.Kind
                    if case .unconfirmed = previousStatus {
                        bannerKind = .unconfirmed(track: track)
                    } else {
                        bannerKind = .error
                    }
                    self.presentLibraryFeedback(
                        LibraryFeedbackBanner(
                            kind: bannerKind,
                            message: failure.uiDisplayMessage,
                            requiresSignIn: failure.uiAction == .signIn
                        ),
                        autoDismiss: false
                    )
                }
            }
        }
        likeTasks[track.id] = task
    }

    func toggleLike(_ track: TrackItem) {
        guard let core else {
            #if DEBUG
            let nextLiked: Bool
            if likedTrackIDs.contains(track.id) {
                likedTrackIDs.remove(track.id)
                likedTrackCache[track.id] = nil
                nextLiked = false
            } else {
                likedTrackIDs.insert(track.id)
                likedTrackCache[track.id] = track
                nextLiked = true
            }
            presentLibraryFeedback(
                LibraryFeedbackBanner(
                    kind: .confirmed,
                    message: nextLiked
                        ? "Added \"\(track.title)\" to Liked Songs."
                        : "Removed \"\(track.title)\" from Liked Songs."
                ),
                autoDismiss: true
            )
            #endif
            return
        }

        if isAdPlaying, currentTrack?.id == track.id {
            presentLibraryFeedback(
                LibraryFeedbackBanner(
                    kind: .error,
                    message: "Liked Songs cannot be changed while an advertisement is playing."
                ),
                autoDismiss: true
            )
            return
        }
        guard core.libraryCapabilities.canWriteTrackLikes else {
            presentLibraryFeedback(
                LibraryFeedbackBanner(
                    kind: .error,
                    message: "Saving liked songs is not supported for this provider yet."
                ),
                autoDismiss: false
            )
            return
        }

        let currentStatus = likeStatus(for: track)
        switch currentStatus {
        case .checking, .updating:
            return
        case .unconfirmed:
            // Per Core API: after `.libraryChangeUnconfirmed`, read membership again before writing.
            refreshLikeStatus(for: track, announceResult: true)
            return
        case .unknown, .liked, .notLiked:
            break
        }

        likeTasks[track.id]?.cancel()
        likeTaskTokens[track.id, default: 0] &+= 1
        let token = likeTaskTokens[track.id, default: 0]
        let task = Task { @MainActor [weak self, weak core] in
            guard let self, let core else { return }
            defer {
                if self.core === core, self.likeTaskTokens[track.id] == token {
                    self.likeTasks[track.id] = nil
                }
            }

            var attemptedDesired: Bool = true
            do {
                let desiredLiked: Bool
                let currentlyLiked: Bool
                switch currentStatus {
                case .liked:
                    currentlyLiked = true
                    desiredLiked = false
                case .notLiked:
                    currentlyLiked = false
                    desiredLiked = true
                case .unknown, .checking, .updating, .unconfirmed:
                    // The UI displayed an empty heart ("Add to Liked Songs"). Never invert an Add
                    // intent into a removal if the track is already saved on the provider.
                    self.trackLikeStates[track.id] = .checking
                    currentlyLiked = try await core.isTrackLiked(track.id)
                    guard !Task.isCancelled, self.core === core, self.likeTaskTokens[track.id] == token else { return }
                    if currentlyLiked {
                        self.recordObservedLikeState(true, for: track)
                        self.presentLibraryFeedback(
                            LibraryFeedbackBanner(
                                kind: .confirmed,
                                message: "\"\(track.title)\" is already in Liked Songs."
                            ),
                            autoDismiss: true
                        )
                        return
                    }
                    desiredLiked = true
                }

                attemptedDesired = desiredLiked
                self.trackLikeStates[track.id] = .updating(
                    targetLiked: desiredLiked,
                    previousLiked: currentlyLiked
                )

                try await core.setTrackLiked(desiredLiked, trackURI: track.id)
                guard !Task.isCancelled, self.core === core, self.likeTaskTokens[track.id] == token else { return }

                self.commitConfirmedLikeState(desiredLiked, for: track)
                self.presentLibraryFeedback(
                    LibraryFeedbackBanner(
                        kind: .confirmed,
                        message: desiredLiked
                            ? "Added \"\(track.title)\" to Liked Songs."
                            : "Removed \"\(track.title)\" from Liked Songs."
                    ),
                    autoDismiss: true
                )
            } catch {
                guard !Task.isCancelled, self.core === core, self.likeTaskTokens[track.id] == token else { return }
                guard let failure = CoreProviderFailure.from(error) else {
                    self.trackLikeStates[track.id] = currentStatus
                    return
                }
                switch failure.uiAction {
                case .refreshMembership:
                    self.trackLikeStates[track.id] = .unconfirmed(attemptedLiked: attemptedDesired)
                    self.presentLibraryFeedback(
                        LibraryFeedbackBanner(
                            kind: .unconfirmed(track: track),
                            message: failure.uiDisplayMessage
                        ),
                        autoDismiss: false
                    )
                case .signIn:
                    self.trackLikeStates[track.id] = currentStatus
                    self.presentLibraryFeedback(
                        LibraryFeedbackBanner(
                            kind: .error,
                            message: failure.uiDisplayMessage,
                            requiresSignIn: true
                        ),
                        autoDismiss: false
                    )
                case .unsupported, .retry:
                    self.trackLikeStates[track.id] = currentStatus
                    self.presentLibraryFeedback(
                        LibraryFeedbackBanner(
                            kind: .error,
                            message: failure.uiDisplayMessage
                        ),
                        autoDismiss: false
                    )
                }
            }
        }
        likeTasks[track.id] = task
    }

    private func recordObservedLikeState(_ liked: Bool, for track: TrackItem) {
        trackLikeStates[track.id] = liked ? .liked : .notLiked
        if liked {
            likedTrackIDs.insert(track.id)
            likedTrackCache[track.id] = track
        } else {
            likedTrackIDs.remove(track.id)
            likedTrackCache[track.id] = nil
        }
    }

    private func commitConfirmedLikeState(_ liked: Bool, for track: TrackItem) {
        recordObservedLikeState(liked, for: track)
        onConfirmedTrackLikeChange?(track, liked)
    }

    private func presentLibraryFeedback(_ banner: LibraryFeedbackBanner, autoDismiss: Bool) {
        feedbackDismissTask?.cancel()
        feedbackDismissTask = nil
        libraryFeedback = banner
        guard autoDismiss else { return }
        let bannerID = banner.id
        feedbackDismissTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 3_500_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled, let self, self.libraryFeedback?.id == bannerID else { return }
            self.libraryFeedback = nil
            self.feedbackDismissTask = nil
        }
    }

    func toggleLikeCurrentTrack() {
        guard let currentTrack else { return }
        toggleLike(currentTrack)
    }

    var canSaveEpisodes: Bool {
        if let core {
            return core.libraryCapabilities.canWriteTrackLikes
        }
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    func isEpisodeSaved(_ track: TrackItem) -> Bool {
        savedEpisodeIDs.contains(track.id)
    }

    func isEpisodeSaveInProgress(_ trackID: String) -> Bool {
        updatingEpisodeSaveIDs.contains(trackID)
    }

    func toggleSaveEpisode(_ track: TrackItem) {
        let wasSaved = savedEpisodeIDs.contains(track.id)
        let desiredSaved = !wasSaved

        guard let core else {
            #if DEBUG
            if desiredSaved {
                savedEpisodeIDs.insert(track.id)
            } else {
                savedEpisodeIDs.remove(track.id)
            }
            #endif
            return
        }

        guard track.id.hasPrefix("spotify:episode:") else {
            return
        }

        episodeSaveTasks[track.id]?.cancel()
        updatingEpisodeSaveIDs.insert(track.id)
        episodeSaveTasks[track.id] = Task { @MainActor [weak self, weak core] in
            defer {
                self?.updatingEpisodeSaveIDs.remove(track.id)
                self?.episodeSaveTasks.removeValue(forKey: track.id)
            }
            guard let self, let core, self.core === core else { return }
            do {
                try await core.setLibraryItemSaved(desiredSaved, uri: track.id)
                guard !Task.isCancelled, self.core === core else { return }
                if desiredSaved {
                    self.savedEpisodeIDs.insert(track.id)
                } else {
                    self.savedEpisodeIDs.remove(track.id)
                }
                self.presentLibraryFeedback(
                    LibraryFeedbackBanner(
                        kind: .confirmed,
                        message: desiredSaved
                            ? "Saved \"\(track.title)\" to Your Episodes."
                            : "Removed \"\(track.title)\" from Your Episodes."
                    ),
                    autoDismiss: true
                )
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.core === core else { return }
                let failure = CoreProviderFailure.from(error)
                self.presentLibraryFeedback(
                    LibraryFeedbackBanner(
                        kind: .error,
                        message: failure?.uiDisplayMessage ?? "Could not update saved episodes.",
                        requiresSignIn: failure?.requiresSignIn ?? false
                    ),
                    autoDismiss: false
                )
            }
        }
    }

    func toggleSaveCurrentEpisode() {
        guard let currentTrack else { return }
        toggleSaveEpisode(currentTrack)
    }

    private func refreshCurrentEpisodeContext(for track: TrackItem, core: AstralCoreService) {
        episodeMetaTask?.cancel()
        let contextShow = core.queue.contextURI.flatMap { $0.hasPrefix("spotify:show:") ? $0 : nil }
        currentEpisodeShowURI = contextShow
        currentEpisodeShowName = track.albumTitle.isEmpty ? track.artistName : track.albumTitle
        currentEpisodeSummary = nil

        guard track.id.hasPrefix("spotify:episode:") else { return }
        let trackID = track.id
        episodeMetaTask = Task { @MainActor [weak self, weak core] in
            guard let self, let core, self.core === core else { return }
            if let saved = try? await core.isLibraryItemSaved(uri: trackID) {
                guard !Task.isCancelled, self.core === core else { return }
                if saved {
                    self.savedEpisodeIDs.insert(trackID)
                } else {
                    self.savedEpisodeIDs.remove(trackID)
                }
            }
            if let episode = try? await core.podcastEpisode(uri: trackID) {
                guard !Task.isCancelled, self.core === core, self.currentTrack?.id == trackID else { return }
                if let showURI = episode.showURI, !showURI.isEmpty {
                    self.currentEpisodeShowURI = showURI
                }
                if !episode.showName.isEmpty {
                    self.currentEpisodeShowName = episode.showName
                }
                if !episode.summary.isEmpty {
                    self.currentEpisodeSummary = episode.summary
                }
            }
        }
    }

    func setPlaybackSpeed(_ speed: PodcastPlaybackSpeed) {
        let previous = playbackSpeed
        playbackSpeed = speed
        guard let core else { return }
        isUpdatingEpisodeSpeed = true
        Task { @MainActor [weak self, weak core] in
            defer { self?.isUpdatingEpisodeSpeed = false }
            guard let self, let core, self.core === core else { return }
            do {
                try await core.setEpisodeSpeed(speed.rawValue)
                guard self.core === core else { return }
                self.syncFromCore()
            } catch is CancellationError {
                return
            } catch {
                guard self.core === core else { return }
                self.playbackSpeed = previous
                self.report(error)
            }
        }
    }

    func selectPlaybackSource(_ source: CorePlaybackSource) {
        guard let core else { return }
        isSelectingSource = true
        Task { @MainActor [weak self, weak core] in
            defer { self?.isSelectingSource = false }
            guard let self, let core, self.core === core else { return }
            do {
                try await core.selectPlaybackSource(source)
                guard self.core === core else { return }
                self.syncFromCore()
            } catch is CancellationError {
                return
            } catch {
                guard self.core === core else { return }
                self.report(error)
                self.syncFromCore()
            }
        }
    }

    func refreshStreamingQuality() {
        guard let core else { return }
        Task { @MainActor [weak self, weak core] in
            guard let self, let core, self.core === core else { return }
            await core.refreshStreamingQuality()
            guard self.core === core else { return }
            self.syncFromCore()
        }
    }

    func setSleepTimer(_ option: SleepTimerOption) {
        sleepTimer = option
    }

    // MARK: - Clock

    /// Smooths the scrubber between core updates (the core reports position about once a second).
    /// In local (preview) mode it is also the whole playback simulation.
    func advancePlaybackClock(by deltaSeconds: Double) {
        guard isPlaying,
              deltaSeconds > 0,
              deltaSeconds.isFinite,
              let currentTrack,
              durationSeconds > 0 else {
            return
        }

        if isLive {
            guard !isBuffering, !isAdPlaying else { return }
            currentTimeSeconds = min(currentTimeSeconds + deltaSeconds, durationSeconds)
            updateListenSession(
                track: currentTrack,
                isPlayingNow: true,
                isBufferingNow: false,
                isAdNow: false
            )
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

    // MARK: - Queue editing

    func moveQueueItems(from source: IndexSet, to destination: Int) {
        let validSource = IndexSet(source.filter { $0 >= 0 && $0 < queue.count })
        guard !validSource.isEmpty else { return }
        let clampedDestination = min(max(0, destination), queue.count)

        if isLive {
            // TODO: multi-row moves; the core moves one entry at a time and List.onMove sends one in practice.
            guard validSource.count == 1, let from = validSource.first else { return }
            let to = clampedDestination > from ? clampedDestination - 1 : clampedDestination
            liveMove(from: from, to: to)
            return
        }

        queue.move(fromOffsets: validSource, toOffset: clampedDestination)
        if let currentTrack {
            currentQueueIndex = queue.firstIndex(where: { $0.id == currentTrack.id })
        }
    }

    func removeQueueItems(at offsets: IndexSet) {
        let validOffsets = IndexSet(offsets.filter { $0 >= 0 && $0 < queue.count })
        guard !validOffsets.isEmpty else { return }

        if isLive {
            guard let core else { return }
            if let index = core.queue.index, validOffsets.contains(index) {
                errorMessage = "The track that is playing cannot be removed from the queue."
                return
            }
            do {
                for offset in validOffsets.sorted(by: >) { try core.remove(at: offset) }
            } catch {
                report(error)
            }
            syncFromCore()
            return
        }

        let removedCurrentIndex: Int? = currentQueueIndex.flatMap { validOffsets.contains($0) ? $0 : nil }
            ?? currentTrack.flatMap { current in
                validOffsets.first { queue[$0].id == current.id }
            }

        queue.remove(atOffsets: validOffsets)

        if let removedCurrentIndex {
            if queue.isEmpty {
                currentTrack = nil
                currentQueueIndex = nil
                isPlaying = false
                currentTimeSeconds = 0
            } else {
                let removedBeforeCurrent = validOffsets.filter { $0 < removedCurrentIndex }.count
                let nextIndex = min(max(0, removedCurrentIndex - removedBeforeCurrent), queue.count - 1)
                currentTrack = queue[nextIndex]
                currentQueueIndex = nextIndex
                currentTimeSeconds = 0
            }
        } else if let currentTrack {
            currentQueueIndex = queue.firstIndex(where: { $0.id == currentTrack.id })
        }
    }

    func removeQueueItem(at index: Int) {
        guard queue.indices.contains(index) else { return }
        removeQueueItems(at: IndexSet(integer: index))
    }

    func removeQueueItem(id: String) {
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        removeQueueItems(at: IndexSet(integer: index))
    }

    func moveQueueItemUp(at index: Int) {
        guard index > 0 && index < queue.count else { return }
        if isLive {
            liveMove(from: index, to: index - 1)
            return
        }
        queue.move(fromOffsets: IndexSet(integer: index), toOffset: index - 1)
        if let currentTrack {
            currentQueueIndex = queue.firstIndex(where: { $0.id == currentTrack.id })
        }
    }

    func moveQueueItemDown(at index: Int) {
        guard index >= 0 && index + 1 < queue.count else { return }
        if isLive {
            liveMove(from: index, to: index + 1)
            return
        }
        queue.move(fromOffsets: IndexSet(integer: index), toOffset: index + 2)
        if let currentTrack {
            currentQueueIndex = queue.firstIndex(where: { $0.id == currentTrack.id })
        }
    }

    /// Upcoming entries explicitly added via Play Next / Add to Queue / swipe-to-queue.
    var manualQueuedEntries: [QueueEntryItem] {
        let entries = queueEntries
        let split = QueueSectionsLogic.splitUpcoming(
            allOccurrenceIDs: entries.map(\.id),
            currentIndex: resolvedCurrentQueueIndex,
            manualQueuedIDs: manualQueuedOccurrenceIDs
        )
        return split.manualQueued.compactMap { descriptor in
            entries.indices.contains(descriptor.queueIndex) ? entries[descriptor.queueIndex] : nil
        }
    }

    /// Remaining upcoming entries from the active playback context (album, playlist, or search).
    var contextUpcomingEntries: [QueueEntryItem] {
        let entries = queueEntries
        let split = QueueSectionsLogic.splitUpcoming(
            allOccurrenceIDs: entries.map(\.id),
            currentIndex: resolvedCurrentQueueIndex,
            manualQueuedIDs: manualQueuedOccurrenceIDs
        )
        return split.contextUpcoming.compactMap { descriptor in
            entries.indices.contains(descriptor.queueIndex) ? entries[descriptor.queueIndex] : nil
        }
    }

    private var resolvedCurrentQueueIndex: Int? {
        if let currentQueueIndex, queue.indices.contains(currentQueueIndex) {
            return currentQueueIndex
        }
        if let currentTrack {
            return queue.firstIndex(where: { $0.id == currentTrack.id })
        }
        return nil
    }

    /// Removes all manually queued upcoming items while leaving the playing track and context queue intact.
    func clearManualQueue() {
        let indices = IndexSet(manualQueuedEntries.map(\.index))
        manualQueuedOccurrenceIDs = []
        guard !indices.isEmpty else { return }
        removeQueueItems(at: indices)
    }

    func playNext(_ track: TrackItem) {
        let previousIDs = Set(queueEntries.map(\.id))
        if isLive {
            liveEnqueue(track, playNext: true)
            recordAddedManualOccurrences(previousIDs: previousIDs, trackID: track.id)
            return
        }
        if currentTrack?.id == track.id {
            return
        }
        queue.removeAll { $0.id == track.id }
        if let currentTrack,
           let currentIndex = queue.firstIndex(where: { $0.id == currentTrack.id }) {
            queue.insert(track, at: currentIndex + 1)
            currentQueueIndex = currentIndex
        } else {
            queue.insert(track, at: 0)
        }
        recordAddedManualOccurrences(previousIDs: previousIDs, trackID: track.id)
    }

    func addToQueue(_ track: TrackItem) {
        let previousIDs = Set(queueEntries.map(\.id))
        if isLive {
            liveEnqueue(track, playNext: false)
            recordAddedManualOccurrences(previousIDs: previousIDs, trackID: track.id)
            return
        }
        if currentTrack?.id == track.id {
            return
        }
        queue.removeAll { $0.id == track.id }
        queue.append(track)
        if let currentTrack {
            currentQueueIndex = queue.firstIndex(where: { $0.id == currentTrack.id })
        }
        recordAddedManualOccurrences(previousIDs: previousIDs, trackID: track.id)
    }

    private func recordAddedManualOccurrences(previousIDs: Set<String>, trackID: String) {
        let entries = queueEntries
        let added = entries.filter { $0.track.id == trackID && !previousIDs.contains($0.id) }
        if let firstAdded = added.last {
            manualQueuedOccurrenceIDs.insert(firstAdded.id)
        } else if let matching = entries.last(where: { $0.track.id == trackID }) {
            manualQueuedOccurrenceIDs.insert(matching.id)
        }
        manualQueuedOccurrenceIDs = QueueSectionsLogic.prunedManualIDs(
            manualQueuedOccurrenceIDs,
            allOccurrenceIDs: entries.map(\.id),
            currentIndex: resolvedCurrentQueueIndex
        )
    }

    private func liveMove(from source: Int, to destination: Int) {
        guard let core, source != destination else { return }
        do {
            try core.move(from: source, to: destination)
        } catch {
            report(error)
        }
        syncFromCore()
    }

    private func liveEnqueue(_ track: TrackItem, playNext: Bool) {
        guard let core, let song = registry.song(for: track.id) else {
            errorMessage = "This item cannot be queued."
            return
        }
        do {
            try core.enqueue(song, playNext: playNext)
        } catch {
            report(error)
        }
        syncFromCore()
    }
}
