// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Account-scoped recent searches persistence (migrates legacy unscoped RecentItems.items).

import Combine
import CryptoKit
import Foundation

/// Typed category for a recent search entry, matching Android `RecentItem.type` plus text queries.
public enum RecentSearchKind: String, Codable, Equatable, Hashable, Sendable {
    case song = "song"
    case artist = "artist"
    case album = "album"
    case playlist = "playlist"
    case show = "show"
    case query = "query"
}

/// Account-scoped persistence for recent searches (`PreferenceSuite.recentItems`).
///
/// - Each signed-in account has its own isolated key derived from a SHA-256 hash of its account key,
///   so switching accounts or signing out never leaks search history across users.
/// - On first sign-in after upgrading from an unscoped build, legacy `RecentItems.items` entries are
///   migrated into the signed-in account (preserving newer entries first) and the legacy key is removed.
/// - While signed out (`activeAccountKey == nil`), `items` is empty and writes are ignored unless an
///   explicit guest/offline account key is activated.
public final class RecentSearchesStore: ObservableObject, @unchecked Sendable {
    public let objectWillChange = ObservableObjectPublisher()

    public static let defaultMaxItems = AppSettings.maxRecentSearchItems
    private static let legacyKey = "items"
    private static let bucketPrefix = "items.v2."

    private let store: PreferenceStore
    private let maxItems: Int
    private let lock = NSLock()
    private var accountKey: String?

    public init(
        store: PreferenceStore = UserDefaultsPreferenceStore(),
        activeAccountKey: String? = nil,
        maxItems: Int = RecentSearchesStore.defaultMaxItems
    ) {
        self.store = store
        self.maxItems = max(1, maxItems)
        let normalized = Self.normalizeAccountKey(activeAccountKey)
        self.accountKey = normalized
        if let normalized {
            migrateLegacyLocked(intoAccountKey: normalized)
        }
    }

    /// The currently active account key, or `nil` when signed out.
    public var activeAccountKey: String? {
        lock.withSync { accountKey }
    }

    /// Recent searches for the active account, ordered newest first. Empty when signed out.
    public var items: [RecentSearchItem] {
        lock.withSync {
            guard let key = accountKey else { return [] }
            return readBucketLocked(storageKey: Self.bucketKey(for: key))
        }
    }

    /// Switches the active account scope. Passing `nil` (sign-out) hides the previous account's
    /// recent searches without deleting them so they return when that account signs back in.
    /// Passing a non-empty account key also migrates any legacy unscoped `RecentItems.items` entries.
    public func switchAccount(to newAccountKey: String?) {
        let normalized = Self.normalizeAccountKey(newAccountKey)
        let changed: Bool = lock.withSync {
            if let normalized {
                migrateLegacyLocked(intoAccountKey: normalized)
            }
            guard accountKey != normalized else { return false }
            accountKey = normalized
            return true
        }
        if changed {
            notifyChange()
        }
    }

    /// Records an opened search item (song, artist, album, playlist, show, or query) for the active
    /// account. Blank names or keys are ignored; duplicates by `(type, key)` move to the front.
    public func record(_ item: RecentSearchItem) {
        let trimmedName = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKey = item.key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedKey.isEmpty else { return }

        let didWrite: Bool = lock.withSync {
            guard let account = accountKey else { return false }
            let storageKey = Self.bucketKey(for: account)
            var list = readBucketLocked(storageKey: storageKey)
                .filter { !($0.type == item.type && $0.key == item.key) }
            list.insert(item, at: 0)
            if list.count > maxItems {
                list = Array(list.prefix(maxItems))
            }
            writeBucketLocked(list, storageKey: storageKey)
            return true
        }
        if didWrite {
            notifyChange()
        }
    }

    /// Convenience helper to record a plain text search query for the active account.
    public func recordQuery(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let normalizedKey = trimmed.lowercased()
        let item = RecentSearchItem(
            type: RecentSearchKind.query.rawValue,
            key: normalizedKey,
            name: trimmed
        )
        record(item)
    }

