// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Round 3 UI state stores connecting Agy2's AstralStorageCoordinator, OfflineDownloadManager,
// EqualizerPref, ListenHistoryStore, SponsorBlockController, local audio files, and lyric tools.

import AVFoundation
import Combine
import CoreMedia
import Foundation
import SwiftUI

// MARK: - Unified App Storage Store

@MainActor
final class AppStorageStore: ObservableObject {
    @Published private(set) var coordinator: AstralStorageCoordinator
    @Published private(set) var equalizer: EqualizerPref
    @Published private(set) var isCoreOwnedCoordinator: Bool = false

    /// Live download manager from Core (`core.downloadManager`) or injected in tests.
    @Published private(set) var downloadManager: OfflineDownloadManager?
    @Published private(set) var downloadJobs: [OfflineDownloadJob] = []
    @Published private(set) var downloadedTracks: [OfflineTrack] = []
    @Published private(set) var cacheBytes: Int64 = 0

    var settings: AppSettings { coordinator.settings }
    var listenHistory: ListenHistoryStore { coordinator.listenHistory }
    var listenTracker: ListenSessionTracker { coordinator.listenTracker }
    var offlineTracks: OfflineTrackStore { coordinator.offlineTracks }
    var playbackCache: PlaybackCacheStore { coordinator.playbackCache }

    /// True when `OfflineDownloadManager` is attached.
    var hasDownloadBackend: Bool { downloadManager != nil }

    /// Provider web playback tracks cannot be downloaded without an authorized source URL;
    /// keep provider-row "Download" buttons hidden until an authorized fetcher/extension is active.
    var canEnqueueProviderDownloads: Bool { false }

    private let fallbackCoordinator: AstralStorageCoordinator
    private var cancellables: Set<AnyCancellable> = []
    private var downloadManagerCancellable: AnyCancellable?

    init(coordinator: AstralStorageCoordinator? = nil) {
        let resolved: AstralStorageCoordinator
        if let coordinator {
            resolved = coordinator
        } else if let production = try? AstralStorageCoordinator.makeDefault() {
            resolved = production
        } else {
            resolved = (try? AstralStorageCoordinator.makeInMemory())
                ?? AstralStorageCoordinator(
                    directories: StorageDirectories(
                        applicationSupportRoot: FileManager.default.temporaryDirectory.appendingPathComponent("AstralFallbackSupport", isDirectory: true),
                        cachesRoot: FileManager.default.temporaryDirectory.appendingPathComponent("AstralFallbackCaches", isDirectory: true)
                    ),
                    preferences: InMemoryPreferenceStore(),
                    autoSyncOutbox: false
                )
        }
        self.fallbackCoordinator = resolved
        self.coordinator = resolved
        self.equalizer = EqualizerPref(store: resolved.preferences)
        rebindCoordinatorObservers()
    }

    /// Shares `AstralCoreService`'s coordinator and `OfflineDownloadManager` so there is never
    /// a second coordinator, download manager, or listen tracker when Core is active.
    func attach(core: AstralCoreService?) {
        if let coreCoordinator = core?.storageCoordinator {
            isCoreOwnedCoordinator = true
            if coordinator !== coreCoordinator {
                coordinator = coreCoordinator
                equalizer = EqualizerPref(store: coreCoordinator.preferences)
                rebindCoordinatorObservers()
            }
            attachDownloadManager(core?.downloadManager, restoreOnAttach: false)
        } else {
            isCoreOwnedCoordinator = false
            if coordinator !== fallbackCoordinator {
                coordinator = fallbackCoordinator
                equalizer = EqualizerPref(store: fallbackCoordinator.preferences)
                rebindCoordinatorObservers()
            }
            attachDownloadManager(nil, restoreOnAttach: false)
        }
    }

    private func rebindCoordinatorObservers() {
        cancellables.removeAll()
        downloadedTracks = coordinator.offlineTracks.list()
        cacheBytes = coordinator.playbackCache.totalBytes()

        coordinator.settings.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        equalizer.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        coordinator.offlineTracks.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.downloadedTracks = self.coordinator.offlineTracks.list()
                self.objectWillChange.send()
            }
            .store(in: &cancellables)

