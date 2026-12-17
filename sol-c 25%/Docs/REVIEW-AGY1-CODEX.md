# Independent Compile-Error & Logic Review: `sol-b 25%` and `sol-a 25%`

- **Reviewer:** Agy2 (read-only static review; no files in `sol-b 25%`, `sol-a 25%`, or `CC 25%` were modified).
- **Status:** **Unbuilt locally** (no Mac / Xcode / Swift compiler here). Findings are based on static inspection against Swift 5.9 for iOS 16.0 (plus Swift 5.10/6 strict-concurrency notes) and `CC 25%/Contracts/Contracts.swift`.
- **Scope:** **All 42 Swift files** across `sol-b 25%` (26 files in `UI/`) and `sol-a 25%` (11 files in `Core/`, 4 files in `Tests/`, and `Package.swift`).
- **Snapshot audited:** `2026-12-14 ~18:10 +01:00` (after Claude's fix on Agy1's behalf to `PlaybackStore.swift` / `CatalogStore.swift` and Codex Session 8 fixes).

---

## Status of Claude's 18:04 Build Errors (GitHub Actions Run `49342512158`)

All three errors reported in the `2026-12-14 18:04` Claude note were captured mid-edit and are **already resolved** in the current files on disk:

| 18:04 Error | Current Status | Evidence in Current Snapshot |
|---|---|---|
| `OnboardingView.swift:97` (`$session.signIn` / binding misuse) | **Resolved** | `OnboardingView.swift:97` now calls `if session.beginSignIn(provider: provider) != nil` directly on `@EnvironmentObject private var session: SessionStore`. |
| `ProviderSignInSheetView.swift:560` (`$session.signIn` / binding misuse) | **Resolved** | File was rewritten to 219 lines hosting `core.signInView` via `HostedWebView`; no `$session` or `signIn(...)` call remains. |
| `PlaybackStore.swift:68` (`@MainActor` initializer called from nonisolated default argument) | **Resolved** | `PlaybackStore.swift:68,74` (and `CatalogStore.swift:46-47`) now take `registry: CatalogRegistry? = nil` and initialize `self.registry = registry ?? CatalogRegistry()` inside the `@MainActor` `init`. |

### Global Static Checks (Current Snapshot)
- **Duplicate top-level non-private types across combined app target:** **0** (211 unique types across `sol-b 25%/UI`, `sol-a 25%/Core`, `CC 25%/Contracts`, `sol-c 25%/{Storage,Pass,Lyrics,Extensions}`).
- **iOS 17+-only APIs in `sol-b 25%` or `sol-a 25%`:** **0 found** (no `@Observable`, `@Bindable`, two-arg `.onChange`, `ContentUnavailableView`, `.topBarTrailing`, etc.).
- **Hard Swift 5.9 iOS 16 app-target syntax/type errors in `sol-b 25%` and `sol-a 25%/Core`:** **0 certain compile blockers** remain for the combined `iphoneos` Swift 5-mode app build (see **C-1** for a **certain** macOS `swift test` compile failure in `sol-a 25%/Package.swift`, **M-1** for **certain** Swift 5.9/6 strict-concurrency errors in `sol-b 25%`, and **C-2** / **H-1..H-6** for critical/high runtime and logic bugs).

---

## Findings Ranked by Severity

Confidence legend: **`certain`** = directly provable from Swift 5.9 / iOS 16 rules or code paths on disk; **`likely`** = depends on runtime WebKit / iOS / SDK behavior that must be confirmed on macOS CI or device.

---

### Critical

