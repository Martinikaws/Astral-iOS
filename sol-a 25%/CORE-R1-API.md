# Astral Core API · Rounds 1 and 2

Use the `AstralCoreService` instance owned by `SessionStore` on the main actor. Mount its existing `signInView` during restore and playback. The new API is available on that instance.

## Library and track likes

```swift
// On @MainActor public final class AstralCoreService
public var libraryCapabilities: LibraryCapabilities { get }
public func libraryCollections(kind: CatalogCollection.Kind? = nil, offset: Int = 0,
                               limit: Int = 30) async throws -> LibraryPage<LibraryCollection>
public func likedTracks(offset: Int = 0, limit: Int = 30) async throws -> LibraryPage<LibraryTrack>
public func isTrackLiked(_ trackURI: String) async throws -> Bool
public func setTrackLiked(_ liked: Bool, trackURI: String) async throws
public func endProviderSession()

public struct LibraryCapabilities: Equatable, Sendable {
    public let canRead: Bool
    public let canWriteTrackLikes: Bool
}

public struct LibraryPage<Item: Equatable & Sendable>: Equatable, Sendable {
    public let items: [Item]
    public let totalCount: Int?
    public let nextOffset: Int?
}

public struct LibraryCollection: Equatable, Sendable {
    public let collection: CatalogCollection
    public let artworkURL: URL?
}

public struct LibraryTrack: Equatable, Sendable {
    public let song: CatalogSong
    public let artworkURL: URL?
}
```

- Check capability before showing Library or Like controls. Spotify supports both. In Round 2 YouTube Music can read playlists and Liked Music but cannot write hearts. A Spotify session can also play YouTube songs. Only show Spotify hearts on songs whose `source == .spotify`. Use `signInState` for account readiness.
- Start at offset `0` and use the exact `nextOffset` returned by Core until it is `nil`. The limit range is `1...50`. An empty mapped page with a next offset can occur when Spotify returns rows outside the supported types. `totalCount`, when present, counts provider rows.
- `libraryCollections(kind: nil)` returns saved Spotify albums and playlists from the library root. Pass `.album` or `.playlist` for a filtered page. YouTube Music supports `nil` and `.playlist` and rejects `.album` with `.libraryUnavailable`. Its offset APIs read provider continuations to reach the requested range. Open `item.collection` with `browse(_:)`. Play a Liked Songs row with `item.song`.
- Use `isTrackLiked(song.uri)` for the current state and pass the desired state explicitly to `setTrackLiked(_:trackURI:)`. Update the UI after the call returns successfully. A successful return includes Spotify membership confirmation. Liked Songs pages can briefly lag behind membership. A timed-out or unconfirmed write can still reach Spotify. For `.libraryChangeUnconfirmed`, read membership again before offering another write.
- Cancel outstanding UI tasks and clear the library and like state when the active service changes. Call `endProviderSession()` when discarding the service on sign-out, account switch, or cancelled sign-in or restore. It ends the lifetime of that service instance. The existing sign-out flow still owns website data removal. Keep using `stop()` for stopping playback on a retained service.

## Errors and sign-in state

```swift
// On @MainActor public final class AstralCoreService
@Published public private(set) var signInState: SignInState = .idle
@Published public private(set) var signInFailure: CoreProviderFailure?
@Published public private(set) var playbackFailure: CoreProviderFailure?

// Nested in AstralCoreService
public enum SignInState: Equatable, Sendable {
    case idle, connecting, needsSignIn, signedIn, failed
}

public enum CoreProviderFailure: LocalizedError, Equatable, Sendable {
    case signInRequired, offline, pageLoadFailed, pageLoadTimedOut, bridgeUnavailable
    case pageChanged, timedOut, permissionDenied, rateLimited, invalidRequest, invalidResponse
    case providerRejected, libraryUnavailable, libraryBusy, libraryChangeUnconfirmed
    case playback(PlaybackFailure), http(Int)

    public var errorDescription: String? { get }
    public static func from(_ error: Error) -> CoreProviderFailure?
}

public enum PlaybackFailure: LocalizedError, Equatable, Sendable {
    case invalidIndex, unavailable, wrongProvider, busy, ended, loadingFailed, playerUnavailable
    public var errorDescription: String? { get }
}
```

