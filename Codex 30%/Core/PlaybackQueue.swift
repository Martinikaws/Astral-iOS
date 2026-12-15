// SPDX-License-Identifier: GPL-3.0-only
// Queue order and Previous behavior follow Astral's LocalPlayer.kt.
import Foundation

/// Position identifies a queue occurrence. Repeated URIs are intentional.
struct AstralPlaybackQueue: Equatable, Sendable {
    struct Entry: Equatable, Sendable {
        let song: CatalogSong
        /// Only supply a media URL the caller is authorized to play. A nil URL uses
        /// the provider's player. A catalog or watch-page URI is never a media URL.
        let authorizedURL: URL?

        init(_ song: CatalogSong, authorizedURL: URL? = nil) {
            self.song = song
            self.authorizedURL = authorizedURL
        }
    }

    private(set) var entries: [Entry] = []
    private(set) var index: Int?

    init() {}

    init(_ entries: [Entry], startingAt index: Int = 0) throws {
        guard entries.indices.contains(index) else { throw PlaybackFailure.invalidIndex }
        guard entries[index].song.playable else { throw PlaybackFailure.unavailable }
        self.entries = entries
        self.index = index
    }

    var current: Entry? { index.map { entries[$0] } }

    // The mini-player uses a nil current item to offer the idle queue.
    // Resolve its first playable occurrence only when Play is requested.
    var resumeIndex: Int? { index ?? nextIndex }

    var nextIndex: Int? {
        guard let index else { return entries.firstIndex { $0.song.playable } }
        return entries.indices.dropFirst(index + 1).first { entries[$0].song.playable }
    }

    var hasPreviousPlayable: Bool {
        guard let index else { return false }
        return entries.indices.prefix(index).contains { entries[$0].song.playable }
    }

    /// The Android app restarts after three seconds or at the first playable entry.
    func previousIndex(elapsed: TimeInterval) -> Int? {
        guard let index else { return nil }
        guard elapsed <= 3 else { return index }
        return entries.indices.prefix(index).last { entries[$0].song.playable } ?? index
    }

    func selecting(_ position: Int) throws -> Self {
        try Self(entries, startingAt: position)
    }

    mutating func enqueue(_ entry: Entry, playNext: Bool = false) {
        let insertion = playNext ? (index.map { $0 + 1 } ?? 0) : entries.count
        entries.insert(entry, at: insertion)
    }

    mutating func remove(at position: Int) throws {
        guard entries.indices.contains(position), position != index else { throw PlaybackFailure.invalidIndex }
        entries.remove(at: position)
        if let index, position < index { self.index = index - 1 }
    }

    /// Both positions are indices in the queue, with destination the final index.
    mutating func move(from source: Int, to destination: Int) throws {
        guard entries.indices.contains(source), entries.indices.contains(destination) else {
            throw PlaybackFailure.invalidIndex
        }
        let entry = entries.remove(at: source)
        entries.insert(entry, at: destination)
        guard let index else { return }
        if source == index { self.index = destination }
        else if source < index && destination >= index { self.index = index - 1 }
        else if source > index && destination <= index { self.index = index + 1 }
    }
}

public enum PlaybackFailure: LocalizedError, Equatable, Sendable {
    case invalidIndex, unavailable, wrongProvider, busy, ended, loadingFailed, playerUnavailable

    public var errorDescription: String? {
        switch self {
        case .invalidIndex: return "Choose an available position in the queue."
        case .unavailable: return "This track is unavailable."
        case .wrongProvider: return "Choose a track from the current provider."
        case .busy: return "A playback change is already in progress."
        case .ended: return "There are no more playable tracks in this queue."
        case .loadingFailed: return "The audio could not be loaded. Try playing the track again."
        case .playerUnavailable: return "The provider player is unavailable. Open its page and try again."
        }
    }
}
