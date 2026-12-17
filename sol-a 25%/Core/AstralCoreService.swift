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
    @Published var radioBookmarks = RadioBookmarks()
    @Published public private(set) var activePlaybackSource: CorePlaybackSource?
    @Published public private(set) var episodeSpeed: Double = 1
    @Published public private(set) var streamingQuality: CoreStreamingQuality = .auto
    @Published public private(set) var qualityAccepted = false
    private let network = PlaybackNetwork()
    private var allowsProviderRecovery = false
    private var requestedSource: CorePlaybackSource = .automatic
    private var streamingNativeMedia = false
    private var lastWebReading = Date.distantPast
    private var finishedCurrentItem = false
    #if !SWIFT_PACKAGE
    private var settingsObservation: AnyCancellable?
    private let sponsorService = SponsorBlockService()
    @Published public private(set) var lastSponsorSkip: SponsorSkipEvent?
    public var onSponsorSkip: ((SponsorSkipEvent) -> Void)?
    private var sponsorController: SponsorBlockController?
    private var sponsorPlayer: EpisodeSponsorPlayer?
    #endif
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
    /// Round 4 Jam, Connect, profiles and Friend Activity (Spotify only; see CORE-R4-API.md).
    public private(set) lazy var social = CoreSocial(core: self)
    /// Set after a Spotify Connect transfer to another device. The remote device's playback is
    /// not mirrored: local playback stays stopped and nothing starts here until a transfer back
    /// to this device, `forgetRemotePlayback()`, `stop()` or an account change.
    @Published public private(set) var remotePlaybackDevice: CoreConnectDevice?
    /// Round 5 extension feed and playback hooks (see ROUND5-API-REQUESTS.md). Nil: no extensions.
    public var extensionHooks: (any CoreExtensionHooks)?
    public nonisolated let extensionNowPlaying = CoreExtensionNowPlaying()
    private var extensionPlayback = ExtensionPlaybackFeed()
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
    private(set) var endedProviderSession = false
    private(set) var revision = 0
    private var stateRequest = 0
    private var webActive = false
    private var webTransportInProgress = false
    private var pendingWebEnd = false
    private var isInBackground = false
    private var webSync = WebPlaybackSync()
    private var webInterrupted: Bool { webSync.interrupted }
    private(set) var routeRevision = 0
    private var controlsBound = false
    private var elapsed: TimeInterval = 0
    private var currentDuration: TimeInterval = 0
    private var currentBuffering = false
    @Published private var paused = true {
        didSet { if paused != oldValue, !isChangingTrack { extensionPlaying(!paused) } }
    }
    private var showingAd = false

    init(provider: ProviderPage.Site, dataStore: WKWebsiteDataStore? = nil,
         queueStore: any QueueCheckpointStore = DeviceQueueStore()) {
        self.queueStore = queueStore
        session = ProviderSession(site: provider, store: dataStore ?? .default())
        guest = provider == .spotify ? YouTubeMusicSession(dataStore: .nonPersistent(), anonymous: true) : nil
        #if !SWIFT_PACKAGE
        CoreMediaStorage.shared?.attach(self)
        settingsObservation = storageCoordinator?.settings.objectWillChange.sink { [weak self] _ in
            guard let self, !self.endedProviderSession, self.preferredQuality != self.streamingQuality else { return }
            self.scheduleQualityRefresh()
        }
        if case .spotify(let account) = session {
            account.matchImportedSong = { [weak self] uri, uid in self?.importedSong(spotifyLocalURI: uri, uid: uid) }
        }
        #endif
        network.observe { [weak self] in self?.scheduleQualityRefresh() }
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
            #if !SWIFT_PACKAGE
            self.observeListen(playing: state.phase == .playing)
            #endif
            if !song.isLiveRadio && (nowPaused || abs(self.elapsed - self.lastSavedPosition) >= 15) {
                self.checkpointQueue()
            }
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
            if self.player.state.phase == .idle, self.recoverNativePlayback() { return }
            self.record(error ?? PlaybackFailure.loadingFailed, isPlayback: true)
            if self.player.state.phase == .idle { self.suspendForRetry() }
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
        #if !SWIFT_PACKAGE
        settingsObservation = nil
        bindMediaAccount(nil)
        #endif
        accountIdentifier = nil
        radioBookmarks = RadioBookmarks()
        social.forget()
        remotePlaybackDevice = nil
        extensionHooks = nil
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
                    #if !SWIFT_PACKAGE
                    self.storageCoordinator?.libraryOutbox.attachSender(self.libraryOutboxSender)
                    #endif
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
        guard accountIdentifier != identifier else {
            #if !SWIFT_PACKAGE
            bindMediaAccount(identifier)
            #endif
            return
        }
        if accountIdentifier != nil {
            checkpointQueue()
            session.page.accountChanged()
            social.forget()
            remotePlaybackDevice = nil
            guest?.page.accountChanged()
            endPlayback()
            queue = AstralPlaybackQueue()
            requestedSource = .automatic
            pendingRestore = nil
        }
        accountIdentifier = identifier
        #if !SWIFT_PACKAGE
        bindMediaAccount(identifier)
        #endif
        radioBookmarks = RadioBookmarks.load(scope: accountScope)
        queueStorageFailed = false
        guard let owner = accountScope, !isChangingTrack, queue.entries.isEmpty else { return }
        do {
            guard let saved = try queueStore.load(owner: owner) else { return }
            let restored = try saved.restore(owner: owner)
            for entry in restored.entries where entry.song.playable { try sourceSession(for: entry).validate(entry) }
            pendingRestore = saved.seconds > 0 ? saved.seconds : nil
            requestedSource = saved.requestedSource ?? .automatic
            elapsed = saved.seconds
            lastSavedPosition = saved.seconds
            queue = restored
        } catch { queueStorageFailed = true }
    }

    public func checkpointQueue() {
        guard let owner = accountScope else { return }
        let position = pendingRestore ?? (showingAd ? lastSavedPosition : elapsed)
        if !finishedCurrentItem, !isOpening, !showingAd, reading != nil { saveEpisodeProgress(position) }
        do {
            let saved = QueueCheckpoint(queue: queue, owner: owner, elapsed: position, requestedSource: requestedSource)
            try queueStore.save(saved, owner: owner)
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

    func playQueue(_ entries: [AstralPlaybackQueue.Entry], startingAt index: Int = 0,
                   contextURI: String? = nil, initialPosition: TimeInterval? = nil) async throws {
        try await changeTrack {
            let resolved = entries.map { resolveImportedEntry($0) }
            var target = try AstralPlaybackQueue(resolved, startingAt: index)
            target.contextURI = contextURI
            target.repeatMode = queue.repeatMode
            target.autoplay = queue.autoplay
            if queue.shuffleMode != .off { target.setShuffle(.normal) }
            for entry in resolved where entry.song.playable && !entry.requiresDownload {
                try sourceSession(for: entry).validate(entry)
            }
            try await start(target, position: initialPosition)
        }
    }

    private func resolveImportedEntry(_ entry: AstralPlaybackQueue.Entry) -> AstralPlaybackQueue.Entry {
        #if !SWIFT_PACKAGE
        if !entry.requiresDownload, entry.authorizedURL == nil, entry.song.uri.hasPrefix("local:"),
           let url = importedURL(for: entry.song.uri) {
            return .init(entry.song, authorizedURL: url)
        }
        #endif
        return entry
    }

    public func enqueue(_ song: CatalogSong, authorizedURL: URL? = nil, playNext: Bool = false) throws {
        guard !endedProviderSession else { throw CancellationError() }
        guard !isChangingTrack else { throw PlaybackFailure.busy }
        let entry = resolveImportedEntry(.init(song, authorizedURL: authorizedURL))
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
        let smart = usable && provider == .spotify && queue.current?.song.uri.hasPrefix("spotify:track:") == true &&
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
        // The UI applies this preference on sign-in, before the first queue exists.
        if queue.entries.isEmpty {
            try Task.checkCancellation()
            guard !endedProviderSession else { throw CancellationError() }
            guard !isChangingTrack else { throw PlaybackFailure.busy }
        } else {
            try checkModeChange()
        }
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
        queue.autoplay && queue.current?.song.uri.hasPrefix("spotify:track:") == true &&
            queue.current?.authorizedURL == nil && queue.current?.requiresDownload == false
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

    public func setEpisodeSpeed(_ speed: Double) async throws {
        guard EpisodePlayback.validSpeed(speed), queue.current?.song.isPodcastEpisode == true,
              reading != nil, !isOpening, !showingAd, !currentBuffering else { throw PlaybackFailure.unavailable }
        guard !isChangingTrack, !webTransportInProgress else { throw PlaybackFailure.busy }
        let token = revision
        if webActive {
            guard case .spotify(let account) = playbackSession else { throw PlaybackFailure.wrongProvider }
            webTransportInProgress = true
            stateRequest += 1
            defer {
                if token == revision {
                    webTransportInProgress = false
                    webSync.requestRefresh()
                    if pendingWebEnd {
                        pendingWebEnd = false
                        trackEnded()
                    }
                }
            }
            try await account.setEpisodeSpeed(speed)
            guard token == revision else { throw CancellationError() }
        } else {
            try player.setEpisodeSpeed(speed)
        }
        episodeSpeed = speed
        publishCurrentReadingMetadata(force: true)
    }

    private var preferredQuality: CoreStreamingQuality {
        #if !SWIFT_PACKAGE
        guard let settings = storageCoordinator?.settings else { return .auto }
        return CoreStreamingQuality.resolve(setting: settings.streamingQuality(cellular: network.cellular).rawValue,
                                            dataSaver: settings.dataSaverEnabled)
        #else
        return .auto
        #endif
    }

    private func scheduleQualityRefresh() {
        tasks.quality?.cancel()
        tasks.quality = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.refreshStreamingQuality()
        }
    }

    /// Quality is best effort. A missing provider setting must never fail a start or a seek.
    public func refreshStreamingQuality() async {
        guard !Task.isCancelled, !endedProviderSession else { return }
        let quality = preferredQuality
        streamingQuality = quality
        if !webActive {
            player.setQuality(quality)
            qualityAccepted = streamingNativeMedia
            return
        }
        guard case .spotify(let account) = playbackSession else { qualityAccepted = false; return }
        let token = revision
        let accepted = (try? await account.setQuality(quality)) == true
        guard token == revision, !Task.isCancelled, quality == streamingQuality else { return }
        qualityAccepted = accepted
    }

    public func togglePlayPause() async throws {
        if paused || reading == nil { try await resume() } else { try await pause() }
    }

    public func resume() async throws {
        if reading == nil {
            guard let index = queue.resumeIndex else { throw PlaybackFailure.ended }
            try await changeTrack { try await start(queue.selecting(index), source: requestedSource) }
        } else {
            try await transport(.play)
        }
    }

    public func seek(to seconds: TimeInterval) async throws {
        guard queue.current?.song.isLiveRadio != true else { throw PlaybackFailure.unavailable }
        guard seconds.isFinite, seconds >= 0, seconds <= Double(Int32.max) else { throw PlaybackFailure.unavailable }
        if reading == nil, let current = queue.current {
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
        saveOutgoingEpisode()
        session.page.invalidateRequests()
        guest?.page.invalidateRequests()
        playbackFailure = nil
        lastPlaybackError = nil
        endPlayback()
        remotePlaybackDevice = nil
        queue = AstralPlaybackQueue()
        requestedSource = .automatic
        pendingRestore = nil
        checkpointQueue()
    }

    private func changeTrack(_ operation: @MainActor () async throws -> Void) async throws {
        guard !endedProviderSession else { throw CancellationError() }
        // Every start, explicit or automatic (next, radio, recovery, source switch), passes here.
        // Thrown before `record`, which would show it as a provider rejection.
        if let remote = remotePlaybackDevice { throw SocialFailure.unsupported(Self.remoteRefusal(remote)) }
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

    private func choices(for entry: AstralPlaybackQueue.Entry) -> PlaybackChoices {
        let providerEntry = AstralPlaybackQueue.Entry(entry.song)
        let canUseProvider = (try? sourceSession(for: providerEntry).validate(providerEntry)) != nil
        #if !SWIFT_PACKAGE
        let downloaded = indexedTrack(for: entry.song) != nil
        #else
        let downloaded = false
        #endif
        return PlaybackChoices(authorized: entry.authorizedURL != nil, download: downloaded, provider: canUseProvider)
    }

    public var availablePlaybackSources: [CorePlaybackSource] {
        guard let entry = queue.current else { return [] }
        let supported = choices(for: entry)
        let sources: [CorePlaybackSource] = [.automatic, .provider, .download, .authorized]
        return sources.filter { (try? supported.select($0, requiresDownload: entry.requiresDownload)) != nil }
    }

    /// An explicit selection keeps the same queue occurrence and position. Never silently
    /// replace a user-selected download or file with a network stream.
    public func selectPlaybackSource(_ source: CorePlaybackSource) async throws {
        try await changeTrack {
            guard let entry = queue.current, !webInterrupted, !webSync.pauseRequired else {
                throw PlaybackFailure.unavailable
            }
            let supported = choices(for: entry)
            let selected = try supported.select(source, requiresDownload: entry.requiresDownload)
            if selected == activePlaybackSource {
                requestedSource = source
                allowsProviderRecovery = supported.canRecoverToProvider(requested: source, selected: selected,
                                                                        requiresDownload: entry.requiresDownload)
                checkpointQueue()
                return
            }
            if paused || reading == nil {
                // Changing the route while paused must not start audio. Re-resolve on Play.
                let position = pendingRestore ?? elapsed
                endPlayback()
                pendingRestore = position > 0 ? position : nil
                requestedSource = source
                checkpointQueue()
                return
            }
            try await start(queue, source: source, position: pendingRestore ?? elapsed)
        }
    }

    private func start(_ target: AstralPlaybackQueue, source: CorePlaybackSource = .automatic,
                       position: TimeInterval? = nil) async throws {
        guard let entry = target.current else { throw PlaybackFailure.invalidIndex }
        let supported = choices(for: entry)
        let selected = try supported.select(source, requiresDownload: entry.requiresDownload)
        let mayRecover = supported.canRecoverToProvider(requested: source, selected: selected,
                                                       requiresDownload: entry.requiresDownload)
        var media: NativeMedia?
        if selected == .authorized, let url = entry.authorizedURL {
            media = try NativeMedia(url: url)
        } else if selected == .download {
            #if !SWIFT_PACKAGE
            do {
                guard let track = indexedTrack(for: entry.song), let storage = boundMediaStorage else {
                    throw PlaybackFailure.unavailable
                }
                media = try storage.media(for: track)
            } catch {
                guard mayRecover else { throw PlaybackFailure.unavailable }
            }
            #else
            throw PlaybackFailure.unavailable
            #endif
        }
        if let media {
            if webActive {
                let before = revision
                let route = routeRevision
                let page = playbackSession.page
                page.pauseMedia()
                try await page.waitForMediaPause()
                try Task.checkCancellation()
                guard before == revision, route == routeRevision else { throw CancellationError() }
            }
            requestedSource = source
            try startNative(target, song: entry.song, media: media, source: selected,
                            position: position, mayRecover: mayRecover)
            return
        }

        let providerEntry = AstralPlaybackQueue.Entry(entry.song)
        let session = sourceSession(for: providerEntry)
        try session.validate(providerEntry)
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
        requestedSource = source
        begin(target, source: .provider, position: position)
        CoreEventLog.info(
            "playback",
            CoreEventLog.playbackStart(provider: session.page.site.rawValue, queue: target, source: .provider)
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
            scheduleQualityRefresh()
        } catch {
            guard token == revision else { throw CancellationError() }
            let failure = CoreProviderFailure.from(error)
            let uncertain = failure == nil || failure == .timedOut || failure == .providerRejected ||
                failure == .playback(.loadingFailed)
            let resumeAt = pendingRestore
            endPlayback(discardPendingPlay: uncertain)
            pendingRestore = resumeAt
            if session.page === guest?.page, failure == .signInRequired { throw PlaybackFailure.playerUnavailable }
            throw error
        }
    }

    private func startNative(_ target: AstralPlaybackQueue, song: CatalogSong, media: NativeMedia,
                             source: CorePlaybackSource, position: TimeInterval?, mayRecover: Bool) throws {
        begin(target, source: source, position: position)
        allowsProviderRecovery = mayRecover
        CoreEventLog.info(
            "playback",
            CoreEventLog.playbackStart(provider: provider.rawValue, queue: target, source: source)
        )
        let resumeAt = pendingRestore ?? 0
        do {
            pendingRestore = nil
            streamingQuality = preferredQuality
            streamingNativeMedia = media.streaming
            try player.play(song, media: media, position: resumeAt, quality: streamingQuality)
            qualityAccepted = media.streaming
            updateQueueControls()
        } catch {
            endPlayback()
            pendingRestore = resumeAt > 0 ? resumeAt : nil
            throw error
        }
    }

    private func recoverNativePlayback() -> Bool {
        guard allowsProviderRecovery, !paused, !isChangingTrack, !endedProviderSession,
              activePlaybackSource == .download, let entry = queue.current, !entry.requiresDownload else { return false }
        let position = elapsed
        let route = routeRevision
        endPlayback()
        pendingRestore = position > 0 ? position : nil
        let token = revision
        Task { @MainActor [weak self] in
            guard let self, self.revision == token, self.routeRevision == route,
                  self.queue.current == entry, !self.isChangingTrack else { return }
            do {
                try await self.changeTrack {
                    try await self.start(self.queue, source: .provider, position: self.pendingRestore)
                }
            } catch {
                // changeTrack already publishes the failure. No second fallback or repeated play.
            }
        }
        return true
    }

    private func clearPlaybackHooks() {
        tasks.quality?.cancel()
        tasks.quality = nil
        streamingNativeMedia = false
        qualityAccepted = false
        allowsProviderRecovery = false
        episodeSpeed = 1
        lastWebReading = .distantPast
        #if !SWIFT_PACKAGE
        boundMediaStorage?.coordinator.listenBridge.stop()
        tasks.sponsor?.cancel()
        tasks.sponsor = nil
        sponsorPlayer = nil
        sponsorController = nil
        lastSponsorSkip = nil
        #endif
    }

    private func saveOutgoingEpisode() {
        guard reading != nil, !finishedCurrentItem, !isOpening, !showingAd else { return }
        saveEpisodeProgress(pendingRestore ?? elapsed)
    }

    private func begin(_ target: AstralPlaybackQueue, source: CorePlaybackSource, position: TimeInterval?) {
        let outgoing = queue.current?.song
        let outgoingAt = elapsed
        saveOutgoingEpisode()
        finishedCurrentItem = false
        let before = queue.index.flatMap { queue.occurrenceID(at: $0) }
        let after = target.index.flatMap { target.occurrenceID(at: $0) }
        if before != after { pendingRestore = nil }
        if let position { pendingRestore = position }
        revision += 1
        clearPlaybackHooks()
        tasks.monitor?.cancel()
        tasks.monitor = nil
        tasks.foregroundSync?.cancel()
        tasks.foregroundSync = nil
        if webActive {
            // Skipping page.stopMedia() when staying on the Spotify web player avoids
            // async WKWebView.pauseAllMediaPlayback racing with the next track's start.
            let session = playbackSession
            let stayingOnSpotifyWeb = session.page.site == .spotify && source == .provider &&
                target.current?.song.source == .spotify
            if stayingOnSpotifyWeb {
                session.clearSelection()
            } else {
                session.stop()
            }
            if source != .provider {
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
        activePlaybackSource = source
        reading = target.current.map { .opening($0.song) }
        elapsed = 0
        currentDuration = target.current.map { Double($0.song.milliseconds) / 1000 } ?? 0
        currentBuffering = true
        paused = false
        showingAd = false
        #if !SWIFT_PACKAGE
        if let song = target.current?.song {
            if song.isPodcastEpisode { startSponsorLoop(uri: song.uri) }
        }
        #endif
        extensionStarted(outgoing: outgoing, at: outgoingAt)
        checkpointQueue()
    }

    private func endPlayback(discardPendingPlay: Bool = false) {
        if reading != nil || webActive {
            CoreEventLog.info("playback", "[\(provider.rawValue)] playback ended discardPendingPlay=\(discardPendingPlay)")
        }
        extensionEnded(finished: false)
        revision += 1
        clearPlaybackHooks()
        activePlaybackSource = nil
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
        guard !isChangingTrack, !finishedCurrentItem else { return }
        finishedCurrentItem = true
        extensionEnded(finished: true)
        saveEpisodeProgress(0)
        #if !SWIFT_PACKAGE
        boundMediaStorage?.coordinator.listenBridge.trackEnded()
        #endif
        if webActive && webSync.pauseRequired {
            endPlayback()
            return
        }
        CoreEventLog.info("playback", "[\(provider.rawValue)] track ended hasNext=\(queue.nextIndex != nil)")
        guard queue.automaticIndex != nil else {
            if canContinueRadio {
                let token = revision
                Task { @MainActor [weak self] in
                    guard let self, token == self.revision, !self.isChangingTrack else { return }
                    if self.webSync.pauseRequired { self.endPlayback(); return }
                    if let index = self.queue.automaticIndex {
                        do { try await self.select(at: index) }
                        catch { if token == self.revision { self.endPlayback() } }
                        return
                    }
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
        let token = revision
        let route = routeRevision
        Task { @MainActor [weak self] in
            guard let self, token == self.revision, !self.isChangingTrack else { return }
            guard route == self.routeRevision, !self.webSync.pauseRequired,
                  let index = self.queue.automaticIndex else {
                self.endPlayback()
                return
            }
            do { try await self.select(at: index) }
            catch {
                if token == self.revision { self.endPlayback() }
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
                #if !SWIFT_PACKAGE
                observeListen(playing: !paused && !currentBuffering && !webInterrupted)
                #endif
                if paused { checkpointQueue() }
            } else {
                switch action {
                case .play: try player.resume()
                case .pause: player.pause()
                case .seek(let seconds):
                    try await player.seekAndWait(to: seconds)
                    guard token == revision, !Task.isCancelled else { throw CancellationError() }
                    elapsed = player.state.elapsed
                    checkpointQueue()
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
        let canSeek = ready && !currentBuffering && effectiveDuration > 0 && queue.current?.song.isLiveRadio != true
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
                         interrupted: interrupted, force: force, rate: episodeSpeed)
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
        let resetToken = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.endedProviderSession else { return }
                self.routeRevision &+= 1
                if self.reading != nil {
                    self.suspendForRetry()
                }
                self.player.resetMediaServices()
            }
        }
        notifications.add(resetToken)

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
                guard let self else { return }
                if type == .began { self.routeRevision &+= 1 }
                guard self.webActive else { return }
                switch type {
                case .began:
                    CoreEventLog.info("playback", "[\(self.provider.rawValue)] web audio interruption began")
                    self.stateRequest += 1
                    self.webSync.beginInterruption()
                    self.paused = true
                    #if !SWIFT_PACKAGE
                    self.observeListen(playing: false)
                    #endif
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
                       (self.webSync.takeRead(inBackground: background) || self.queue.current?.song.isPodcastEpisode == true) {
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
                            if self.revision == token { self.suspendForRetry() }
                            return
                        }
                    }
                }
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
            }
        }
    }

    /// Keep a cue for the next explicit Play, including when a web command's outcome
    /// is uncertain. An ad timestamp must never become the content position.
    private func suspendForRetry() {
        let position = pendingRestore ?? (showingAd ? lastSavedPosition : elapsed)
        checkpointQueue()
        endPlayback()
        pendingRestore = queue.current?.song.isLiveRadio == false && position > 0 ? position : nil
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
                if song.isPodcastEpisode, !state.ad, EpisodePlayback.validSpeed(state.speed), episodeSpeed != state.speed {
                    episodeSpeed = state.speed
                }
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
        lastWebReading = Date()
        #if !SWIFT_PACKAGE
        observeListen(playing: !ad && !nowPaused && !buffering)
        #endif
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

    #if !SWIFT_PACKAGE
    private func observeListen(playing: Bool) {
        guard let bridge = boundMediaStorage?.coordinator.listenBridge, let song = queue.current?.song,
              let index = queue.index, let source = activePlaybackSource else { return }
        let origin: ListenSource
        switch source {
        case .download: origin = .download
        case .provider: origin = song.source == .youtubeMusic ? .youtubeMusic : .spotify
        default: origin = .local
        }
        bridge.observe(PlaybackListenEvent(trackKey: song.uri, occurrenceId: queue.occurrenceID(at: index)?.uuidString,
            title: song.title, artist: song.artists.joined(separator: ", "), album: song.albumTitle,
            source: origin, artists: song.artists, isPlaying: playing, isAd: showingAd,
            isPodcastEpisode: song.isPodcastEpisode, positionMs: EpisodePlayback.milliseconds(elapsed),
            durationMs: EpisodePlayback.milliseconds(currentDuration)))
    }

    private var sponsorCategories: Set<String> {
        guard network.online, activePlaybackSource != .download, let settings = boundMediaStorage?.coordinator.settings,
              !settings.dataSaverEnabled else { return [] }
        return settings.sponsorBlock.activeCategories
    }

    private var canSkipSponsor: Bool {
        guard !finishedCurrentItem, !isChangingTrack, !webTransportInProgress, !isOpening, !showingAd, !currentBuffering,
              !paused, !webInterrupted, !webSync.pauseRequired, pendingRestore == nil,
              !sponsorCategories.isEmpty else { return false }
        if webActive { return Date().timeIntervalSince(lastWebReading) < 2.5 }
        return player.state.phase == .playing
    }

    private func startSponsorLoop(uri: String) {
        let token = revision
        let adapter = EpisodeSponsorPlayer()
        adapter.uri = { [weak self] in
            guard let self, self.revision == token, self.queue.current?.song.uri == uri else { return "" }
            return uri
        }
        adapter.position = { [weak self] in EpisodePlayback.milliseconds(self?.elapsed ?? 0) }
        adapter.duration = { [weak self] in EpisodePlayback.milliseconds(self?.currentDuration ?? 0) }
        adapter.playing = { [weak self] in self?.canSkipSponsor == true }
        adapter.mute = { [weak self] muted in
            guard let self, self.revision == token, !self.webActive else { return }
            self.player.setSponsorMuted(muted)
        }
        let controller = SponsorBlockController(service: sponsorService, player: adapter) { [weak self] in
            SponsorBlockConfig(categories: self?.sponsorCategories ?? [], mode: .skip)
        }
        sponsorPlayer = adapter
        sponsorController = controller
        tasks.sponsor = Task { @MainActor [weak self] in
            while !Task.isCancelled, self?.revision == token {
                let delay = await controller.tick()
                guard !Task.isCancelled, self?.revision == token else { return }
                if let target = adapter.takeSeek(), let event = controller.lastSkip, target == event.toMs,
                   let self, self.canSkipSponsor, self.sponsorCategories.contains(event.segment.category) {
                    do {
                        try await self.seek(to: Double(target) / 1_000)
                        guard self.revision == token, !Task.isCancelled else { return }
                        self.lastSponsorSkip = event
                        self.onSponsorSkip?(event)
                    } catch {
                        // Never advertise Undo for an unconfirmed skip or stop the transport on lookup failure.
                        controller.lastSkip = nil
                    }
                }
                do { try await Task.sleep(nanoseconds: UInt64(max(1, delay)) * 1_000_000) }
                catch { return }
            }
        }
    }

    public func undoSponsorSkip(_ event: SponsorSkipEvent) {
        guard event == lastSponsorSkip, let controller = sponsorController, event == controller.lastSkip,
              !isChangingTrack, !showingAd, !webTransportInProgress else { return }
        let token = revision
        controller.undo(event)
        guard let target = sponsorPlayer?.takeSeek() else { return }
        lastSponsorSkip = nil
        Task { @MainActor [weak self] in
            guard let self, self.revision == token else { return }
            try? await self.seek(to: Double(target) / 1_000)
        }
    }
    #endif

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

// MARK: - Round 5: Connect hand-off and extension hooks

extension AstralCoreService {
    static func remoteRefusal(_ device: CoreConnectDevice) -> String {
        "Playing on \(device.name). Transfer playback back to this device to play here."
    }

    /// Called once the page confirmed a Connect transfer. To another device: stop the local
    /// page, its monitor, track-end advance and the lock-screen commands, and keep the queue
    /// and position. To this device: allow local starts again.
    func connectTransferred(to id: String, device: CoreConnectDevice?) {
        if device?.isLocal == true {
            remotePlaybackDevice = nil
            return
        }
        let position = elapsed
        endPlayback()
        pendingRestore = position > 0 ? position : pendingRestore
        // Unknown ids count as remote: starting here could fight the device that now plays.
        remotePlaybackDevice = device ?? CoreConnectDevice(id: id, name: "another device", type: "unknown",
                                                           isActive: true, isLocal: false, volume: nil)
        checkpointQueue()
    }

    /// The person chose to play here anyway (for example the page lists no device for this phone).
    public func forgetRemotePlayback() {
        remotePlaybackDevice = nil
    }

    /// `myspoti.player.*` from an extension. Refused like any other start while a remote device plays.
    public func performExtensionControl(_ action: String, argumentMs: Int64?) async -> Bool {
        guard !endedProviderSession, let control = ExtensionControl(action: action, argumentMs: argumentMs) else {
            return false
        }
        do {
            switch control {
            case .play: try await resume()
            case .pause: try await pause()
            case .next: try await next()
            case .previous: try await previous()
            case .seek(let seconds): try await seek(to: seconds)
            }
            return true
        } catch {
            return false
        }
    }

    /// Every extension's Home blocks, checked by Core. One bad or slow extension never hides the others.
    public func extensionHomeFeed() async -> [CoreExtensionFeed] {
        guard let hooks = extensionHooks, !endedProviderSession else { return [] }
        let answers = await hooks.homeAnswers()
        return answers.map { (answer: CoreExtensionAnswer) -> CoreExtensionFeed in
            if let problem = answer.problem {
                CoreEventLog.warning("extensions", "home hook failed for one extension")
                return CoreExtensionFeed(extensionID: answer.extensionID, name: answer.name, sections: [], problem: problem)
            }
            do {
                let sections = try answer.json.map(ExtensionBlocks.home) ?? []
                return CoreExtensionFeed(extensionID: answer.extensionID, name: answer.name, sections: sections, problem: nil)
            } catch {
                return CoreExtensionFeed(extensionID: answer.extensionID, name: answer.name, sections: [],
                                         problem: error.localizedDescription)
            }
        }
    }

    private func extensionStarted(outgoing: CatalogSong?, at outgoingSeconds: TimeInterval) {
        guard let entry = queue.current, let key = queue.index.flatMap({ queue.occurrenceID(at: $0) }) else { return }
        let origin = ExtensionPayload.origin(entry.song, source: activePlaybackSource)
        extensionNowPlaying.update(ExtensionPayload.trackEvent(entry.song, origin: origin))
        let events = extensionPlayback.start(key.uuidString)
        guard !events.isEmpty, let hooks = extensionHooks else { return }
        for event in events {
            if event.type == "start" {
                hooks.emit(.track, payloadJSON: ExtensionPayload.trackEvent(entry.song, origin: origin))
                sendPlayback(event, song: entry.song, seconds: 0, hooks: hooks)
            } else if let outgoing {
                sendPlayback(event, song: outgoing, seconds: outgoingSeconds, hooks: hooks)
            }
        }
    }

    private func extensionPlaying(_ playing: Bool) {
        let events = extensionPlayback.setPlaying(playing)
        guard let hooks = extensionHooks, let song = queue.current?.song else { return }
        for event in events { sendPlayback(event, song: song, seconds: elapsed, hooks: hooks) }
    }

    private func extensionEnded(finished: Bool) {
        let events = extensionPlayback.end(finished: finished)
        guard !events.isEmpty else { return }
        extensionNowPlaying.update(nil)
        guard let hooks = extensionHooks, let song = queue.current?.song else { return }
        for event in events { sendPlayback(event, song: song, seconds: elapsed, hooks: hooks) }
    }

    private func sendPlayback(_ event: ExtensionPlaybackFeed.Event, song: CatalogSong, seconds: TimeInterval,
                              hooks: any CoreExtensionHooks) {
        let ms = seconds.isFinite ? Int64(max(0, seconds) * 1000) : 0
        hooks.emit(.playback, payloadJSON: ExtensionPayload.playbackEvent(
            event, song: song, positionMs: ms, timestampMs: Int64(Date().timeIntervalSince1970 * 1000),
            local: !webActive, origin: ExtensionPayload.origin(song, source: activePlaybackSource),
            contextURI: queue.contextURI, shuffle: queue.shuffleMode != .off))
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
    var sponsor: Task<Void, Never>?
    var quality: Task<Void, Never>?
    var signInCheck: Task<Void, Never>?
    var monitor: Task<Void, Never>?
    var webStart: Task<Void, Error>?
    var foregroundSync: Task<Void, Never>?

    deinit {
        sponsor?.cancel()
        quality?.cancel()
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

// App-only logging bridge: no-op under sol-a 25%'s standalone SwiftPM test target,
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

    static func playbackStart(provider: String, queue: AstralPlaybackQueue, source: CorePlaybackSource? = nil) -> String {
        let native = source.map { $0 == .download || $0 == .authorized }
            ?? (queue.current?.authorizedURL != nil || queue.current?.requiresDownload == true)
        let mode = native ? "native" : "web"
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
/// SponsorBlockPlayer has synchronous, nonisolated requirements. Only the main-actor
/// controller above owns this adapter. Stage seeks so their success gates the UI event.
private final class EpisodeSponsorPlayer: SponsorBlockPlayer {
    var uri: () -> String = { "" }
    var position: () -> Int64 = { 0 }
    var duration: () -> Int64 = { 0 }
    var playing: () -> Bool = { false }
    var mute: (Bool) -> Void = { _ in }
    private var pendingSeek: Int64?
    var currentURI: String { uri() }
    var positionMs: Int64 { position() }
    var durationMs: Int64 { duration() }
    var isPlayingContent: Bool { playing() }
    func seek(toMs target: Int64) { pendingSeek = target }
    func takeSeek() -> Int64? {
        defer { pendingSeek = nil }
        return pendingSeek
    }
    func setSponsorMuted(_ muted: Bool) { mute(muted) }
}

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
