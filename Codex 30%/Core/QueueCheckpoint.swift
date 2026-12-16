// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Foundation

/// A provider queue, never a native URL, cookie, player state or credential.
struct QueueCheckpoint: Codable, Equatable, Sendable {
    static let limit = 100
    let version: Int
    let owner: String
    let songs: [CatalogSong]
    let slots: [AstralPlaybackQueue.Slot]
    let index: Int?
    let original: [UUID]?
    let repeatMode: CoreRepeatMode
    let shuffle: CoreShuffleMode
    let autoplay: Bool
    let contextURI: String?
    let seconds: TimeInterval
    // Optional for version-one checkpoints written before source selection existed.
    let requestedSource: CorePlaybackSource?

    static func scope(provider: String, identifier: String) -> String? {
        let id = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, id.utf8.count <= 512 else { return nil }
        return SHA256.hash(data: Data((provider + ":" + id).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func supported(_ song: CatalogSong) -> Bool {
        if CatalogRead.spotifyID(song.uri, kind: "track") || song.isPodcastEpisode { return true }
        guard let id = try? CatalogRead.youtubeKey(song.uri, kind: "track") else { return false }
        return CatalogRead.validYouTubeID(id)
    }

    static func validContext(_ uri: String) -> Bool {
        if uri == "spotify:collection:tracks" || CatalogRead.spotifyID(uri, kind: "show") { return true }
        return ["album", "artist", "playlist"].contains {
            CatalogRead.spotifyID(uri, kind: $0) || (try? CatalogRead.youtubeKey(uri, kind: $0)) != nil
        }
    }

    init?(queue: AstralPlaybackQueue, owner: String, elapsed: TimeInterval,
          requestedSource: CorePlaybackSource = .automatic) {
        guard !queue.entries.isEmpty, !owner.isEmpty, requestedSource != .authorized else { return nil }
        // Keep the selected occurrence even when the collection is larger than the cap.
        let lower = min(max(0, (queue.index ?? 0) - 10), max(0, queue.entries.count - Self.limit))
        let range = lower..<min(lower + Self.limit, queue.entries.count)
        guard queue.entries[range].allSatisfy({
            $0.authorizedURL == nil && !$0.requiresDownload && Self.supported($0.song)
        }) else { return nil }
        self.owner = owner
        self.requestedSource = requestedSource == .automatic ? nil : requestedSource
        version = 1
        songs = queue.entries[range].map { entry in
            let song = entry.song
            // Some thumbnail URLs are signed. Never persist a query, fragment or user information.
            let artwork = song.artworkURL.flatMap { url -> URL? in
                guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
                      parts.scheme == "https", parts.user == nil, parts.password == nil, parts.host != nil,
                      parts.query == nil, parts.fragment == nil else { return nil }
                return url
            }
            return CatalogSong(uri: song.uri, title: song.title, artists: song.artists,
                milliseconds: max(0, song.milliseconds), playable: song.playable, albumTitle: song.albumTitle,
                artworkURL: artwork, isExplicit: song.isExplicit, artistURIs: song.artistURIs.filter(Self.validContext))
        }
        slots = Array(queue.slots[range])
        let ids = Set(slots.map(\.id))
        original = queue.original?.filter { ids.contains($0) }
        index = queue.index.map { $0 - lower }
        repeatMode = queue.repeatMode
        shuffle = queue.shuffleMode
        autoplay = queue.autoplay
        contextURI = queue.contextURI.flatMap { Self.validContext($0) ? $0 : nil }
        let length = Double(queue.current?.song.milliseconds ?? 0) / 1000
        seconds = elapsed.isFinite && elapsed > 0 && elapsed < length - 1 ? elapsed : 0
    }

    func restore(owner expected: String) throws -> AstralPlaybackQueue {
        guard version == 1, expected == owner, seconds.isFinite, seconds >= 0, requestedSource != .authorized,
              songs.allSatisfy(Self.supported), contextURI.map(Self.validContext) ?? true else {
            throw CatalogFailure.malformed
        }
        let queue = try AstralPlaybackQueue(checkpoint: self)
        guard seconds == 0 || seconds < Double(queue.current?.song.milliseconds ?? 0) / 1000 else {
            throw CatalogFailure.malformed
        }
        return queue
    }
}

protocol QueueCheckpointStore {
    func load(owner: String) throws -> QueueCheckpoint?
    func save(_ value: QueueCheckpoint?, owner: String) throws
}

struct DeviceQueueStore: QueueCheckpointStore {
    private func location(_ owner: String) throws -> URL {
        guard owner.utf8.count == 64, owner.allSatisfy({ $0.isHexDigit }) else { throw CatalogFailure.malformed }
        let manager = FileManager.default
        let support = try manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                      appropriateFor: nil, create: true)
        var folder = support.appendingPathComponent("AstralQueue", isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        return folder.appendingPathComponent(owner + ".json")
    }

    func load(owner: String) throws -> QueueCheckpoint? {
        let url = try location(owner)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        guard data.count <= 2_097_152 else { throw CatalogFailure.malformed }
        return try JSONDecoder().decode(QueueCheckpoint.self, from: data)
    }

    func save(_ value: QueueCheckpoint?, owner: String) throws {
        let url = try location(owner)
        guard let value else {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return
        }
        guard owner == value.owner else { throw CatalogFailure.malformed }
        let data = try JSONEncoder().encode(value)
        guard data.count <= 2_097_152 else { throw CatalogFailure.malformed }
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