#### [C-1] `sol-a 25%/Package.swift` fails to compile under bare macOS `swift test` (`certain`)
- **Owner:** Codex
- **Location:** `sol-a 25%/Package.swift:7`, `sol-a 25%/Core/SingleTrackPlayer.swift:27,50-51,125,139,194,246`, `sol-a 25%/Core/AstralCoreService.swift:29,258-259,300,319`, `sol-a 25%/Core/ProviderPage.swift:48`
- **Category:** Platform SDK compile error (SwiftPM test harness)
- **Problem:** `Package.swift` declares `platforms: [.iOS(.v15)]` only, and `Core/` uses iOS-only Apple SDK APIs (`AVAudioSession`, `WKWebViewConfiguration.allowsInlineMediaPlayback`). While the iOS 16 app target (`iphoneos`) compiles these cleanly, running `swift test` directly on a macOS CI runner (which targets macOS by default) will fail with undefined symbol errors for `AVAudioSession` and `allowsInlineMediaPlayback`.
- **Smallest fix (for Codex / Claude CI):** Always run `sol-a 25%` tests via `xcodebuild test` against an **iOS Simulator** destination (do not run bare `swift test` on macOS). Only add `#if os(iOS)` guards if pure-macOS `swift test` is later required.

#### [C-2] `core.signInView` (`WKWebView`) is detached from the window hierarchy during session restore and after sign-in (`likely`)
- **Owner:** Agy1
- **Location:** `sol-b 25%/UI/App/AstralApp.swift:54-68,100-134`, `sol-b 25%/UI/Screens/ProviderSignInSheetView.swift:103`, `sol-b 25%/UI/Navigation/MainShellView.swift:30-47`
- **Category:** Runtime / WebKit architecture bug (v1 playback & restore blocker)
- **Problem:** `HostedWebView(webView: core.signInView)` is only mounted inside `ProviderSignInSheetView`. During cold-launch `restoreSessionIfPossible()` (`RestoringSessionView`) and immediately after sign-in succeeds (`MainShellView`), `core.signInView` is not attached to any `UIWindow`. On iOS, an unattached `WKWebView` is aggressively throttled/suspended by WebKit, and both Spotify Web Player (EME/audio) and YouTube Music (`#movie_player`) frequently stall or fail to start audio or fire JS bridge timers when off-window.
- **Smallest fix (for Agy1):** Mount a `1×1` hidden `HostedWebView(webView: core.signInView)` (`.frame(width: 1, height: 1).opacity(0.01).allowsHitTesting(false).accessibilityHidden(true)`) inside `RootFlowView` (`AstralApp.swift:55`) whenever `session.core != nil` and the interactive sign-in sheet is **not** presenting it (a `UIView` can only have one superview at a time, so track `isSignInSheetPresented` in `SessionStore` or `RootFlowView` to avoid reparenting conflicts).

---

### High

#### [H-1] Dismissed `PlaybackErrorBanner` reappears every second, and catalog errors leak into the playback banner (`certain`)
- **Owner:** Agy1 (with optional split in Codex)
- **Location:** `sol-b 25%/UI/State/PlaybackStore.swift:57,141-143,184-186`, `sol-b 25%/UI/Components/PlaybackErrorBanner.swift:32-34`, `sol-a 25%/Core/AstralCoreService.swift:15,145`
- **Category:** Logic bug
- **Problem:**
  1. `dismissError()` sets `playback.errorMessage = nil`, leaving `core.lastError` non-nil. Within 1 second, `AstralCoreService.monitorWebPlayback` updates `reading`, firing `core.objectWillChange` -> `syncFromCore()` -> `if let message = core.lastError, message != errorMessage { errorMessage = message }`, which immediately brings the dismissed banner back.
  2. Because `AstralCoreService.lastError` records both catalog and playback errors, any Home/Search/Browse error is shown twice: inline in `SearchView`/`HomeView` **and** in `PlaybackErrorBanner` at the top of `MainShellView`.
- **Smallest fix (for Agy1):** Add `private var lastSeenCoreError: String?` in `PlaybackStore`. In `syncFromCore()`, only assign `errorMessage` when `core.lastError != lastSeenCoreError`, then update `lastSeenCoreError = core.lastError`. Reset `lastSeenCoreError = nil` in `resetPlaybackState()`.

