// SPDX-License-Identifier: GPL-3.0-only
#if !SWIFT_PACKAGE
import AVFoundation
import Combine
import Foundation
import UniformTypeIdentifiers

extension AstralStorageCoordinator {
    func importedAudioURL(for track: ImportedAudioTrack) -> URL? {
        guard MediaAddress.bareID(track.playKey) == track.id,
              let file = localAudio.fileURL(for: track), file.lastPathComponent == track.storedFilename else { return nil }
        return MediaAddress.managedFile(file, in: directories.localAudioDir, id: track.id)
    }
}

/// The AVURLAsset holds its delegate weakly. NativeMedia retains it for this item's lifetime.
/// All reads, including seeks, are serialized on this loader's private queue.
private final class OfflineAudioLoader: NSObject, AVAssetResourceLoaderDelegate {
    let queue = DispatchQueue(label: "Astral.OfflineAudio")
    private let reader: OfflineEncryptedFileReader
    private let contentType: String

    init(reader: OfflineEncryptedFileReader, contentType: String) {
        self.reader = reader
        self.contentType = contentType
        super.init()
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        do {
            let size = Int64(reader.plaintextLength)
            if let info = request.contentInformationRequest {
                info.contentType = contentType
                info.contentLength = size
                info.isByteRangeAccessSupported = true
            }
            if let data = request.dataRequest {
                var offset = max(data.requestedOffset, data.currentOffset)
                guard data.requestedOffset >= 0, offset <= size, data.requestedLength >= 0 else {
                    throw PlaybackFailure.loadingFailed
                }
                let length = min(size - data.requestedOffset, Int64(data.requestedLength))
                let end = data.requestsAllDataToEndOfResource ? size : data.requestedOffset + length
                while offset < end && !request.isCancelled {
                    let bytes = try reader.read(atOffset: UInt64(offset), length: Int(min(end - offset, 128 * 1024)))
                    guard !bytes.isEmpty else { throw PlaybackFailure.loadingFailed }
                    data.respond(with: bytes)
                    offset += Int64(bytes.count)
                }
            }
            if !request.isCancelled { request.finishLoading() }
        } catch {
            if !request.isCancelled { request.finishLoading(with: PlaybackFailure.loadingFailed) }
        }
        return true
    }
}

/// One coordinator and one manager for the process. A discarded web session cannot
/// see a subsequent account's downloads, or park its folder with a late callback.
@MainActor
final class CoreMediaStorage {
    static let shared: CoreMediaStorage? = {
        do { return try CoreMediaStorage(coordinator: AstralStorageCoordinator.makeDefault()) }
        catch {
            CoreEventLog.error("playback", "Persistent media storage unavailable")
            return nil
        }
    }()

    let coordinator: AstralStorageCoordinator
    let permissions: DownloadPermissions
    let manager: OfflineDownloadManager
    let lyrics: LyricsCoordinator
    private let network = PlaybackNetwork()
    private var jobsObservation: AnyCancellable?
    private var completed = Set<String>()
    private var prefetches: [String: Task<Void, Never>] = [:]
    private let crypto = OfflineCrypto()
    private weak var owner: AstralCoreService?
    private var ready = false

    // makeDefault() has already loaded the persistent indexes.
    init(coordinator: AstralStorageCoordinator) {
        self.coordinator = coordinator
        let settings = coordinator.settings
        let dirs = coordinator.directories
        let connection = network
        lyrics = LyricsCoordinator(localStore: LocalLyricsStore(directory: dirs.localLyricsDir),
            diskCache: LyricsDiskCache(directory: dirs.lyricsCacheDir),
            isOffline: { !connection.online || settings.dataSaverEnabled },
            preferWordSync: { settings.lyricsWordSync })
        permissions = DownloadPermissions(coordinator: coordinator)
        manager = OfflineDownloadManager(store: coordinator.offlineTracks, crypto: crypto,
                                         fetcher: CoreOfflineFetcher(permissions: permissions))
        network.observe {}
        jobsObservation = manager.$jobs.sink { [weak self] jobs in
            self?.downloadsChanged(jobs)
        }
        // Restore the persisted partition exactly once. Confirming the same identity
        // after web sign-in must not cancel a transfer that resumed at launch.
        restorePartition(coordinator.activeAccount)
    }

    private var hasOfflineOwner: Bool {
        let marker = coordinator.offlineTracks.rootDir.appendingPathComponent("owner")
        return FileManager.default.fileExists(atPath: marker.path)
    }

