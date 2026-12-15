// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Behaviour follows Astral Android data/offline/OfflineDownloader.kt: the queue lives in
// `offline/pending.json`, so it moves with the account folder when OfflineTrackStore parks or
// claims it. The real fetcher (network or extension source) is wired later; see
// "Codex 30%/ROUND3-API-REQUESTS.md".

import Combine
import Foundation
#if canImport(AstralStorage)
import AstralStorage
#endif

/// State of one download job, shown on its row.
public enum OfflineDownloadJobState: String, Codable, Equatable, Sendable {
    case queued
    case running
    case paused
    case failed
    /// No source has this track; not retried automatically.
    case unavailable
    case done
}

/// What to download. Field names on disk match Android's `OfflineDownloader.Request`.
public struct OfflineDownloadRequest: Equatable, Sendable {
    public let trackId: String
    public let title: String
    public let artist: String
    public let album: String
    public let albumId: String
    public let durationMs: Int64
    public let coverUrl: String
    /// Chosen quality (`DownloadQuality` raw name); empty = the setting.
    public let quality: String

    public init(
        trackId: String,
        title: String,
        artist: String,
        album: String = "",
        albumId: String = "",
        durationMs: Int64 = 0,
        coverUrl: String = "",
        quality: String = ""
    ) {
        self.trackId = trackId
        self.title = title
        self.artist = artist
        self.album = album
        self.albumId = albumId
        self.durationMs = durationMs
        self.coverUrl = coverUrl
        self.quality = quality
    }
}

/// Plain-data snapshot of one job for a SwiftUI list.
public struct OfflineDownloadJob: Identifiable, Equatable, Sendable {
    public let request: OfflineDownloadRequest
    /// Account that queued it (`AstralAccountScope.storageKey`); `nil` when signed out.
    public let accountKey: String?
    public internal(set) var state: OfflineDownloadJobState
    /// `0...1`, or `-1` while unknown (resolving, waiting to retry). Not persisted.
    public internal(set) var progress: Double
    /// Fetch attempts made by the current run.
    public internal(set) var attempts: Int
    public internal(set) var errorMessage: String?

    public var id: String { request.trackId }

    init(request: OfflineDownloadRequest, accountKey: String?) {
        self.request = request
        self.accountKey = accountKey
        self.state = .queued
        self.progress = -1
        self.attempts = 0
        self.errorMessage = nil
    }
}

extension OfflineDownloadJob: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, title, artist, album, albumId, duration, cover, quality
        case state, attempts, error, account
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        request = OfflineDownloadRequest(
            trackId: try c.decode(String.self, forKey: .id),
            title: (try? c.decodeIfPresent(String.self, forKey: .title)) ?? "",
            artist: (try? c.decodeIfPresent(String.self, forKey: .artist)) ?? "",
            album: (try? c.decodeIfPresent(String.self, forKey: .album)) ?? "",
            albumId: (try? c.decodeIfPresent(String.self, forKey: .albumId)) ?? "",
            durationMs: (try? c.decodeIfPresent(Int64.self, forKey: .duration)) ?? 0,
            coverUrl: (try? c.decodeIfPresent(String.self, forKey: .cover)) ?? "",
            quality: (try? c.decodeIfPresent(String.self, forKey: .quality)) ?? ""
        )
        accountKey = try? c.decodeIfPresent(String.self, forKey: .account)
        state = (try? c.decodeIfPresent(OfflineDownloadJobState.self, forKey: .state)) ?? .queued
        attempts = (try? c.decodeIfPresent(Int.self, forKey: .attempts)) ?? 0
        errorMessage = try? c.decodeIfPresent(String.self, forKey: .error)
        progress = -1
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(request.trackId, forKey: .id)
        try c.encode(request.title, forKey: .title)
        try c.encode(request.artist, forKey: .artist)
        try c.encode(request.album, forKey: .album)
        try c.encode(request.albumId, forKey: .albumId)
        try c.encode(request.durationMs, forKey: .duration)
        try c.encode(request.coverUrl, forKey: .cover)
        try c.encode(request.quality, forKey: .quality)
        try c.encode(state, forKey: .state)
        try c.encode(attempts, forKey: .attempts)
        try c.encodeIfPresent(errorMessage, forKey: .error)
        try c.encodeIfPresent(accountKey, forKey: .account)
    }
}