#### [H-2] HTTP or client-side redirects during `open()` / `openTrack()` make `waitUntilReady()` throw `.reloaded` (`likely`)
- **Owner:** Codex
- **Location:** `sol-a 25%/Core/ProviderPage.swift:91-108,127-141`
- **Category:** Logic bug (WebKit navigation lifecycle)
- **Problem:** `open()` and `YouTubeMusicSession.openTrack(_:)` call `load(url)` -> `begin(started)` (setting `generation = G`), and callers immediately await `waitUntilReady()` (which loops `while generation == channel.generation`). If the provider triggers a second provisional navigation or redirect (`started !== navigation`), `didStartProvisionalNavigation` (`line 139`) calls `begin(navigation)` -> `invalidate(.loading)` -> `channel.reset()` (`generation = G + 1`), causing `waitUntilReady()` to abort immediately with `PageChannel.Failure.reloaded` instead of waiting for the redirected page to reach `.ready`.
- **Smallest fix (for Codex):** In `waitUntilReady(while:)`, only fail with `.reloaded` if `phase` leaves `.loading` without becoming `.ready` (or if an explicit external `load`/`reload` supersedes the current call via `isCurrent()`), rather than aborting on every `WKNavigation` redirect while `phase == .loading`.

#### [H-3] Swiping down `ProviderSignInSheetView` skips `session.cancelSignIn()` (`certain`)
- **Owner:** Agy1
- **Location:** `sol-b 25%/UI/Screens/OnboardingView.swift:43-48`
- **Category:** Logic bug (sheet lifecycle)
- **Problem:** Tapping the toolbar "Cancel" button calls `session.cancelSignIn()` (`ProviderSignInSheetView.swift:117`), but `.sheet(item: $signInSheetProvider)` has no `onDismiss:` closure. If the user swipes down to dismiss the sheet before sign-in completes, `session.core` and its active `WKWebView` stay alive on Onboarding and could unexpectedly transition `authStage` later.
- **Smallest fix (for Agy1):** Change line 43 to:
  ```swift
  .sheet(item: $signInSheetProvider, onDismiss: {
      if session.authStage != .signedIn {
          session.cancelSignIn()
      }
  }) { provider in
  ```

#### [H-4] Sign-out / provider switch leaves stale `recentlyPlayed`, `likedTrackIDs`, `errorMessage`, and `CatalogRegistry` entries (`certain`)
- **Owner:** Agy1
- **Location:** `sol-b 25%/UI/State/PlaybackStore.swift:16-39,47,55,57,65,122-139`, `sol-b 25%/UI/Screens/SettingsView.swift:50-53`
- **Category:** Logic bug (cross-provider state leak)
- **Problem:** `resetPlaybackState()` and `stopAndClear()` do not clear `recentlyPlayed`, `likedTrackIDs`, `likedTrackCache`, `errorMessage`, or `CatalogRegistry`'s dictionaries. Signing out of Spotify and signing into YouTube Music leaves Spotify tracks in **Liked Songs** and **Recently Played**; tapping them fails with `PlaybackFailure.wrongProvider` (`"Choose a track from the current provider."`), and `CatalogRegistry` grows unboundedly across sessions.
- **Smallest fix (for Agy1):** Add `func clear()` to `CatalogRegistry` (`songs.removeAll(); collections.removeAll()`). In `PlaybackStore.stopAndClear()` (and when switching providers in `attach(core:)`), clear `recentlyPlayed`, `likedTrackIDs`, `likedTrackCache`, `errorMessage`, and call `registry.clear()`.

#### [H-5] `NowPlayingControls` never toggles `MPRemoteCommand.isEnabled` (`likely`)
- **Owner:** Codex
- **Location:** `sol-a 25%/Core/NowPlayingControls.swift:17-50,66-70`
- **Category:** Logic / MediaPlayer API bug
- **Problem:** `bind(canGoNext:canGoBack:canSeek:perform:)` adds targets conditionally but never sets `command.isEnabled` (`nextTrackCommand.isEnabled = canGoNext`, `previousTrackCommand.isEnabled = canGoBack`, `changePlaybackPositionCommand.isEnabled = canSeek`), and `clear()` never sets them to `false`. On iOS Lock Screen and Control Center, commands can remain visually enabled (or stale from prior tracks) if `isEnabled` is not updated explicitly (verify exact iOS 16 `MPRemoteCommand.isEnabled` behavior in current Apple docs / on device).
- **Smallest fix (for Codex):** Set `isEnabled` explicitly on `playCommand`, `pauseCommand`, `togglePlayPauseCommand`, `nextTrackCommand`, `previousTrackCommand`, and `changePlaybackPositionCommand` in both `bind(...)` and `clear()`.