    func attach(_ service: AstralCoreService) {
        if let previous = owner, previous !== service { previous.endProviderSession() }
        owner = service
    }

    func owns(_ service: AstralCoreService) -> Bool { owner === service && !service.endedProviderSession }

    private func downloadsChanged(_ jobs: [OfflineDownloadJob]) {
        let finished = jobs.filter { $0.state == .done }
        permissions.retainPending(Set(jobs.filter { $0.state != .done }.map(\.id)))
        let prior = completed
        completed = Set(finished.map(\.id))
        guard coordinator.settings.lyricsOfflineDownload, coordinator.activeAccount != nil else { return }
        for job in finished where !prior.contains(job.id) && job.accountKey == coordinator.activeAccount?.storageKey {
            guard let track = coordinator.offlineTracks.track(for: job.id), !track.isEpisode else { continue }
            let query = LyricsTrackQuery(trackId: track.providerId ?? "astral:offline:" + job.id,
                title: track.title, artist: track.artist, album: track.album, durationMs: track.durationMs)
            prefetches[job.id]?.cancel()
            prefetches[job.id] = Task { @MainActor [weak self, lyrics] in
                guard !Task.isCancelled, self?.coordinator.activeAccount?.storageKey == job.accountKey else { return }
                _ = await lyrics.prefetchForOffline(query: query)
                if !Task.isCancelled { self?.prefetches[job.id] = nil }
            }
        }
    }

    func bind(_ service: AstralCoreService, account: AstralAccountScope?) {
        guard owner === service else { return }
        if ready, coordinator.activeAccount == account, manager.accountKey == account?.storageKey { return }
        restorePartition(account)
    }

    private func restorePartition(_ account: AstralAccountScope?) {
        ready = false
        prefetches.values.forEach { $0.cancel() }
        prefetches.removeAll()
        permissions.reset()
        crypto.clearCachedKey()
        coordinator.libraryOutbox.attachSender(nil)
        manager.accountWillChange()
        if let account {
            let report = coordinator.activateAccount(account)
            guard report.offlineClaimResult == .ready else {
                CoreEventLog.error("playback", "Offline account folder unavailable")
                return
            }
        } else {
            if coordinator.activeAccount != nil { coordinator.signOut() }
            // A failed park leaves the previous owner's marker. Keep jobs suspended in that case.
            guard !hasOfflineOwner else { return }
        }
        manager.restore(accountKey: coordinator.activeAccount?.storageKey)
        ready = true
    }

    func isBound(to service: AstralCoreService) -> Bool {
        guard owner === service, ready, let account = coordinator.activeAccount else { return false }
        return account.accountId == service.accountIdentifier &&
            account.provider == (service.provider == .spotify ? .spotify : .youtubeMusic) &&
            manager.accountKey == account.storageKey
    }

    func media(for track: OfflineTrack) throws -> NativeMedia {
        let store = coordinator.offlineTracks
        let file = store.audioFileURL(for: track)
        let ext = file.pathExtension.lowercased()
        guard file.lastPathComponent == track.file, AuthorizedAudio.formats.contains(ext),
              file.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL.path ==
                store.audioDir.resolvingSymlinksInPath().standardizedFileURL.path,
              let type = UTType(filenameExtension: ext),
              let address = URL(string: "astral-offline://audio/\(UUID().uuidString).\(ext)") else {
            throw PlaybackFailure.unavailable
        }
        // Fail closed on damaged headers. Never feed an encrypted file directly to AVPlayer.
        let reader = try crypto.openReader(fileURL: file)
        guard reader.plaintextLength > 0 else { throw PlaybackFailure.loadingFailed }
        let loader = OfflineAudioLoader(reader: reader, contentType: type.identifier)
        let asset = AVURLAsset(url: address)
        asset.resourceLoader.setDelegate(loader, queue: loader.queue)
        return NativeMedia(asset: asset, owner: loader)
    }
}

extension AstralCoreService {
    var boundMediaStorage: CoreMediaStorage? {
        guard let storage = CoreMediaStorage.shared, storage.isBound(to: self) else { return nil }
        return storage
    }

    public static var sharedStorageCoordinator: AstralStorageCoordinator? { CoreMediaStorage.shared?.coordinator }
    public static var sharedLyricsCoordinator: LyricsCoordinator? { CoreMediaStorage.shared?.lyrics }

