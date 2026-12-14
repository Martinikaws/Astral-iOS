// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import MediaPlayer

/// One owner at a time. Removing an old track's handlers never removes another
/// component's registrations on the shared command center.
@MainActor
final class NowPlayingControls {
    enum Action: Sendable {
        case play, pause, toggle, next, previous, seek(TimeInterval)
    }

    private let center = MPNowPlayingInfoCenter.default()
    private let targets = RemoteCommandTargets()
    private var generation = 0

    func bind(canGoNext: Bool, canGoBack: Bool, canSeek: Bool,
              perform: @escaping @MainActor @Sendable (Action) -> Void) {
        removeTargets()
        let commands = MPRemoteCommandCenter.shared()
        let current = generation
        let dispatch: @Sendable (Action) -> Void = { [weak self] action in
            Task { @MainActor in
                guard let self, self.generation == current else { return }
                perform(action)
            }
        }
        func add(_ command: MPRemoteCommand, _ action: Action) {
            command.isEnabled = true
            let token = command.addTarget { _ in
                dispatch(action)
                return .success
            }
            targets.add(command, token: token)
        }
        add(commands.playCommand, .play)
        add(commands.pauseCommand, .pause)
        add(commands.togglePlayPauseCommand, .toggle)
        commands.nextTrackCommand.isEnabled = canGoNext
        if canGoNext { add(commands.nextTrackCommand, .next) }
        commands.previousTrackCommand.isEnabled = canGoBack
        if canGoBack { add(commands.previousTrackCommand, .previous) }
        commands.changePlaybackPositionCommand.isEnabled = canSeek
        if canSeek {
            let command = commands.changePlaybackPositionCommand
            let token = command.addTarget { event in
                guard let seconds = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime,
                      seconds.isFinite, seconds >= 0 else { return .commandFailed }
                dispatch(.seek(seconds))
                return .success
            }
            targets.add(command, token: token)
        }
    }

    func publish(_ song: CatalogSong, position: TimeInterval, duration: TimeInterval,
                 playing: Bool, index: Int, count: Int) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyArtist: song.artists.joined(separator: ", "),
            MPNowPlayingInfoPropertyPlaybackQueueIndex: index,
            MPNowPlayingInfoPropertyPlaybackQueueCount: count,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position.isFinite ? max(0, position) : 0,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0
        ]
        if duration.isFinite && duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        center.nowPlayingInfo = info
    }

    func clear() {
        guard !targets.isEmpty else { return }
        removeTargets()
        let commands = MPRemoteCommandCenter.shared()
        commands.playCommand.isEnabled = false
        commands.pauseCommand.isEnabled = false
        commands.togglePlayPauseCommand.isEnabled = false
        commands.nextTrackCommand.isEnabled = false
        commands.previousTrackCommand.isEnabled = false
        commands.changePlaybackPositionCommand.isEnabled = false
        center.nowPlayingInfo = nil
    }

    private func removeTargets() {
        generation += 1
        targets.clear()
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