/// Skips one unreadable entry instead of dropping the whole saved queue.
private struct LossyOfflineDownloadJob: Decodable {
    let job: OfflineDownloadJob?
    init(from decoder: Decoder) throws { job = try? OfflineDownloadJob(from: decoder) }
}

/// What the fetcher found, stored on the `OfflineTrack`.
public struct OfflineDownloadFetchResult: Equatable, Sendable {
    /// Audio file extension (letters/digits only), e.g. `m4a`, `flac`.
    public let fileExtension: String
    public let source: String
    public let verified: Bool
    public let providerId: String?
    public let quality: String?

    public init(
        fileExtension: String = "m4a",
        source: String = "",
        verified: Bool = false,
        providerId: String? = nil,
        quality: String? = nil
    ) {
        self.fileExtension = fileExtension
        self.source = source
        self.verified = verified
        self.providerId = providerId
        self.quality = quality
    }
}

public enum OfflineDownloadFetchError: Error, Equatable, Sendable {
    /// No source has the track: marked unavailable, never retried automatically.
    case unavailable(String)
    /// Download sources that did not answer (Android `Extensions.NotAnswering`): failed, shown on the row.
    case notAnswering(sources: [String])
    /// The fetcher returned without writing any bytes (retried).
    case emptyFile
}

/// Fetches plain audio for one request. The manager encrypts and indexes it.
public protocol OfflineDownloadFetching: Sendable {
    /// Writes the unencrypted audio to `destination` and reports progress in `0...1` (or `-1` when unknown).
    /// Must stop when the task is cancelled (pause, cancel, account switch).
    /// Throw `OfflineDownloadFetchError.unavailable` when no source has it; other errors are retried with backoff.
    func fetch(
        _ request: OfflineDownloadRequest,
        to destination: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> OfflineDownloadFetchResult
}

/// Queues, runs, retries, pauses and persists offline download jobs for the active account, and
/// writes finished media through `OfflineCrypto` + `OfflineTrackStore`.
///
/// Account switch: call `accountWillChange()` before `AstralStorageCoordinator.activateAccount`/`signOut`,
/// then `restore(accountKey:)` after. Call `restore` once at launch; nothing is queued before it.
@MainActor
public final class OfflineDownloadManager: ObservableObject {
    @Published public private(set) var jobs: [OfflineDownloadJob] = []
    public private(set) var accountKey: String?

    public let maxConcurrent: Int
    public let maxAttempts: Int
    public let baseBackoffSeconds: Double

    private let store: OfflineTrackStore
    private let crypto: OfflineCrypto
    private let fetcher: any OfflineDownloadFetching
    private let backoffSleep: @Sendable (Double) async throws -> Void

    private var suspended = true
    private var generation = 0
    private var tasks: [String: Task<Void, Never>] = [:]
    private var runTokens: [String: UUID] = [:]
    /// Entries in the folder that belong to another account (claim failed); written back untouched.
    private var foreignJobs: [OfflineDownloadJob] = []

    public init(
        store: OfflineTrackStore,
        crypto: OfflineCrypto,
        fetcher: any OfflineDownloadFetching,
        maxConcurrent: Int = 3,
        maxAttempts: Int = 3,
        baseBackoffSeconds: Double = 2,
        backoffSleep: @escaping @Sendable (Double) async throws -> Void = { seconds in
            try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
        }
    ) {
        self.store = store
        self.crypto = crypto
        self.fetcher = fetcher
        self.maxConcurrent = max(1, maxConcurrent)
        self.maxAttempts = max(1, maxAttempts)
        self.baseBackoffSeconds = baseBackoffSeconds
        self.backoffSleep = backoffSleep
    }

