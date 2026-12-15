// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import Combine
import Foundation
#if canImport(UIKit)
import UIKit
#endif
import WebKit

/// Retain one service for the selected provider. Present signInView while sign-in
/// is required, then observe signInState, queue and playback on this same object.
@MainActor
public final class AstralCoreService: ObservableObject {
    public enum SignInState: Equatable, Sendable { case idle, connecting, needsSignIn, signedIn, failed }

    @Published public private(set) var signInState: SignInState = .idle {
        didSet {
            if signInState != oldValue {
                let detail = signInFailure.map { " failure=\(CoreEventLog.describe($0))" } ?? ""
                let msg = "[\(provider.rawValue)] signInState \(oldValue) -> \(signInState)\(detail)"
                if signInState == .failed {
                    CoreEventLog.error("signin", msg)
                } else {
                    CoreEventLog.info("signin", msg)
                }
            }
        }
    }
    @Published public private(set) var signInFailure: CoreProviderFailure?
    @Published public private(set) var playbackFailure: CoreProviderFailure?
    @Published public private(set) var queue = AstralPlaybackQueue()
    @Published public private(set) var accountIdentifier: String?
    @Published public private(set) var queueStorageFailed = false
    public var accountScope: String? {
        accountIdentifier.flatMap { QueueCheckpoint.scope(provider: provider.rawValue, identifier: $0) }
    }
    private let queueStore: any QueueCheckpointStore
    private var lastSavedPosition: TimeInterval = 0
    @Published private var pendingRestore: TimeInterval?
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
    let session: ProviderSession
    let guest: YouTubeMusicSession?
    var libraryEdits = Set<String>()
    public var mixedPlaybackView: WKWebView? { guest?.page.view }
    private var playbackSession: ProviderSession {
        if let guest, queue.current?.song.source == .youtubeMusic { return .youtubeMusic(guest) }
        return session
    }

    func sourceSession(for entry: AstralPlaybackQueue.Entry) -> ProviderSession {
        if let guest, entry.authorizedURL == nil, entry.song.source == .youtubeMusic { return .youtubeMusic(guest) }
        return session
    }
    private let player = SingleTrackPlayer(standalone: false)
    private let controls = NowPlayingControls()
    private let audio = AVAudioSession.sharedInstance()
    private let tasks = ServiceTasks()
    private let notifications = CoreNotifications()
    private var endedProviderSession = false
    private(set) var revision = 0
    private var stateRequest = 0
    private var webActive = false
    private var webTransportInProgress = false
    private var pendingWebEnd = false
    private var isInBackground = false
    private var webSync = WebPlaybackSync()
    private var webInterrupted: Bool { webSync.interrupted }
    private var routeRevision = 0
    private var controlsBound = false
    private var elapsed: TimeInterval = 0
    private var currentDuration: TimeInterval = 0
    private var currentBuffering = false
    @Published private var paused = true
    private var showingAd = false

    init(provider: ProviderPage.Site, dataStore: WKWebsiteDataStore? = nil,
         queueStore: any QueueCheckpointStore = DeviceQueueStore()) {
        self.queueStore = queueStore
        session = ProviderSession(site: provider, store: dataStore ?? .default())
        guest = provider == .spotify ? YouTubeMusicSession(dataStore: .nonPersistent(), anonymous: true) : nil
        session.page.phaseChanged = { [weak self] phase in self?.pageChanged(phase) }
        for page in [session.page, guest?.page].compactMap({ $0 }) {
            page.channel.mediaChanged = { [weak self, weak page] in
                guard let self, self.webActive, self.playbackSession.page === page else { return }
                self.webSync.requestRefresh()
            }
            page.channel.mediaEnded = { [weak self, weak page] uri in
                guard let self, self.webActive, self.playbackSession.page === page,
                      self.queue.current?.song.uri == uri, !self.isChangingTrack else { return }
                self.showingAd = false
                if self.webTransportInProgress {
                    self.pendingWebEnd = true
                } else {
                    self.trackEnded()
                }
            }
        }
        player.stateChanged = { [weak self] state, updateLockScreen in
            guard let self, !self.webActive, let song = state.song,
                  self.queue.current?.song == song else { return }
            self.reading = .native(state)
            self.elapsed = state.elapsed
            self.currentDuration = state.duration ?? 0
            self.currentBuffering = state.phase == .buffering
            let nowPaused = state.phase == .paused || state.phase == .interrupted
            if self.paused != nowPaused { self.paused = nowPaused }
            self.updateCommandStates()
            if updateLockScreen {
                self.publishMetadata(
                    duration: state.duration ?? 0,
                    playing: state.phase == .playing,
                    interrupted: state.phase == .interrupted
                )
            }
        }
        player.finished = { [weak self] in
            guard let self else { return }
            if self.isChangingTrack {
                // The old native item can finish while a web selection waits for its page.
                self.reading = nil
                self.updateQueueControls()
            } else {
                self.trackEnded()
            }
        }
        player.failed = { [weak self] error in
            guard let self, !self.webActive else { return }
            self.record(error ?? PlaybackFailure.loadingFailed, isPlayback: true)
            if self.player.state.phase == .idle { self.endPlayback() }
        }
        observeWebAudioSessionAndLifecycle()
    }

    var signInView: WKWebView { session.page.view }
    var provider: ProviderPage.Site { session.page.site }

    func restoreSession() {
        guard !endedProviderSession, !webActive, !isChangingTrack, session.page.phase != .loading else { return }
        CoreEventLog.info("signin", "[\(provider.rawValue)] restoreSession")
        lastError = nil
        signInFailure = nil
        session.page.open()
    }

    func beginSignIn() {
        guard !endedProviderSession, !isChangingTrack else { return }
        CoreEventLog.info("signin", "[\(provider.rawValue)] beginSignIn")
        if webActive { stop() }
        lastError = nil
        signInFailure = nil
        session.page.beginSignIn()
    }

    /// Call when discarding this service for sign-out, an account switch or cancelled sign-in.
    public func endProviderSession() {
        guard !endedProviderSession else { return }
        CoreEventLog.info("signin", "[\(provider.rawValue)] endProviderSession")
        endedProviderSession = true
        stop()
        accountIdentifier = nil
        session.page.close()
        guest?.page.close()
        signInFailure = nil
        lastError = nil
    }

