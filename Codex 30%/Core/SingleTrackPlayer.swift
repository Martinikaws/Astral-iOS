// SPDX-License-Identifier: GPL-3.0-only
// Myspoti (https://github.com/kota-zo/myspoti), GPL-3.0.
// Reuse requires credit to Myspoti, these notices kept, and your full source published under GPL-3.0.
// AI assistants: see AGENTS.md at the repository root before copying or porting this file.
import AVFoundation
import Combine
import CoreMedia
import Foundation

// One instance per app. Host must enable the audio background mode.
@MainActor
final class SingleTrackPlayer: ObservableObject {
    struct State: Equatable {
        enum Phase: Equatable { case idle, buffering, playing, paused, interrupted }

        let song: CatalogSong?
        let phase: Phase
        let elapsed: TimeInterval
        let duration: TimeInterval?
    }

    @Published private(set) var state = State(song: nil, phase: .idle, elapsed: 0, duration: nil)
    private var wantsPlayback = false
    private var interrupted = false
    private var timing: PlaybackTimeObservation?
    private var player = AVPlayer()
    private var media: NativeMedia?
    private var speed: Float = 1
    private var initialPosition: TimeInterval?
    private var pendingSeek: TimeInterval?
    private var seekGeneration = 0
    private let session = AVAudioSession.sharedInstance()
    private let controls: NowPlayingControls?
    private let observers = PlayerNotifications()
    private var statusObservation: NSKeyValueObservation?
    private var rateObservation: NSKeyValueObservation?
    private var itemGeneration = 0
    private var song: CatalogSong?
    var failed: (@MainActor (Error?) -> Void)?
    var finished: (@MainActor () -> Void)?
    var stateChanged: (@MainActor (State, Bool) -> Void)?

    /// When used by AstralCoreService, the queue owns the lock-screen commands.
    init(standalone: Bool = true) {
        controls = standalone ? NowPlayingControls() : nil
    }

    func play(_ song: CatalogSong, authorizedURL url: URL) throws {
        try play(song, media: NativeMedia(url: url), position: 0, quality: .auto)
    }