        coordinator.playbackCache.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.cacheBytes = self.coordinator.playbackCache.totalBytes()
                self.objectWillChange.send()
            }
            .store(in: &cancellables)
    }

    func attachDownloadManager(_ manager: OfflineDownloadManager?, restoreOnAttach: Bool = true) {
        downloadManagerCancellable?.cancel()
        downloadManagerCancellable = nil
        downloadManager = manager
        downloadJobs = manager?.jobs ?? []

        guard let manager else { return }
        if restoreOnAttach {
            manager.restore(accountKey: coordinator.activeAccount?.storageKey)
        }
        downloadJobs = manager.jobs
        downloadManagerCancellable = manager.$jobs
            .receive(on: DispatchQueue.main)
            .sink { [weak self] jobs in
                self?.downloadJobs = jobs
            }
    }

    func activateAccount(provider: MusicProvider, accountId: String?, outboxSender: LibraryOutboxSender? = nil) {
        guard !isCoreOwnedCoordinator else {
            downloadedTracks = coordinator.offlineTracks.list()
            return
        }
        let storageProvider: StorageAccountProvider
        switch provider {
        case .spotify: storageProvider = .spotify
        case .youtubeMusic: storageProvider = .youtubeMusic
        case .offline: storageProvider = .guest
        }
        let resolvedId = (accountId?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? provider.rawValue
        guard let scope = AstralAccountScope(provider: storageProvider, accountId: resolvedId) else { return }
        if coordinator.activeAccount == scope {
            return
        }
        downloadManager?.accountWillChange()
        _ = coordinator.activateAccount(scope, outboxSender: outboxSender)
        downloadManager?.restore(accountKey: scope.storageKey)
        downloadedTracks = coordinator.offlineTracks.list()
    }

    func signOutAccount() {
        guard !isCoreOwnedCoordinator else {
            downloadedTracks = coordinator.offlineTracks.list()
            return
        }
        downloadManager?.accountWillChange()
        coordinator.signOut()
        downloadManager?.restore(accountKey: nil)
        downloadedTracks = coordinator.offlineTracks.list()
    }

    /// Enqueues a single track into `OfflineDownloadManager` using its bare track ID.
    /// Returns the count added (0 if no download backend is attached or ID is invalid).
    @discardableResult
    func enqueueDownload(for track: TrackItem) -> Int {
        guard let manager = downloadManager,
              let bareId = DownloadTrackIDLogic.bareTrackID(from: track.id) else {
            return 0
        }
        let request = OfflineDownloadRequest(
            trackId: bareId,
            title: track.title,
            artist: track.artistName,
            album: track.albumTitle,
            durationMs: Int64(max(0, track.durationSeconds)) * 1_000,
            coverUrl: track.artworkURL?.absoluteString ?? "",
            quality: settings.downloadQuality.rawValue
        )
        return manager.enqueue([request])
    }

    func downloadStatus(for track: TrackItem) -> OfflineDownloadStatus? {
        guard let bareId = DownloadTrackIDLogic.bareTrackID(from: track.id) else { return nil }
        return coordinator.offlineTracks.statusOf(bareId)
    }

    func removeDownloadedTrack(trackId: String) {
        _ = coordinator.offlineTracks.remove(trackId: trackId)
        downloadedTracks = coordinator.offlineTracks.list()
    }

    func clearPlaybackCache() {
        coordinator.playbackCache.clearAll()
        cacheBytes = coordinator.playbackCache.totalBytes()
    }
}

// MARK: - Local Audio Files Store

struct LocalAudioFileItem: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let fileName: String
    let title: String
    let artist: String
    let album: String
    let durationSeconds: Int
    let fileSizeBytes: Int64
    let addedAtMs: Int64

    func toTrackItem() -> TrackItem {
        TrackItem(
            id: "local:file:\(id)",
            title: title,
            artistName: artist,
            albumTitle: album,
            durationSeconds: durationSeconds,
            isExplicit: false,
            accentHex: 0x2B5B6C,
            artworkURL: nil
        )
    }
}

