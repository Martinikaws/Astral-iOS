// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import Combine
import Foundation
import WebKit

/// Retain one service for the selected provider. Present signInView while sign-in
/// is required, then observe signInState, queue and playback on this same object.
@MainActor
final class AstralCoreService: ObservableObject {
    enum SignInState: Equatable { case idle, connecting, needsSignIn, signedIn, failed }

    @Published private(set) var signInState: SignInState = .idle
    @Published private(set) var queue = AstralPlaybackQueue()
    @Published private(set) var lastError: String?
    @Published private(set) var lastPlaybackError: String?
    @Published private(set) var isChangingTrack = false

    private enum Reading {
        case opening(CatalogSong)
        case native(SingleTrackPlayer.State)
        case spotify(SpotifyWebSession.PlaybackState)
        case youtube(YouTubeMusicSession.PlaybackState)
    }

    @Published private var reading: Reading?
    private let session: ProviderSession
    private let player = SingleTrackPlayer(standalone: false)
    private let controls = NowPlayingControls()
    private let audio = AVAudioSession.sharedInstance()
    private let tasks = ServiceTasks()
    private var revision = 0
    private var stateRequest = 0
    private var webActive = false
    private var elapsed: TimeInterval = 0
    private var paused = true
    private var showingAd = false

    init(provider: ProviderPage.Site, dataStore: WKWebsiteDataStore? = nil) {
        session = ProviderSession(site: provider, store: dataStore ?? .default())
        session.page.phaseChanged = { [weak self] phase in self?.pageChanged(phase) }
        session.page.channel.mediaEnded = { [weak self] uri in
            guard let self, self.webActive, self.queue.current?.song.uri == uri,
                  !self.showingAd else { return }
            self.trackEnded()
        }
        player.stateChanged = { [weak self] state, updateLockScreen in
            guard let self, !self.webActive, let song = state.song,
                  self.queue.current?.song == song else { return }
            self.reading = .native(state)
            self.elapsed = state.elapsed
            self.paused = state.phase == .paused || state.phase == .interrupted
            if updateLockScreen {
                self.publishMetadata(duration: state.duration ?? 0, playing: state.phase == .playing)
            }
        }
        player.finished = { [weak self] in self?.trackEnded() }
        player.failed = { [weak self] error in
            guard let self, !self.webActive else { return }
            self.record(error ?? PlaybackFailure.loadingFailed, isPlayback: true)
            if self.player.state.phase == .idle { self.endPlayback() }
        }
    }

    var signInView: WKWebView { session.page.view }
    var provider: ProviderPage.Site { session.page.site }

    func restoreSession() {
        guard !webActive, !isChangingTrack else { return }
        lastError = nil
        session.page.open()
    }

    func beginSignIn() {
        guard !isChangingTrack else { return }
        if webActive { stop() }
        lastError = nil
        session.page.beginSignIn()
    }