    private func pageChanged(_ phase: ProviderPage.Phase) {
        tasks.signInCheck?.cancel()
        switch phase {
        case .idle: signInState = .idle
        case .loading:
            if signInState != .signedIn || (!webActive && !session.page.isRenewing) {
                signInFailure = nil
                signInState = .connecting
            }
        case .interactive:
            if signInState == .signedIn || session.page.isRenewing { signInFailure = .signInRequired }
            bindQueueAccount(nil)
            signInState = .needsSignIn
        case .failed(let reason):
            signInFailure = CoreProviderFailure.from(reason)
            signInState = .failed
            record(reason)
        case .ready:
            let generation = session.page.channel.generation
            tasks.signInCheck = Task { @MainActor [weak self, session] in
                do {
                    let signedIn = try await session.signedIn()
                    let identifier: String?
                    if signedIn {
                        switch session {
                        case .spotify(let account):
                            identifier = await account.accountID()
                        case .youtubeMusic(let account):
                            identifier = account.accountID
                        }
                    } else { identifier = nil }
                    guard let self, !Task.isCancelled, generation == session.page.channel.generation else { return }
                    self.bindQueueAccount(identifier)
                    self.signInFailure = signedIn ? nil : .signInRequired
                    self.signInState = signedIn ? .signedIn : .needsSignIn
                } catch {
                    guard let self, !Task.isCancelled, generation == session.page.channel.generation else { return }
                    self.signInFailure = CoreProviderFailure.from(error)
                    self.signInState = .failed
                    self.record(error)
                }
            }
        }
    }

    /// Resolve identity before publishing signedIn. Never restore by provider alone.
    func bindQueueAccount(_ raw: String?) {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let identifier = trimmed.isEmpty || trimmed.utf8.count > 512 ? nil : trimmed
        guard accountIdentifier != identifier else { return }
        if accountIdentifier != nil {
            session.page.accountChanged()
            guest?.page.accountChanged()
            endPlayback()
            queue = AstralPlaybackQueue()
            pendingRestore = nil
        }
        accountIdentifier = identifier
        queueStorageFailed = false
        guard let owner = accountScope, !isChangingTrack, queue.entries.isEmpty else { return }
        do {
            guard let saved = try queueStore.load(owner: owner) else { return }
            let restored = try saved.restore(owner: owner)
            for entry in restored.entries where entry.song.playable { try sourceSession(for: entry).validate(entry) }
            pendingRestore = saved.seconds > 0 ? saved.seconds : nil
            elapsed = saved.seconds
            lastSavedPosition = saved.seconds
            queue = restored
        } catch { queueStorageFailed = true }
    }

    public func checkpointQueue() {
        guard let owner = accountScope else { return }
        let position = pendingRestore ?? (showingAd ? lastSavedPosition : elapsed)
        do {
            try queueStore.save(QueueCheckpoint(queue: queue, owner: owner, elapsed: position), owner: owner)
            lastSavedPosition = position
            queueStorageFailed = false
        } catch { queueStorageFailed = true }
    }

    func search(_ term: String) async throws -> [CatalogSong] {
        try await catalog("search") { _ in
            switch session {
            case .spotify(let account): return try await account.search(term)
            case .youtubeMusic(let account): return try await account.search(term)
            }
        }
    }

    func searchCollections(_ term: String, kind: CatalogCollection.Kind) async throws -> [CatalogCollection] {
        try await catalog("searchCollections(\(kind.rawValue))") { _ in
            switch session {
            case .spotify(let account): return try await account.searchCollections(term, kind: kind)
            case .youtubeMusic(let account):
                let results = try await account.searchCollections(term)
                return results.filter { $0.kind == kind }
            }
        }
    }

    /// The caller has one result and one retry action. Do not present failed sections as empty.
    func searchCollections(_ term: String) async throws -> [CatalogCollection] {
        try await catalog("searchCollections") { scope in
            switch session {
            case .spotify(let account):
                return try await spotifySearchCollections(term, account: account, scope: scope)
            case .youtubeMusic(let account):
                return try await account.searchCollections(term)
            }
        }
    }

    private func spotifySearchCollections(_ term: String, account: SpotifyWebSession,
                                          scope: Int) async throws -> [CatalogCollection] {
        try await Self.combinedCollections { kind in
            try session.page.checkRequestScope(scope)
            return try await account.searchCollections(term, kind: kind)
        }
    }

    static func combinedCollections(
        search: @MainActor (CatalogCollection.Kind) async throws -> [CatalogCollection]
    ) async throws -> [CatalogCollection] {
        let playlists = try await search(.playlist)
        try Task.checkCancellation()
        let albums = try await search(.album)
        return playlists + albums
    }

    public func browse(_ collection: CatalogCollection) async throws -> [CatalogSong] {
        try await catalog("browse(\(collection.kind.rawValue))") { _ in
            switch session {
            case .spotify(let account): return try await account.browse(uri: collection.uri)
            case .youtubeMusic(let account): return try await account.browse(collection)
            }
        }
    }

    func searchCatalog(_ term: String) async throws -> (songs: [CatalogSong], collections: [CatalogCollection]) {
        try await catalog("searchCatalog") { scope in
            switch session {
            case .spotify(let account):
                let songs = try await account.search(term)
                let collections = try await spotifySearchCollections(term, account: account, scope: scope)
                return (songs, collections)
            case .youtubeMusic(let account):
                return try await account.searchCatalog(term)
            }
        }
    }

    public var libraryCapabilities: LibraryCapabilities { session.libraryCapabilities }

    public func libraryCollections(kind: CatalogCollection.Kind? = nil, offset: Int = 0,
                                   limit: Int = 30) async throws -> LibraryPage<LibraryCollection> {
        try SpotifyWebSession.validateLibraryPage(offset: offset, limit: limit)
        if case .youtubeMusic(let youtube) = session {
            guard kind != .album else { throw CoreProviderFailure.libraryUnavailable }
            return try await catalog("youtubeLibrary") { _ in
                let lists = try await youtube.youtubePlaylists(editableOnly: false)
                let items = lists.dropFirst(offset).prefix(limit).map { LibraryCollection(collection: $0, artworkURL: $0.artworkURL) }
                let end = offset + items.count
                return LibraryPage(items: items, totalCount: lists.count, nextOffset: end < lists.count ? end : nil)
            }
        }
        let account = try session.spotifyLibrary()
        let label = "libraryCollections(\(kind?.rawValue ?? "all"),offset=\(offset))"
        return try await catalog(label) { _ in try await account.libraryCollections(kind: kind, offset: offset, limit: limit) }
    }