#### [H-6] Asynchronous `pauseAllMediaPlayback` can race with starting the next Spotify track (`likely`)
- **Owner:** Codex
- **Location:** `sol-a 25%/Core/ProviderPage.swift:110-116`, `sol-a 25%/Core/AstralCoreService.swift:253-270,297-302`
- **Category:** Concurrency / WebKit media race
- **Problem:** When switching from one web track to another (`webActive == true`), `begin(target)` calls `session.stop()` -> `page.stopMedia()` -> `view.pauseAllMediaPlayback(completionHandler: nil)` fire-and-forget, and `start(_:)` immediately invokes `session.play(entry.song)`. On Spotify (which reuses the same `WKWebView` page), the asynchronous WebKit pause call can settle after `PlayerAPI.play(...)` starts and pause the newly requested track.
- **Smallest fix (for Codex):** Either `await` `view.pauseAllMediaPlayback()` before `session.play(entry.song)`, or skip `page.stopMedia()` inside `begin(_:)` when transitioning from a Spotify web track to another Spotify web track.

---

### Medium

#### [M-1] Non-`@MainActor` escaping closures call `@MainActor` state/methods (`certain` under strict concurrency / Swift 6; compiles in Swift 5 non-strict mode)
- **Owner:** Agy1
- **Location:**
  - `sol-b 25%/UI/Screens/DetailPlaceholderViews.swift:287-289,486-488,839` (`DetailLoadStatus.retry: () -> Void` captures `@State reloadNonce += 1`)
  - `sol-b 25%/UI/Screens/LibraryView.swift:147-149,162-164,177-179,190` (`quickLinkRow(..., action: @escaping () -> Void)` calls `@MainActor` `router.push(...)`)
- **Category:** Missing `@MainActor` annotation
- **Problem:** Unlike `PodcastPlayerView.swift:486` and `SquaredFloatingChrome.swift:37,127-129,1382`, these two escaping closure parameters omit `@MainActor`. Under Swift 5.9/5.10 `-strict-concurrency=complete` or Swift 6, passing closures that touch `@State` or `@MainActor` `AppRouter` fails to compile.
- **Smallest fix (for Agy1):** Change `DetailPlaceholderViews.swift:839` to `let retry: @MainActor () -> Void` and `LibraryView.swift:190` to `action: @escaping @MainActor () -> Void`.

#### [M-2] Duplicate track URIs collide in SwiftUI `ForEach(..., id: \.id)` and queue selection rebuilds the queue (`certain`)
- **Owner:** Agy1
- **Location:** `sol-b 25%/UI/Player/NowPlayingSheetView.swift:507,578,587,648,655`, `sol-b 25%/UI/Screens/DetailPlaceholderViews.swift:800`, `sol-b 25%/UI/Screens/SearchView.swift:238`, `sol-b 25%/UI/State/PlaybackStore.swift:249-258` (cf. `sol-a 25%/Core/PlaybackQueue.swift:5`, `Catalog.swift:269-270`)
- **Category:** Logic / SwiftUI identity mismatch with Core
- **Problem:** `AstralPlaybackQueue` and `CatalogRead.youtubeBrowse(deduplicate: false)` intentionally allow repeated track URIs in playlists and queues. However, `NowPlayingQueueSheet`, `DetailTrackListSection`, and `SearchView` use `ForEach(..., id: \.id)` where `id` is the URI, causing duplicate-ID SwiftUI warnings and broken `firstIndex` / move / delete behavior when a playlist repeats a track. Also, tapping a row in `NowPlayingQueueSheet:587` calls `playback.play(track, queue: playback.queue)` (recreating the queue) instead of `core.select(at:)`.
- **Smallest fix (for Agy1):** Give each queue row an occurrence-unique identifier (or iterate `Array(playback.queue.enumerated())` with a stable wrapper), and add `selectQueueItem(at index: Int)` on `PlaybackStore` that calls `core.select(at: index)`.