    // SessionStore attaches UI observers immediately after constructing Core. Give them the
    // stable objects now. Jobs and playback lookups below still require a confirmed owner.
    private var attachedStorage: CoreMediaStorage? {
        guard let storage = CoreMediaStorage.shared, storage.owns(self) else { return nil }
        return storage
    }
    public var storageCoordinator: AstralStorageCoordinator? { attachedStorage?.coordinator }
    public var downloadManager: OfflineDownloadManager? { attachedStorage?.manager }

    func bindMediaAccount(_ identifier: String?) {
        let account = identifier.flatMap {
            AstralAccountScope(provider: provider == .spotify ? .spotify : .youtubeMusic, accountId: $0)
        }
        CoreMediaStorage.shared?.bind(self, account: account)
    }

    @discardableResult
    public func enqueueAuthorizedDownload(for song: CatalogSong, url: URL, quality: DownloadQuality,
                                          fileExtension: String) throws -> Int {
        guard let storage = boundMediaStorage, song.playable, let id = MediaAddress.bareID(song.uri) else {
            throw PlaybackFailure.unavailable
        }
        let grant = try AuthorizedAudio(uri: song.uri, url: url, quality: quality.rawValue, fileExtension: fileExtension)
        let request = OfflineDownloadRequest(trackId: id, title: song.title, artist: song.artists.joined(separator: ", "),
            album: song.albumTitle, durationMs: song.milliseconds, quality: quality.rawValue)
        let added = storage.manager.enqueue([request])
        // The manager's tasks run on the main actor after this synchronous method returns.
        if added > 0 { storage.permissions.register(grant, id: id) }
        return added
    }

    func indexedTrack(for song: CatalogSong) -> OfflineTrack? {
        guard let id = MediaAddress.bareID(song.uri), let track = boundMediaStorage?.coordinator.offlineTracks.track(for: id),
              track.isEpisode == song.isPodcastEpisode || song.uri == "astral:offline:" + id else { return nil }
        // A bare ID alone is insufficient to substitute a download during provider playback.
        guard track.providerId == song.uri || song.uri == "astral:offline:" + id else { return nil }
        return track
    }

    public func playDownloadedTrack(_ trackId: String) async throws {
        guard let track = boundMediaStorage?.coordinator.offlineTracks.track(for: trackId),
              MediaAddress.bareID("astral:offline:" + trackId) == trackId else { throw PlaybackFailure.unavailable }
        var uri = "astral:offline:" + trackId
        if let original = track.providerId, MediaAddress.bareID(original) == trackId,
           CatalogRead.spotifyID(original, kind: "episode") == track.isEpisode { uri = original }
        let song = CatalogSong(uri: uri, title: track.title, artists: [track.artist],
                               milliseconds: track.durationMs, playable: true, albumTitle: track.album)
        try await playQueue([.init(song, requiresDownload: true)])
    }

    public func playImportedTrack(_ idOrPlayKey: String) async throws {
        guard let coordinator = storageCoordinator,
              let track = coordinator.localAudio.track(forIdOrPlayKey: idOrPlayKey),
              let url = coordinator.importedAudioURL(for: track) else { throw PlaybackFailure.unavailable }
        let song = CatalogSong(uri: track.playKey, title: track.title, artists: [track.artist],
                               milliseconds: track.durationMs, playable: true, albumTitle: track.album,
                               artworkURL: coordinator.localAudio.artworkURL(for: track))
        try await play(song, authorizedURL: url)
    }

    func importedURL(for uri: String) -> URL? {
        if uri.hasPrefix("local:file:") { return LocalFilesHandoff.url(for: uri) }
        guard let coordinator = storageCoordinator,
              let track = coordinator.localAudio.track(forIdOrPlayKey: uri), track.playKey == uri else { return nil }
        return coordinator.importedAudioURL(for: track)
    }

    func importedSong(spotifyLocalURI uri: String, uid: String?) -> CatalogSong? {
        let fields = uri.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 6, let seconds = Int32(fields[5]), seconds >= 0 else { return nil }
        guard let coordinator = storageCoordinator, let track = coordinator.localAudio.match(spotifyLocalURI: uri),
              coordinator.importedAudioURL(for: track) != nil else {
            return LocalFilesHandoff.match(spotifyLocalURI: uri, uid: uid)
        }
        return CatalogSong(uri: track.playKey, title: track.title, artists: [track.artist],
                           milliseconds: track.durationMs, playable: true, albumTitle: track.album,
                           artworkURL: coordinator.localAudio.artworkURL(for: track), playlistItemID: uid)
    }
}
#endif