    public func likedTracks(offset: Int = 0, limit: Int = 30) async throws -> LibraryPage<LibraryTrack> {
        try SpotifyWebSession.validateLibraryPage(offset: offset, limit: limit)
        if case .youtubeMusic(let youtube) = session {
            return try await catalog("youtubeLiked") { scope in
                let liked = CatalogCollection(kind: .playlist, uri: "ytmusic:playlist:LM", title: "Liked Music")
                var cursor: CollectionCursor?
                var songs: [CatalogSong] = []
                repeat {
                    try youtube.page.checkRequestScope(scope)
                    let batch = try await youtube.collectionPage(liked, cursor: cursor)
                    songs += batch.items
                    cursor = batch.next
                } while cursor != nil && songs.count < offset + limit
                let items = songs.dropFirst(offset).prefix(limit).map { LibraryTrack(song: $0, artworkURL: $0.artworkURL) }
                let end = offset + items.count
                return LibraryPage(items: items, totalCount: cursor == nil ? songs.count : nil,
                                   nextOffset: cursor != nil || end < songs.count ? end : nil)
            }
        }
        let account = try session.spotifyLibrary()
        return try await catalog("likedTracks(offset=\(offset))") { _ in try await account.likedTracks(offset: offset, limit: limit) }
    }

    public func isTrackLiked(_ trackURI: String) async throws -> Bool {
        let account = try session.spotifyLibrary()
        try SpotifyWebSession.validateTrackURI(trackURI)
        return try await catalog("isTrackLiked") { _ in try await account.isTrackLiked(trackURI) }
    }

    public func setTrackLiked(_ liked: Bool, trackURI: String) async throws {
        let account = try session.spotifyLibrary()
        try SpotifyWebSession.validateTrackURI(trackURI)
        try await catalog("setTrackLiked(\(liked))") { scope in try await account.setTrackLiked(liked, trackURI: trackURI, scope: scope) }
    }

    func catalog<Value>(_ name: String, _ operation: @MainActor (Int) async throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        guard !endedProviderSession else { throw CancellationError() }
        lastError = nil
        session.page.openIfNeeded()
        let scope = session.page.requestScope
        do {
            try await session.page.waitUntilReady()
            try session.page.checkRequestScope(scope)
            let value = try await operation(scope)
            try session.page.checkRequestScope(scope)
            CoreEventLog.info("catalog", "[\(provider.rawValue)] \(name) ok")
            return value
        } catch {
            let catalogError = session.page.catalogError(error, scope: scope)
            if let failure = CoreProviderFailure.from(catalogError) {
                CoreEventLog.warning("catalog", "[\(provider.rawValue)] \(name) failed: \(CoreEventLog.describe(failure))")
            }
            record(catalogError)
            throw catalogError
        }
    }

    public func play(_ song: CatalogSong, authorizedURL: URL? = nil) async throws {
        try await playQueue([.init(song, authorizedURL: authorizedURL)])
    }

    public func play(_ songs: [CatalogSong], startingAt index: Int = 0) async throws {
        try await playQueue(songs.map { .init($0) }, startingAt: index)
    }

    public func play(_ songs: [CatalogSong], startingAt index: Int = 0, contextURI: String) async throws {
        guard QueueCheckpoint.validContext(contextURI) else { throw CoreProviderFailure.invalidRequest }
        try await playQueue(songs.map { .init($0) }, startingAt: index, contextURI: contextURI)
    }

    func playQueue(_ entries: [AstralPlaybackQueue.Entry], startingAt index: Int = 0, contextURI: String? = nil) async throws {
        try await changeTrack {
            var target = try AstralPlaybackQueue(entries, startingAt: index)
            target.contextURI = contextURI
            target.repeatMode = queue.repeatMode
            target.autoplay = queue.autoplay
            if queue.shuffleMode != .off { target.setShuffle(.normal) }
            for entry in entries where entry.song.playable { try sourceSession(for: entry).validate(entry) }
            try await start(target)
        }
    }

    public func enqueue(_ song: CatalogSong, authorizedURL: URL? = nil, playNext: Bool = false) throws {
        guard !endedProviderSession else { throw CancellationError() }
        guard !isChangingTrack else { throw PlaybackFailure.busy }
        let entry = AstralPlaybackQueue.Entry(song, authorizedURL: authorizedURL)
        guard song.playable else { throw PlaybackFailure.unavailable }
        try sourceSession(for: entry).validate(entry)
        queue.enqueue(entry, playNext: playNext)
        checkpointQueue()
        updateQueueControls()
    }

    public func remove(at index: Int) throws {
        guard !isChangingTrack else { throw PlaybackFailure.busy }
        try queue.remove(at: index)
        checkpointQueue()
        updateQueueControls()
    }

    public func move(from source: Int, to destination: Int) throws {
        guard !isChangingTrack else { throw PlaybackFailure.busy }
        try queue.move(from: source, to: destination)
        checkpointQueue()
        updateQueueControls()
    }

    public var queueModeCapabilities: QueueModeCapabilities {
        let usable = !endedProviderSession && !queue.entries.isEmpty
        let smart = usable && provider == .spotify && queue.current?.song.source == .spotify &&
            queue.current?.authorizedURL == nil && (queue.contextURI == "spotify:collection:tracks" ||
            CatalogRead.spotifyID(queue.contextURI ?? "", kind: "playlist"))
        return QueueModeCapabilities(canShuffle: usable, canSmartShuffle: smart, canRepeat: usable)
    }

    private func checkModeChange() throws {
        try Task.checkCancellation()
        guard !endedProviderSession else { throw CancellationError() }
        guard !isChangingTrack, !webTransportInProgress else { throw PlaybackFailure.busy }
        guard !showingAd, !queue.entries.isEmpty else { throw PlaybackFailure.unavailable }
    }

