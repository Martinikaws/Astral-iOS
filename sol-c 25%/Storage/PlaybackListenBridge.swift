// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Round 3 playback-facing listen tracking API wrapping `ListenSessionTracker` and `ListenHistoryStore`.
// Designed so `PlaybackStore` (Agy1) or `AstralCoreService` (Codex) can push each playback state update
// with a single call and automatically feed `Recently Played` and `ListeningRecapView`.

import Combine
import Foundation

/// Immutable playback state snapshot pushed into `PlaybackListenBridge.observe(_:nowMs:)`.
public struct PlaybackListenEvent: Equatable, Sendable {
    public let trackKey: String
    /// Optional per-queue-entry identifier so repeated occurrences of the same song start distinct sessions.
    public let occurrenceId: String?
    public let title: String
    public let artist: String
    public let album: String
    public let cover: String
    public let source: ListenSource
    public let artists: [String]?
    public let isPlaying: Bool
    public let isAd: Bool
    public let isPodcastEpisode: Bool
    public let positionMs: Int64
    public let durationMs: Int64

    public init(
        trackKey: String,
        occurrenceId: String? = nil,
        title: String,
        artist: String,
        album: String = "",
        cover: String = "",
        source: ListenSource,
        artists: [String]? = nil,
        isPlaying: Bool,
        isAd: Bool = false,
        isPodcastEpisode: Bool = false,
        positionMs: Int64 = 0,
        durationMs: Int64 = 0
    ) {
        self.trackKey = trackKey
        self.occurrenceId = occurrenceId
        self.title = title
        self.artist = artist
        self.album = album
        self.cover = cover
        self.source = source
        self.artists = artists
        self.isPlaying = isPlaying
        self.isAd = isAd
        self.isPodcastEpisode = isPodcastEpisode
        self.positionMs = max(0, positionMs)
        self.durationMs = max(0, durationMs)
    }
}

/// High-level playback listen tracking bridge that handles track transitions, ads, podcast filtering,
/// repeat-one restarts, and 30-second threshold recording into `ListenHistoryStore`.
public final class PlaybackListenBridge: ObservableObject, @unchecked Sendable {
    public let objectWillChange = ObservableObjectPublisher()

    private static let repeatRestartLowPositionMs: Int64 = 5_000
    private static let repeatRestartPreviousHighMs: Int64 = 30_000

    public let historyStore: ListenHistoryStore
    public let tracker: ListenSessionTracker

    private let lock = NSLock()
    private var activeTrackKey: String?
    private var activeOccurrenceId: String?
    private var highestPositionMs: Int64 = 0
    private var recordedCurrentSession = false
    private var lastEmitted: ListenRecord?

    public init(
        historyStore: ListenHistoryStore,
        tracker: ListenSessionTracker? = nil
    ) {
        self.historyStore = historyStore
        self.tracker = tracker ?? ListenSessionTracker(historyStore: historyStore)
    }

    /// Most recently recorded `ListenRecord` during this app session, if any.
    public var lastRecordedListen: ListenRecord? {
        lock.withSync { lastEmitted }
    }

    /// Convenience passthrough for Recently Played surfaces.
    public func recentListens(limit: Int = 50, deduplicateByKey: Bool = true) -> [ListenRecord] {
        historyStore.recent(limit: limit, deduplicateByKey: deduplicateByKey)
    }

    /// Convenience passthrough for track play counts.
    public func playCount(forKey key: String) -> Int {
        historyStore.playCount(forKey: key)
    }

    /// Call whenever playback state updates (track change, play/pause, buffering, ad break, or progress tick).
    /// Returns any `ListenRecord` emitted on this update (already written to `historyStore`).
    @discardableResult
    public func observe(
        _ event: PlaybackListenEvent,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1_000)
    ) -> ListenRecord? {
        let trimmedKey = event.trackKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = event.title.trimmingCharacters(in: .whitespacesAndNewlines)

        // Podcast episodes are excluded from music listen history/recap; finalize any prior music track.
        if event.isPodcastEpisode || trimmedKey.isEmpty || trimmedTitle.isEmpty {
            return stop(nowMs: nowMs)
        }

        // During ads, pause accumulation without discarding the active song session.
        if event.isAd {
            let emitted = tracker.updatePlayback(isPlaying: false, nowMs: nowMs)
            return recordEmittedIfAny(emitted, markCurrentRecorded: true)
        }

        let isNewSession: Bool = lock.withSync {
            let trackChanged = activeTrackKey != trimmedKey || activeOccurrenceId != event.occurrenceId
            let repeatedSameTrack = !trackChanged
                && recordedCurrentSession
                && highestPositionMs >= Self.repeatRestartPreviousHighMs
                && event.positionMs < Self.repeatRestartLowPositionMs
                && event.isPlaying
            return trackChanged || repeatedSameTrack
        }

        if isNewSession {
            let meta = ListenSessionTracker.TrackMetadata(
                key: trimmedKey,
                title: trimmedTitle,
                artist: event.artist,
                album: event.album,
                cover: event.cover,
                source: event.source,
                artists: event.artists
            )
            let finalizedPrevious = tracker.beginTrack(meta, isPlaying: event.isPlaying, nowMs: nowMs)
            lock.withSync {
                activeTrackKey = trimmedKey
                activeOccurrenceId = event.occurrenceId
                highestPositionMs = event.positionMs
                recordedCurrentSession = false
            }
            return recordEmittedIfAny(finalizedPrevious, markCurrentRecorded: false)
        }

        lock.withSync {
            if event.positionMs > highestPositionMs {
                highestPositionMs = event.positionMs
            }
        }
        let emitted = tracker.updatePlayback(isPlaying: event.isPlaying, nowMs: nowMs)
        return recordEmittedIfAny(emitted, markCurrentRecorded: true)
    }

    /// Call when the active track finishes playback naturally.
    @discardableResult
    public func trackEnded(nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1_000)) -> ListenRecord? {
        stop(nowMs: nowMs)
    }

    /// Call when playback stops or clears its current track.
    @discardableResult
    public func stop(nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1_000)) -> ListenRecord? {
        let finalized = tracker.endTrack(nowMs: nowMs)
        lock.withSync {
            activeTrackKey = nil
            activeOccurrenceId = nil
            highestPositionMs = 0
            recordedCurrentSession = false
        }
        return recordEmittedIfAny(finalized, markCurrentRecorded: false)
    }

    /// Discards any in-progress session without writing to history (called on sign-out / account switch).
    public func reset() {
        tracker.reset()
        lock.withSync {
            activeTrackKey = nil
            activeOccurrenceId = nil
            highestPositionMs = 0
            recordedCurrentSession = false
            lastEmitted = nil
        }
        notifyChange()
    }

    // MARK: - Private helpers

    private func recordEmittedIfAny(_ record: ListenRecord?, markCurrentRecorded: Bool) -> ListenRecord? {
        guard let record else { return nil }
        lock.withSync {
            if markCurrentRecorded {
                recordedCurrentSession = true
            }
            lastEmitted = record
        }
        notifyChange()
        return record
    }

    private func notifyChange() {
        if Thread.isMainThread {
            objectWillChange.send()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.objectWillChange.send()
            }
        }
    }
}