#### [M-3] `PlaybackStore.isBuffering` and `isAdPlaying` are never displayed or enforced in the UI (`certain`)
- **Owner:** Agy1
- **Location:** `sol-b 25%/UI/State/PlaybackStore.swift:53-54,164-165` vs `MiniPlayerBar.swift`, `NowPlayingSheetView.swift`, `SquaredFloatingChrome.swift`
- **Category:** Missing UI handling of `PlaybackSnapshot` fields
- **Problem:** `PlaybackStore` faithfully projects `snapshot.isBuffering` and `snapshot.isAd`, but zero views read them. During a free-tier Spotify or YouTube Music ad, all transport controls and the scrubber remain enabled; tapping them triggers `AstralCoreService` -> `PlaybackFailure.unavailable` -> `"This track is unavailable."` error banner.
- **Smallest fix (for Agy1):** Disable seek/skip while `playback.isAdPlaying` and show a small "Ad" / `ProgressView` status pill in `NowPlayingSheetView`, `MiniPlayerBar`, and `SquaredFloatingChrome`.

#### [M-4] Switching tabs in Squared Look destroys inactive `NavigationStack` view state (`certain`)
- **Owner:** Agy1
- **Location:** `sol-b 25%/UI/Navigation/MainShellView.swift:67-98`
- **Category:** Logic / UX bug
- **Problem:** Unlike `standardTabShellView` (`TabView`), `activeSquaredTabStack` uses `switch router.selectedTab`, tearing down the inactive tab's root view on every tab switch. In Squared Look, switching from Search to Home and back wipes `SearchView`'s `@State query` and results, `HomeView`'s `selectedFilter`, `LibraryView`'s `selectedFilter`, and scroll offsets.
- **Smallest fix (for Agy1):** Keep all three `NavigationStack`s mounted in a `ZStack` and toggle visibility/hit-testing/accessibility by `router.selectedTab == tab`.

#### [M-5] `PlaybackStore.removeQueueItems(at:)` misreports `PlaybackFailure.busy` as "currently playing track" (`certain`)
- **Owner:** Agy1
- **Location:** `sol-b 25%/UI/State/PlaybackStore.swift:541-548`
- **Category:** Logic bug (error handling)
- **Problem:** The `catch` block hardcodes `errorMessage = "The track that is playing cannot be removed from the queue."` for every error thrown by `core.remove(at:)`, even when `core.remove(at:)` throws `PlaybackFailure.busy` during a track change.
- **Smallest fix (for Agy1):** Check `if case PlaybackFailure.invalidIndex = error` for the playing-track message and call `report(error)` for all other errors.

#### [M-6] Live search on YouTube Music sends 3 sequential search requests per query (`certain`)
- **Owner:** Agy1 + Codex
- **Location:** `sol-b 25%/UI/State/CatalogStore.swift:131-145`, `sol-a 25%/Core/AstralCoreService.swift:115-124`
- **Category:** Performance / rate-limit logic issue
- **Problem:** `CatalogStore.search(_:)` calls `core.search(term)`, then `core.searchCollections(term, kind: .playlist)`, then `core.searchCollections(term, kind: .album)`. On YouTube Music, all three hit `/youtubei/v1/search` with the same query (and each reads all cookies + runs `evaluateJavaScript("navigator.userAgent")`), tripling latency and 429 risk.
- **Smallest fix (for Codex / Agy1):** Expose a single `searchCollections(_ term: String) async throws -> [CatalogCollection]` (or combined search result) on `AstralCoreService` so YouTube Music fetches search collections once.