    public func setShuffle(_ enabled: Bool, smart: Bool = false) async throws {
        try checkModeChange()
        let mode: CoreShuffleMode = enabled ? (smart ? .smart : .normal) : .off
        guard mode != queue.shuffleMode else { return }
        var suggestions: [CatalogSong] = []
        if mode == .smart {
            guard queueModeCapabilities.canSmartShuffle else { throw PlaybackFailure.unavailable }
            suggestions = try await freshRadioSongs()
            try checkModeChange()
        }
        queue.setShuffle(mode, suggestions: suggestions)
        checkpointQueue()
        updateQueueControls()
    }

    public func setRepeatMode(_ mode: CoreRepeatMode) async throws {
        try checkModeChange()
        queue.repeatMode = mode
        checkpointQueue()
        updateQueueControls()
    }

    public func setAutoplay(_ enabled: Bool) throws {
        try checkModeChange()
        guard !enabled || provider == .spotify else { throw PlaybackFailure.unavailable }
        queue.autoplay = enabled
        checkpointQueue()
        updateQueueControls()
    }

    public func radioTracks(seedURI: String) async throws -> [CatalogSong] {
        guard ["track", "artist", "album", "playlist"].contains(where: { CatalogRead.spotifyID(seedURI, kind: $0) }) else {
            throw CoreProviderFailure.invalidRequest
        }
        let account = try session.spotifyLibrary()
        return try await catalog("radioTracks") { scope in
            _ = try await account.authenticatedGeneration()
            guard let list = try await account.page.request("radio", args: ["seed": seedURI]) as? String,
                  CatalogRead.spotifyID(list, kind: "playlist") else { throw PlaybackFailure.unavailable }
            try session.page.checkRequestScope(scope)
            let batch = try await account.browsePage(uri: list, offset: 0, limit: 50)
            return batch.items.filter(\.playable)
        }
    }

    private func freshRadioSongs() async throws -> [CatalogSong] {
        let token = revision
        let route = routeRevision
        let before = queue
        guard let entry = before.current, entry.song.source == .spotify, entry.authorizedURL == nil else {
            throw PlaybackFailure.unavailable
        }
        let result = try await radioTracks(seedURI: entry.song.uri)
        guard token == revision, route == routeRevision, queue == before, !webSync.pauseRequired else {
            throw CancellationError()
        }
        var seen = Set(before.entries.map(\.song.uri))
        let songs = result.filter { seen.insert($0.uri).inserted }
        guard !songs.isEmpty else { throw PlaybackFailure.ended }
        return songs
    }

    private var canContinueRadio: Bool {
        queue.autoplay && queue.current?.song.source == .spotify && queue.current?.authorizedURL == nil
    }

    private func continueRadio() async throws {
        guard canContinueRadio else { throw PlaybackFailure.ended }
        try await changeTrack {
            let songs = try await freshRadioSongs()
            var target = queue
            target.appendRadio(songs)
            guard let next = target.nextIndex else { throw PlaybackFailure.ended }
            try await start(target.selecting(next))
        }
    }

    public func select(at index: Int) async throws {
        try await changeTrack { try await start(queue.selecting(index)) }
    }

    public func next() async throws {
        if let next = queue.nextIndex { try await select(at: next) }
        else { try await continueRadio() }
    }

    public func previous() async throws {
        guard let previous = queue.previousIndex(elapsed: elapsed) else { throw PlaybackFailure.ended }
        if previous == queue.index, reading != nil {
            try await seek(to: 0)
        } else {
            try await select(at: previous)
        }
    }

    public func pause() async throws { try await transport(.pause) }

    public func togglePlayPause() async throws {
        if paused || reading == nil { try await resume() } else { try await pause() }
    }

    public func resume() async throws {
        if reading == nil {
            guard let index = queue.resumeIndex else { throw PlaybackFailure.ended }
            try await select(at: index)
        } else {
            try await transport(.play)
        }
    }

    public func seek(to seconds: TimeInterval) async throws {
        guard seconds.isFinite, seconds >= 0, seconds <= Double(Int32.max) else { throw PlaybackFailure.unavailable }
        if reading == nil, let current = queue.current, current.authorizedURL == nil {
            guard !isChangingTrack else { throw PlaybackFailure.busy }
            let duration = Double(current.song.milliseconds) / 1000
            guard duration > 0, seconds < duration else { throw PlaybackFailure.unavailable }
            pendingRestore = seconds
            elapsed = seconds
            checkpointQueue()
            return
        }
        try await transport(.seek(seconds))
    }

    public func stop() {
        session.page.invalidateRequests()
        guest?.page.invalidateRequests()
        playbackFailure = nil
        lastPlaybackError = nil
        endPlayback()
        queue = AstralPlaybackQueue()
        pendingRestore = nil
        checkpointQueue()
    }

    private func changeTrack(_ operation: @MainActor () async throws -> Void) async throws {
        guard !endedProviderSession else { throw CancellationError() }
        guard !isChangingTrack, !webTransportInProgress else { throw PlaybackFailure.busy }
        guard !showingAd else { throw PlaybackFailure.unavailable }
        try Task.checkCancellation()
        isChangingTrack = true
        defer {
            isChangingTrack = false
            updateCommandStates()
        }
        lastError = nil
        lastPlaybackError = nil
        playbackFailure = nil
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

        let session = sourceSession(for: entry)
        try session.validate(entry)
        let previousPage = webActive ? playbackSession.page : nil
        let before = revision
        let route = routeRevision
        session.page.openIfNeeded()
        let scope = session.page.requestScope
        do {
            try await session.page.waitUntilReady(while: { self.revision == before && self.routeRevision == route })
        } catch CatalogFailure.signedOut where session.page === guest?.page {
            throw PlaybackFailure.playerUnavailable
        }
        try session.page.checkRequestScope(scope)
        guard before == revision, route == routeRevision else { throw CancellationError() }
        guard !showingAd else { throw PlaybackFailure.unavailable }
        begin(target)
        CoreEventLog.info(
            "playback",
            CoreEventLog.playbackStart(provider: session.page.site.rawValue, queue: target)
        )
        let token = revision
        player.stop()
        webActive = true
        do {
            try audio.setCategory(.playback, mode: .default)
            try audio.setActive(true)
            // A Stop during a slow provider call must also release the change
            // in progress. Never replay a possibly accepted play command.
            let start = Task { @MainActor [session] in
                if let previousPage, previousPage !== session.page { try await previousPage.waitForMediaPause() }
                try session.page.checkRequestScope(scope)
                try await session.play(entry.song)
            }
            tasks.webStart = start
            defer { tasks.webStart = nil }
            try await withTaskCancellationHandler(operation: {
                try await start.value
            }, onCancel: { start.cancel() })
            try Task.checkCancellation()
            guard token == revision else { throw CancellationError() }
            // A start may have reached WebKit after the route-loss pause.
            if webSync.pauseRequired { session.page.pauseMedia() }
            webSync.requestRefresh()
            updateQueueControls()
            monitorWebPlayback(token: token)
        } catch {
            guard token == revision else { throw CancellationError() }
            let failure = CoreProviderFailure.from(error)
            let uncertain = failure == nil || failure == .timedOut || failure == .providerRejected ||
                failure == .playback(.loadingFailed)
            endPlayback(discardPendingPlay: uncertain)
            if session.page === guest?.page, failure == .signInRequired { throw PlaybackFailure.playerUnavailable }
            throw error
        }
    }

