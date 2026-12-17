// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import MediaPlayer

/// One owner at a time. Removing an old track's handlers never removes another
/// component's registrations on the shared command center.
///
/// TODO (device verify): On a real iPhone running iOS 16+, confirm whether WKWebView's
/// internal HTMLMediaElement / navigator.mediaSession competes with MPNowPlayingInfoCenter
/// or MPRemoteCommandCenter when playing Spotify Web Player or YouTube Music while locked.
@MainActor
final class NowPlayingControls {
    enum Action: Sendable {
        case play, pause, toggle, next, previous, seek(TimeInterval)
    }

    struct CommandAvailability: Equatable, Sendable {
        var canPlay: Bool = true
        var canPause: Bool = true
        var canGoNext: Bool
        var canGoBack: Bool
        var canSeek: Bool
    }

    private struct PublishedMetadata: Equatable {
        let title: String
        let artist: String
        let position: TimeInterval
        let duration: TimeInterval
        let playing: Bool
        let rate: Double
        let interrupted: Bool
        let index: Int
        let count: Int
    }

    private let center = MPNowPlayingInfoCenter.default()
    private let targets = RemoteCommandTargets()
    private let stateSnapshot = NowPlayingCommandSnapshot()
    private var generation = 0
    private var isOwningNowPlaying = false
    private var availability: CommandAvailability?
    private var lastPublished: (metadata: PublishedMetadata, at: Date)?

    func bind(availability: CommandAvailability,
              perform: @escaping @MainActor @Sendable (Action) -> Void) {
        removeTargets()
        isOwningNowPlaying = true
        let commands = MPRemoteCommandCenter.shared()
        let current = generation
        let snapshot = stateSnapshot
        let dispatch: @Sendable (Action) -> Void = { [weak self] action in
            Task { @MainActor in
                guard let self, self.generation == current else { return }
                guard self.isActionEnabled(action) else { return }
                perform(action)
            }
        }
        func add(_ command: MPRemoteCommand, _ action: Action) {
            let token = command.addTarget { _ in
                guard snapshot.accepts(action, generation: current) else { return .commandFailed }
                dispatch(action)
                return .success
            }
            targets.add(command, token: token)
        }
        add(commands.playCommand, .play)
        add(commands.pauseCommand, .pause)
        add(commands.togglePlayPauseCommand, .toggle)
        add(commands.nextTrackCommand, .next)
        add(commands.previousTrackCommand, .previous)
        let seekCommand = commands.changePlaybackPositionCommand
        let seekToken = seekCommand.addTarget { event in
            guard let seconds = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime,
                  seconds.isFinite, seconds >= 0,
                  snapshot.accepts(.seek(seconds), generation: current) else { return .commandFailed }
            dispatch(.seek(seconds))
            return .success
        }
        targets.add(seekCommand, token: seekToken)

        applyAvailability(availability, to: commands)
    }

    /// Updates `MPRemoteCommand.isEnabled` without tearing down and re-registering targets.
    func updateAvailability(_ next: CommandAvailability) {
        guard isOwningNowPlaying, next != availability else { return }
        applyAvailability(next, to: MPRemoteCommandCenter.shared())
    }