    // MARK: - Account lifecycle

    /// Loads the active account's saved queue from `pending.json` and starts it.
    /// Jobs that were running when the app stopped are queued again.
    public func restore(accountKey: String?) {
        stopTasks()
        self.accountKey = accountKey
        let saved = Self.readJobs(at: store.pendingFile)
        // Entries without an account were queued signed out; the claim adopted that folder, so adopt them too.
        foreignJobs = saved.filter { $0.accountKey != nil && $0.accountKey != accountKey }
        jobs = saved
            .filter { ($0.accountKey == nil || $0.accountKey == accountKey) && !store.isDownloaded($0.id) }
            .map { job in
                var job = job
                if job.state == .running || job.state == .done { job.state = .queued }
                job.progress = -1
                return job
            }
        clearStaleTempFiles()
        suspended = false
        for job in jobs { mirror(job) }
        save()
        pump()
    }

    /// Stops every running job before the offline folder is parked or claimed. The saved queue stays
    /// in the old account's folder; nothing from a stopped job is written into the next account.
    public func accountWillChange() {
        generation += 1
        stopTasks()
        suspended = true
        jobs = []
        foreignJobs = []
    }

    // MARK: - Queue actions

    /// Queues tracks. Skips unsafe IDs, finished downloads and jobs already queued, running or paused.
    @discardableResult
    public func enqueue(_ requests: [OfflineDownloadRequest]) -> Int {
        guard !suspended else { return 0 }
        var added = 0
        for request in requests {
            // The ID becomes a file name. YouTube video IDs carry '-' and '_'.
            guard Self.isSafeTrackId(request.trackId), !store.isDownloaded(request.trackId) else { continue }
            if let i = index(request.trackId) {
                let state = jobs[i].state
                guard state == .done || state == .failed || state == .unavailable else { continue }
                jobs.remove(at: i)
            }
            let job = OfflineDownloadJob(request: request, accountKey: accountKey)
            jobs.append(job)
            mirror(job)
            added += 1
        }
        if added > 0 {
            save()
            pump()
        }
        return added
    }

    public func pause(_ trackId: String) {
        guard let i = index(trackId), jobs[i].state == .queued || jobs[i].state == .running else { return }
        stopTask(trackId)
        jobs[i].state = .paused
        jobs[i].progress = -1
        mirror(jobs[i])
        save()
        pump()
    }

    public func resume(_ trackId: String) {
        guard let i = index(trackId), jobs[i].state == .paused else { return }
        jobs[i].state = .queued
        mirror(jobs[i])
        save()
        pump()
    }

    /// Tries a failed or unavailable job again.
    public func retry(_ trackId: String) {
        guard let i = index(trackId), jobs[i].state == .failed || jobs[i].state == .unavailable else { return }
        jobs[i].state = .queued
        jobs[i].attempts = 0
        jobs[i].errorMessage = nil
        store.setNotAnsweringReason(nil, for: trackId)
        mirror(jobs[i])
        save()
        pump()
    }

    public func pauseAll() {
        for job in jobs where job.state == .queued || job.state == .running { pause(job.id) }
    }

    public func resumeAll() {
        for job in jobs where job.state == .paused { resume(job.id) }
    }

    /// Stops and forgets a job. A finished download stays in `OfflineTrackStore`.
    public func cancel(_ trackId: String) {
        guard let i = index(trackId) else { return }
        stopTask(trackId)
        let wasDone = jobs[i].state == .done
        jobs.remove(at: i)
        if !wasDone {
            store.setStatus(nil, for: trackId)
            store.setNotAnsweringReason(nil, for: trackId)
        }
        save()
        pump()
    }