Use `CoreProviderFailure.from(error)` for errors thrown by a library, catalog or playback call. It returns `nil` for cancellation. Display `errorDescription` for actionable copy, show sign-in for `.signInRequired`, and show a retry for an offline, timed-out, or changed page. A playback failure can wrap `.playerUnavailable` even after sign-in succeeds. `signInFailure` carries the provider or navigation detail for sign-in and restore, and `playbackFailure` carries the latest recorded playback failure. Existing `lastError` and `lastPlaybackError` string properties are still available.

## Android reference

Paths are relative to `D:/Projects/Astral/artifacts/ios-ref-v1.1.13`.

| Operation | Source |
| --- | --- |
| `libraryV3` query hash | `base/api-spotify/src/main/resources/spotify/gql-ops.json:384` |
| `fetchLibraryTracks` query hash | `base/api-spotify/src/main/resources/spotify/gql-ops.json:252` |
| `searchTracks`, `searchAlbums`, `searchPlaylists` query hashes | `base/api-spotify/src/main/resources/spotify/gql-ops.json:648`, `:584`, `:628` |
| `getAlbum`, `fetchPlaylistContents` query hashes | `base/api-spotify/src/main/resources/spotify/gql-ops.json:272`, `:260` |
| Library variables, response paths and offsets | `base/api-spotify/src/main/kotlin/app/myspoti/spotify/SpotifyLibrary.kt:92`, `:115`, `:135` |
| Like membership, add, and remove | `base/api-spotify/src/main/resources/bridge/player-bridge.js:548`, `:549`, `:550` |

## Round 2B · Everyday catalog and library

These are additive APIs on the same `@MainActor AstralCoreService`. All results are real provider data. Empty pages, unavailable operations and errors are distinct. The UI owns cancelling obsolete tasks, binding results to the current service, registering songs and collections for navigation, and the DEBUG-only `-astralPreview` fixtures. No Core method supplies samples.

### Personal Home, discovery and artists

```swift
public func homeFeed(filter: HomeFeedFilterKind = .all) async throws -> HomeFeedSnapshot
public func categoryShelves(id: String, offset: Int = 0, limit: Int = 30) async throws -> LibraryPage<HomeFeedShelf>
public func categoryFeed(id: String, offset: Int = 0, limit: Int = 30) async throws -> LibraryPage<LibraryCollection>
public func newReleases(offset: Int = 0, limit: Int = 30) async throws -> LibraryPage<CatalogCollection>
public func artistPage(uri: String) async throws -> CatalogArtistPage
public func discography(artistURI: String, offset: Int = 0, limit: Int = 30) async throws -> LibraryPage<CatalogCollection>
public func radioTracks(seedURI: String) async throws -> [CatalogSong]
```

- Call `homeFeed` again to refresh. Spotify loads the provider Home facet (`.all`, `.music`, `.podcasts`) and Browse All tiles. `HomeFeedSnapshot` contains `greeting`, `shortcuts`, `shelves`, `categories`, `supportsPodcastFilter` and optional `categoryFailure`. If the tile request fails, present that error beside Browse and keep usable Home content. The `spotify:collection:tracks` shortcut opens Liked Songs. It is a library route with no `collection` value.
- Each `HomeFeedShelf` has `id`, `title`, `filterKind` and ordered `items`. Each `HomeFeedItem` has `uri`, `kind`, `title`, `subtitle`, `artworkURL`, optional `song` and optional `collection`. Use the provider URI for artist drill-in. Show, episode and profile cards are metadata only in this round.
- Use `HomeCategoryItem.id` unchanged for category routes. Tiles have `title`, `artworkURL` and optional `accentHex`. `categoryShelves` preserves titles and typed content. `categoryFeed` flattens only albums and playlists. Both page by **provider sections**, with up to 50 cards per section. Follow `nextOffset` even on an empty mapped page. Charts and Made for You follow the returned provider IDs when offered. `newReleases` reads Spotify's personal What's New feed.
- `CatalogArtistPage` has `artist` (URI, name, source, optional artwork), optional provider `biography`, `topTracks`, `releases` and `related`. Treat biography as provider text which may include markup. Spotify also offers paged discography and radio for track, album, playlist and artist URIs. Radio returns up to 50 playable tracks. It does not start playback.
- Signed-in YouTube Music loads its personal Home, the first shelf's shortcuts and direct artist pages with top songs, album cards and related artists. Its Home supports All and Music, with no podcast filter or category directory. Separate category, release, full discography and radio calls are Spotify-only.