@MainActor
final class LocalFilesStore: ObservableObject {
    @Published private(set) var items: [LocalAudioFileItem] = []
    @Published var lastError: String?

    private let directory: URL
    private let indexURL: URL
    private let fileManager: FileManager

    init(baseDirectory: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        let root: URL
        if let baseDirectory {
            root = baseDirectory
        } else if let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            root = support.appendingPathComponent("Astral/local-files", isDirectory: true)
        } else {
            root = fileManager.temporaryDirectory.appendingPathComponent("Astral/local-files", isDirectory: true)
        }
        self.directory = root
        self.indexURL = root.appendingPathComponent("index.json")
        load()
    }

    func fileURL(for item: LocalAudioFileItem) -> URL {
        directory.appendingPathComponent(item.fileName)
    }

    func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([LocalAudioFileItem].self, from: data) else {
            items = []
            return
        }
        items = decoded.filter { fileManager.fileExists(atPath: fileURL(for: $0).path) }
    }

    /// Imports user-selected audio URLs from SwiftUI `.fileImporter` into app-private storage.
    func importFiles(urls: [URL]) async {
        lastError = nil
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            lastError = "Could not prepare local files folder."
            return
        }

        var importedCount = 0
        var rejectedCount = 0

        for sourceURL in urls {
            let ext = sourceURL.pathExtension
            guard LocalAudioFilesLogic.isSupportedAudioExtension(ext) else {
                rejectedCount += 1
                continue
            }

            let didAccess = sourceURL.startAccessingSecurityScopedResource()
            defer {
                if didAccess {
                    sourceURL.stopAccessingSecurityScopedResource()
                }
            }

            let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            let safeExt = ext.lowercased()
            let destFileName = "\(id).\(safeExt)"
            let destURL = directory.appendingPathComponent(destFileName)

            do {
                if fileManager.fileExists(atPath: destURL.path) {
                    try fileManager.removeItem(at: destURL)
                }
                try fileManager.copyItem(at: sourceURL, to: destURL)
                let metadata = Self.readMetadata(at: destURL, originalFileName: sourceURL.lastPathComponent)
                let bytes = ((try? fileManager.attributesOfItem(atPath: destURL.path))?[.size] as? NSNumber)?.int64Value ?? 0
                let entry = LocalAudioFileItem(
                    id: id,
                    fileName: destFileName,
                    title: metadata.title,
                    artist: metadata.artist,
                    album: metadata.album,
                    durationSeconds: metadata.durationSeconds,
                    fileSizeBytes: bytes,
                    addedAtMs: Int64(Date().timeIntervalSince1970 * 1000)
                )
                items.insert(entry, at: 0)
                importedCount += 1
            } catch {
                try? fileManager.removeItem(at: destURL)
                rejectedCount += 1
            }
        }

        if importedCount > 0 {
            save()
        }
        if rejectedCount > 0 && importedCount == 0 {
            lastError = "Could not import the selected audio file."
        } else if rejectedCount > 0 {
            lastError = "Imported \(importedCount) file(s); \(rejectedCount) unsupported or unreadable file(s) skipped."
        }
    }

    func remove(id: String) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let removed = items.remove(at: idx)
        try? fileManager.removeItem(at: fileURL(for: removed))
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? SafeFileStore.writeDataSafely(data, to: indexURL)
    }

    private static func readMetadata(
        at url: URL,
        originalFileName: String
    ) -> (title: String, artist: String, album: String, durationSeconds: Int) {
        let fallback = LocalAudioFilesLogic.fallbackMetadata(fromFileName: originalFileName)
        let asset = AVURLAsset(url: url)
        let seconds = CMTimeGetSeconds(asset.duration)
        let durationSeconds = (seconds.isFinite && seconds > 0) ? Int(seconds.rounded()) : 0

        var title = fallback.title
        var artist = fallback.artist
        var album = "Local Files"

        for item in asset.commonMetadata {
            guard let key = item.commonKey,
                  let text = item.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else {
                continue
            }
            if key == .commonKeyTitle {
                title = text
            } else if key == .commonKeyArtist {
                artist = text
            } else if key == .commonKeyAlbumName {
                album = text
            }
        }

        return (title: title, artist: artist, album: album, durationSeconds: durationSeconds)
    }
}