    /// Drops finished rows from the list.
    public func clearFinished() {
        jobs.removeAll { $0.state == .done }
    }

    // MARK: - Running

    private func pump() {
        guard !suspended else { return }
        for i in jobs.indices where jobs[i].state == .queued && tasks.count < maxConcurrent {
            start(jobs[i].id)
        }
    }

    private func start(_ trackId: String) {
        guard let i = index(trackId) else { return }
        jobs[i].state = .running
        jobs[i].progress = -1
        jobs[i].attempts = 0
        jobs[i].errorMessage = nil
        mirror(jobs[i])
        save()
        let token = UUID()
        let gen = generation
        let request = jobs[i].request
        runTokens[trackId] = token
        tasks[trackId] = Task {
            await self.run(request, token: token, generation: gen)
        }
    }

    private func run(_ request: OfflineDownloadRequest, token: UUID, generation gen: Int) async {
        let id = request.trackId
        let tmpDir = store.tmpDir
        // Token in the name: a stopped run can never touch another run's (or account's) files.
        let part = tmpDir.appendingPathComponent("\(id)-\(token.uuidString).dlpart")
        let sealed = tmpDir.appendingPathComponent("\(id)-\(token.uuidString).dlenc")
        defer {
            try? FileManager.default.removeItem(at: part)
            try? FileManager.default.removeItem(at: sealed)
            if runTokens[id] == token {
                runTokens[id] = nil
                tasks[id] = nil
                pump()
            }
        }
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        var attempt = 0
        while true {
            attempt += 1
            guard isCurrent(id, token, gen), let i = index(id) else { return }
            jobs[i].attempts = attempt
            do {
                // shortcut: a retry or resume starts the file again; add byte-range resume when the real fetcher supports it.
                let result = try await fetcher.fetch(request, to: part) { value in
                    _ = Task { @MainActor in self.applyProgress(id, token: token, value: value) }
                }
                guard isCurrent(id, token, gen) else { return }
                try await Self.seal(part, into: sealed, crypto: crypto)
                // Checked again on the main actor right before writing: an account switch in between wins.
                guard isCurrent(id, token, gen) else { return }
                try finish(request, result: result, sealed: sealed)
                return
            } catch {
                guard isCurrent(id, token, gen), !(error is CancellationError) else { return }
                if let fetchError = error as? OfflineDownloadFetchError {
                    switch fetchError {
                    case .unavailable(let reason):
                        fail(id, state: .unavailable, message: reason)
                        return
                    case .notAnswering(let sources):
                        store.setNotAnsweringReason(sources.joined(separator: ", "), for: id)
                        fail(id, state: .failed, message: "Download source not answering")
                        return
                    case .emptyFile:
                        break
                    }
                }
                if attempt >= maxAttempts {
                    fail(id, state: .failed, message: error.localizedDescription)
                    return
                }
                if let i = index(id) {
                    jobs[i].progress = -1
                    jobs[i].errorMessage = error.localizedDescription
                    mirror(jobs[i])
                    save()
                }
                try? FileManager.default.removeItem(at: part)
                do {
                    try await backoffSleep(baseBackoffSeconds * Double(1 << (attempt - 1)))
                } catch {
                    return
                }
            }
        }
    }

    private func finish(_ request: OfflineDownloadRequest, result: OfflineDownloadFetchResult, sealed: URL) throws {
        let fm = FileManager.default
        let name = "\(request.trackId).\(Self.safeExtension(result.fileExtension))"
        let dest = store.audioDir.appendingPathComponent(name)
        try fm.createDirectory(at: store.audioDir, withIntermediateDirectories: true)
        if fm.fileExists(atPath: dest.path) {
            try fm.removeItem(at: dest)
        }
        try fm.moveItem(at: sealed, to: dest)
        let bytes = ((try? fm.attributesOfItem(atPath: dest.path))?[.size] as? NSNumber)?.int64Value ?? 0
        // shortcut: the cover image is not downloaded yet (OfflineTrack.cover stays empty); add with the real fetcher.
        store.add(OfflineTrack(
            trackId: request.trackId,
            title: request.title,
            artist: request.artist,
            album: request.album,
            albumId: request.albumId,
            durationMs: request.durationMs,
            coverUrl: request.coverUrl,
            file: name,
            source: result.source,
            verified: result.verified,
            bytes: bytes,
            providerId: result.providerId,
            extensionQuality: result.quality
        ))
        if let i = index(request.trackId) {
            jobs[i].state = .done
            jobs[i].progress = 1
            jobs[i].errorMessage = nil
        }
        save()
    }