### Search, metadata and source routing

```swift
public var supportsMixedSources: Bool { get }
public var mixedPlaybackView: WKWebView? { get }
public func searchTyped(_ term: String, type: CoreSearchResultType = .all,
                        includeMixedSources: Bool = false) async throws -> TypedSearchResult
public func mixedSearch(_ term: String) async throws -> TypedSearchResult
public func play(_ song: CatalogSong, authorizedURL: URL? = nil) async throws
public func play(_ songs: [CatalogSong], startingAt index: Int = 0) async throws
public func play(_ songs: [CatalogSong], startingAt index: Int = 0, contextURI: String) async throws
public func enqueue(_ song: CatalogSong, authorizedURL: URL? = nil, playNext: Bool = false) throws
```

`.all` returns music results. Individual filters are `.songs`, `.albums`, `.playlists`, `.artists` and, on Spotify, `.profiles`, `.podcasts` and `.episodes`. `TypedSearchResult` contains `songs: [CatalogSong]`, `collections: [CatalogCollection]`, `artists: [CatalogArtist]`, and `profiles`, `podcasts` and `episodes` as arrays of `HomeFeedItem`. `CatalogSong` includes `artistURIs`, `albumTitle`, `artworkURL`, `isExplicit`, `playlistItemID` and `source`. Collections include artwork and source. Contracts passes available metadata to `TrackItem` and `MediaCardItem`.

`mixedSearch` selects Songs with mixed sources enabled. The Spotify account remains primary. Only All and Songs can add anonymous YouTube Music songs and videos. Show the source from each song (`.spotify`, `.youtubeMusic`, `.local`). `isMixedSource` means the extra query succeeded. `youtubeFailure` lets the UI show that the extra provider failed while retaining Spotify results. Primary failures throw. YouTube Music sessions search their own catalog. General YouTube uploads outside the Music catalog have no separate index in this implementation.