// MARK: - SponsorBlock Skip Toast Store

struct SponsorBlockToastItem: Equatable, Identifiable {
    let id: UUID
    let event: SponsorSkipEvent
    let message: String

    init(id: UUID = UUID(), event: SponsorSkipEvent) {
        self.id = id
        self.event = event
        self.message = SponsorBlockToastLogic.skippedMessage(for: event.segment.category)
    }
}

@MainActor
final class SponsorBlockToastStore: ObservableObject {
    @Published private(set) var activeToast: SponsorBlockToastItem?

    private weak var controller: SponsorBlockController?
    private var undoHandler: (@MainActor (SponsorSkipEvent) -> Void)?
    private var dismissTask: Task<Void, Never>?

    func attach(core: AstralCoreService?) {
        self.controller = nil
        self.undoHandler = nil
        dismiss()
        guard let core else { return }
        core.onSponsorSkip = { [weak self, weak core] event in
            self?.presentSkip(event) { skipped in
                guard let core else { return }
                let targetSeconds = max(0, Double(skipped.fromMs) / 1000.0)
                Task { @MainActor in
                    try? await core.seek(to: targetSeconds)
                }
            }
        }
    }

    func attach(controller: SponsorBlockController?) {
        self.controller = controller
        self.undoHandler = nil
        dismiss()
        guard let controller else { return }
        controller.onSkip = { [weak self] event in
            self?.presentSkip(event)
        }
    }

    func presentSkip(_ event: SponsorSkipEvent, onUndo: (@MainActor (SponsorSkipEvent) -> Void)? = nil) {
        if let onUndo {
            undoHandler = onUndo
        }
        activeToast = SponsorBlockToastItem(event: event)
        dismissTask?.cancel()
        let toastID = activeToast?.id
        let delayNs = UInt64(SponsorBlockToastLogic.autoDismissSeconds * 1_000_000_000)
        dismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled else { return }
            if self?.activeToast?.id == toastID {
                self?.activeToast = nil
            }
        }
    }

    func undo() {
        guard let toast = activeToast else { return }
        dismiss()
        if let undoHandler {
            undoHandler(toast.event)
        } else {
            controller?.undo(toast.event)
        }
    }

    func dismiss() {
        dismissTask?.cancel()
        dismissTask = nil
        activeToast = nil
    }
}

// MARK: - Lyric Tools Store (Per-track Timing Offset)

@MainActor
final class LyricToolsStore: ObservableObject {
    @Published private var offsetsByTrackID: [String: Int64] = [:]

    private let defaults: UserDefaults
    private let keyPrefix = "astral.lyrics.offset."

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func offsetMs(for trackID: String) -> Int64 {
        if let cached = offsetsByTrackID[trackID] {
            return cached
        }
        let key = keyPrefix + trackID
        guard defaults.object(forKey: key) != nil else { return 0 }
        let stored = LyricToolsLogic.clampOffsetMs(Int64(defaults.integer(forKey: key)))
        offsetsByTrackID[trackID] = stored
        return stored
    }

    func adjustOffset(for trackID: String, deltaMs: Int64) {
        let next = LyricToolsLogic.adjustedOffsetMs(offsetMs(for: trackID), delta: deltaMs)
        setOffsetMs(next, for: trackID)
    }

    func setOffsetMs(_ value: Int64, for trackID: String) {
        let clamped = LyricToolsLogic.clampOffsetMs(value)
        offsetsByTrackID[trackID] = clamped
        let key = keyPrefix + trackID
        if clamped == 0 {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(Int(clamped), forKey: key)
        }
    }

    func resetOffset(for trackID: String) {
        setOffsetMs(0, for: trackID)
    }
}
