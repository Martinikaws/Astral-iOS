# Astral iOS Storage API (`sol-c 25%/Storage`)

Round 2 Part B storage APIs for UI (`sol-b 25%/UI`) and Core (`sol-a 25%/Core`).

All types below live in `sol-c 25%/Storage/*.swift`, target **iOS 15.0+**, compile into the single `Astral` app target (`sol-c 25%/Build/project.yml`) and the `AstralStorage` SwiftPM library (`sol-c 25%/Package.swift`), and are thread-safe (`@unchecked Sendable` with internal `NSLock`; `ObservableObject` notifications always dispatch on the main thread).

> **Preview / Release rule:** `AstralStorageCoordinator.makeInMemory()` creates an empty, isolated temporary store with **zero sample entries**. Keep `-astralPreview` sample fixtures strictly inside `#if DEBUG` in UI.

---

## 1. Unified Coordinator (`AstralStorageCoordinator`)

File: `sol-c 25%/Storage/AstralStorageCoordinator.swift`

`AstralStorageCoordinator` is the single root object that connects account-scoped stores to sign-in, account switching, sign-out, and account removal.

```swift
public enum StorageAccountProvider: String, Codable, Equatable, Hashable, Sendable {
    case spotify = "spotify"
    case youtubeMusic = "ytmusic"
    case guest = "guest"
}

public struct AstralAccountScope: Codable, Equatable, Hashable, Sendable {
    public let provider: StorageAccountProvider
    public let accountId: String
    public init?(provider: StorageAccountProvider, accountId: String)

    public var storageKey: String       // "<provider>:<accountId>"
    public var offlineUserId: String    // 32-char SHA-256 hex safe for filesystem paths
    public var settingsProfile: String  // same as storageKey
}

public final class AstralStorageCoordinator: ObservableObject, @unchecked Sendable {
    public let directories: StorageDirectories
    public let preferences: PreferenceStore
    public let settings: AppSettings
    public let recentSearches: RecentSearchesStore
    public let listenHistory: ListenHistoryStore
    public let listenTracker: ListenSessionTracker
    public let localPlaylists: LocalPlaylistsStore
    public let libraryOutbox: LibraryOutboxStore
    public let offlineTracks: OfflineTrackStore
    public let playbackCache: PlaybackCacheStore

    public var activeAccount: AstralAccountScope? { get }

    public static func makeDefault(
        subdirectory: String = "Astral",
        userDefaults: UserDefaults = .standard,
        fileManager: FileManager = .default
    ) throws -> AstralStorageCoordinator

    public static func makeInMemory(
        rootDirectory: URL? = nil,
        autoSyncOutbox: Bool = false,
        fileManager: FileManager = .default
    ) throws -> AstralStorageCoordinator

    public func loadPersistentStores()

    @discardableResult
    public func activateAccount(
        _ account: AstralAccountScope,
        outboxSender: LibraryOutboxSender? = nil
    ) -> AccountActivationReport

    public func signOut()
    public func forgetAccount(_ account: AstralAccountScope)
    public func handleConnectivityRestored()
}
```

### Lifecycle wiring
1. **App launch:** Create one `AstralStorageCoordinator.makeDefault()` (or `makeInMemory()` in DEBUG previews/tests). If an account was previously active, `activeAccount`, `settings.activeProfile`, and `recentSearches` are restored automatically.
2. **Sign-in / account switch:** Once Core resolves the signed-in account ID, call `coordinator.activateAccount(scope, outboxSender: coreSender)`. This resets `listenTracker`, updates `settings.activeProfile`, switches `recentSearches` (migrating any legacy unscoped items), claims `listenHistory` and `offlineTracks`, attaches `outboxSender`, and claims/flushes `libraryOutbox`.
3. **Sign-out:** Call `coordinator.signOut()`. This detaches the outbox sender, parks `listenHistory` and `offlineTracks`, moves unknown-account outbox edits to `~aside`, hides `recentSearches`, and resets `settings.activeProfile`.
4. **Account removal:** Call `coordinator.forgetAccount(scope)` to delete parked history, recent searches, outbox entries, and parked offline files for that account.
5. **Network / session ready:** Call `coordinator.handleConnectivityRestored()` to cancel backoff sleep and retry queued outbox mutations immediately.

`active_storage_account` in `PreferenceSuite.myspotiPrefs` is marked device-local and excluded from `:pass` transfers.

---

## 2. Recent Searches (`RecentSearchesStore`)

File: `sol-c 25%/Storage/RecentSearchesStore.swift` (model `RecentSearchItem` in `SettingsStore.swift`)