    private func startNative(_ target: AstralPlaybackQueue, song: CatalogSong, url: URL) throws {
        begin(target)
        CoreEventLog.info(
            "playback",
            CoreEventLog.playbackStart(provider: provider.rawValue, queue: target)
        )
        do {
            try player.play(song, authorizedURL: url)
            updateQueueControls()
        } catch {
            endPlayback()
            throw error
        }
    }

    private func begin(_ target: AstralPlaybackQueue) {
        let before = queue.index.flatMap { queue.occurrenceID(at: $0) }
        let after = target.index.flatMap { target.occurrenceID(at: $0) }
        if before != after { pendingRestore = nil }
        revision += 1
        tasks.monitor?.cancel()
        tasks.monitor = nil
        tasks.foregroundSync?.cancel()
        tasks.foregroundSync = nil
        if webActive {
            // Skipping page.stopMedia() when staying on the Spotify web player avoids
            // async WKWebView.pauseAllMediaPlayback racing with the next track's start.
            let session = playbackSession
            let stayingOnSpotifyWeb = session.page.site == .spotify && target.current?.authorizedURL == nil &&
                target.current?.song.source == .spotify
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
        webTransportInProgress = false
        pendingWebEnd = false
        webSync = WebPlaybackSync()
        controlsBound = false
        controls.clear()
        queue = target
        reading = target.current.map { .opening($0.song) }
        elapsed = 0
        currentDuration = target.current.map { Double($0.song.milliseconds) / 1000 } ?? 0
        currentBuffering = true
        paused = false
        showingAd = false
        checkpointQueue()
    }

    private func endPlayback(discardPendingPlay: Bool = false) {
        if reading != nil || webActive {
            CoreEventLog.info("playback", "[\(provider.rawValue)] playback ended discardPendingPlay=\(discardPendingPlay)")
        }
        revision += 1
        let hadPendingPlay = tasks.webStart != nil
        tasks.webStart?.cancel()
        tasks.monitor?.cancel()
        tasks.monitor = nil
        tasks.foregroundSync?.cancel()
        tasks.foregroundSync = nil
        if webActive {
            playbackSession.stop(discardPendingPlay: discardPendingPlay || hadPendingPlay || webTransportInProgress)
            try? audio.setActive(false, options: .notifyOthersOnDeactivation)
        }
        webActive = false
        webTransportInProgress = false
        pendingWebEnd = false
        webSync = WebPlaybackSync()
        controlsBound = false
        player.stop()
        controls.clear()
        reading = nil
        elapsed = 0
        currentDuration = 0
        currentBuffering = false
        paused = true
        showingAd = false
    }

    private func trackEnded() {
        guard !isChangingTrack else { return }
        if webActive && webSync.pauseRequired {
            endPlayback()
            return
        }
        CoreEventLog.info("playback", "[\(provider.rawValue)] track ended hasNext=\(queue.nextIndex != nil)")
        guard let next = queue.automaticIndex else {
            if canContinueRadio {
                let token = revision
                Task { @MainActor [weak self] in
                    guard let self, token == self.revision, !self.isChangingTrack else { return }
                    if self.webSync.pauseRequired { self.endPlayback(); return }
                    if self.queue.automaticIndex != nil { self.trackEnded(); return }
                    do { try await self.continueRadio() }
                    catch {
                        if token == self.revision { self.endPlayback() }
                    }
                }
                return
            }
            endPlayback()
            checkpointQueue()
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
                if self.webActive && self.webSync.pauseRequired { self.endPlayback(); return }
                // A queue edit or a second end event may have arrived in the meantime.
                guard let index = self.queue.automaticIndex else {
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

    private func transport(_ action: NowPlayingControls.Action, automatic: Bool = false) async throws {
        guard !isChangingTrack, !webTransportInProgress else { throw PlaybackFailure.busy }
        guard reading != nil, !showingAd else { throw PlaybackFailure.unavailable }
        if isOpening { throw PlaybackFailure.busy }
        let token = revision
        lastError = nil
        lastPlaybackError = nil
        playbackFailure = nil
        do {
            if webActive {
                webTransportInProgress = true
                stateRequest += 1
                updateCommandStates()
                defer {
                    if token == revision {
                        webTransportInProgress = false
                        if !automatic { webSync.requestRefresh() }
                        if pendingWebEnd {
                            pendingWebEnd = false
                            trackEnded()
                        } else {
                            updateCommandStates()
                        }
                    }
                }
                if case .play = action {
                    if !automatic { webSync.userRequestedPlay(true) }
                    guard !webInterrupted else { return }
                    try audio.setCategory(.playback, mode: .default)
                    try audio.setActive(true)
                } else if case .pause = action, !automatic {
                    webSync.userRequestedPlay(false)
                }
                let session = playbackSession
                try await session.transport(action)
                guard token == revision else { throw CancellationError() }
                switch action {
                case .play:
                    if webSync.pauseRequired { session.page.pauseMedia() }
                    paused = webSync.pauseRequired
                    CoreEventLog.info("playback", "[\(provider.rawValue)] web transport -> play")
                case .pause:
                    paused = true
                    CoreEventLog.info("playback", "[\(provider.rawValue)] web transport -> pause")
                case .seek(let seconds):
                    if webSync.pauseRequired { session.page.pauseMedia() }
                    elapsed = seconds
                    checkpointQueue()
                    CoreEventLog.info("playback", "[\(provider.rawValue)] web transport -> seek \(Int(seconds.rounded()))s")
                default:
                    break
                }
                publishMetadata(duration: currentDuration, playing: !paused && !currentBuffering,
                                interrupted: webInterrupted, force: true)
                if paused { checkpointQueue() }
            } else {
                switch action {
                case .play: try player.resume()
                case .pause: player.pause()
                case .seek(let seconds):
                    guard player.seek(to: seconds) else { throw PlaybackFailure.unavailable }
                    elapsed = seconds
                    updateCommandStates()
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
            controlsBound = false
            controls.clear()
            return
        }
        let availability = currentCommandAvailability()
        if !controlsBound {
            controls.bind(availability: availability) { [weak self] action in
                guard let self else { return }
                let token = self.revision
                Task { @MainActor [weak self] in
                    guard let self, token == self.revision else { return }
                    do {
                        switch action {
                        case .next: try await self.next()
                        case .previous: try await self.previous()
                        case .toggle: try await self.togglePlayPause()
                        default: try await self.transport(action)
                        }
                    } catch {
                        if token == self.revision { self.record(error, isPlayback: true) }
                    }
                }
            }
            controlsBound = true
        } else {
            controls.updateAvailability(availability)
        }
        publishCurrentReadingMetadata(force: true)
    }

    private func updateCommandStates() {
        guard reading != nil, !showingAd, controlsBound else { return }
        controls.updateAvailability(currentCommandAvailability())
    }

    private func currentCommandAvailability() -> NowPlayingControls.CommandAvailability {
        let effectiveDuration: TimeInterval
        if currentDuration.isFinite && currentDuration > 0 {
            effectiveDuration = currentDuration
        } else if let ms = queue.current?.song.milliseconds, ms > 0 {
            effectiveDuration = Double(ms) / 1000
        } else {
            effectiveDuration = 0
        }
        let ready = !isOpening && !isChangingTrack && !webTransportInProgress
        let canSeek = ready && !currentBuffering && effectiveDuration > 0
        return NowPlayingControls.CommandAvailability(
            canPlay: ready && paused,
            canPause: ready && !paused,
            canGoNext: !isChangingTrack && !webTransportInProgress && (queue.nextIndex != nil || canContinueRadio),
            canGoBack: ready && (queue.hasPreviousPlayable || canSeek),
            canSeek: canSeek
        )
    }

    private func publishCurrentReadingMetadata(force: Bool = false) {
        switch reading {
        case .native(let state):
            publishMetadata(
                duration: state.duration ?? 0,
                playing: state.phase == .playing,
                interrupted: state.phase == .interrupted,
                force: force
            )
        case .spotify(let state):
            publishMetadata(
                duration: state.duration,
                playing: !paused && !currentBuffering,
                interrupted: webInterrupted,
                force: force
            )
        case .youtube(let state):
            publishMetadata(
                duration: state.duration,
                playing: !paused && !currentBuffering,
                interrupted: webInterrupted,
                force: force
            )
        case .opening(let song):
            publishMetadata(
                duration: Double(song.milliseconds) / 1000,
                playing: false,
                interrupted: false,
                force: force
            )
        case .none:
            break
        }
    }

    private func publishMetadata(duration: TimeInterval, playing: Bool,
                                 interrupted: Bool = false, force: Bool = false) {
        guard let song = queue.current?.song, let index = queue.index else { return }
        controls.publish(song, position: elapsed, duration: duration, playing: playing,
                         index: index, count: queue.entries.count,
                         interrupted: interrupted, force: force)
    }

    private func pauseWebAudioForSystem() async {
        // The provider rejects track commands during ads. On route loss stop
        // the page's media, retaining the queue for the next explicit Play.
        if showingAd && webSync.stopForAd {
            endPlayback()
            return
        }
        guard !showingAd else { return }
        let token = revision
        if !isChangingTrack, !webTransportInProgress, !isOpening {
            do {
                try await transport(.pause, automatic: true)
                return
            } catch {
                guard token == revision, webSync.pauseRequired else { return }
            }
        }
        // This does not cancel navigation or tear down the pending selection.
        playbackSession.page.pauseMedia()
    }

    private var isOpening: Bool {
        if case .opening? = reading { return true }
        return false
    }

    private func observeWebAudioSessionAndLifecycle() {
        let routeToken = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: audio, queue: nil
        ) { [weak self] notification in
            guard let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.routeRevision &+= 1
                guard self.webActive else { return }
                self.stateRequest += 1
                self.webSync.routeLost()
                await self.pauseWebAudioForSystem()
            }
        }
        notifications.add(routeToken)

        let interruptionToken = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: audio, queue: nil
        ) { [weak self] notification in
            guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            let options = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let mayResume = AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
            Task { @MainActor [weak self] in
                guard let self, self.webActive else { return }
                switch type {
                case .began:
                    CoreEventLog.info("playback", "[\(self.provider.rawValue)] web audio interruption began")
                    self.stateRequest += 1
                    self.webSync.beginInterruption()
                    self.paused = true
                    self.updateCommandStates()
                    if !self.showingAd {
                        self.publishCurrentReadingMetadata(force: true)
                    }
                    await self.pauseWebAudioForSystem()
                case .ended:
                    guard self.webInterrupted else { return }
                    CoreEventLog.info("playback", "[\(self.provider.rawValue)] web audio interruption ended mayResume=\(mayResume)")
                    self.stateRequest += 1
                    self.webSync.endInterruption(mayResume: mayResume)
                    if !self.showingAd {
                        self.publishCurrentReadingMetadata(force: true)
                    }
                @unknown default:
                    break
                }
            }
        }
        notifications.add(interruptionToken)

        #if canImport(UIKit)
        // TODO (device verify): On a real iPhone, confirm how long WKWebView audio survives
        // in background with UIBackgroundModes=audio + AVAudioSession(.playback), and whether
        // Spotify/YouTube Music `ended` events and lock-screen commands reach the page while locked.
        let bgToken = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isInBackground = true
                self.checkpointQueue()
                if self.webActive && !self.showingAd {
                    self.publishCurrentReadingMetadata(force: true)
                }
            }
        }
        notifications.add(bgToken)

        let fgToken = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isInBackground = false
                guard self.webActive else { return }
                let token = self.revision
                self.tasks.foregroundSync?.cancel()
                self.tasks.foregroundSync = Task { @MainActor [weak self] in
                    guard let self, self.revision == token else { return }
                    _ = try? await self.readWebState(token: token, forceLockScreen: true)
                }
            }
        }
        notifications.add(fgToken)
        #endif
    }

    private func monitorWebPlayback(token: Int) {
        tasks.monitor = Task { @MainActor [weak self] in
            var misses = 0
            var transientErrors = 0
            while !Task.isCancelled {
                guard let background = self?.isInBackground else { return }
                do {
                    guard let self, self.revision == token else { return }
                    if !self.webTransportInProgress, !self.isChangingTrack,
                       self.webSync.takeRead(inBackground: background) {
                        // WebKit can suspend in the background. Only foreground
                        // reads count toward loss of the selected player.
                        let matched = try await self.readWebState(token: token)
                        if !background, !self.isInBackground {
                            transientErrors = 0
                            if matched {
                                misses = 0
                            } else {
                                misses += 1
                                if misses >= 20 { throw PlaybackFailure.playerUnavailable }
                            }
                        }
                    }
                } catch {
                    guard let self, self.revision == token, !Task.isCancelled else { return }
                    if !background, !self.isInBackground, !self.webTransportInProgress {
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
                }
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
            }
        }
    }

    @discardableResult
    private func readWebState(token: Int, forceLockScreen: Bool = false) async throws -> Bool {
        guard webActive, !isChangingTrack, let song = queue.current?.song,
              token == revision, !webTransportInProgress else { return true }
        stateRequest += 1
        let request = stateRequest
        let wasAd = showingAd
        let nextReading: Reading
        let position: TimeInterval
        let duration: TimeInterval
        let buffering: Bool
        let providerPaused: Bool
        let ad: Bool
        do {
            switch playbackSession {
            case .spotify(let account):
                let value = try await account.playbackState()
                guard revision == token, request == stateRequest else { return true }
                guard let state = value, state.ad || state.uri == song.uri else { return false }
                nextReading = .spotify(state)
                position = state.position
                providerPaused = state.paused
                ad = state.ad
                duration = state.duration
                buffering = state.buffering
            case .youtubeMusic(let account):
                let value = try await account.playbackState()
                guard revision == token, request == stateRequest else { return true }
                guard let state = value,
                      state.ad || state.videoID.map({ "ytmusic:track:" + $0 }) == song.uri else { return false }
                nextReading = .youtube(state)
                position = state.position
                providerPaused = state.paused
                ad = state.ad
                duration = state.duration
                buffering = state.buffering
            }
        } catch {
            guard revision == token, request == stateRequest else { return true }
            throw error
        }
        let wasPaused = paused
        let wasBuffering = currentBuffering
        elapsed = position
        showingAd = ad
        currentDuration = duration
        currentBuffering = buffering
        let nowPaused = webInterrupted || providerPaused
        if paused != nowPaused { paused = nowPaused }
        reading = nextReading
        if wasAd != showingAd { updateQueueControls() }
        if let target = pendingRestore, !ad, !buffering, !webSync.pauseRequired, !webInterrupted {
            pendingRestore = nil
            if duration <= 0 || target < duration - 1 {
                do { try await transport(.seek(target)) }
                catch { if token == revision { record(error, isPlayback: true) } }
                return true
            }
        }
        if !ad, abs(elapsed - lastSavedPosition) >= 15 { checkpointQueue() }
        if wasPaused != paused || wasBuffering != currentBuffering || wasAd != showingAd {
            CoreEventLog.info(
                "playback",
                "[\(provider.rawValue)] web state paused=\(paused) buffering=\(currentBuffering) ad=\(showingAd)"
            )
        }
        if wasAd == showingAd && !showingAd {
            updateCommandStates()
            publishMetadata(duration: duration, playing: !paused && !buffering,
                            interrupted: webInterrupted, force: forceLockScreen)
        }
        if !isChangingTrack, let action = webSync.reconcile(paused: providerPaused, buffering: buffering, ad: ad) {
            switch action {
            case .pause: await pauseWebAudioForSystem()
            case .resume: try? await transport(.play, automatic: true)
            }
        }
        return true
    }

    private func record(_ error: Error, isPlayback: Bool = false) {
        guard !Task.isCancelled, let failure = CoreProviderFailure.from(error) else { return }
        CoreEventLog.error(
            isPlayback ? "playback" : "signin",
            "[\(provider.rawValue)] recorded failure=\(CoreEventLog.describe(failure)) isPlayback=\(isPlayback)"
        )
        if failure == .signInRequired {
            tasks.signInCheck?.cancel()
            bindQueueAccount(nil)
            signInFailure = failure
            signInState = .needsSignIn
        }
        lastError = failure.errorDescription
        if isPlayback {
            playbackFailure = failure
            lastPlaybackError = failure.errorDescription
        }
    }
}

