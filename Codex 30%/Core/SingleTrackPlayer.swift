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
    private let player = AVPlayer()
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
        let host: String?
        if #available(iOS 16.0, *) { host = url.host(percentEncoded: false) }
        else { host = url.host }
        guard song.playable, url.isFileURL || (url.scheme?.lowercased() == "https" && host != nil) else {
            throw URLError(.unsupportedURL)
        }
        try session.setCategory(.playback, mode: .default)
        try session.setActive(true)
        if self.song != nil { detachItem() }
        itemGeneration += 1
        let gen = itemGeneration
        self.song = song
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        controls?.bind(availability: .init(canGoNext: false, canGoBack: false, canSeek: true)) { [weak self] action in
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
                if item.status == .failed { self.finish(item, failed: true) }
                else { self.publish() }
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
        CoreEventLog.info("playback", "native play uri=\(song.uri) source=\(CoreEventLog.safeURL(url))")
        player.play()
        publish()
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

    @discardableResult
    func seek(to seconds: Double) -> Bool {
        guard seconds.isFinite, seconds >= 0, let item = player.currentItem else { return false }
        let duration = item.duration.seconds
        guard duration.isFinite, duration > 0 else { return false }
        let gen = itemGeneration
        let time = CMTime(seconds: min(seconds, duration), preferredTimescale: 1_000)
        player.seek(to: time) { [weak self] completed in
            guard completed else { return }
            Task { @MainActor in
                guard let self, self.itemGeneration == gen, self.player.currentItem != nil else { return }
                self.publish()
            }
        }
        return true
    }

    func resume() throws {
        guard let song else { return }
        guard !interrupted else {
            wantsPlayback = true
            return
        }
        try session.setActive(true)
        wantsPlayback = true
        CoreEventLog.info("playback", "native resume uri=\(song.uri)")
        player.play()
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
        let duration: TimeInterval? = seconds.isFinite && seconds > 0 ? seconds :
            (song.milliseconds > 0 ? Double(song.milliseconds) / 1000 : nil)
        let position = player.currentTime().seconds
        let elapsed = position.isFinite ? max(0, position) : 0
        let phase: State.Phase
        if interrupted { phase = .interrupted }
        else if !wantsPlayback { phase = .paused }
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
        player.replaceCurrentItem(with: nil)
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