```swift
public enum RecentSearchKind: String, Codable, Equatable, Hashable, Sendable {
    case song, artist, album, playlist, show, query
}

public final class RecentSearchesStore: ObservableObject, @unchecked Sendable {
    public static let defaultMaxItems: Int // 20
    public var activeAccountKey: String? { get }
    public var items: [RecentSearchItem] { get }

    public func switchAccount(to newAccountKey: String?)
    public func record(_ item: RecentSearchItem)
    public func recordQuery(_ query: String)
    public func remove(type: String, key: String)
    public func clear()
    public func forgetAccount(_ targetAccountKey: String)
    public func discardLegacyUnscopedItems()
}
```

- **Isolation:** Each account stores its list in `PreferenceSuite.recentItems` under `items.v2.<sha256>`. Signed-out state returns `[]` and ignores writes.
- **Migration:** On the first non-nil `switchAccount(to:)`, legacy unscoped `RecentItems.items` entries are merged behind any newer entries and the legacy key is removed.
- **Deduplication:** Matching `(type, key)` moves to index `0`; blank `name` or `key` is ignored; list is capped at `maxItems` (default 20).

---

## 3. Listen History & Session Tracker (`ListenHistoryStore`, `ListenSessionTracker`)

File: `sol-c 25%/Storage/LocalLibraryStore.swift`

```swift
public enum ListenSource: String, Codable, Equatable, Hashable, Sendable {
    case spotify = "SPOTIFY"
    case youtubeMusic = "YOUTUBE_MUSIC"
    case download = "DOWNLOAD"
    case local = "LOCAL"
}

public final class ListenHistoryStore: ObservableObject, @unchecked Sendable {
    public static let minPlayedMs: Int64 // 30_000
    public var currentOwner: String? { get }

    public func record(_ listen: ListenRecord, timeZone: TimeZone = .current)
    public func all() -> [ListenRecord]
    public func recent(limit: Int = 50, deduplicateByKey: Bool = false) -> [ListenRecord]
    public func playCount(forKey key: String) -> Int
    @discardableResult
    public func remove(atMs: Int64, key: String, timeZone: TimeZone = .current) -> Bool
    public func clear()

    // Per-account parking/claiming (managed automatically by AstralStorageCoordinator)
    public func park(accountKey: String?)
    public func claim(accountKey: String)
    public func forget(accountKey: String)

    // Recap & stats
    public func recap(sinceMs: Int64) -> ListenRecap
    public func weekly(weeks: Int = 8, nowMs: Int64 = ..., calendar: Calendar = .current) -> [WeeklyListenBucket]
    public func totalMinutesListened(timeZone: TimeZone = .current) -> Int64
    public func listeningStreak(nowMs: Int64 = ..., calendar: Calendar = .current) -> Int
    public func timeListenedSummary(nowMs: Int64 = ..., calendar: Calendar = .current, locale: Locale = .current) -> TimeListenedSummary
}
```

### Playback threshold helper (`ListenSessionTracker`)
Call from `PlaybackStore` / Core playback observer so listens are recorded automatically after 30 seconds of active (non-paused) playback without double-counting:

```swift
public final class ListenSessionTracker: @unchecked Sendable {
    public struct TrackMetadata: Equatable, Sendable {
        public let key: String
        public let title: String
        public let artist: String
        public let album: String
        public let cover: String
        public let source: ListenSource
        public let artists: [String]?
    }

    @discardableResult public func beginTrack(_ metadata: TrackMetadata, isPlaying: Bool = true, nowMs: Int64 = ...) -> ListenRecord?
    @discardableResult public func updatePlayback(isPlaying: Bool, nowMs: Int64 = ...) -> ListenRecord?
    @discardableResult public func endTrack(nowMs: Int64 = ...) -> ListenRecord?
    public func reset() // Call on sign-out or ad playback
}
```

---

## 4. Local Playlists (`LocalPlaylistsStore`)

File: `sol-c 25%/Storage/LocalLibraryStore.swift`