    private func pageChanged(_ phase: ProviderPage.Phase) {
        tasks.signInCheck?.cancel()
        switch phase {
        case .idle: signInState = .idle
        case .loading:
            if !webActive || signInState != .signedIn { signInState = .connecting }
        case .interactive: signInState = .needsSignIn
        case .failed(let reason):
            signInState = .failed
            record(reason)
        case .ready:
            tasks.signInCheck = Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let signedIn = try await self.session.signedIn()
                    guard !Task.isCancelled else { return }
                    self.signInState = signedIn ? .signedIn : .needsSignIn
                } catch {
                    guard !Task.isCancelled else { return }
                    self.signInState = .failed
                    self.record(error)
                }
            }
        }
    }

    func search(_ term: String) async throws -> [CatalogSong] {
        try await catalog {
            switch session {
            case .spotify(let account): return try await account.search(term)
            case .youtubeMusic(let account): return try await account.search(term)
            }
        }
    }

    func searchCollections(_ term: String, kind: CatalogCollection.Kind) async throws -> [CatalogCollection] {
        try await catalog {
            switch session {
            case .spotify(let account): return try await account.searchCollections(term, kind: kind)
            case .youtubeMusic(let account):
                let results = try await account.searchCollections(term)
                return results.filter { $0.kind == kind }
            }
        }
    }

    /// Searches playlists and albums together (one request on YouTube Music, two on Spotify with partial fallback).
    func searchCollections(_ term: String) async throws -> [CatalogCollection] {
        try await catalog {
            switch session {
            case .spotify(let account):
                var combined: [CatalogCollection] = []
                var firstError: Error?
                for kind in [CatalogCollection.Kind.playlist, CatalogCollection.Kind.album] {
                    do {
                        combined.append(contentsOf: try await account.searchCollections(term, kind: kind))
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        if firstError == nil { firstError = error }
                    }
                }
                if combined.isEmpty, let firstError { throw firstError }
                return combined
            case .youtubeMusic(let account):
                return try await account.searchCollections(term)
            }
        }
    }

    func browse(_ collection: CatalogCollection) async throws -> [CatalogSong] {
        try await catalog {
            switch session {
            case .spotify(let account): return try await account.browse(uri: collection.uri)
            case .youtubeMusic(let account): return try await account.browse(collection)
            }
        }
    }

    private func catalog<Value>(_ operation: @MainActor () async throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        lastError = nil
        do {
            if session.page.phase == .idle { session.page.open() }
            try await session.page.waitUntilReady()
            let value = try await operation()
            try Task.checkCancellation()
            return value
        } catch {
            record(error)
            throw error
        }
    }

    func play(_ song: CatalogSong, authorizedURL: URL? = nil) async throws {
        try await playQueue([.init(song, authorizedURL: authorizedURL)])
    }

    func play(_ songs: [CatalogSong], startingAt index: Int = 0) async throws {
        try await playQueue(songs.map { .init($0) }, startingAt: index)
    }

    func playQueue(_ entries: [AstralPlaybackQueue.Entry], startingAt index: Int = 0) async throws {
        try await changeTrack {
            let target = try AstralPlaybackQueue(entries, startingAt: index)
            for entry in entries where entry.song.playable { try session.validate(entry) }
            try await start(target)
        }
    }

    func enqueue(_ song: CatalogSong, authorizedURL: URL? = nil, playNext: Bool = false) throws {
        guard !isChangingTrack else { throw PlaybackFailure.busy }
        let entry = AstralPlaybackQueue.Entry(song, authorizedURL: authorizedURL)
        guard song.playable else { throw PlaybackFailure.unavailable }
        try session.validate(entry)
        queue.enqueue(entry, playNext: playNext)
        updateQueueControls()
    }

    func remove(at index: Int) throws {
        guard !isChangingTrack else { throw PlaybackFailure.busy }
        try queue.remove(at: index)
        updateQueueControls()
    }

    func move(from source: Int, to destination: Int) throws {
        guard !isChangingTrack else { throw PlaybackFailure.busy }
        try queue.move(from: source, to: destination)
        updateQueueControls()
    }

    func select(at index: Int) async throws {
        try await changeTrack { try await start(queue.selecting(index)) }
    }

    func next() async throws {
        guard let next = queue.nextIndex else { throw PlaybackFailure.ended }
        try await select(at: next)
    }

    func previous() async throws {
        guard let previous = queue.previousIndex(elapsed: elapsed) else { throw PlaybackFailure.ended }
        if previous == queue.index, reading != nil {
            try await seek(to: 0)
        } else {
            try await select(at: previous)
        }
    }

    func pause() async throws { try await transport(.pause) }

    func resume() async throws {
        if reading == nil {
            guard let index = queue.index ?? queue.nextIndex else { throw PlaybackFailure.ended }
            try await select(at: index)
        } else {
            try await transport(.play)
        }
    }

    func seek(to seconds: TimeInterval) async throws {
        guard seconds.isFinite, seconds >= 0 else { throw PlaybackFailure.unavailable }
        try await transport(.seek(seconds))
    }

    func stop() {
        lastPlaybackError = nil
        endPlayback()
        queue = AstralPlaybackQueue()
    }

    private func changeTrack(_ operation: @MainActor () async throws -> Void) async throws {
        guard !isChangingTrack else { throw PlaybackFailure.busy }
        guard !showingAd else { throw PlaybackFailure.unavailable }
        try Task.checkCancellation()
        isChangingTrack = true
        defer { isChangingTrack = false }
        lastError = nil
        lastPlaybackError = nil
        do {
            try await operation()
        } catch {
            record(error, isPlayback: true)
            throw error
        }
    }

    private func start(_ target: AstralPlaybackQueue) async throws {
        guard let entry = target.current else { throw PlaybackFailure.invalidIndex }
        if let url = entry.authorizedURL {
            try startNative(target, song: entry.song, url: url)
            return
        }

        let before = revision
        if session.page.phase == .idle { session.page.open() }
        try await session.page.waitUntilReady(while: { self.revision == before })
        try Task.checkCancellation()
        guard before == revision else { throw CancellationError() }
        begin(target)
        let token = revision
        player.stop()
        webActive = true
        do {
            try audio.setCategory(.playback, mode: .default)
            try audio.setActive(true)
            // A Stop during a slow provider call must also release the change
            // in progress. Never replay a possibly accepted play command.
            let start = Task { @MainActor [session] in
                try Task.checkCancellation()
                try await session.play(entry.song)
            }
            tasks.webStart = start
            defer { tasks.webStart = nil }
            try await withTaskCancellationHandler(operation: {
                try await start.value
            }, onCancel: { start.cancel() })
            try Task.checkCancellation()
            guard token == revision else { throw CancellationError() }
            updateQueueControls()
            monitorWebPlayback(token: token)
        } catch {
            guard token == revision else { throw CancellationError() }
            endPlayback()
            throw error
        }
    }

    private func startNative(_ target: AstralPlaybackQueue, song: CatalogSong, url: URL) throws {
        begin(target)
        do {
            try player.play(song, authorizedURL: url)
            updateQueueControls()
        } catch {
            endPlayback()
            throw error
        }
    }

    private func begin(_ target: AstralPlaybackQueue) {
        revision += 1
        tasks.monitor?.cancel()
        tasks.monitor = nil
        if webActive {
            // Skipping page.stopMedia() when staying on the Spotify web player avoids
            // async WKWebView.pauseAllMediaPlayback racing with the next track's start.
            let stayingOnSpotifyWeb = session.page.site == .spotify && target.current?.authorizedURL == nil
            if stayingOnSpotifyWeb {
                session.clearSelection()
            } else {
                session.stop()
            }
            if target.current?.authorizedURL != nil {
                try? audio.setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
        webActive = false
        controls.clear()
        queue = target
        reading = target.current.map { .opening($0.song) }
        elapsed = 0
        paused = false
        showingAd = false
    }

    private func endPlayback() {
        revision += 1
        tasks.webStart?.cancel()
        tasks.monitor?.cancel()
        tasks.monitor = nil
        if webActive {
            session.stop()
            try? audio.setActive(false, options: .notifyOthersOnDeactivation)
        }
        webActive = false
        player.stop()
        controls.clear()
        reading = nil
        elapsed = 0
        paused = true
        showingAd = false
    }

    private func trackEnded() {
        guard !isChangingTrack else { return }
        guard let next = queue.nextIndex else {
            endPlayback()
            return
        }
        // Keep the audio session active between consecutive native tracks.
        let entry = queue.entries[next]
        if let url = entry.authorizedURL {
            do {
                try startNative(queue.selecting(next), song: entry.song, url: url)
            } catch { record(error, isPlayback: true) }
        } else {
            let token = revision
            Task { @MainActor [weak self] in
                guard let self, token == self.revision, !self.isChangingTrack else { return }
                // A queue edit or a second end event may have arrived in the meantime.
                guard let index = self.queue.nextIndex else {
                    self.endPlayback()
                    return
                }
                do { try await self.select(at: index) }
                catch {
                    if token == self.revision { self.endPlayback() }
                }
            }
        }
    }

    private func transport(_ action: NowPlayingControls.Action) async throws {
        guard !isChangingTrack else { throw PlaybackFailure.busy }
        guard reading != nil, !showingAd else { throw PlaybackFailure.unavailable }
        let token = revision
        lastError = nil
        lastPlaybackError = nil
        do {
            if webActive {
                try await session.transport(action)
                guard token == revision else { throw CancellationError() }
                try await readWebState(token: token)
            } else {
                switch action {
                case .play: try player.resume()
                case .pause: player.pause()
                case .seek(let seconds):
                    guard player.seek(to: seconds) else { throw PlaybackFailure.unavailable }
                    elapsed = seconds
                default: throw PlaybackFailure.unavailable
                }
            }
        } catch {
            if token == revision { record(error, isPlayback: true) }
            throw error
        }
    }

    private func updateQueueControls() {
        guard reading != nil, !showingAd else {
            controls.clear()
            return
        }
        controls.bind(canGoNext: queue.nextIndex != nil, canGoBack: true, canSeek: true) { [weak self] action in
            guard let self else { return }
            let token = self.revision
            Task { @MainActor [weak self] in
                guard let self, token == self.revision else { return }
                do {
                    switch action {
                    case .next: try await self.next()
                    case .previous: try await self.previous()
                    case .toggle:
                        if self.paused { try await self.resume() } else { try await self.pause() }
                    default: try await self.transport(action)
                    }
                } catch {
                    if token == self.revision { self.record(error, isPlayback: true) }
                }
            }
        }
        switch reading {
        case .native(let state):
            publishMetadata(duration: state.duration ?? 0, playing: state.phase == .playing)
        case .spotify(let state):
            publishMetadata(duration: state.duration, playing: !state.paused && !state.buffering)
        case .youtube(let state):
            publishMetadata(duration: state.duration, playing: !state.paused && !state.buffering)
        case .opening(let song):
            publishMetadata(duration: Double(song.milliseconds) / 1000, playing: false)
        case .none: break
        }
    }

    private func publishMetadata(duration: TimeInterval, playing: Bool) {
        guard let song = queue.current?.song, let index = queue.index else { return }
        controls.publish(song, position: elapsed, duration: duration, playing: playing,
                         index: index, count: queue.entries.count)
    }

    private func monitorWebPlayback(token: Int) {
        tasks.monitor = Task { @MainActor [weak self] in
            var misses = 0
            var transientErrors = 0
            while !Task.isCancelled {
                do {
                    guard let self, self.revision == token else { return }
                    let matched = try await self.readWebState(token: token)
                    transientErrors = 0
                    if matched {
                        misses = 0
                    } else {
                        misses += 1
                        if misses >= 20 { throw PlaybackFailure.playerUnavailable }
                    }
                } catch {
                    guard let self, self.revision == token, !Task.isCancelled else { return }
                    let isTransient: Bool = {
                        if let pageError = error as? PageChannel.Failure, pageError == .timeout { return true }
                        if let catError = error as? CatalogFailure, catError == .malformed { return true }
                        return false
                    }()
                    if isTransient, transientErrors < 4 {
                        transientErrors += 1
                    } else {
                        self.record(error, isPlayback: true)
                        self.endPlayback()
                        return
                    }
                }
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
            }
        }
    }

    @discardableResult
    private func readWebState(token: Int) async throws -> Bool {
        guard let song = queue.current?.song, token == revision else { return false }
        stateRequest += 1
        let request = stateRequest
        let wasAd = showingAd
        let duration: TimeInterval
        let buffering: Bool
        switch session {
        case .spotify(let account):
            let value = try await account.playbackState()
            guard revision == token, request == stateRequest else { return true }
            guard let state = value, state.ad || state.uri == song.uri else { return false }
            reading = .spotify(state)
            elapsed = state.position
            paused = state.paused
            showingAd = state.ad
            duration = state.duration
            buffering = state.buffering
        case .youtubeMusic(let account):
            let value = try await account.playbackState()
            guard revision == token, request == stateRequest else { return true }
            guard let state = value,
                  state.ad || state.videoID.map({ "ytmusic:track:" + $0 }) == song.uri else { return false }
            reading = .youtube(state)
            elapsed = state.position
            paused = state.paused
            showingAd = state.ad
            duration = state.duration
            buffering = state.buffering
        }
        if wasAd != showingAd {
            updateQueueControls()
        } else if !showingAd {
            publishMetadata(duration: duration, playing: !paused && !buffering)
        }
        return true
    }

    private func record(_ error: Error, isPlayback: Bool = false) {
        guard !(error is CancellationError), !Task.isCancelled else { return }
        if let failure = error as? CatalogFailure, failure == .signedOut || failure == .expiredSession {
            signInState = .needsSignIn
        }
        // Only show known, credential-free messages in the UI.
        let message: String?
        switch error {
        case let failure as CatalogFailure: message = failure.errorDescription
        case let failure as PageChannel.Failure: message = failure.errorDescription
        case let failure as PlaybackFailure: message = failure.errorDescription
        case let failure as URLError where failure.code == .notConnectedToInternet:
            message = "You are offline. Check your connection and try again."
        case let failure as URLError where failure.code == .timedOut:
            message = "The connection timed out. Try again."
        case let failure as URLError where failure.code == .cancelled: message = nil
        default: message = "Playback or the provider connection failed. Try again."
        }
        if let message {
            lastError = message
            if isPlayback {
                lastPlaybackError = message
            }
        }
    }
}

// Keep cancellable task handles in a non-isolated owner so deallocation cancels
// active tasks cleanly under both Swift 5.10 strict concurrency and Swift 6.
private final class ServiceTasks {
    var signInCheck: Task<Void, Never>?
    var monitor: Task<Void, Never>?
    var webStart: Task<Void, Error>?

    deinit {
        webStart?.cancel()
        monitor?.cancel()
        signInCheck?.cancel()
    }
}

// Claude's Contracts.swift is compiled into the app. The standalone SwiftPM
// harness contains just the core, so only this projection is app-specific.
#if !SWIFT_PACKAGE
extension AstralCoreService: CatalogService {
    var playback: PlaybackSnapshot? {
        switch reading {
        case .none: return nil
        case .opening(let song):
            return PlaybackSnapshot(trackID: song.uri, isPaused: false, isBuffering: true, isAd: false,
                                    position: 0, duration: Double(song.milliseconds) / 1000)
        case .native(let state):
            return PlaybackSnapshot(trackID: state.song?.uri,
                                    isPaused: state.phase == .paused || state.phase == .interrupted,
                                    isBuffering: state.phase == .buffering, isAd: false,
                                    position: state.elapsed, duration: state.duration ?? 0)
        case .spotify(let state): return PlaybackSnapshot(state)
        case .youtube(let state): return PlaybackSnapshot(state)
        }
    }
}
#endif