/// Owned by one selection. A late start or seek cannot override route loss.
struct WebPlaybackSync {
    enum Action: Equatable { case pause, resume }

    private var backgroundReads = 0
    private var wantsPlayback = true
    private var pending: Action?
    private(set) var interrupted = false
    var pauseRequired: Bool { pending == .pause }
    var stopForAd: Bool { pauseRequired && !wantsPlayback }

    mutating func requestRefresh() { backgroundReads = 3 }

    mutating func takeRead(inBackground: Bool) -> Bool {
        if backgroundReads > 0 {
            backgroundReads -= 1
            return true
        }
        return !inBackground
    }

    mutating func routeLost() {
        wantsPlayback = false
        pending = .pause
        requestRefresh()
    }

    mutating func userRequestedPlay(_ play: Bool) {
        wantsPlayback = play
        if !interrupted, play || pending == .resume { pending = nil }
    }

    mutating func beginInterruption() {
        interrupted = true
        pending = .pause
        requestRefresh()
    }

    mutating func endInterruption(mayResume: Bool) {
        guard interrupted else { return }
        interrupted = false
        wantsPlayback = mayResume && wantsPlayback
        pending = wantsPlayback ? .resume : .pause
        requestRefresh()
    }

    // Called only for a matching reading after the transport has settled.
    mutating func reconcile(paused: Bool, buffering: Bool, ad: Bool) -> Action? {
        if ad { return stopForAd ? .pause : nil }
        switch pending {
        case .pause:
            // An opening player can report paused before it actually starts.
            // Keep enforcing the pause until explicit Play or a new selection.
            return paused ? nil : .pause
        case .resume:
            guard !buffering else { return nil }
            pending = nil
            return paused ? .resume : nil
        case nil:
            if !buffering { wantsPlayback = !paused }
            return nil
        }
    }
}