    func publish(_ song: CatalogSong, position: TimeInterval, duration: TimeInterval,
                 playing: Bool, index: Int, count: Int,
                 interrupted: Bool = false, force: Bool = false, rate: Double = 1) {
        let safePosition = position.isFinite ? max(0, position) : 0
        let fallbackDuration = song.milliseconds > 0 ? Double(song.milliseconds) / 1000 : 0
        let safeDuration = (duration.isFinite && duration > 0) ? duration : fallbackDuration
        let metadata = PublishedMetadata(
            title: song.title,
            artist: song.artists.joined(separator: ", "),
            position: safePosition,
            duration: safeDuration,
            playing: playing && !interrupted,
            rate: rate,
            interrupted: interrupted,
            index: index,
            count: count
        )
        let now = Date()
        let externalOverwrite = (center.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String) != metadata.title
        if !force, !externalOverwrite, let previous = lastPublished,
           previous.metadata.title == metadata.title,
           previous.metadata.artist == metadata.artist,
           previous.metadata.duration == metadata.duration,
           previous.metadata.playing == metadata.playing,
           previous.metadata.rate == metadata.rate,
           previous.metadata.interrupted == metadata.interrupted,
           previous.metadata.index == metadata.index,
           previous.metadata.count == metadata.count {
            let expected = previous.metadata.position + (metadata.playing ? rate * max(0, now.timeIntervalSince(previous.at)) : 0)
            if abs(expected - metadata.position) < 2.0 {
                return
            }
        }

        isOwningNowPlaying = true
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: metadata.title,
            MPMediaItemPropertyArtist: metadata.artist,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyPlaybackRate: metadata.playing ? rate : 0.0,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: metadata.position,
            MPNowPlayingInfoPropertyPlaybackQueueIndex: metadata.index,
            MPNowPlayingInfoPropertyPlaybackQueueCount: metadata.count
        ]
        if song.isLiveRadio {
            info[MPNowPlayingInfoPropertyIsLiveStream] = true
            info.removeValue(forKey: MPNowPlayingInfoPropertyElapsedPlaybackTime)
        } else if metadata.duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = metadata.duration
        }
        center.nowPlayingInfo = info
        if metadata.interrupted {
            center.playbackState = .interrupted
        } else {
            center.playbackState = metadata.playing ? .playing : .paused
        }
        lastPublished = (metadata, now)
    }

    func clear() {
        guard isOwningNowPlaying || !targets.isEmpty else { return }
        removeTargets()
        let commands = MPRemoteCommandCenter.shared()
        commands.playCommand.isEnabled = false
        commands.pauseCommand.isEnabled = false
        commands.togglePlayPauseCommand.isEnabled = false
        commands.nextTrackCommand.isEnabled = false
        commands.previousTrackCommand.isEnabled = false
        commands.changePlaybackPositionCommand.isEnabled = false
        center.nowPlayingInfo = nil
        center.playbackState = .stopped
        availability = nil
        lastPublished = nil
        isOwningNowPlaying = false
    }

    private func applyAvailability(_ next: CommandAvailability, to commands: MPRemoteCommandCenter) {
        commands.playCommand.isEnabled = next.canPlay
        commands.pauseCommand.isEnabled = next.canPause
        commands.togglePlayPauseCommand.isEnabled = next.canPlay || next.canPause
        commands.nextTrackCommand.isEnabled = next.canGoNext
        commands.previousTrackCommand.isEnabled = next.canGoBack
        commands.changePlaybackPositionCommand.isEnabled = next.canSeek
        availability = next
        stateSnapshot.update(generation: generation, availability: next)
    }

    private func isActionEnabled(_ action: Action) -> Bool {
        NowPlayingCommandSnapshot.isActionEnabled(action, in: availability)
    }

    private func removeTargets() {
        generation += 1
        targets.clear()
        availability = nil
        stateSnapshot.update(generation: generation, availability: nil)
    }
}

/// Thread-safe snapshot checked synchronously inside `MPRemoteCommand.addTarget` callbacks
/// so stale or disabled remote commands return `.commandFailed` immediately.
final class NowPlayingCommandSnapshot: @unchecked Sendable {
    private let lock = NSLock()
    private var generation = 0
    private var availability: NowPlayingControls.CommandAvailability?

    func update(generation: Int, availability: NowPlayingControls.CommandAvailability?) {
        lock.lock()
        self.generation = generation
        self.availability = availability
        lock.unlock()
    }

    func accepts(_ action: NowPlayingControls.Action, generation expectedGeneration: Int) -> Bool {
        lock.lock()
        let matches = self.generation == expectedGeneration
        let current = self.availability
        lock.unlock()
        guard matches else { return false }
        return Self.isActionEnabled(action, in: current)
    }

    static func isActionEnabled(
        _ action: NowPlayingControls.Action,
        in availability: NowPlayingControls.CommandAvailability?
    ) -> Bool {
        guard let availability else { return false }
        switch action {
        case .play: return availability.canPlay
        case .pause: return availability.canPause
        case .toggle: return availability.canPlay || availability.canPause
        case .next: return availability.canGoNext
        case .previous: return availability.canGoBack
        case .seek: return availability.canSeek
        }
    }
}

// Keep non-Sendable MediaPlayer tokens and their cleanup in the same owner.
// A service can go away without an explicit Stop (for example on sign-out).
private final class RemoteCommandTargets {
    private var registrations: [(MPRemoteCommand, Any)] = []

    var isEmpty: Bool { registrations.isEmpty }

    func add(_ command: MPRemoteCommand, token: Any) {
        registrations.append((command, token))
    }

    func clear() {
        for (command, token) in registrations {
            command.removeTarget(token)
            command.isEnabled = false
        }
        registrations.removeAll()
    }

    deinit { clear() }
}