    /// Removes a single recent search entry matching `(type, key)` from the active account.
    public func remove(type: String, key: String) {
        let didWrite: Bool = lock.withSync {
            guard let account = accountKey else { return false }
            let storageKey = Self.bucketKey(for: account)
            let existing = readBucketLocked(storageKey: storageKey)
            let filtered = existing.filter { !($0.type == type && $0.key == key) }
            guard filtered.count != existing.count else { return false }
            if filtered.isEmpty {
                store.removeValue(forKey: storageKey, in: .recentItems)
            } else {
                writeBucketLocked(filtered, storageKey: storageKey)
            }
            return true
        }
        if didWrite {
            notifyChange()
        }
    }

    /// Clears all recent searches for the active account.
    public func clear() {
        let didWrite: Bool = lock.withSync {
            guard let account = accountKey else { return false }
            let storageKey = Self.bucketKey(for: account)
            guard store.contains(key: storageKey, in: .recentItems) else { return false }
            store.removeValue(forKey: storageKey, in: .recentItems)
            return true
        }
        if didWrite {
            notifyChange()
        }
    }

    /// Permanently removes stored recent searches for `targetAccountKey` (e.g. when removing a saved account).
    public func forgetAccount(_ targetAccountKey: String) {
        guard let normalized = Self.normalizeAccountKey(targetAccountKey) else { return }
        let didAffectActive: Bool = lock.withSync {
            let storageKey = Self.bucketKey(for: normalized)
            store.removeValue(forKey: storageKey, in: .recentItems)
            return accountKey == normalized
        }
        if didAffectActive {
            notifyChange()
        }
    }

    /// Discards any unmigrated legacy unscoped `RecentItems.items` entries without adopting them
    /// (for example when signing out before any account claimed legacy data).
    public func discardLegacyUnscopedItems() {
        lock.withSync {
            store.removeValue(forKey: Self.legacyKey, in: .recentItems)
        }
    }

    // MARK: - Private helpers

    private func migrateLegacyLocked(intoAccountKey account: String) {
        guard let raw = store.string(forKey: Self.legacyKey, in: .recentItems) else { return }
        defer { store.removeValue(forKey: Self.legacyKey, in: .recentItems) }

        guard let data = raw.data(using: .utf8),
              let legacyItems = try? JSONDecoder().decode([RecentSearchItem].self, from: data),
              !legacyItems.isEmpty else {
            return
        }

        let storageKey = Self.bucketKey(for: account)
        var merged = readBucketLocked(storageKey: storageKey)
        for legacy in legacyItems {
            let trimmedName = legacy.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedKey = legacy.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedName.isEmpty, !trimmedKey.isEmpty else { continue }
            let alreadyPresent = merged.contains { $0.type == legacy.type && $0.key == legacy.key }
            if !alreadyPresent {
                merged.append(legacy)
            }
        }
        if merged.count > maxItems {
            merged = Array(merged.prefix(maxItems))
        }
        writeBucketLocked(merged, storageKey: storageKey)
    }

    private func readBucketLocked(storageKey: String) -> [RecentSearchItem] {
        guard let raw = store.string(forKey: storageKey, in: .recentItems),
              let data = raw.data(using: .utf8),
              let list = try? JSONDecoder().decode([RecentSearchItem].self, from: data) else {
            return []
        }
        return list
    }

    private func writeBucketLocked(_ items: [RecentSearchItem], storageKey: String) {
        guard let data = try? JSONEncoder().encode(items),
              let text = String(data: data, encoding: .utf8) else { return }
        store.setString(text, forKey: storageKey, in: .recentItems)
    }

    private static func normalizeAccountKey(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func bucketKey(for accountKey: String) -> String {
        let digest = SHA256.hash(data: Data(accountKey.utf8))
        let hex = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        return "\(bucketPrefix)\(hex)"
    }

    private func notifyChange() {
        if Thread.isMainThread {
            objectWillChange.send()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.objectWillChange.send()
            }
        }
    }
}