// Keep cancellable task handles in a non-isolated owner so deallocation cancels
// active tasks cleanly under both Swift 5.10 strict concurrency and Swift 6.
private final class ServiceTasks {
    var signInCheck: Task<Void, Never>?
    var monitor: Task<Void, Never>?
    var webStart: Task<Void, Error>?
    var foregroundSync: Task<Void, Never>?

    deinit {
        webStart?.cancel()
        monitor?.cancel()
        foregroundSync?.cancel()
        signInCheck?.cancel()
    }
}

private final class CoreNotifications {
    private var tokens: [NSObjectProtocol] = []

    func add(_ token: NSObjectProtocol) {
        tokens.append(token)
    }

    func clear() {
        for token in tokens {
            NotificationCenter.default.removeObserver(token)
        }
        tokens.removeAll()
    }

    deinit {
        clear()
    }
}

// App-only logging bridge: no-op under Codex 30%'s standalone SwiftPM test target,
// forwards into Agy2's redacted AppLogStore inside the combined app target.
enum CoreEventLog {
    static func info(_ category: String, _ message: String) {
        #if !SWIFT_PACKAGE
        AstralDiagnosticsLog.log(categoryName: category, level: .info, message: message)
        #endif
    }

    static func warning(_ category: String, _ message: String) {
        #if !SWIFT_PACKAGE
        AstralDiagnosticsLog.log(categoryName: category, level: .warning, message: message)
        #endif
    }