#### [M-7] Single transient poll error in `monitorWebPlayback` terminates playback (`likely`)
- **Owner:** Codex
- **Location:** `sol-a 25%/Core/AstralCoreService.swift:427-448`
- **Category:** Resilience / logic bug
- **Problem:** When `readWebState` returns `false`, `monitorWebPlayback` tolerates up to 20 consecutive misses (`line 438`). However, if a single 1-second poll throws a transient `PageChannel.Failure.timeout` or `CatalogFailure.malformed` (e.g., while the provider page briefly updates DOM during an ad or track load), the `catch` block (`lines 440-445`) immediately calls `self.endPlayback()` and kills playback.
- **Smallest fix (for Codex):** Treat transient `.timeout` / `.malformed` errors as poll misses up to a small threshold (e.g., 3–5 consecutive failures) while still stopping immediately on `.signedOut`, `.expiredSession`, or `.reloaded`.

#### [M-8] `PlaybackErrorBanner` overlaps the top navigation bar and Settings button (`certain`)
- **Owner:** Agy1
- **Location:** `sol-b 25%/UI/Navigation/MainShellView.swift:38-40`
- **Category:** UI layout bug
- **Problem:** `.overlay(alignment: .top) { PlaybackErrorBanner() }` sits over the top safe area of `TabView`/`NavigationStack`, blocking taps on the navigation Back button and Settings gear icon until dismissed.
- **Smallest fix (for Agy1):** Place `PlaybackErrorBanner` via `.safeAreaInset(edge: .top)` on `MainShellView` or dock it above the bottom player chrome instead of overlapping the navigation bar.

---

### Low

#### [L-1] `AstralCardChromeModifier` lacks explicit `@MainActor` (`certain`)
- **Owner:** Agy1
- **Location:** `sol-b 25%/UI/Theme/StarryNightBackdropView.swift:311`
- **Category:** Consistency / `@MainActor`
- **Problem:** `private struct AstralCardChromeModifier: ViewModifier` is the only SwiftUI view/modifier in `sol-b 25%` without `@MainActor` (compiles cleanly in Swift 5.9 because `ViewModifier.body` is `@MainActor`, but inconsistent with the rest of `UI/`).
- **Smallest fix (for Agy1):** Add `@MainActor` above line 311.

#### [L-2] Implicit `Foundation` / `Darwin` imports across SwiftUI view files (`certain`)
- **Owner:** Agy1
- **Location:** `sol-b 25%/UI/Components/AstralArtworkView.swift`, `Lyrics/WordSyncedLyricsView.swift`, `Screens/{DetailPlaceholderViews,SearchView}.swift`, `Theme/{SquaredAmbientBackdropView,StarryNightBackdropView}.swift` (plus 12 other `UI/` files importing only `SwiftUI`)
- **Category:** Missing explicit imports
- **Problem:** These files call `URL`, `Date`, `sin`, `cos`, `hypot`, or Foundation `String.trimmingCharacters(in:)` relying on `SwiftUI`'s transitive re-export of `Foundation`/`Darwin`. Compiles on iOS 16 Apple SDK, but explicit `import Foundation` is cleaner where Foundation/Darwin symbols are used directly.
- **Smallest fix (for Agy1):** Add `import Foundation` in files that reference `URL`, `Date`, `sin`, `cos`, `hypot`, or `trimmingCharacters(in:)` directly.

#### [L-3] `ProviderPage.readyTimeout` task is not cancelled on deallocation (`certain`)
- **Owner:** Codex
- **Location:** `sol-a 25%/Core/ProviderPage.swift:36,132-136`
- **Category:** Minor resource hygiene
- **Problem:** If an `AstralCoreService` is discarded while its page is still loading (e.g., user cancels restore/sign-in), `readyTimeout` sleeps for up to 60 seconds with `[weak self]` instead of cancelling immediately.
- **Smallest fix (for Codex):** Move `readyTimeout` into a tiny non-isolated holder class whose `deinit` cancels it (matching `AstralCoreService.ServiceTasks`).