```swift
public final class LocalPlaylistsStore: ObservableObject, @unchecked Sendable {
    public var isLoadFailed: Bool { get }
    public var playlists: [String: LocalPlaylist] { get }
    public var additions: [String: [LocalPlaylistItem]] { get }

    public func load()
    public func list() -> [LocalPlaylist] // newest first
    public func playlist(id: String) -> LocalPlaylist?

    @discardableResult
    public func create(name: String, items: [LocalPlaylistItem] = []) -> LocalPlaylist
    public func rename(id: String, name: String)
    public func delete(id: String)

    public func addItem(_ item: LocalPlaylistItem, toPlaylist id: String)
    public func addItems(_ items: [LocalPlaylistItem], toPlaylist id: String)
    public func removeItem(key: String, fromPlaylist id: String)
    public func reorderItem(inPlaylist id: String, fromIndex: Int, toIndex: Int)
    public func containsTrack(uri: String, inPlaylist id: String) -> Bool

    public func searchPlaylists(query: String) -> [LocalPlaylist]
    public func searchItems(inPlaylist id: String, query: String) -> [LocalPlaylistItem]

    // Local files appended to provider playlists ("Added on this device")
    public func addToSpotifyPlaylist(spotifyPlaylistId: String, item: LocalPlaylistItem)
    public func removeFromSpotifyPlaylist(spotifyPlaylistId: String, itemKey: String)
    public func additions(forSpotifyPlaylist spotifyPlaylistId: String) -> [LocalPlaylistItem]
}
```

- **Migration & recovery:**
  - Legacy unversioned / `version == 0` JSON files are automatically migrated to schema `version: 1` on load.
  - Corrupt or truncated `local_playlists.json` automatically recovers from `local_playlists.json.bak`.
  - Files written by a newer schema (`version > 1`) are preserved untouched and set `isLoadFailed == true` so subsequent edits cannot clobber them.

---

## 5. Offline Library Outbox (`LibraryOutboxStore`)

File: `sol-c 25%/Storage/LibraryOutboxStore.swift` (persistence book `LibraryOutboxBook` in `LocalLibraryStore.swift`)

```swift
public enum LibraryOutboxFailure: Equatable, Sendable {
    case network   // offline, timeout, 408/429, page reload -> keep & pause pass
    case server    // 5xx / unknown -> keep & continue remaining items, then backoff
    case session   // 401/403 / signInRequired -> keep & pause pass
    case refused   // 400/404/410 / invalidRequest -> drop permanently
}

public protocol LibraryOutboxErrorClassifiable: Error {
    var outboxFailureCategory: LibraryOutboxFailure { get }
}

public protocol LibraryOutboxSender: Sendable {
    func sendLibraryChange(uri: String, saved: Bool) async throws
    func waitUntilReady() async
    func currentAccountId() -> String?
}

public final class LibraryOutboxStore: ObservableObject, @unchecked Sendable {
    public var activeAccountId: String? { get }
    public var pendingEntries: [LibraryOutboxEntry] { get }
    public var pendingCount: Int { get }
    public var keptForOtherAccountsCount: Int { get }
    public var consecutiveFailures: Int { get }
    public var isSyncing: Bool { get }
    public var lastFailure: LibraryOutboxFailure? { get }

    public func pendingState(forURI uri: String) -> Bool?
    public func attachSender(_ newSender: LibraryOutboxSender?)
    public func enqueue(uri: String, saved: Bool)
    public func signedIn(accountId: String)
    public func signedOut()
    public func forgetAccount(_ accountId: String)
    public func requestSync()
    @discardableResult
    public func flushNow(scheduleRetryOnFailure: Bool = true) async -> LibraryOutboxFlushResult
    public func stop()
}
```

- **Backoff schedule (`LibraryOutboxBackoff`):** `5s, 10s, 20s, 40s, 80s, 160s, 320s, 600s` (capped at 10 minutes), reset to `0` failures on a clean pass.
- **Single-flight coalescing:** Concurrent `requestSync()` / `flushNow()` calls never overlap or send the same entry twice; any new edit or connectivity wakeup cancels the sleeping retry timer and runs immediately.
- **Legacy migration:** Any legacy unscoped `library_outbox.pending` map is adopted into the active account when signed in (with newer taps winning) or parked into `~aside` when signed out, then deleted.

---

## 6. Hidden Songs & 30-Day Snooze (`AppSettings`)

File: `sol-c 25%/Storage/SettingsStore.swift`

```swift
public struct HiddenSong: Codable, Equatable, Identifiable, Sendable {
    public static let thirtyDaysMs: Int64 // 2_592_000_000
    public let id: String
    public let title: String
    public let artist: String
    public let cover: String
    public let snoozedUntilMs: Int64 // 0 = permanently hidden
    public func isActive(atMs nowMs: Int64 = ...) -> Bool
}

// On AppSettings:
public var hiddenSongs: [HiddenSong] { get }
public func activeHiddenSongs(atMs nowMs: Int64 = ...) -> [HiddenSong]
public func isSongHidden(trackId: String, atMs nowMs: Int64 = ...) -> Bool
public func hideSong(id: String, title: String, artist: String, cover: String = "", snooze30Days: Bool, nowMs: Int64 = ...)
public func unhideSong(trackId: String)
public func pruneExpiredSnoozes(atMs nowMs: Int64 = ...)
```
