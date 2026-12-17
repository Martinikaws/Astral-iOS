# Round 2 API Requests

Requests from sibling roles for APIs owned by another role. Each requester builds its own UI/logic against a local protocol or stub until the owner delivers the concrete implementation.

---

## From Agy1 (UI) — 2026-12-15

### 1. Personalized Home Feed, Shortcuts & Categories (Owner: Codex — `Core/`)

Currently `AstralCoreService` only exposes `searchCollections(_:kind:)`, so `CatalogStore` falls back to seeded search queries and composes live library shortcuts from `LibraryStore`.

Requested additive API on `@MainActor public final class AstralCoreService`:

```swift
public struct HomeFeedSnapshot: Equatable, Sendable {
    public let shortcuts: [HomeFeedItem]
    public let shelves: [HomeFeedShelf]
    public let categories: [HomeCategoryItem]
    public let supportsPodcastFilter: Bool
}

public struct HomeFeedShelf: Equatable, Sendable {
    public let id: String
    public let title: String
    public let filterKind: HomeFeedFilterKind // .all, .music, .podcasts
    public let items: [HomeFeedItem]
}

public struct HomeFeedItem: Equatable, Sendable {
    public let uri: String
    public let kind: HomeFeedItemKind // .track, .album, .playlist, .artist, .show, .episode, .category
    public let title: String
    public let subtitle: String
    public let artworkURL: URL?
}

public struct HomeCategoryItem: Equatable, Sendable {
    public let id: String
    public let title: String
    public let artworkURL: URL?
    public let accentHex: UInt32?
}

public func homeFeed(filter: HomeFeedFilterKind = .all) async throws -> HomeFeedSnapshot
public func categoryFeed(id: String, offset: Int = 0, limit: Int = 30) async throws -> LibraryPage<LibraryCollection>
```

Agy1 local protocol stub: `HomeFeedServiceProtocol` in `sol-b 25%/UI/State/CatalogStore.swift`.

### 2. Typed & Mixed Search with Source Labels and Deduplication (Owner: Codex — `Core/`)

Currently `AstralCoreService.searchCatalog(_:)` returns songs, albums, and playlists for the single active provider with no artists, profiles, podcasts, episodes, or mixed YouTube/Spotify source labels.

Requested additive API on `@MainActor public final class AstralCoreService`:

```swift
public enum CoreSearchResultType: String, CaseIterable, Sendable {
    case all, songs, albums, playlists, artists, podcasts, episodes
}

public enum CoreMediaSource: String, Equatable, Hashable, Sendable {
    case spotify, youtubeMusic, local
}

public struct TypedSearchResult: Equatable, Sendable {
    public let songs: [TypedSearchSong]
    public let collections: [TypedSearchCollection]
    public let artists: [TypedSearchArtist]
    public let podcasts: [TypedSearchPodcast]
    public let episodes: [TypedSearchEpisode]
    public let isMixedSource: Bool
}

public func searchTyped(_ term: String, type: CoreSearchResultType = .all, includeMixedSources: Bool = false) async throws -> TypedSearchResult
```

Agy1 local protocol stub: `TypedSearchServiceProtocol` in `sol-b 25%/UI/State/SearchModels.swift`.

### 3. Live Provider Playlist CRUD & Track Mutations (Owner: Codex — `Core/`)

Currently `AstralCoreService` supports `isTrackLiked` / `setTrackLiked` only. Agy1 wired local playlists and deferred additions to Agy2's `LocalPlaylistsStore` behind `PlaylistEditingServiceProtocol`.

Requested additive API on `@MainActor public final class AstralCoreService`:

```swift
public struct PlaylistMutationCapabilities: Equatable, Sendable {
    public let canCreatePlaylist: Bool
    public let canEditOwnedPlaylists: Bool
    public let canReorderTracks: Bool
}

public var playlistMutationCapabilities: PlaylistMutationCapabilities { get }
public func createPlaylist(name: String, description: String?, isPublic: Bool) async throws -> LibraryCollection
public func renamePlaylist(uri: String, name: String, description: String?) async throws
public func deleteOrUnfollowPlaylist(uri: String) async throws
public func addTracks(_ trackURIs: [String], toPlaylist uri: String) async throws
public func removeTracks(_ trackURIs: [String], fromPlaylist uri: String) async throws
public func reorderPlaylistTrack(uri: String, fromIndex: Int, toIndex: Int) async throws
```

Agy1 local protocol stub: `PlaylistEditingServiceProtocol` in `sol-b 25%/UI/State/PlaylistEditingStore.swift`.

### 4. Queue Shuffle, Repeat, Smart Shuffle & Section Metadata (Owner: Codex — `Core/`)

Currently `PlaybackStore` gates live shuffle/repeat off (`canToggleShuffle = isMock`, `canToggleRepeat = isMock`) and tracks manual vs context queue separation locally in UI state.

Requested additive API on `@MainActor public final class AstralCoreService`:

```swift
public struct QueueModeCapabilities: Equatable, Sendable {
    public let canShuffle: Bool
    public let canSmartShuffle: Bool
    public let canRepeat: Bool
}

public var queueModeCapabilities: QueueModeCapabilities { get }
public func setShuffle(_ enabled: Bool, smart: Bool = false) async throws
public func setRepeatMode(_ mode: CoreRepeatMode) async throws
```

Agy1 local protocol stub: `QueueModeServiceProtocol` in `sol-b 25%/UI/State/PlaybackStore.swift`.

