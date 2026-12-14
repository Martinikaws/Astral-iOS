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
}

@MainActor
final class PlaybackStore: ObservableObject {
    @Published var currentTrack: TrackItem?
    @Published var isPlaying: Bool = false
    @Published var isShuffled: Bool = false
    @Published var repeatMode: RepeatMode = .off
    @Published var likedTrackIDs: Set<String>
    @Published var currentTimeSeconds: Double = 0
    @Published var queue: [TrackItem]
    @Published var playbackSpeed: PodcastPlaybackSpeed = .x1_0
    @Published var sleepTimer: SleepTimerOption = .off
    @Published var savedEpisodeIDs: Set<String>
    @Published private(set) var isBuffering: Bool = false
    @Published private(set) var isAdPlaying: Bool = false
    @Published private(set) var recentlyPlayed: [TrackItem] = []
    @Published private(set) var liveDurationSeconds: Double = 0
    @Published var errorMessage: String?

    let registry: CatalogRegistry

    private var core: AstralCoreService?
    private var coreObservation: AnyCancellable?
    private var seekTask: Task<Void, Never>?
    private var seekHoldUntil: Date = .distantPast
    private var likedTrackCache: [String: TrackItem] = [:]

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
    var supportsShuffleRepeat: Bool { !isLive }

    func attach(core newCore: AstralCoreService?) {
        if core === newCore { return }
        coreObservation = nil
        seekTask?.cancel()
        seekTask = nil
        core = newCore
        resetPlaybackState()
        guard let newCore else { return }
        coreObservation = newCore.objectWillChange.sink { [weak self] _ in
            // objectWillChange fires before the change lands, so read the core on the next main-actor turn.
            Task { @MainActor [weak self] in
                self?.syncFromCore()
            }
        }
        syncFromCore()
    }

    private func resetPlaybackState() {
        currentTrack = nil
        queue = []
        isPlaying = false
        isBuffering = false
        isAdPlaying = false
        currentTimeSeconds = 0
        liveDurationSeconds = 0
        seekHoldUntil = .distantPast
    }

    /// Stops playback and empties the queue (used on sign-out).
    func stopAndClear() {
        seekTask?.cancel()
        seekTask = nil
        core?.stop()
        resetPlaybackState()
    }

    func dismissError() {
        errorMessage = nil
    }

