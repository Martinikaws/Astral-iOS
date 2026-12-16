// SPDX-License-Identifier: GPL-3.0-only
// Queue order and Previous behavior follow Astral's LocalPlayer.kt.
import Foundation

public enum CoreRepeatMode: String, Codable, Sendable { case off, all, one }
public enum CoreShuffleMode: String, Codable, Sendable { case off, normal, smart }
public enum QueueEntryOrigin: String, Codable, Sendable { case context, manual, smart, autoplay }

public struct QueueModeCapabilities: Equatable, Sendable {
    public let canShuffle: Bool
    public let canSmartShuffle: Bool
    public let canRepeat: Bool
}

public struct AstralPlaybackQueue: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public let song: CatalogSong
        /// Only supply a media URL the caller is authorized to play. Without it,
        /// Core can resolve an indexed download or the provider's player.
        let authorizedURL: URL?
        let requiresDownload: Bool

        init(_ song: CatalogSong, authorizedURL: URL? = nil, requiresDownload: Bool = false) {
            self.song = song
            self.authorizedURL = authorizedURL
            self.requiresDownload = requiresDownload
        }
    }

    // Occurrence identity is independent of track URI and survives permutations.
    struct Slot: Codable, Equatable, Sendable {
        let id: UUID
        let origin: QueueEntryOrigin
        init(_ origin: QueueEntryOrigin) {
            id = UUID()
            self.origin = origin
        }
    }

    public private(set) var entries: [Entry] = []
    public private(set) var index: Int?
    private(set) var slots: [Slot] = []
    private(set) var original: [UUID]?
    public internal(set) var contextURI: String?
    public internal(set) var repeatMode: CoreRepeatMode = .off
    public internal(set) var autoplay = false
    public private(set) var shuffleMode: CoreShuffleMode = .off

    public func origin(at position: Int) -> QueueEntryOrigin? {
        slots.indices.contains(position) ? slots[position].origin : nil
    }

    public func occurrenceID(at position: Int) -> UUID? {
        slots.indices.contains(position) ? slots[position].id : nil
    }

    init() {}

    init(_ entries: [Entry], startingAt index: Int = 0) throws {
        guard entries.indices.contains(index) else { throw PlaybackFailure.invalidIndex }
        guard entries[index].song.playable else { throw PlaybackFailure.unavailable }
        self.entries = entries
        slots = entries.map { _ in Slot(.context) }
        self.index = index
    }

    public var current: Entry? { index.map { entries[$0] } }

    // The mini-player uses a nil current item to offer the idle queue.
    // Resolve its first playable occurrence only when Play is requested.
    var resumeIndex: Int? { index ?? nextIndex }

    public var nextIndex: Int? {
        guard let index else { return entries.firstIndex { $0.song.playable } }
        if let next = entries.indices.dropFirst(index + 1).first(where: { entries[$0].song.playable }) { return next }
        return repeatMode == .all ? entries.firstIndex { $0.song.playable } : nil
    }

    var automaticIndex: Int? { repeatMode == .one ? index : nextIndex }

    var hasPreviousPlayable: Bool {
        guard let index else { return false }
        return entries.indices.prefix(index).contains { entries[$0].song.playable }
    }

    /// The Android app restarts after three seconds or at the first playable entry.
    func previousIndex(elapsed: TimeInterval) -> Int? {
        guard let index else { return nil }
        let live = entries[index].song.isLiveRadio
        guard elapsed <= 3 || live else { return index }
        if let previous = entries.indices.prefix(index).last(where: { entries[$0].song.playable }) { return previous }
        if repeatMode == .all, let last = entries.lastIndex(where: { $0.song.playable }), last != index { return last }
        return live ? nil : index
    }

    func selecting(_ position: Int) throws -> Self {
        guard entries.indices.contains(position) else { throw PlaybackFailure.invalidIndex }
        guard entries[position].song.playable else { throw PlaybackFailure.unavailable }
        var result = self
        result.index = position
        return result
    }

    mutating func enqueue(_ entry: Entry, playNext: Bool = false) {
        let insertion = playNext ? (index.map { $0 + 1 } ?? 0) : entries.count
        let slot = Slot(.manual)
        if let original {
            let anchor = index.flatMap { original.firstIndex(of: slots[$0].id) }
            self.original?.insert(slot.id, at: playNext ? (anchor.map { $0 + 1 } ?? 0) : original.count)
        }
        slots.insert(slot, at: insertion)
        entries.insert(entry, at: insertion)
    }

    mutating func remove(at position: Int) throws {
        guard entries.indices.contains(position), position != index else { throw PlaybackFailure.invalidIndex }
        entries.remove(at: position)
        let removed = slots.remove(at: position)
        original?.removeAll { $0 == removed.id }
        if let index, position < index { self.index = index - 1 }
    }

    /// Both positions are indices in the queue, with destination the final index.
    mutating func move(from source: Int, to destination: Int) throws {
        guard entries.indices.contains(source), entries.indices.contains(destination) else {
            throw PlaybackFailure.invalidIndex
        }
        let entry = entries.remove(at: source)
        entries.insert(entry, at: destination)
        let moved = slots.remove(at: source)
        slots.insert(moved, at: destination)
        if var order = original {
            order.removeAll { $0 == moved.id }
            let next = slots.dropFirst(destination + 1).first { order.contains($0.id) }
            let insertAt = next.flatMap { order.firstIndex(of: $0.id) } ?? order.count
            order.insert(moved.id, at: insertAt)
            original = order
        }
        guard let index else { return }
        if source == index { self.index = destination }
        else if source < index && destination >= index { self.index = index - 1 }
        else if source > index && destination <= index { self.index = index + 1 }
    }

    mutating func setShuffle(_ mode: CoreShuffleMode, suggestions: [CatalogSong] = []) {
        guard mode != shuffleMode else { return }
        let start = index.map { $0 + 1 } ?? 0
        if let original {
            let rank = Dictionary(uniqueKeysWithValues: original.enumerated().map { ($0.element, $0.offset) })
            let remaining = slots.indices.dropFirst(start).filter { slots[$0].origin != .smart }
            let order = remaining.sorted { (rank[slots[$0].id] ?? Int.max) < (rank[slots[$1].id] ?? Int.max) }
            let tracks = order.map { entries[$0] }
            let identities = order.map { slots[$0] }
            entries.replaceSubrange(start..., with: tracks)
            slots.replaceSubrange(start..., with: identities)
            self.original = nil
        }
        shuffleMode = mode
        guard mode != .off else { return }
        original = slots.map(\.id)
        let positions = slots.indices.dropFirst(start).filter { slots[$0].origin == .context }
        let permuted = positions.shuffled().map { (entries[$0], slots[$0]) }
        for (i, pair) in zip(positions, permuted) {
            entries[i] = pair.0
            slots[i] = pair.1
        }
        if mode == .smart {
            var insertion = start
            while insertion < slots.count && slots[insertion].origin == .manual { insertion += 1 }
            for song in suggestions.prefix(1 + positions.count / 3) {
                insertion = min(insertion + 3, entries.count)
                entries.insert(Entry(song), at: insertion)
                slots.insert(Slot(.smart), at: insertion)
                insertion += 1
            }
        }
    }

    mutating func appendRadio(_ songs: [CatalogSong]) {
        for song in songs {
            let slot = Slot(.autoplay)
            slots.append(slot)
            entries.append(Entry(song))
            original?.append(slot.id)
        }
    }

    init(checkpoint: QueueCheckpoint) throws {
        let count = checkpoint.songs.count
        guard (1...QueueCheckpoint.limit).contains(count), checkpoint.slots.count == count,
              Set(checkpoint.slots.map(\.id)).count == count,
              (checkpoint.original == nil) == (checkpoint.shuffle == .off) else { throw CatalogFailure.malformed }
        if let index = checkpoint.index {
            guard checkpoint.songs.indices.contains(index), checkpoint.songs[index].playable else { throw CatalogFailure.malformed }
        }
        if let order = checkpoint.original {
            let valid = Set(checkpoint.slots.map(\.id))
            guard Set(order).count == order.count, Set(order).isSubset(of: valid) else { throw CatalogFailure.malformed }
        }
        entries = checkpoint.songs.map { Entry($0) }
        slots = checkpoint.slots
        index = checkpoint.index
        contextURI = checkpoint.contextURI
        original = checkpoint.original
        repeatMode = checkpoint.repeatMode
        shuffleMode = checkpoint.shuffle
        autoplay = checkpoint.autoplay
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