    private func fail(_ trackId: String, state: OfflineDownloadJobState, message: String) {
        guard let i = index(trackId) else { return }
        jobs[i].state = state
        jobs[i].progress = -1
        jobs[i].errorMessage = message
        mirror(jobs[i])
        save()
    }

    private func applyProgress(_ trackId: String, token: UUID, value: Double) {
        guard runTokens[trackId] == token, let i = index(trackId), jobs[i].state == .running else { return }
        let clamped = value < 0 ? -1 : min(1, value)
        // Skip tiny steps so the list and the badges do not redraw on every chunk.
        guard abs(clamped - jobs[i].progress) >= 0.01 else { return }
        jobs[i].progress = clamped
        mirror(jobs[i])
    }

    private nonisolated static func seal(_ plain: URL, into sealed: URL, crypto: OfflineCrypto) async throws {
        let size = ((try? FileManager.default.attributesOfItem(atPath: plain.path))?[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else { throw OfflineDownloadFetchError.emptyFile }
        try crypto.encrypt(plainURL: plain, outputURL: sealed)
        try? FileManager.default.removeItem(at: plain)
    }

    // MARK: - Helpers

    private func isCurrent(_ trackId: String, _ token: UUID, _ gen: Int) -> Bool {
        gen == generation && runTokens[trackId] == token && !Task.isCancelled
    }

    private func index(_ trackId: String) -> Int? {
        jobs.firstIndex { $0.id == trackId }
    }

    private func stopTask(_ trackId: String) {
        tasks.removeValue(forKey: trackId)?.cancel()
        runTokens[trackId] = nil
    }

    private func stopTasks() {
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
        runTokens.removeAll()
    }

    /// Mirrors the job into `OfflineTrackStore` statuses so existing download badges follow it.
    private func mirror(_ job: OfflineDownloadJob) {
        let status: OfflineDownloadStatus?
        switch job.state {
        case .queued: status = .queued
        case .running: status = .downloading(progress: Float(job.progress))
        case .failed: status = .failed
        case .unavailable: status = .unavailable
        case .paused, .done: status = nil
        }
        store.setStatus(status, for: job.id)
    }

    private func save() {
        let keep = jobs.filter { $0.state != .done } + foreignJobs
        guard let data = try? JSONEncoder().encode(keep) else { return }
        try? SafeFileStore.writeDataSafely(data, to: store.pendingFile)
    }

    private func clearStaleTempFiles() {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: store.tmpDir.path)) ?? []
        for name in names where name.hasSuffix(".dlpart") || name.hasSuffix(".dlenc") {
            try? fm.removeItem(at: store.tmpDir.appendingPathComponent(name))
        }
    }

    private static func readJobs(at url: URL) -> [OfflineDownloadJob] {
        guard let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([LossyOfflineDownloadJob].self, from: data) else { return [] }
        return list.compactMap(\.job)
    }

    nonisolated static func isSafeTrackId(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 64 && id.unicodeScalars.allSatisfy {
            $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_")
        }
    }

    private static func safeExtension(_ ext: String) -> String {
        let ok = !ext.isEmpty && ext.count <= 5 && ext.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) && $0.isASCII
        }
        return ok ? ext.lowercased() : "m4a"
    }
}
