# Astral iOS Port — v1 Acceptance Test Plan & Unit Test Inventory

> **Status: unbuilt locally.** No Mac, Xcode, Swift compiler, or physical iOS device was available when writing this document. The first macOS CI builds run in GitHub Actions (owned by Claude). Nothing in this document claims that the Swift code or `.ipa` has been compiled or executed on a device unless explicitly noted (only the 5 Node.js bridge checks in `Codex 30%/Checks/ProviderBridges.test.js` have been executed locally).

---

## Part 1: v1 Acceptance Test Checklist (Manual Device Verification)

**Goal of v1:** Sideload `Astral-unsigned.ipa`, sign in to Spotify and YouTube Music, browse/search catalog content, play at least one full track end-to-end, and verify lock-screen controls and background audio behavior.

**Target execution order (per Decisions):**
1. **Stage A — iDroid** (first smoke & flow verification).
2. **Stage B — Physical iPhone running iOS 16.0+** (authoritative check for WebKit media, EME/DRM web players, `AVAudioSession`, lock-screen `MediaPlayer` controls, and background audio).

**Prerequisites before starting:**
- Latest `Astral-unsigned.ipa` artifact downloaded from GitHub Actions (`Martinikaws/Astral-iOS`, workflow based on `Agy2 25%/Build/ios-unsigned-ipa.yml`).
- Working Spotify account and YouTube Music account (note whether each is Free or Premium/Paid, as ad breaks affect playback controls).
- AltStore (AltServer) or Sideloadly installed on PC/Mac with USB cable (see `Agy2 25%/Build/SIDELOAD.md`).
- Optional (for Check 16 native `AVPlayer` isolation): a caller-authorized local or HTTPS `.m4a`/`.mp3` test track if a debug harness/hook is exposed later.

### Numbered Acceptance Checklist