Keep the primary `signInView` mounted. On Spotify, also mount the optional `mixedPlaybackView` with the same WebKit hosting approach. It uses a [nonpersistent website data store](https://developer.apple.com/documentation/webkit/wkwebsitedatastore/nonpersistent()) and loads on demand. The guest catalog sends no account cookies or authorization header. Queue selection, transport, end events, polling and route loss follow the actual source. A guest failure does not sign Spotify out. Pass the original songs in result order to `play`. Web pages are never native media URLs.

Search keeps Spotify order and adds unmatched YouTube songs. It checks URI first, then normalized title, lead artist, other credited artists when both lists have them, and positive durations within two seconds. Common upload labels, diacritics and featured-artist tags are normalized. Live and remix labels remain. Unknown durations do not establish recording equivalence. Playlist occurrences bypass this logic.

### Collection paging and library

```swift
public func collectionPage(_ collection: CatalogCollection, cursor: CollectionCursor? = nil,
                           limit: Int = 30) async throws -> CollectionPage
public func browse(_ collection: CatalogCollection) async throws -> [CatalogSong]
public func followedArtists(offset: Int = 0, limit: Int = 30) async throws -> LibraryPage<CatalogArtist>
public func followedShows(offset: Int = 0, limit: Int = 30) async throws -> LibraryPage<HomeFeedItem>
public func isLibraryItemSaved(uri: String) async throws -> Bool
public func setLibraryItemSaved(_ saved: Bool, uri: String) async throws
```

`CollectionPage.items` preserves duplicate songs and provider occurrence IDs. Its `totalCount` is optional. Pass `next` back unchanged to the same account, service and collection. Start with nil, discard on refresh or mutation, and finish only when `next == nil`. Spotify uses the 1–50 limit and raw offsets. YouTube Music chooses its own page size and uses continuation tokens. A repeated token or malformed page throws. `browse` loads the full list and propagates continuation failures.

Spotify supports membership reads and explicit saves/removals for tracks, albums, artists, shows and playlists. Artist and show membership means follow. Playlist membership uses the provider root list. Keep the existing confirmed track-like behavior. Refresh membership after an uncertain change. The outbox can retry desired membership after checking the current state.

### Playlist mutations

```swift
public var playlistMutationCapabilities: PlaylistMutationCapabilities { get }
public func editablePlaylists() async throws -> [EditablePlaylist]
public func playlistInfo(uri: String) async throws -> CatalogPlaylistInfo
public func createPlaylist(name: String, description: String? = nil, isPublic: Bool = false) async throws -> LibraryCollection
public func renamePlaylist(uri: String, name: String, description: String? = nil) async throws
public func setPlaylistPrivacy(uri: String, isPublic: Bool) async throws
public func setPlaylistCover(uri: String, jpeg: Data?) async throws
public func deleteOrUnfollowPlaylist(uri: String) async throws
public func addTracks(_ trackURIs: [String], toPlaylist uri: String) async throws
public func removePlaylistItems(_ ids: [String], fromPlaylist uri: String) async throws
public func movePlaylistItem(_ id: String, before: String?, inPlaylist uri: String) async throws
public func removeTracks(_ trackURIs: [String], fromPlaylist uri: String) async throws
public func reorderPlaylistTrack(uri: String, fromIndex: Int, toIndex: Int) async throws
```

- Gate with `canCreatePlaylist`, `canEditOwnedPlaylists`, `canReorderTracks` and `canAddTracks`. `editablePlaylists` lists add targets with `collection` and `canEditDetails`. Spotify `playlistInfo` returns `collection`, `description`, `ownerName`, `trackCount`, `canAdd`, `canEditDetails` and `isPublic` (nil when unknown or collaborative). Root-list ownership is checked again for edits. A Spotify collaborator with add permission can add. Metadata, cover, access, removal and reorder require ownership.
- Rename leaves description unchanged for nil and clears it for an empty string. Pass JPEG data up to 4 MiB or nil to clear the cover. Making a playlist private also removes it from the profile. Making it public grants viewer access. Delete/unfollow removes the playlist from the account library. A create can succeed before a privacy or description step fails. On `.libraryChangeUnconfirmed` refresh the provider list and check privacy before doing anything else.
- Send only tracks from the target provider. Spotify batches additions in groups of 100. For exact repeat handling use `CatalogSong.playlistItemID` from the selected occurrence. `before: nil` moves to the bottom. URI removal rejects duplicates. Index reorder reads the current full playable catalog list and uses zero-based final indices. Prefer IDs when the list is filtered or stale. Refresh after successful edits and after uncertain or partially completed batches. Never automatically replay item edits.
- Signed-in YouTube Music supports adding videos to playlists carrying its Edit action. Each response must confirm the requested video. Create, metadata changes, removal and reorder are unavailable for this provider.

### Queue modes and restore

```swift
@Published public private(set) var queue: AstralPlaybackQueue
public var queueModeCapabilities: QueueModeCapabilities { get }
public func setShuffle(_ enabled: Bool, smart: Bool = false) async throws
public func setRepeatMode(_ mode: CoreRepeatMode) async throws
public func setAutoplay(_ enabled: Bool) throws
public func select(at index: Int) async throws
public func remove(at index: Int) throws
public func move(from source: Int, to destination: Int) throws
public func next() async throws
public func previous() async throws
public func resume() async throws
public func pause() async throws
public func togglePlayPause() async throws
public func seek(to seconds: TimeInterval) async throws
public func checkpointQueue()
public func stop()
@Published public private(set) var accountIdentifier: String?
public var accountScope: String? { get }
@Published public private(set) var queueStorageFailed: Bool
```

- Observe `entries`, `current`, `index`, `nextIndex`, `contextURI`, `shuffleMode`, `repeatMode` and `autoplay`. `occurrenceID(at:)` provides a stable UUID. `origin(at:)` distinguishes `.context`, `.manual`, `.smart` and `.autoplay`. Use `canShuffle`, `canRepeat` and `canSmartShuffle`. Disable changes during ads and conflicting transport.
- Repeat `.off`, `.all` and `.one` map to UI off, context and track. One repeats on natural completion, while manual Next skips. Shuffle `.normal` permutes upcoming context entries. Turning it off restores remaining order. Manual additions and selection survive. `.smart` interleaves fresh Spotify radio suggestions for a Spotify playlist or `spotify:collection:tracks` supplied through `play(_:startingAt:contextURI:)`. This is a local queue using Spotify recommendations. A replacement context inherits normal shuffle, repeat and autoplay. Optional Spotify autoplay requests new radio songs when a Spotify track exhausts the queue. The mode never changes Spotify Connect settings.
- On sign-in, Core resolves the Spotify username or YouTube Music account key before publishing signed-in state. Missing identity disables durable restore. Use `accountIdentifier` as Agy2's `AstralAccountScope.accountId`. Core uses a separate provider-qualified SHA-256 digest (`accountScope`) for the queue. The app-only `libraryOutboxSender: ClosureLibraryOutboxSender?` in Contracts binds deferred membership changes to the current Spotify account. `CoreProviderFailure` conforms to `LibraryOutboxErrorClassifiable` there. Do not enqueue playlist occurrence edits.
- Core checkpoints on edits, mode changes, playback start, pause, seek, background and approximately 15 seconds of progress. It retains up to 100 entries around the active occurrence with context, modes and a clamped position. The local Application Support directory is [excluded from backup](https://developer.apple.com/documentation/foundation/urlresourcevalues/isexcludedfrombackup). Writes use [atomic replacement](https://developer.apple.com/documentation/foundation/nsdata/writingoptions/atomic) and [file protection](https://developer.apple.com/documentation/foundation/nsdata/writingoptions/completefileprotectionuntilfirstuserauthentication). Native URL queues are excluded. Sign-out and `stop()` clear the active checkpoint. An unreadable or mismatched checkpoint never starts playback. `queueStorageFailed` flags storage or validation failure.
- Restored selections remain paused. `resume()` starts the selected occurrence and applies the saved seek after a matching, nonbuffering, non-ad reading. Never call `play` just to render a restored queue.

### Verification and reference

The offline commands below run from `sol-a 25%`. The second command optionally compares operation identifiers against the local v1.1.13 registry. SwiftPM XCTest execution requires the macOS iOS simulator CI job.

```powershell
node Checks/ProviderBridges.test.js
node Tests/Fixtures/ProviderEdits.cjs D:/Projects/Astral/artifacts/ios-ref-v1.1.13/base/api-spotify/src/main/resources/spotify/gql-ops.json
```

Provider behavior was checked against `SpotifyMore.kt` (Home, Browse, What's New, radio), `SpotifyContent.kt` (search and artist routes), `SpotifyLibrary.kt` (membership, permissions, occurrences), `Mappers.kt`, `YtmLibrary.kt`, `YtmParse.kt`, `InnerTube.kt` and `YtmPlaylistEdit.kt` in the read-only snapshot. `MixedSearch.kt`, `HomeFeedModel.kt` and `LastSession.kt` informed recording matching, shortcuts and checkpoint size. No provider session or device outcome has been verified by the offline fixtures.