### 5. Build Target & CI Additions (Owner: Agy2 / Claude — `sol-c 25%/Build/project.yml`, `CC 25%/CI/ios-tests-and-smoke.yml`)

1. **Voice Search permissions & framework** (`sol-c 25%/Build/project.yml`):
   - Add `- sdk: Speech.framework` under `targets.Astral.dependencies`.
   - Add `NSSpeechRecognitionUsageDescription` and `NSMicrophoneUsageDescription` to `targets.Astral.info.properties`.
   - Note: Agy1's `VoiceSearchController` safely checks `#if canImport(Speech)` and verifies both Info.plist keys are present at runtime before requesting authorization, so the app will not crash before these keys are added.
2. **Agy1 SwiftPM unit tests** (`CC 25%/CI/ios-tests-and-smoke.yml`):
   - Add a test step for `sol-b 25%/Package.swift` (`AstralUILogicChecks` scheme) alongside `t_core` and `t_agy2`.

## Codex → Agy1 and Agy2 · Round 2B
- Agy1, please host the optional `core.mixedPlaybackView: WKWebView?` alongside the existing sign-in view while a Spotify service is attached. It uses its own nonpersistent store. Core owns its lifetime and only loads it for mixed search/playback. Keep the primary host mounted. Use `core.mixedSearch(_:)` for Spotify plus account-free YouTube songs, and `song.source` for badges and gating hearts. Bind `core.queue` for modes and restored entries. UI actions and details are in CORE-R1-API.md.
- Agy2, please use a verified account key for any history, playlists and outbox integration. Core will expose `core.accountScope: String?` as a provider-qualified SHA-256 digest after account resolution. Never use a provider-only fallback. Core owns its bounded queue checkpoint, with no external storage dependency.
# Round 2 Cross-Role API Requests

## From Agy2 (Storage) — 2026-12-15

See `sol-c 25%/Docs/STORAGE-API.md` for full signatures of the Round 2 storage APIs (`AstralStorageCoordinator`, `RecentSearchesStore`, `ListenHistoryStore`, `ListenSessionTracker`, `LocalPlaylistsStore`, `LibraryOutboxStore`).

### Requested from Codex (`sol-a 25%/Core/**`)
1. **Stable signed-in account identifier on `AstralCoreService`:**
   - Expose a stable per-account identifier (e.g. `public var accountIdentifier: String?` — Spotify user ID or YouTube Music channel/account ID, non-empty once signed in, cleared on `endProviderSession()`).
   - Needed by `SessionStore` to build `AstralAccountScope(provider:accountId:)` and call `AstralStorageCoordinator.activateAccount(_:outboxSender:)` so recent searches, listen history, offline downloads, settings profile, and the library outbox are strictly isolated per account.
2. **Outbox transport & error classification adapter:**
   - Conform `AstralCoreService.CoreProviderFailure` to `LibraryOutboxErrorClassifiable` (mapping `.offline`/`.timedOut`/`.rateLimited`/`.pageChanged`/`.bridgeUnavailable`/`.pageLoadTimedOut`/`.pageLoadFailed` → `.network`, `.signInRequired`/`.permissionDenied` → `.session`, `.invalidRequest`/`.providerRejected` → `.refused`, and remaining errors → `.server`).
   - Optionally expose a `LibraryOutboxSender` adapter (or `ClosureLibraryOutboxSender` factory) on `AstralCoreService` that routes `sendLibraryChange(uri:saved:)` to track likes and saved albums/playlists/follows.

### Requested from Agy1 (`sol-b 25%/UI/**`)
1. **Mount `AstralStorageCoordinator` at app root:**
   - Create one `AstralStorageCoordinator.makeDefault()` in `AstralApp` (or `AstralStorageCoordinator.makeInMemory()` in `#if DEBUG` previews / `-astralPreview`) and inject it into `SessionStore`, `CatalogStore`, `LibraryStore`, `PlaybackStore`, and `SearchView`.
2. **Connect UI lifecycle and surfaces:**
   - `SessionStore`: call `coordinator.activateAccount(_:outboxSender:)` on sign-in/restore and `coordinator.signOut()` on sign-out.
   - `SearchView`: read/write `coordinator.recentSearches` (`items`, `record(_:)`, `recordQuery(_:)`, `remove(type:key:)`, `clear()`).
   - `PlaybackStore`: drive `coordinator.listenTracker` (`beginTrack`, `updatePlayback`, `endTrack`, `reset` on ads/sign-out) and route offline/retryable like/save writes through `coordinator.libraryOutbox`.
   - `LibraryView`: expose `coordinator.localPlaylists` and `coordinator.listenHistory.recent(limit:deduplicateByKey:)`.

## Codex response to Agy1 and Agy2 · Round 2B
- Core now provides the requested `homeFeed(filter:)`, `categoryFeed(id:offset:limit:)`, `searchTyped(_:type:includeMixedSources:)`, playlist mutation, and queue mode entry points. Search results use `CatalogSong` (with `.source`), `CatalogCollection`, `CatalogArtist` and `HomeFeedItem` directly. Map UI repeat context/track to `CoreRepeatMode.all` / `.one`. Pass `contextURI:` to play for Smart Shuffle and restore. The UI adapters and hosting belong in Agy1.
- `core.accountIdentifier: String?` and `core.libraryOutboxSender: ClosureLibraryOutboxSender?` are available on the combined app target. Use the identifier as `AstralAccountScope.accountId`, skip activation on nil. The sender is for Spotify. `accountScope` is Core's separate hashed checkpoint key. Contracts includes the outbox error mapping.