| # | Area | Step | Expected Result | What to Note on Failure |
|---:|---|---|---|---|
| 1 | **Install (iDroid)** | Sideload `Astral-unsigned.ipa` onto **iDroid** via AltStore or Sideloadly (note which tool and signing account type: free Apple ID vs paid Developer). | Tool signs and installs `.ipa` without entitlement or Info.plist rejection; app icon appears on Home Screen. | Exact tool (AltStore/Sideloadly) & version, exact error text/code (e.g., invalid bundle ID, provisioning error, missing Info.plist key), iDroid OS version. |
| 2 | **Trust & First Launch (iDroid)** | Enable **Developer Mode** (if prompted on iOS 16+) and trust the developer certificate in **Settings > General > VPN & Device Management**; launch **Astral**. | App launches without crashing, displays dark-mode **Onboarding** screen ("Connect a Music Service") with **Spotify** and **YouTube Music** options (and **Offline / No Account** only in `DEBUG` builds). | Crash log / `.ips` file if immediate crash, blank/white screen, or whether `Offline / No Account` mistakenly appeared in a Release build. |
| 3 | **Install & First Launch (iPhone)** | Repeat Steps 1–2 on a physical **iPhone (iOS 16.0+)** using AltStore or Sideloadly (test both tools if possible, or record which was used). | App installs cleanly, opens to Onboarding without crash, respects safe areas and notch/Dynamic Island. | iPhone model, exact iOS version (e.g., 16.7 / 17.x / 18.x), signing tool, free vs paid Apple ID, crash log or trust prompt issues. |
| 4 | **Spotify Sign-In** | Tap **Spotify** on Onboarding. Wait for `ProviderSignInSheetView` (`AstralCoreService.signInView`) to load `accounts.spotify.com`. Complete login (including 2FA / OAuth popup if applicable). | Login page loads inside the sheet; any OAuth popup stays in-sheet over HTTPS (via `WKUIDelegate`); once redirected to `https://open.spotify.com/`, status bar transitions through connecting -> signed in, sheet dismisses automatically, and app enters `MainShellView` (Home / Search / Library tabs). | Last URL/host shown or stuck status text ("Connecting…", "Could not connect", or stuck on "Sign in" even after landing on `open.spotify.com`); whether 2FA/Google/Apple SSO popup failed to open; screenshot of sheet. |
| 5 | **Sign-In Sheet Cancel / Swipe-Dismiss** | Before completing sign-in (or after signing out), open Spotify or YouTube Music sign-in sheet and dismiss it once via **Cancel** and once by **swiping down**. | Sheet closes cleanly and returns to Onboarding; tapping the provider again opens a fresh login page with no lingering errors or unexpected auto-sign-in. | Whether swipe-down left a stale loading state or triggered an unexpected transition later (see `REVIEW-AGY1-CODEX.md` H-3). |
| 6 | **Spotify Browse (Home & Search)** | On **Home**, wait for initial shelves ("Playlists to Explore", "Albums to Explore") to load, then pull to refresh. Switch to **Search**, type a known artist/song/album query, wait ~0.4s for debounce. | Home loads playlist and album cards (or clear retry card on network failure); Search returns both **Songs** and **Catalog** (albums/playlists) sections; tapping a Browse category runs a live song search. | Whether Home/Search timed out, showed `"The music service returned HTTP ..."`, `"Sign in to your music provider again"`, or empty results (indicates stale persisted query hash in `SpotifyWebSession.swift` or detached `WKWebView` suspension — see `REVIEW-AGY1-CODEX.md` C-2). |
| 7 | **Spotify Collection Detail Browse** | Tap an album or playlist card from Home or Search to open `CollectionDetailView`. | Detail view loads the collection's tracks without error, displays track count, **Play** / **Shuffle** buttons, and tappable `TrackRowView` rows. | Exact collection URI/title, whether `"This item is no longer available"` (`CatalogStoreError.unknownCollection`) or `"No tracks were found"` appeared, or if duplicate tracks in a playlist caused glitches. |
| 8 | **Spotify Play One Full Track** | Tap a song in Search or a browsed album/playlist. Let it play **from 0:00 all the way to natural end** (do not skip). | Audio starts audibly; `MiniPlayerBar` appears above the tab bar; tapping it opens `NowPlayingSheetView`; elapsed time and scrubber advance smoothly to track duration; at natural end, queue auto-advances to the next playable track (or stops cleanly if last track) with no duplicate skip or hang. | Whether audio never started (note if `WKWebView` was detached after sign-in — see `REVIEW-AGY1-CODEX.md` C-2), whether track played silently or paused immediately, whether scrubber stayed at `0:00`, whether natural end failed to advance (`ended` event missed), and whether an ad played (free tier). |
| 9 | **Spotify Transport & Queue Controls** | While playing: test **Pause**, **Resume**, **Scrub/Seek** (forward and back), **Next**, **Previous** (tap once after >3s -> restarts current track; tap within ≤3s -> goes to previous track), **Queue sheet** (tap a queued track, reorder via "Reorder", swipe-delete a non-playing track), and **Play Next / Add to Queue** from track context menu. | Every transport action updates both real audio and UI state within ~1–2s; Previous obeys the 3-second restart rule; Queue reorder/delete succeeds; dismissing any error banner keeps it dismissed. | Which specific control failed, exact `PlaybackErrorBanner` message, whether error banner reappeared every 1s after tapping X (`REVIEW-AGY1-CODEX.md` H-1), or whether switching tracks immediately paused track 2 (`REVIEW-AGY1-CODEX.md` H-6). |
| 10 | **Session Restore & Sign Out (Spotify)** | Force-quit Astral from the iOS App Switcher and relaunch. After confirming reconnect, open **Settings** (gear icon on Home/Library) and tap **Sign Out**. | On relaunch, `RestoringSessionView` ("Reconnecting to Spotify…") appears briefly and enters `MainShellView` automatically without re-entering credentials; tapping **Sign Out** stops audio, clears web data, and returns to Onboarding (re-opening Spotify shows login prompt, not old session). | Whether relaunch got stuck on "Reconnecting…" (check if `WKWebView` must be mounted in window during restore — `REVIEW-AGY1-CODEX.md` C-2), or whether Sign Out left old tracks in Liked Songs / Recently Played (`REVIEW-AGY1-CODEX.md` H-4). |
| 11 | **YouTube Music Sign-In** | From Onboarding, tap **YouTube Music**. Sign in with Google account inside the sheet (`accounts.google.com` -> `music.youtube.com`). | Google sign-in completes (including 2FA prompt if enabled); once `https://music.youtube.com/` loads and `ytcfg` reports `LOGGED_IN === true`, sheet dismisses and app enters `MainShellView`. | Whether Google blocked embedded `WKWebView` sign-in (`403 disallowed_useragent` — critical to record verbatim!), whether `SAPISID` / `__Secure-3PAPISID` cookie lookup failed, or if sheet never detected `.signedIn`. |
| 12 | **YouTube Music Browse & Search** | Wait for **Home** shelves to load, run a **Search** query, and tap an album or playlist to open `CollectionDetailView`. | Home shelves populate; Search returns songs, albums, and playlists; tapping a collection opens and lists its tracks (including playlists whose browse IDs require the `"VL"` prefix). | HTTP status / error text, noticeable 3x search latency (YouTube search currently runs 3 requests per query — `REVIEW-AGY1-CODEX.md` M-6), or `"The provider page changed. Try again."` (`PageChannel.Failure.reloaded` during redirect — `REVIEW-AGY1-CODEX.md` H-2). |
| 13 | **YouTube Music Play One Full Track** | Play one song from Search or a browsed collection and let it play **from start to natural end**, then verify Pause, Resume, Seek, Next, and Previous. | Watch page loads silently in `ProviderPage`, audio begins without requiring manual tap inside WebView (`mediaTypesRequiringUserActionForPlayback = []`), scrubber tracks position, and track auto-advances cleanly at end. | Whether playback stayed cued/paused (iOS autoplay policy), whether a YouTube pre-roll ad played and how UI reacted (`isAdPlaying` currently has no UI indicator — `REVIEW-AGY1-CODEX.md` M-3), whether `openTrack` failed with `.reloaded` on redirect, or whether natural end did not fire. |
| 14 | **Lock Screen & Control Center Controls (Provider Track)** | While a Spotify or YouTube Music track is playing, test on both a **1-track queue** (at `0–3s` and again after `>3s`) and a **multi-track queue**. Pull down **Control Center**, then **lock the iPhone screen**. Inspect the Now Playing widget and press **Pause**, **Play**, **Next**, **Previous**, and drag the lock-screen **scrubber** (also verify during a free-tier ad if applicable). | Lock Screen / Control Center displays track title, artist, audio media type, elapsed time, duration, and queue position (from `NowPlayingControls.publish` driven by the page's playback state); on a 1-track queue, **Next** is disabled and **Previous** is disabled during `0–3s` then enables after `>3s` to restart the track; on a multi-track queue, **Next**/**Previous** enable/disable per queue position; during ads, commands disable and metadata clears; hardware/lock-screen Play/Pause/Next/Previous/Seek control the provider page and stay in sync when unlocked. | Whether WebKit's own HTML5 `MediaSession` flickers or overwrites `MPNowPlayingInfoCenter` despite hijack re-assertion, whether `MPRemoteCommand.isEnabled` state (`Next`/`Previous`/`Scrubber`) matches expectations on iOS 16+, whether lock-screen Play after Pause/interruption re-activates `AVAudioSession`, or whether lock-screen taps time out while locked. |
| 15 | **Background Audio & WebKit Throttling — Provider Web Player (Device-Only Check)** | While a Spotify or YouTube Music track is playing (with a second track queued), **press Home / swipe up to background Astral** (open another non-audio app), wait **60 seconds**, test **Control Center Pause -> Play**, then **lock the screen** and let the track reach its **natural end**; finally return Astral to the foreground. | Record actual device behavior (cannot be confirmed without a physical iPhone). `Info.plist` enables `UIBackgroundModes: [audio]`, `AstralCoreService` activates `AVAudioSession(.playback)` and suspends the 1s JS state poll while backgrounded so WebKit throttling does not trigger false timeouts, `ProviderPage` sets `allowsPictureInPictureMediaPlayback = false`, and `willEnterForeground` immediately re-syncs page state. Confirm: (a) audio does not stop immediately on backgrounding or screen lock; (b) no 1×1 PiP window appears on YouTube Music; (c) lock-screen Play/Pause/Seek/Next/Previous reach the page while backgrounded/locked; (d) whether push-driven `ended` auto-advances to track 2 while locked (note Spotify in-page `PlayerAPI.play` vs YouTube Music watch-page navigation); (e) foreground return re-syncs scrubber/state cleanly. | Exact seconds until audio paused (immediately on background, on screen lock, at track boundary, or continued indefinitely), Spotify vs YouTube Music differences, whether PiP appeared or disabling PiP hindered YouTube Music background audio, whether lock-screen commands failed while locked, and whether returning to foreground desynced position or showed an error banner. |
| 16 | **Background Audio & Lock Screen — Native `AVPlayer` Path (When Exposed)** | *(Separate verification per `Codex 30%/HANDOFF.md` once a test hook or authorized local/HTTPS audio URL is wired to `AstralCoreService.play(_:authorizedURL:)` / `SingleTrackPlayer`)*: Play an authorized local/HTTPS audio file, background the app, lock the screen, and test lock-screen Play/Pause/Seek/Next/Previous across a track boundary. | Audio continues uninterrupted in background and while screen is locked (confirming `UIBackgroundModes: [audio]` and `AVAudioSession(.playback)` work), and auto-advances to a second native queued track while locked. | Exact failure point (audio stops on lock -> missing `UIBackgroundModes: audio` in packaged `Info.plist`; lock screen dead -> `NowPlayingControls` / `MPRemoteCommandCenter` issue). |
| 17 | **Audio Interruptions & Headphone Disconnect (Web & Native)** | During active **Spotify / YouTube Music web playback** (and separately on native `AVPlayer` when exposed): (a) unplug wired headphones or disconnect Bluetooth earbuds; (b) trigger a short interruption (phone call, Siri, or timer alarm) and end it. | (a) Both web and native playback pause immediately on route disconnect (`AVAudioSession.routeChangeNotification` `.oldDeviceUnavailable`); (b) playback pauses on interruption `.began` (Lock Screen shows paused/interrupted) and resumes on `.ended` only when iOS supplies `.shouldResume` and user had play intent (re-activating `AVAudioSession`). | Whether web audio blasted through device speaker on Bluetooth disconnect, failed to pause/resume after Siri/phone call/alarm, or left Lock Screen stuck in interrupted/playing state (note Spotify vs YouTube Music vs native). |
| 18 | **UI Looks, Dynamic Type & Accessibility Spot-Check** | In **Settings > Appearance & Look**, switch live between **Astral Basic**, **Starry Night**, and **Squared** while a track is playing; verify dragging Squared's mini-player (collapsed -> peek -> expanded). Briefly toggle iOS **Reduce Motion**, **Reduce Transparency**, and a large **Dynamic Type** size (AX3+). | Navigation stack and playback survive live Look switches; Starry Night stars stop twinkling under Reduce Motion; translucent glass becomes opaque under Reduce Transparency; no unreadable clipped text or broken taps. | Visual glitches, clipped labels, stuck Squared drag sheet, or lost Search text when switching tabs in Squared Look (`REVIEW-AGY1-CODEX.md` M-4). |
| 19 | **7-Day Re-Sign Persistence (Follow-Up)** | Re-sign and overwrite `Astral-unsigned.ipa` in place with the **same Apple ID and same sideloading tool** (do not delete the app first). | App launches with saved provider session (`WKWebsiteDataStore.default()`), `UserDefaults` settings (`LookStore`, last provider), and (once wired) `KeychainSecretStore` items intact. | Whether sign-in cookies or Keychain items were wiped after re-signing (note AltStore vs Sideloadly and whether bundle ID changed). |
| 20 | **Live Lyrics & Graceful Fallback** | While playing a popular track on Spotify or YouTube Music, open **Now Playing > Lyrics**. Also test an obscure/instrumental track or switch tracks while lyrics are loading, and test once with Airplane Mode on. | Sheet briefly shows "Searching for Lyrics…", then displays word-synced / line-synced / plain lyrics from `LyricsProviderChain.fullChain()` (Spicy -> AMLL -> LRCMux -> Unison -> LRCLIB) with provider badge, active line/word highlighting, auto-scroll, and tap-to-seek; switching tracks cancels the old fetch cleanly; instrumental tracks show "Instrumental Track"; tracks with no lyrics show "No Lyrics Available"; offline mode shows "Could Not Load Lyrics" with a working **Try Again** button. | Which provider badge appeared (or if all timed out / returned 403/404), whether tapping a lyric line sought accurately, whether lyrics stayed in sync with the 10 Hz clock, or whether stale lyrics flashed after skipping tracks. |

---

## Part 2: Existing Unit Tests Across All Folders (What Exists & What Each Really Covers)

### High-Level Summary by Folder

| Folder | Owner | Test Harness | Test Files | Test Methods | Built / Executed? | CI Execution (`Build/ios-unsigned-ipa.yml`) |
|---|---|---|---:|---:|---|---|
| `Agy1 25%/` | Agy1 | None | 0 | 0 | N/A | None |
| `Claude 20%/` | Claude | None | 0 | 0 | N/A | None |
| `Codex 30%/` | Codex (Agy2 takeover) | SwiftPM (`Package.swift`, `.iOS(.v15)`) + Node.js (`Checks/`) | 4 Swift + 1 JS | 23 Swift + 5 JS | Swift: **unbuilt** against Apple SDK (22 earlier cases ran on Linux stand-ins in Session 7; 1 test added in Session 8). JS: **5/5 passed** locally on Node v24.17.0. | **Not run in CI** (workflow builds unsigned `.ipa` only). |
| `Agy2 25%/` | Agy2 | SwiftPM (`Package.swift`, `.iOS(.v15), .macOS(.v12)`) | 9 Swift | 36 Swift | **Unbuilt / never executed** (no local Mac/Swift compiler). | **Not run in CI** (workflow builds unsigned `.ipa` only). |

> **Important CI gap:** `Agy2 25%/Build/ios-unsigned-ipa.yml` currently only runs XcodeGen + `xcodebuild` for `iphoneos` and packages `Astral-unsigned.ipa`. Neither `swift test` (for `Agy2 25%`), `xcodebuild test` on an iOS Simulator (for `Codex 30%`, since `Codex 30%/Package.swift` is iOS-only and will **fail** bare macOS `swift test`), nor `node --test Checks/ProviderBridges.test.js` runs in CI yet.

---

### Folder 1: `Agy1 25%/` (UI)
- **Unit tests:** **None.**
- **What is uncovered:** All 26 SwiftUI files (`SessionStore`, `CatalogStore`, `PlaybackStore`, `CatalogRegistry`, `AppRouter`, `LookStore`, `MockModels`, `PodcastModels`, `WordSyncedLyricsProtocol`, and all views/gestures) have zero automated XCTest or UI test coverage. Store logic such as `PlaybackStore` queue moves/removals, `syncFromCore()`, `CatalogRegistry` lookups, and `SessionStore` state transitions is currently verified only by static review and manual device testing.

---

### Folder 2: `Claude 20%/` (Contracts & Dashboard)
- **Unit tests:** **None.**
- **What is uncovered:** `Contracts/Contracts.swift` (`TrackItem(_: CatalogSong)` FNV-1a accent hashing & duration conversion, `MediaCardItem(_: CatalogCollection)`, `PlaybackSnapshot` initializers for Spotify & YouTube Music) is only checked indirectly when compiled in the combined app target.

---

### Folder 3: `Codex 30%/` (Core)

#### SwiftPM Target: `CoreTests` (`Codex 30%/Package.swift`, `platforms: [.iOS(.v15)]`)
*Status: **unbuilt** against Apple SDK. Must be run on an **iOS Simulator** (via `xcodebuild test`), NOT bare `swift test` on macOS, because `Core/` imports iOS-only `AVAudioSession` and `WKWebViewConfiguration.allowsInlineMediaPlayback`.*

1. **`Codex 30%/Tests/CoreTests.swift`** (138 lines, **7 tests**):
   - `testSearch`, `testSpotifyCollectionShapes`, `testSpotifyCollectionsParseAlbumsAndPlaylists`, `testMatchingPanel`, `testYouTubeSearchSkipsDuplicateAndInvalidRows`, `testDispatchFailureCompletesCallOnce`, `testPageReset`.
   - **Really covers:** Real JSON parsing in `CatalogRead` (Spotify track/album/playlist search & collection browsing, invalid ID & episode filtering, YouTube Music `playlistPanelVideoRenderer` and `musicResponsiveListItemRenderer` parsing, deduplication toggle, greyed-out unplayable items) and real `PageChannel` generation/reset/single-completion state machine.
   - **Does NOT cover:** Real HTTP requests (`URLSession`), live Spotify/YouTube Music JSON schemas or persisted query hashes, `WKWebView` JavaScript execution, or `PageChannel` 15-second timeout expiry.

2. **`Codex 30%/Tests/PlaybackQueueTests.swift`** (62 lines, **3 tests**):
   - `testQueuePreservesOccurrencesAndSkipsUnavailableTracks`, `testQueueEditsKeepCurrentOccurrence`, `testEnqueueBeforePlayAndPlayNext`.
   - **Really covers:** Pure-Swift `AstralPlaybackQueue` index math: duplicate track occurrences, skipping `playable == false` tracks, 3-second Previous restart threshold (`3.0` vs `3.001`), `enqueue(playNext:)`, `move(from:to:)`, `remove(at:)` (including rejecting removal of current index), and bounds checking.
   - **Does NOT cover:** Any audio playback, UI queue synchronization, or shuffle/repeat (not implemented in Core).

3. **`Codex 30%/Tests/ServiceTests.swift`** (68 lines, **3 tests**):
   - `testInvalidQueueDoesNotStartProviderOrDiscardExistingEntries`, `testNativeQueueRequiresExplicitLocalOrSecureMedia`, `testUnavailableSelectionAndInvalidSeekAreRejectedBeforeNavigation`.
   - **Really covers:** Pre-navigation validation guards on `AstralCoreService` (`wrongProvider`, cleartext `http://` rejection vs `file://` and `https://`, unplayable track rejection, `.nan` seek rejection, malformed YouTube ID rejection, `stop()` clearing queue).
   - **Does NOT cover:** Actual `AstralCoreService` sign-in (`restoreSession`/`beginSignIn`), catalog calls, `startNative` (`SingleTrackPlayer`), `start` (web playback), `monitorWebPlayback`, `NowPlayingControls`, `AVAudioSession`, or `PlaybackSnapshot` projection (omitted under `#if !SWIFT_PACKAGE` in SwiftPM!).

4. **`Codex 30%/Tests/SessionTests.swift`** (160 lines, **10 tests**):
   - `testProviderErrors`, `testReadKeepsPartialDataButRejectsAuthFailuresAndMissingData`, `testDirectSpotifyTokenSupplierRefreshesOnceWithoutReplayingOnFailure`, `testRetryAfterExpiryUsesNewCredentialsOnce`, `testRetryStopsAndRequiresSignIn`, `testForbiddenIsNotRetried`, `testBridgeIgnoresOldGenerationAndMapsSessionExpiry`, `testCancelledReadDoesNotRefresh`, `testCancelledRequestIgnoresLateReplyAndLeavesNextRequestUsable`, `testNavigationBetweenReplyAndResumeInvalidatesResult`.
   - **Really covers:** Real GraphQL/InnerTube error classification (`CatalogRead.checked`), partial-data preservation, single-retry-then-signOut policy in `authenticatedRead` and `SpotifySession`, task cancellation preventing refresh, stale `PageChannel` generation filtering, and `401 -> .expiredSession` mapping.
   - **Does NOT cover:** Real `ProviderPage` (`WKWebView` navigation, `WKUIDelegate` popups, `renewSession`), real `YouTubeMusicSession` cookie/`SAPISIDHASH` generation, real `SpotifyWebSession` live bridge, or `SingleTrackPlayer` (`AVPlayer`, KVO, interruptions, route changes).

#### Node.js Script: `Codex 30%/Checks/ProviderBridges.test.js`
- **Runner:** `node --test Checks/ProviderBridges.test.js` (**5 tests**, 164 lines; **5/5 passed** locally on Node v24.17.0).
  1. `"Spotify keeps token values in the page and reports expired reads"`
  2. `"Spotify interpolates active progress and scopes transport and end events"`
  3. `"YouTube Music transports affect only the selected track"`
  4. `"Spotify bridge rejects invalid inputs and absorbs ended errors"`
  5. `"YouTube Music bridge rejects invalid inputs and handles absent player"`
- **Really covers:** Extracts the real inline JS bridge strings from `SpotifyWebSession.swift` and `YouTubeMusicSession.swift` and runs them inside `node:vm`, verifying token isolation, 5 allowlisted Spotify operations, `401` redaction, elapsed-time interpolation, URI/`videoID`-scoped transport, ad blocking of `seek`/`ended`, malformed input rejection, and absent-player resilience.
- **Does NOT cover:** Real `WKWebView` DOM/React internals on live `open.spotify.com` / `music.youtube.com`, real EME/audio playback, or Swift compilation.

---

### Folder 4: `Agy2 25%/` (Storage, Pass, Lyrics, Lossless, Automix, Extensions)

#### SwiftPM Target: `Agy2Tests` (`Agy2 25%/Package.swift`, `platforms: [.iOS(.v15), .macOS(.v12)]`)
*Status: **all 9 files (36 tests) are unbuilt and unexecuted** locally. Because `Package.swift` supports `.macOS(.v12)`, `swift test` should be able to run on macOS CI runners once verified.*

1. **`Agy2 25%/Tests/StorageTests.swift`** (176 lines, **6 tests**):
   - `testSafeFileStoreAtomicWriteAndBackup`, `testSettingsProfileScopingAndPassExportFiltering`, `testOfflineTrackStoreRecoveryAndAccountParking`, `testOfflineTrackStoreCorruptPrimitiveArrayDoesNotCrash`, `testPlaybackCacheStoreLruEviction`, `testLocalPlaylistsListenHistoryAndOutbox`.
   - **Really covers:** Real temp-directory file I/O for atomic writes, `.bak` corrupt-JSON recovery, orphan audio recovery, primitive-array crash guard, SHA-256 account parking/claiming, LRU cache eviction, path-traversal extension blocking, local playlist persistence, listen history 30s threshold + artist splitting, outbox persistence, and `AppSettings` profile scoping / `:pass` exclusion filtering.
   - **Does NOT cover:** Real `UserDefaults` (`AppSettings` tested with `InMemoryPreferenceStore`), iOS sandbox protection classes, or real network sync.

2. **`Agy2 25%/Tests/OfflineCryptoTests.swift`** (85 lines, **3 tests**):
   - `testInMemorySecretStoreAndSealedSecretBoxRoundTrip`, `testBigEndianCounterWrapAround`, `testOfflineCryptoFileRoundTripAndRandomAccessSeek`.
   - **Really covers:** Real CryptoKit `AES.GCM` (`SealedSecretBox` + AAD), real 128-bit big-endian CTR counter wrap-around, and real CommonCrypto AES-256-CTR file I/O (`"MSE1"` header, idempotent `encryptInPlace`, chunked decrypt, unaligned random-access reads + EOF clamp).
   - **Does NOT cover:** Real iOS/macOS Keychain Services (`KeychainSecretStore` is bypassed via `InMemorySecretStore`), Android-generated `"MSE1"` cross-platform test vectors, or `AVPlayer` streaming decryption.

3. **`Agy2 25%/Tests/EqualizerAndAudioEffectsTests.swift`** (93 lines, **3 tests**):
   - `testEqCurveBookAndCodecRoundTrip`, `testEqualizerPrefPerRoutePersistenceAndLegacyFallback`, `testAudioEffectsPrefSnappingPresetsAndMalformedEntryRecovery`.
   - **Really covers:** Real `EqCurveBook`, `EqCodec` (including Android `+`-space decoding), `EqualizerPref` legacy migration & per-route state, and `AudioEffectsPref` malformed JSON entry recovery, preset rules, and pitch semitone math.
   - **Does NOT cover:** Real `UserDefaults` (uses `InMemoryPreferenceStore`), real `AVAudioEngine` / EQ / pitch / reverb DSP, or `AVAudioSession` route detection.

4. **`Agy2 25%/Tests/PassPayloadTests.swift`** (203 lines, **5 tests**):
   - `testPassPayloadFullRoundTrip`, `testDecodesAndroidMinimalJsonWithDefaultsAndUnknownKeys`, `testExclusionListsMatchAndroidPassAndroid`, `testFilteredTransferAndStoreRoundTrip`, `testExtensionFilesBundleAndCookieHelpers`.
   - **Really covers:** Real `:pass` v1 JSON serialization, Android `encodeDefaults = false` fixture compatibility, `PassExclusionFilter` blocklists & path-traversal filtering, `PassCookie` <-> `HTTPCookie` conversion, and real temp-dir extension-file collection/application.
   - **Does NOT cover:** Real `UserDefaults`, real `WKHTTPCookieStore`, or LAN/QR transfer transport.

5. **`Agy2 25%/Tests/PassCryptoTests.swift`** (55 lines, **2 tests**):
   - `testPassCryptoSealAndOpenPayload`, `testPassCryptoRejectsWrongTokenWrongKeyAndTamperedCiphertext`.
   - **Really covers:** Real CryptoKit P-256 ECDH (91-byte SPKI DER), HKDF-SHA256, AES-256-GCM (12-byte nonce + tag) seal/open and tamper/wrong-token/wrong-key rejection.
   - **Does NOT cover:** Cross-platform test vector sealed by the Android Kotlin `PassCrypto` implementation.

6. **`Agy2 25%/Tests/LyricsTests.swift`** (377 lines, **9 tests**):
   - `testStandardLrcMultiTagOffsetAndBreaks`, `testEnhancedLrcWordAndSyllableParsing`, `testYrcAndKrcWordTimedParsers`, `testDisplayTimelineInterludesAndLetterSynthesis`, `testLrcLibExactAndSearchFallback`, `testProviderChainPreferenceAndCircuitBreaker`, `testTtmlWordSyncedDuetBackingAndHeadTranslation`, `testLyricsMatchAndVersions`, `testSpicyAmllLrcMuxAndUnisonProviders`.
   - **Really covers:** Real LRC, Enhanced LRC, YRC, KRC, and Apple TTML XML parsing; `LyricsTimelineBuilder` interludes, dot timings, and LTR/RTL letter synthesis; `LyricsMatch` / `LyricsVersions`; mocked `LrcLibLyricsProvider`, `SpicyLyricsProvider`, `AMLLLyricsProvider`, `LrcMuxLyricsProvider`, `UnisonLyricsProvider`, non-Spotify URI skipping in Spotify-only providers, and `LyricsProviderChain` circuit breaker.
   - **Does NOT cover:** Real live network requests (uses `MockLyricsHTTPClient`), `LiveLyricsTimelineProvider` UI adapter caching, or SwiftUI `WordSyncedLyricsView` rendering.

7. **`Agy2 25%/Tests/LosslessTests.swift`** (89 lines, **2 tests**):
   - `testRegistryAesGcmRoundTripAndCaching`, `testMatcherFlacHeaderInspectionAndDashRemux`.
   - **Really covers:** Real CryptoKit AES-GCM registry decrypt/encrypt, ISRC/metadata matching, synthetic FLAC `STREAMINFO` duration/preview checks, DASH `<MPD>` segment expansion, and `dfLa`/`mdat` -> `fLaC` remuxing.
   - **Does NOT cover:** Real network requests (`StubLosslessHTTPClient`), real FLAC/MP4 files, or actual cache hit-count / TTL / backoff verification (despite `AndCaching` in the test name).

8. **`Agy2 25%/Tests/AutomixTests.swift`** (126 lines, **3 tests**):
   - `testCamelotWheelTempoMatchAndKeyDistance`, `testBeatMatchedBlendPlanAndLevels`, `testCustomTransitionAndDSPHelpers`.
   - **Really covers:** Real Camelot harmonic distance, half/double-time tempo matching, `MixPlanner` blend curves, `CustomTransition` `.rise` curves, real `Accelerate` `vDSP.rootMeanSquare`, pure-Swift Radix-2 FFT on a synthetic cosine, and real `AVAudioUnitEQ` band updates.
   - **Does NOT cover:** Real audio file decoding, BPM/key/vocal detection, `AVAudioEngine` dual-deck playback, `AVAudioUnitTimePitch`, or the sub-0.25 dB deadband mentioned in a comment.

9. **`Agy2 25%/Tests/ExtensionRuntimeTests.swift`** (116 lines, **3 tests**):
   - `testManifestValidationAndHostMatching`, `testJavaScriptCoreLyricsHookStorageHttpAndSandbox`, `testSandboxBlocksEvalDisallowedHostAndOverBudgetHttp`.
   - **Really covers:** Real manifest validation, SSRF private-IP & allowlist host checks, real Apple `JavaScriptCore` (`JSVirtualMachine`/`JSContext`/`JSExport`) execution of a lyrics hook with CryptoKit `sha256`, `eval()` blocking, disallowed-host rejection, and `maxHttpCalls` quota enforcement.
   - **Does NOT cover:** Real HTTP (`httpHandler` is stubbed), disk-backed extension storage, wall-clock timeout expiry, non-lyrics hooks, or `nowPlaying`/`control`/`pagePost` bridges.