    private func syncFromCore() {
        guard let core else { return }

        let newQueue = core.queue.entries.map { TrackItem($0.song) }
        if newQueue != queue {
            queue = newQueue
        }

        let newCurrent = core.queue.current.map { TrackItem($0.song) }
        if newCurrent != currentTrack {
            currentTrack = newCurrent
            if let newCurrent {
                noteRecentlyPlayed(newCurrent)
            }
        }

        if let snapshot = core.playback {
            let playingNow = !snapshot.isPaused
            if isPlaying != playingNow { isPlaying = playingNow }
            if isBuffering != snapshot.isBuffering { isBuffering = snapshot.isBuffering }
            if isAdPlaying != snapshot.isAd { isAdPlaying = snapshot.isAd }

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

        if let message = core.lastError, message != errorMessage {
            errorMessage = message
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
        if error is CancellationError { return }
        errorMessage = core?.lastError
            ?? (error as? PlaybackFailure)?.errorDescription
            ?? "Playback failed. Try again."
    }

    /// Runs one async core command, then re-reads the core so optimistic UI state is corrected.
    private func runCore(_ operation: @escaping @MainActor (AstralCoreService) async throws -> Void) {
        guard let core else { return }
        Task { @MainActor [weak self] in
            do {
                try await operation(core)
            } catch {
                self?.report(error)
            }
            self?.syncFromCore()
        }
    }

    // MARK: - State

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

    // MARK: - Transport

    func play(_ track: TrackItem, queue: [TrackItem]? = nil) {
        var seenIDs = Set<String>()
        let requested = (queue ?? []).filter { seenIDs.insert($0.id).inserted }

        if isLive {
            var list = requested
            if !list.contains(where: { $0.id == track.id }) {
                list = [track]
            }
            let songs = list.compactMap { registry.song(for: $0.id) }
            guard let startIndex = songs.firstIndex(where: { $0.uri == track.id }) else {
                errorMessage = "This item cannot be played."
                return
            }
            errorMessage = nil
            currentTrack = track
            currentTimeSeconds = 0
            isPlaying = true
            isBuffering = true
            runCore { core in
                try await core.play(songs, startingAt: startIndex)
            }
            return
        }

        if !requested.isEmpty {
            self.queue = requested
        } else if self.queue.isEmpty {
            self.queue = [track]
        }
        currentTrack = track
        currentTimeSeconds = 0
        isPlaying = true
    }

    func togglePlayPause() {
        if isLive {
            guard currentTrack != nil else { return }
            let wasPlaying = isPlaying
            isPlaying.toggle()
            runCore { core in
                if wasPlaying {
                    try await core.pause()
                } else {
                    try await core.resume()
                }
            }
            return
        }

        if currentTrack == nil {
            guard let fallback = queue.first else { return }
            currentTrack = fallback
            currentTimeSeconds = 0
        } else if !isPlaying && durationSeconds > 0 && currentTimeSeconds >= durationSeconds {
            currentTimeSeconds = 0
        }
        isPlaying.toggle()
    }

    func nextTrack() {
        if isLive {
            runCore { core in try await core.next() }
            return
        }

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
        if isLive {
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

        if let currentTrack,
           let currentIndex = queue.firstIndex(where: { $0.id == currentTrack.id }) {
            let previousIndex = (currentIndex - 1 + queue.count) % queue.count
            self.currentTrack = queue[previousIndex]
        } else {
            self.currentTrack = queue[0]
        }
        currentTimeSeconds = 0
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        let upperBound = max(0, durationSeconds)
        let target = min(max(0, seconds), upperBound)
        currentTimeSeconds = target

        guard isLive, currentTrack != nil else { return }

        // The scrubber calls this on every drag change; only the last position reaches the core.
        seekHoldUntil = Date().addingTimeInterval(1.5)
        seekTask?.cancel()
        seekTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 300_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled, let self, let core = self.core else { return }
            do {
                try await core.seek(to: target)
            } catch {
                self.report(error)
            }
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

    // MARK: - Likes and podcast extras (local only)

    func isLiked(_ track: TrackItem) -> Bool {
        likedTrackIDs.contains(track.id)
    }

    func toggleLike(_ track: TrackItem) {
        if likedTrackIDs.contains(track.id) {
            likedTrackIDs.remove(track.id)
            likedTrackCache[track.id] = nil
        } else {
            likedTrackIDs.insert(track.id)
            likedTrackCache[track.id] = track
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

    func setPlaybackSpeed(_ speed: PodcastPlaybackSpeed) {
        playbackSpeed = speed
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
    }

    func removeQueueItems(at offsets: IndexSet) {
        let validOffsets = IndexSet(offsets.filter { $0 >= 0 && $0 < queue.count })
        guard !validOffsets.isEmpty else { return }

        if isLive {
            guard let core else { return }
            do {
                for offset in validOffsets.sorted(by: >) {
                    try core.remove(at: offset)
                }
            } catch {
                errorMessage = "The track that is playing cannot be removed from the queue."
            }
            syncFromCore()
            return
        }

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
        if isLive {
            liveMove(from: index, to: index - 1)
            return
        }
        queue.move(fromOffsets: IndexSet(integer: index), toOffset: index - 1)
    }

    func moveQueueItemDown(at index: Int) {
        guard index >= 0 && index + 1 < queue.count else { return }
        if isLive {
            liveMove(from: index, to: index + 1)
            return
        }
        queue.move(fromOffsets: IndexSet(integer: index), toOffset: index + 2)
    }

    func playNext(_ track: TrackItem) {
        if currentTrack?.id == track.id {
            return
        }
        if isLive {
            liveEnqueue(track, playNext: true)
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
        if isLive {
            liveEnqueue(track, playNext: false)
            return
        }
        queue.removeAll { $0.id == track.id }
        queue.append(track)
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
        // The UI keys rows by track id, so keep one queue row per track.
        let entries = core.queue.entries
        if let existing = entries.indices.first(where: {
            entries[$0].song.uri == track.id && $0 != core.queue.index
        }) {
            do {
                try core.remove(at: existing)
            } catch {
                report(error)
            }
        }
        do {
            try core.enqueue(song, playNext: playNext)
        } catch {
            report(error)
        }
        syncFromCore()
    }
}