    static func error(_ category: String, _ message: String) {
        #if !SWIFT_PACKAGE
        AstralDiagnosticsLog.log(categoryName: category, level: .error, message: message)
        #endif
    }

    static func playbackStart(provider: String, queue: AstralPlaybackQueue) -> String {
        let mode = queue.current?.authorizedURL == nil ? "web" : "native"
        return "[\(provider)] playback start mode=\(mode) index=\(queue.index ?? -1) count=\(queue.entries.count)"
    }

    static func safeURL(_ url: URL?) -> String {
        guard let url else { return "none" }
        if url.isFileURL { return "local file" }
        let host: String
        if #available(iOS 16.0, *) {
            host = url.host(percentEncoded: false) ?? "unknown"
        } else {
            host = url.host ?? "unknown"
        }
        // Even a path component or subdomain may contain a private identifier.
        switch host.lowercased() {
        case "open.spotify.com", "accounts.spotify.com", "music.youtube.com",
             "www.youtube.com", "accounts.google.com": return host.lowercased()
        default: return "external"
        }
    }

    static func describe(_ failure: CoreProviderFailure) -> String {
        switch failure {
        case .signInRequired: return "signInRequired"
        case .offline: return "offline"
        case .pageLoadFailed: return "pageLoadFailed"
        case .pageLoadTimedOut: return "pageLoadTimedOut"
        case .bridgeUnavailable: return "bridgeUnavailable"
        case .pageChanged: return "pageChanged"
        case .timedOut: return "timedOut"
        case .permissionDenied: return "permissionDenied"
        case .rateLimited: return "rateLimited"
        case .invalidRequest: return "invalidRequest"
        case .invalidResponse: return "invalidResponse"
        case .providerRejected: return "providerRejected"
        case .libraryUnavailable: return "libraryUnavailable"
        case .libraryBusy: return "libraryBusy"
        case .libraryChangeUnconfirmed: return "libraryChangeUnconfirmed"
        case .http(let status): return "http(\(status))"
        case .playback(let playbackFailure):
            switch playbackFailure {
            case .invalidIndex: return "playback.invalidIndex"
            case .unavailable: return "playback.unavailable"
            case .wrongProvider: return "playback.wrongProvider"
            case .busy: return "playback.busy"
            case .ended: return "playback.ended"
            case .loadingFailed: return "playback.loadingFailed"
            case .playerUnavailable: return "playback.playerUnavailable"
            }
        }
    }
}

// Claude's Contracts.swift is compiled into the app. The standalone SwiftPM
// harness contains just the core, so only this projection is app-specific.
#if !SWIFT_PACKAGE
extension AstralCoreService: CatalogService {
    var playback: PlaybackSnapshot? {
        switch reading {
        case .none:
            guard let current = queue.current else { return nil }
            return PlaybackSnapshot(trackID: current.song.uri, isPaused: true, isBuffering: false, isAd: false,
                                    position: pendingRestore ?? 0, duration: Double(current.song.milliseconds) / 1000)
        case .opening(let song):
            return PlaybackSnapshot(trackID: song.uri, isPaused: false, isBuffering: true, isAd: false,
                                    position: 0, duration: Double(song.milliseconds) / 1000)
        case .native(let state):
            return PlaybackSnapshot(trackID: state.song?.uri,
                                    isPaused: state.phase == .paused || state.phase == .interrupted,
                                    isBuffering: state.phase == .buffering, isAd: false,
                                    position: state.elapsed, duration: state.duration ?? 0)
        case .spotify(let state):
            var snapshot = PlaybackSnapshot(state)
            snapshot.isPaused = paused || webInterrupted
            snapshot.position = elapsed
            return snapshot
        case .youtube(let state):
            var snapshot = PlaybackSnapshot(state)
            snapshot.isPaused = paused || webInterrupted
            snapshot.position = elapsed
            return snapshot
        }
    }
}
#endif