#### [L-4] `sol-b 25%/UI` binds directly to concrete `AstralCoreService` instead of `CatalogService` (`certain`)
- **Owner:** Agy1 (with Claude)
- **Location:** `sol-b 25%/UI/State/CatalogStore.swift:37`, `SessionStore.swift:45`, `PlaybackStore.swift:61`
- **Category:** Contracts coupling
- **Problem:** UI uses `Contracts.swift`'s `TrackItem(_: CatalogSong)`, `MediaCardItem(_: CatalogCollection)`, and `PlaybackSnapshot`, but holds concrete `AstralCoreService?` rather than `any CatalogService` (because `CatalogService` does not yet expose `searchCollections`, playback commands, or sign-in). Note also that `AstralCoreService.playback` is wrapped in `#if !SWIFT_PACKAGE` (`AstralCoreService.swift:526`), so `UI/` only compiles in the combined Xcode app target, not as a SwiftPM package.
- **Smallest fix:** Acceptable for v1; extend `Contracts.swift` post-v1 if decoupled UI testing or SwiftPM UI compilation is wanted.

#### [L-5] `LookStore`, `SessionStore`, and `NowPlayingLyricsSheet` remain unbridged to `sol-c 25%` Storage/Lyrics (`certain`)
- **Owner:** Agy1 (coordinated with Claude & Agy2)
- **Location:** `sol-b 25%/UI/Theme/AstralLook.swift:183`, `sol-b 25%/UI/State/SessionStore.swift:59`, `sol-b 25%/UI/Player/NowPlayingSheetView.swift:677`, `sol-b 25%/UI/Lyrics/WordSyncedLyricsView.swift:18`
- **Category:** Known v1 integration gap (already marked with TODOs)
- **Problem:** Look and last provider persist under UI-only `UserDefaults` keys rather than `AppSettings` (`:pass`-compatible suites), and `WordSyncedLyricsView` defaults to `MockLyricsTimelineProvider()` (so live Spotify/YouTube Music tracks always display "No Lyrics Available").
- **Smallest fix:** Post-v1 wiring once the v1 acceptance test passes.

#### [L-6] `sol-b 25%/README.md` is outdated (`certain`)
- **Owner:** Agy1
- **Location:** `sol-b 25%/README.md:1-61`
- **Category:** Documentation drift
- **Problem:** Still describes the Round-2 16-file mock skeleton ("Squared: Stubbed as Coming next", "UI still mock-only"), whereas `sol-b 25%/UI/` now contains 26 files with Squared Look, podcast player, word-synced lyrics, and live `AstralCoreService` + `Contracts.swift` wiring.
- **Smallest fix (for Agy1):** Update `sol-b 25%/README.md` to reflect the current 26-file layout and live Core wiring.

---

## Complete Per-File Audit Matrix (All 42 Swift Files)

### `sol-b 25%` (26 Swift Files)

