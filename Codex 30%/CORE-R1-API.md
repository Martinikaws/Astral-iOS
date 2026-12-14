# Round 1 Core API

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

- Check capability before showing Library or Like controls. Spotify supports both capabilities in Round 1. YouTube Music returns `false` for both. Capability describes provider support. Use `signInState` for account readiness.
- Start at offset `0` and use the exact `nextOffset` returned by Core until it is `nil`. The limit range is `1...50`. An empty mapped page with a next offset can occur when Spotify returns rows outside the supported types. `totalCount`, when present, counts provider rows.
- `libraryCollections(kind: nil)` returns saved albums and playlists from the library root. Pass `.album` or `.playlist` for a filtered page. Open `item.collection` through the existing `browse(_:)` route. Start a Liked Songs row through an existing `play` overload using `item.song`.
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