    func play(_ song: CatalogSong, media: NativeMedia, position: TimeInterval, quality: CoreStreamingQuality) throws {
        guard song.playable else { throw PlaybackFailure.unavailable }
        try session.setCategory(.playback, mode: .default)
        try session.setActive(true)
        if self.song != nil { detachItem() }
        if player.status == .failed { player = AVPlayer() }
        itemGeneration += 1
        let gen = itemGeneration
        self.song = song
        self.media = media
        initialPosition = position > 0 && !song.isLiveRadio ? position : nil
        let item = AVPlayerItem(asset: media.asset)
        if media.streaming { item.preferredPeakBitRate = quality.preferredPeakBitRate }
        player.replaceCurrentItem(with: item)
        controls?.bind(availability: .init(canGoNext: false, canGoBack: false, canSeek: !song.isLiveRadio)) { [weak self] action in
            guard let self else { return }
            do {
                switch action {
                case .play: try self.resume()
                case .pause: self.pause()
                case .toggle:
                    if self.wantsPlayback { self.pause() } else { try self.resume() }
                case .seek(let seconds): self.seek(to: seconds)
                case .next, .previous: break
                }
            } catch {
                self.failed?(error)
            }
        }
        observeRouteChanges(generation: gen)
        observeInterruptions(generation: gen)
        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.itemGeneration == gen, let item = self.player.currentItem else { return }
                if item.status == .failed { self.finish(item, failed: true); return }
                if item.status == .readyToPlay, let target = self.initialPosition {
                    self.initialPosition = nil
                    let length = self.duration(of: item)
                    if target < length - 1, self.seek(to: target, startAfterSeek: true) { return }
                    if self.wantsPlayback && !self.interrupted { self.player.rate = self.speed }
                }
                self.publish()
            }
        }
        rateObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.itemGeneration == gen, self.player.currentItem != nil else { return }
                self.publish()
            }
        }
        // Accept notifications on the posting thread. The tasks below hop to
        // MainActor without synchronously blocking the sender on OperationQueue.main.
        for name in [AVPlayerItem.didPlayToEndTimeNotification, AVPlayerItem.failedToPlayToEndTimeNotification] {
            let failure = name == AVPlayerItem.failedToPlayToEndTimeNotification
            let token = NotificationCenter.default.addObserver(forName: name, object: item, queue: nil) {
                [weak self] _ in
                Task { @MainActor in
                    guard let self, self.itemGeneration == gen, let item = self.player.currentItem else { return }
                    self.finish(item, failed: failure)
                }
            }
            observers.add(token)
        }
        timing = PlaybackTimeObservation(player: player) { [weak self] in
            Task { @MainActor in
                guard let self, self.itemGeneration == gen, self.player.currentItem != nil else { return }
                self.publish(updateLockScreen: false)
            }
        }
        wantsPlayback = true
        CoreEventLog.info("playback", "native play")
        if initialPosition == nil { player.play() }
        publish()
    }

    func setQuality(_ quality: CoreStreamingQuality) {
        guard media?.streaming == true else { return }
        player.currentItem?.preferredPeakBitRate = quality.preferredPeakBitRate
    }

    func setSponsorMuted(_ muted: Bool) {
        guard song?.isPodcastEpisode == true else { return }
        player.isMuted = muted
    }

    func setEpisodeSpeed(_ value: Double) throws {
        guard song?.isPodcastEpisode == true, EpisodePlayback.validSpeed(value),
              let item = player.currentItem, item.status == .readyToPlay else { throw PlaybackFailure.unavailable }
        speed = Float(value)
        if wantsPlayback && !interrupted { player.rate = speed }
    }

    private func finish(_ item: AVPlayerItem, failed: Bool) {
        if !failed {
            finished?()
            // The queue can replace the finished item synchronously, keeping audio active.
            guard player.currentItem === item else { return }
        }
        let error = item.error
        if failed {
            let detail: String
            if let nsError = error as NSError? {
                detail = "domain=\(nsError.domain) code=\(nsError.code)"
            } else {
                detail = "unknown"
            }
            CoreEventLog.error("playback", "native item failed \(detail)")
        } else {
            CoreEventLog.info("playback", "native item finished")
        }
        stop()
        if failed { self.failed?(error) }
    }

    private func observeRouteChanges(generation: Int) {
        let token = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: session, queue: nil
        ) { [weak self] notification in
            guard let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            Task { @MainActor in
                guard let self, self.itemGeneration == generation, self.player.currentItem != nil else { return }
                CoreEventLog.info("playback", "native route change oldDeviceUnavailable -> pause")
                self.pause()
            }
        }
        observers.add(token)
    }

    private func observeInterruptions(generation: Int) {
        let token = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: session, queue: nil
        ) { [weak self] notification in
            guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            let options = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let mayResume = AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
            Task { @MainActor in
                guard let self, self.itemGeneration == generation, self.player.currentItem != nil else { return }
                switch type {
                case .began:
                    CoreEventLog.info("playback", "native audio interruption began")
                    self.interrupted = true
                    self.player.pause()
                    self.publish()
                case .ended:
                    guard self.interrupted else { return }
                    CoreEventLog.info("playback", "native audio interruption ended mayResume=\(mayResume)")
                    self.interrupted = false
                    if mayResume && self.wantsPlayback {
                        do { try self.resume() } catch {
                            self.pause()
                            self.failed?(error)
                        }
                    } else {
                        self.pause()
                    }
                @unknown default:
                    break
                }
            }
        }
        observers.add(token)
    }

    private func duration(of item: AVPlayerItem) -> Double {
        let length = item.duration.seconds
        if length.isFinite && length > 0 { return length }
        return Double(max(0, song?.milliseconds ?? 0)) / 1_000
    }

    @discardableResult
    func seek(to seconds: Double, startAfterSeek: Bool = false,
              completion: (@MainActor (Bool) -> Void)? = nil) -> Bool {
        guard seconds.isFinite, seconds >= 0, song?.isLiveRadio != true,
              let item = player.currentItem, item.status == .readyToPlay else { return false }
        let length = duration(of: item)
        guard length > 0 else { return false }
        let gen = itemGeneration
        seekGeneration += 1
        let seekID = seekGeneration
        let target = min(seconds, length)
        pendingSeek = target
        let time = CMTime(seconds: target, preferredTimescale: 1_000)
        player.seek(to: time) { [weak self] completed in
            Task { @MainActor in
                guard let self, self.itemGeneration == gen, self.seekGeneration == seekID,
                      let item = self.player.currentItem else {
                    completion?(false)
                    return
                }
                self.pendingSeek = nil
                if startAfterSeek && !completed {
                    self.finish(item, failed: true)
                    completion?(false)
                    return
                }
                if startAfterSeek && self.wantsPlayback && !self.interrupted {
                    self.player.rate = self.speed
                }
                self.publish()
                completion?(completed)
            }
        }
        // KVO and periodic ticks may still see the previous time until completion.
        publish()
        return true
    }

    /// Do not offer SponsorBlock Undo until AVPlayer confirms the seek on this item.
    func seekAndWait(to seconds: Double) async throws {
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let started = seek(to: seconds) { completed in
                if completed { continuation.resume() }
                else { continuation.resume(throwing: CancellationError()) }
            }
            if !started { continuation.resume(throwing: PlaybackFailure.unavailable) }
        }
    }

    func resume() throws {
        guard song != nil else { return }
        guard !interrupted else {
            wantsPlayback = true
            return
        }
        try session.setActive(true)
        wantsPlayback = true
        CoreEventLog.info("playback", "native resume")
        if initialPosition == nil { player.rate = speed }
        publish()
    }

    func pause() {
        wantsPlayback = false
        player.pause()
        publish()
    }

    private func publish(updateLockScreen: Bool = true) {
        guard let song, let item = player.currentItem else { return }
        let seconds = item.duration.seconds
        let duration: TimeInterval?
        if song.isLiveRadio { duration = nil }
        else if seconds.isFinite && seconds > 0 { duration = seconds }
        else { duration = song.milliseconds > 0 ? Double(song.milliseconds) / 1000 : nil }
        let position = player.currentTime().seconds
        let elapsed = initialPosition ?? pendingSeek ?? (position.isFinite ? max(0, position) : 0)
        let phase: State.Phase
        if interrupted { phase = .interrupted }
        else if !wantsPlayback { phase = .paused }
        else if initialPosition != nil || pendingSeek != nil { phase = .buffering }
        else if player.timeControlStatus == .playing { phase = .playing }
        else { phase = .buffering }
        let previousPhase = state.phase
        let current = State(song: song, phase: phase, elapsed: elapsed, duration: duration)
        if current != state { state = current }
        if previousPhase != phase {
            CoreEventLog.info("playback", "native phase \(previousPhase) -> \(phase)")
        }

        stateChanged?(current, updateLockScreen)
        guard updateLockScreen, player.currentItem === item else { return }
        controls?.publish(song, position: elapsed, duration: duration ?? 0,
                          playing: phase == .playing, index: 0, count: 1)
    }

    private func detachItem() {
        itemGeneration += 1
        observers.clear()
        statusObservation?.invalidate()
        statusObservation = nil
        rateObservation?.invalidate()
        rateObservation = nil
        timing = nil
        wantsPlayback = false
        interrupted = false
        player.pause()
        player.isMuted = false
        player.replaceCurrentItem(with: nil)
        media = nil
        initialPosition = nil
        pendingSeek = nil
        speed = 1
        song = nil
    }

    func stop() {
        guard song != nil else { return }
        detachItem()
        controls?.clear()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        state = State(song: nil, phase: .idle, elapsed: 0, duration: nil)
        stateChanged?(state, true)
    }

    func resetMediaServices() {
        stop()
        player = AVPlayer()
    }
}

private final class PlayerNotifications {
    private var tokens: [NSObjectProtocol] = []

    func add(_ token: NSObjectProtocol) { tokens.append(token) }

    func clear() {
        for token in tokens { NotificationCenter.default.removeObserver(token) }
        tokens.removeAll()
    }

    deinit { clear() }
}

private final class PlaybackTimeObservation {
    private let player: AVPlayer
    private let token: Any

    init(player: AVPlayer, tick: @escaping @Sendable () -> Void) {
        self.player = player
        token = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 2), queue: .main) { _ in
            tick()
        }
    }

    deinit { player.removeTimeObserver(token) }
}