| # | File | Lines | Swift 5.9 / iOS 16 App Target | Findings |
|---:|---|---:|---|---|
| 1 | `UI/App/AstralApp.swift` | 134 | Clean | **C-2**, L-2 |
| 2 | `UI/Components/AstralArtworkView.swift` | 123 | Clean | L-2 |
| 3 | `UI/Components/PlaybackErrorBanner.swift` | 61 | Clean | **H-1** |
| 4 | `UI/Lyrics/WordSyncedLyricsProtocol.swift` | 1031 | Clean | — |
| 5 | `UI/Lyrics/WordSyncedLyricsView.swift` | 788 | Clean | L-5 |
| 6 | `UI/Models/MockModels.swift` | 625 | Clean (matches `Contracts.swift`) | — |
| 7 | `UI/Models/PodcastModels.swift` | 271 | Clean | — |
| 8 | `UI/Navigation/MainShellView.swift` | 222 | Clean | **C-2**, **M-4**, **M-8**, L-2 |
| 9 | `UI/Navigation/SquaredFloatingChrome.swift` | 1448 | Clean | **M-3**, L-2 |
| 10 | `UI/Player/MiniPlayerBar.swift` | 153 | Clean | **M-3**, L-2 |
| 11 | `UI/Player/NowPlayingSheetView.swift` | 695 | Clean | **M-2**, **M-3**, L-2, L-5 |
| 12 | `UI/Player/PodcastPlayerView.swift` | 827 | Clean | L-2 |
| 13 | `UI/Screens/DetailPlaceholderViews.swift` | 891 | Clean (strict concurrency: **M-1**) | **M-1**, **M-2**, L-2 |
| 14 | `UI/Screens/HomeView.swift` | 370 | Clean | L-2 |
| 15 | `UI/Screens/LibraryView.swift` | 381 | Clean (strict concurrency: **M-1**) | **M-1**, L-2 |
| 16 | `UI/Screens/OnboardingView.swift` | 167 | Clean (18:04 error fixed) | **H-3**, L-2 |
| 17 | `UI/Screens/ProviderSignInSheetView.swift` | 219 | Clean (18:04 error fixed) | **C-2**, L-2 |
| 18 | `UI/Screens/SearchView.swift` | 401 | Clean | **M-2**, L-2 |
| 19 | `UI/Screens/SettingsView.swift` | 285 | Clean | **H-4**, L-2 |
| 20 | `UI/State/AppState.swift` | 153 | Clean | — |
| 21 | `UI/State/CatalogStore.swift` | 186 | Clean | **M-6**, L-4 |
| 22 | `UI/State/PlaybackStore.swift` | 657 | Clean (18:04 error fixed) | **H-1**, **H-4**, **M-2**, **M-3**, **M-5**, L-4 |
| 23 | `UI/State/SessionStore.swift` | 223 | Clean | **H-3**, L-4, L-5 |
| 24 | `UI/Theme/AstralLook.swift` | 245 | Clean | L-5 |
| 25 | `UI/Theme/SquaredAmbientBackdropView.swift` | 231 | Clean | L-2 |
| 26 | `UI/Theme/StarryNightBackdropView.swift` | 353 | Clean | L-1, L-2 |

### `sol-a 25%` (16 Swift Files)

| # | File | Lines | Swift 5.9 / iOS 16 App Target | Findings |
|---:|---|---:|---|---|
| 1 | `Package.swift` | 12 | iOS-only harness (macOS `swift test` fails) | **C-1** |
| 2 | `Core/AstralCoreService.swift` | 544 | Clean (matches `Contracts.swift`) | **C-1**, **H-6**, **M-6**, **M-7** |
| 3 | `Core/Catalog.swift` | 403 | Clean | — |
| 4 | `Core/NowPlayingControls.swift` | 95 | Clean | **H-5** |
| 5 | `Core/PageChannel.swift` | 143 | Clean | — |
| 6 | `Core/PlaybackQueue.swift` | 88 | Clean | — |
| 7 | `Core/ProviderPage.swift` | 232 | Clean | **C-1**, **H-2**, **H-6**, L-3 |
| 8 | `Core/ProviderSession.swift` | 88 | Clean | — |
| 9 | `Core/SingleTrackPlayer.swift` | 277 | Clean | **C-1** |
| 10 | `Core/SpotifySession.swift` | 67 | Clean | — |
| 11 | `Core/SpotifyWebSession.swift` | 299 | Clean (matches `Contracts.swift`) | — |
| 12 | `Core/YouTubeMusicSession.swift` | 285 | Clean (matches `Contracts.swift`) | — |
| 13 | `Tests/CoreTests.swift` | 138 | Clean (iOS Simulator only) | **C-1** |
| 14 | `Tests/PlaybackQueueTests.swift` | 62 | Clean (iOS Simulator only) | **C-1** |
| 15 | `Tests/ServiceTests.swift` | 68 | Clean (iOS Simulator only) | **C-1** |
| 16 | `Tests/SessionTests.swift` | 160 | Clean (iOS Simulator only) | **C-1** |
