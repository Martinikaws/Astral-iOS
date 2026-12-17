# Astral iOS Port — v1 Acceptance Test Plan, Device-Only Matrix & Unit Test Inventory

> **Build & verification status:** No Mac, Xcode, Swift compiler, or physical iOS device was available locally when updating this document. Nothing edited locally in this workspace has been compiled or run on iOS here.
> - **CI status (owned by Claude, `Martinikaws/Astral-iOS`):** Earlier macOS GitHub Actions runs built the app, passed the Codex SwiftPM suite on an iOS Simulator (23 tests, 0 failures across 3 runs), ran the Agy2 SwiftPM suite (stabilisation & `JSContext` default exception-handler fix awaiting fresh multi-run CI confirmation), and passed a 12-second iOS Simulator launch smoke test.
> - **Awaiting next macOS CI run:** The new placeholder app icon (`Build/Assets.xcassets` + `Build/project.yml` wiring), the latest v1 sign-in/browse/playback/lyrics fixes, and the updated Agy2 tests have **not** yet been compiled or packaged into an `.ipa` in CI.
> - **Apple API note:** Any unverified Apple SDK runtime detail below is explicitly marked `(verify in current Apple docs)` and must be confirmed against current Apple documentation or on device.

---

## Part 1: v1 Acceptance Test Checklist (Manual Verification)

**Goal of v1:** Sideload `Astral-unsigned.ipa`, confirm the placeholder app icon and clean launch, sign in to Spotify and YouTube Music, browse/search catalog content, play at least one full track end-to-end, and verify lock-screen controls, background audio behavior, and live lyrics.

**Target execution order (per Decisions):**
1. **Stage A — iDroid** (first sideload, launch, and basic flow smoke check).
2. **Stage B — Physical iPhone running iOS 16.0+** (authoritative check for WebKit auth/EME playback, `AVAudioSession`, lock-screen `MediaPlayer` controls, background audio, interruptions, and live lyrics).

**Prerequisites before starting:**
- Latest `Astral-unsigned.ipa` artifact downloaded from GitHub Actions (`Martinikaws/Astral-iOS`, containing the `Build/Assets.xcassets` icon wiring and the latest UI/Core/Lyrics fixes).
- Working Spotify account and YouTube Music account (record whether each is Free or Premium/Paid, as ad breaks exercise ad-state UI, transport locking, and lyrics suspension).
- AltStore (AltServer) or Sideloadly installed on PC/Mac with USB cable (see `sol-c 25%/Build/SIDELOAD.md`).
- Optional (for Check 16 native `AVPlayer` isolation): a caller-authorized local or HTTPS `.m4a`/`.mp3` test track once a debug hook is exposed to `AstralCoreService.play(_:authorizedURL:)`.

### Numbered Acceptance Checklist

| # | Area | Step | Expected Result | What to Note on Failure |
|---:|---|---|---|---|
| 1 | **Install & Placeholder App Icon (iDroid)** | Sideload `Astral-unsigned.ipa` onto **iDroid** via AltStore or Sideloadly (record tool, version, and free Apple ID vs paid Developer account). | Tool signs and installs `.ipa` without entitlement, asset catalog, or `Info.plist` errors. The placeholder **Astral** app icon (dark navy background with a light star shape from `Build/Assets.xcassets`) appears cleanly on the Home Screen (not a blank iOS placeholder grid). | Exact tool & version, exact error text/code (bundle ID, provisioning, `actool`/icon, or `Info.plist`), iDroid OS version, or missing/corrupt icon. |
| 2 | **Trust & First Launch (iDroid)** | Enable **Developer Mode** (if prompted on iOS 16+) and trust the developer certificate in **Settings > General > VPN & Device Management**; launch **Astral**. | App launches without crashing, displays dark-mode **Onboarding** ("Connect a Music Service") with **Spotify** and **YouTube Music** options (**Offline / No Account** appears only in `DEBUG` builds, never Release). | Crash log / `.ips` file, blank/white screen, or whether `Offline / No Account` appeared in a Release build. |
| 3 | **Install, Icon & First Launch (iPhone)** | Repeat Steps 1–2 on a physical **iPhone (iOS 16.0+)** using AltStore or Sideloadly (test both if possible, or record which was used). | App installs cleanly, shows the dark-navy star icon on Home Screen / App Switcher / Spotlight / Settings, launches to Onboarding without crash, and respects safe areas and notch/Dynamic Island. | iPhone model, exact iOS version (e.g., 16.7 / 17.x / 18.x), signing tool, free vs paid Apple ID, icon rendering glitch, or crash log. |
| 4 | **Spotify Sign-In** | Tap **Spotify** on Onboarding. Wait for `ProviderSignInSheetView` (hosting `AstralCoreService.signInView`) to load `accounts.spotify.com`. Complete login (including 2FA or OAuth popup if applicable). | Login loads inside the sheet; HTTPS OAuth popups redirect in-sheet via `WKUIDelegate`; once redirected to `https://open.spotify.com/`, status transitions to signed in, the sheet dismisses while keeping the shared `WKWebView` intact, `RootFlowView` hands the WebView to the hidden `1×1` `HostedWebView`, and the app enters `MainShellView` (Home / Search / Library). | Last URL/host shown, stuck status ("Connecting…", "Could not connect", or stuck on login after landing on `open.spotify.com`), blocked 2FA/SSO popup, or screenshot of sheet. |
| 5 | **Sign-In Sheet Cancel / Swipe-Dismiss** | Before completing sign-in (or after signing out), open Spotify or YouTube Music sign-in sheet and dismiss once via **Cancel** and once by **swiping down**. | Both Cancel and swipe-down invoke `session.cancelSignIn()`, clear `isSignInSheetPresented`, discard the unfinished service, and return cleanly to Onboarding. Re-opening the provider loads a fresh login page with no stale spinner or surprise transition later. | Whether swipe-down left a stuck connecting state, retained the old core service, or triggered an unexpected sign-in later. |
| 6 | **Spotify Browse (Home, Search & Artist)** | On **Home**, wait for initial shelves ("Playlists to Explore", "Albums to Explore") to load, then pull to refresh. Switch to **Search**, type a known artist/song/album query, wait ~0.4s for debounce, rapidly change the query once, and tap a **Browse** category. Tap an artist if available. | Home populates playlist/album cards (or shows a clear retry card on network error); Search returns **Songs** and **Catalog** (albums/playlists) matching only the **latest** query (stale responses dropped by session/request-ID guards); Browse categories run live searches; `ArtistDetailView` loads live artist search results. | HTTP status or error text, stale/out-of-order search results flashing after typing fast, `"Sign in to your music provider again"`, or empty results (indicates stale persisted query hash in `SpotifyWebSession.swift` or suspended `WKWebView`). |
| 7 | **Spotify Collection Detail Browse** | Tap an album or playlist card from Home or Search to open `CollectionDetailView`. If available, test a playlist containing an unavailable (greyed-out) first track or duplicate tracks. | Detail view loads tracks without error, displays track count, **Play** / **Shuffle** buttons, and `TrackRowView` rows without blank album-title spacing; tapping **Play** starts at the **first playable entry** (skipping leading unavailable tracks); repeated tracks in a playlist display and select distinctly. | Exact collection URI/title, `"This item is no longer available"` (`unknownCollection`), `"No tracks were found"`, Play failing on an unavailable first track, or duplicate-row UI glitches. |
| 8 | **Spotify Play One Full Track & Stop During Load** | (a) Tap a song and immediately tap **Stop** (or switch tracks) while it is still loading/buffering; (b) then tap a song in Search or a collection and let it play **from 0:00 all the way to natural end** (do not skip). | (a) Stopping during load cancels cleanly without stray audio starting afterward; (b) audio plays audibly, buffering shows `ProgressView` while loading, `MiniPlayerBar` opens `NowPlayingSheetView`, scrubber tracks position to duration, and natural end advances once to the next playable track (or stops cleanly if last track) with no duplicate skip or hang. | Whether audio never started (check hidden `1×1` `HostedWebView` behavior), track played silently or paused immediately on start, scrubber stayed at `0:00`, duplicate/missed `ended` event occurred, or an ad played. |
| 9 | **Spotify Transport, Seek, Repeat Occurrences, Ads & Queue** | While playing: test **Pause**, **Resume**, **Scrub/Seek** (forward/back, and a seek right before skipping to the next track), **Next**, **Previous** (>3s restarts current track; ≤3s goes to previous playable track), **Queue sheet** (select a duplicate occurrence, tap **Reorder** to drag-move, swipe-delete a non-playing item, verify active live track cannot be swipe-deleted), **Play Next / Add to Queue**, and (on Free tier) an **ad break**. | Every transport action updates audio and UI within ~1–2s; delayed seeks stay scoped to the selected occurrence and do not jump the next track; switching Spotify tracks does not pause the newly started track; during ads UI shows `"Ad"` badge / `"Advertisement"` and disables seek/transport; dismissing `PlaybackErrorBanner` keeps it dismissed and it never overlaps nav-bar buttons. | Which control failed, exact `PlaybackErrorBanner` message, whether a delayed seek hit track 2, whether track 2 auto-paused right after switching, whether ad controls remained active, or whether a dismissed error banner reappeared every 1s. |
| 10 | **Session Restore & Sign Out (Spotify)** | Force-quit Astral from the iOS App Switcher and relaunch. Test both letting restore finish and (on a second relaunch) tapping **"Sign In Manually"**. Once signed in, navigate deep into a tab, open **Settings**, tap **Sign Out**, and immediately try tapping a provider button. | On relaunch, `RestoringSessionView` ("Reconnecting to Spotify…") restores into `MainShellView` automatically; **"Sign In Manually"** cancels restore cleanly. On **Sign Out**, audio stops, `CatalogRegistry` / Recently Played / Liked Songs / error state clear, navigation resets to root when returning to Welcome, and provider buttons stay disabled (`isSigningOut`) until `WKWebsiteDataStore.default().removeData(...)` (verify async overload on iOS 16 in current Apple docs) finishes so re-opening Spotify prompts fresh login. | Whether relaunch hung on "Reconnecting…", whether tapping a provider right after Sign Out raced cookie deletion and auto-re-signed-in, or whether old navigation/liked/recent items persisted across sign-out or provider switch. |
| 11 | **YouTube Music Sign-In** | From Onboarding, tap **YouTube Music** and sign in with a Google account inside the sheet (`accounts.google.com` -> `music.youtube.com`). | Google sign-in completes (including 2FA prompt if enabled); once `https://music.youtube.com/` loads and `ytcfg` reports `LOGGED_IN === true`, sheet dismisses and app enters `MainShellView`. | Record verbatim if Google blocks embedded `WKWebView` sign-in (`403 disallowed_useragent` — critical!), if `SAPISID` / `__Secure-3PAPISID` cookie extraction failed, or if `.signedIn` was never detected. |
| 12 | **YouTube Music Browse & Search** | Wait for **Home** shelves to load, run a **Search** query, and open an album and a playlist in `CollectionDetailView`. | Home shelves populate; a single Search response maps **songs, albums, and playlists** together; tapping albums and playlists (including `"VL"`-prefixed playlist IDs) loads tracks cleanly without redirect `.reloaded` aborts. | HTTP status / error text, missing album/playlist cards from search, `"The provider page changed. Try again."`, or broken playlist browse IDs. |
| 13 | **YouTube Music Play One Full Track** | Play one song from Search or a collection from **0:00 to natural end**; verify Pause, Resume, Seek, Next, Previous, and ad handling (if Free tier). | Watch page loads silently in `ProviderPage`, audio begins without manual WebView tap (`mediaTypesRequiringUserActionForPlayback = []`), scrubber tracks position, pre-roll ads surface `"Ad"` UI & disable seek/transport, and natural end auto-advances cleanly. | Whether audio stayed cued/paused (iOS autoplay block), whether pre-roll ads broke state or failed to transition into the song, whether redirects aborted `openTrack`, or whether `ended` did not fire. |
| 14 | **Lock Screen & Control Center Controls (Provider Track)** | While playing Spotify or YouTube Music, test on both a **1-track queue** (at `0–3s` and `>3s`) and a **multi-track queue**. Open **Control Center**, then **lock the iPhone**. Inspect Now Playing metadata and test **Pause**, **Play**, **Next**, **Previous**, and the **scrubber** (plus during an ad if Free tier). | Lock Screen / Control Center shows title, artist, audio media type, elapsed time, duration (or catalog fallback), and queue position; 1-track queue disables **Next** and enables **Previous** only after `>3s`; multi-track queue enables/disables **Next**/**Previous** per bounds; ads/stop disable all 6 commands and clear metadata; all enabled controls work and stay synced after unlock. | Whether WebKit HTML5 `MediaSession` flickers or overwrites `MPNowPlayingInfoCenter`, whether `MPRemoteCommand.isEnabled` matches iOS 16+ Lock Screen UI (verify in current Apple docs), whether Play after Pause re-activates `AVAudioSession`, or whether commands time out while locked. |
| 15 | **Background Audio & WebKit Throttling — Provider Web Player (Device-Only)** | With a 2+ track queue playing on Spotify or YouTube Music, **background Astral** (switch to another non-audio app), wait **60 seconds**, test **Control Center Pause -> Play**, **lock the screen**, let the track reach its **natural end**, then return to Astral. | Record actual physical-iPhone outcome (`Info.plist` has `UIBackgroundModes: [audio]`, `AstralCoreService` activates `AVAudioSession(.playback)` and suspends the 1s JS poll while backgrounded, `ProviderPage` sets `allowsPictureInPictureMediaPlayback = false` and `allowsAirPlayForMediaPlayback = true`, and `willEnterForeground` force-syncs state). Check: (a) audio continues after backgrounding and screen lock; (b) no 1×1 PiP window appears on YouTube Music; (c) lock-screen commands reach the page while locked; (d) push-driven `ended` auto-advances to track 2 while locked (compare Spotify in-page vs YouTube Music navigation); (e) foreground return re-syncs cleanly with no error banner. | Exact seconds until audio stopped (on background, on lock, at track boundary, or never), Spotify vs YouTube Music differences, whether disabling PiP hurt YouTube Music background audio, whether lock-screen taps failed while locked, or foreground desync/error banner. |
| 16 | **Background Audio & Lock Screen — Native `AVPlayer` Path (When Exposed)** | *(Separate verification per `sol-a 25%/HANDOFF.md` once an authorized local/HTTPS audio URL hook is wired to `AstralCoreService.play(_:authorizedURL:)` / `SingleTrackPlayer`)*: Play an authorized file, background the app, lock the screen, test lock-screen controls, and let it auto-advance to a second native queued track while locked. | Audio plays uninterrupted in background and under screen lock (confirming `UIBackgroundModes: [audio]` and `AVAudioSession(.playback)`), and auto-advances to track 2 while locked. | Exact failure point (stops on lock -> missing `UIBackgroundModes: audio` in packaged `Info.plist`; lock screen dead -> `NowPlayingControls` / `MPRemoteCommandCenter` issue). |
| 17 | **Audio Interruptions & Headphone Disconnect (Web & Native)** | During active **Spotify / YouTube Music** playback (and native `AVPlayer` when exposed): (a) unplug wired headphones or disconnect Bluetooth earbuds; (b) trigger and end a real interruption (phone call, Siri, or timer alarm). | (a) Playback pauses immediately on `.oldDeviceUnavailable` instead of blasting through the iPhone speaker; (b) playback pauses on `.began` (Lock Screen marks `.interrupted`) and resumes on `.ended` only when iOS passes `.shouldResume`, user had play intent, and no ad is active. | Whether audio leaked to speaker on disconnect, failed to pause/resume after Siri/call/alarm, or left Lock Screen stuck in interrupted/playing state (note Spotify vs YouTube Music vs native). |
| 18 | **Live Lyrics, Track/Duration Re-Keying, Ad Suspension & Offline Retry** | While playing a popular song on Spotify or YouTube Music, open **Now Playing > Lyrics**. Test: (a) word-synced / line-synced / static display, provider badge, auto-scroll, tap-to-seek, and translation toggle (if available); (b) skipping rapidly across 3 tracks while loading; (c) an instrumental or obscure track; (d) an **ad break** (Free tier); (e) **Airplane Mode** + tapping **Try Again** after reconnecting. | Sheet shows "Searching for Lyrics…" then loads from `LyricsProviderChain.fullChain()` (Spicy -> AMLL -> LRCMux -> Unison -> LRCLIB; Spotify-only providers skip YouTube Music URIs). Keyed by **track ID + duration** (refreshes cleanly if live duration settles). Rapid skips cancel prior fetches without tripping circuit breakers or flashing stale lyrics. During ads, lyrics suspend instead of fetching/showing song lines. Instrumental/missing/offline states render cleanly with a `44pt+` **Try Again** button. | Provider badge shown (or all failed/403/404), sync drift vs live 10 Hz clock, inaccurate tap-to-seek, stale lyrics flashing after skip, lyrics staying active during an ad, or broken offline retry. |
| 19 | **UI Looks, Tab Reselect, Dynamic Type & Accessibility** | In **Settings > Appearance & Look**, switch live between **Astral Basic**, **Starry Night**, and **Squared** during playback. In **Squared**, type a Search query, switch tabs and return, and drag the mini-player (collapsed -> peek -> expanded). On all Looks, tap the active tab to pop to root / scroll to top. Spot-check iOS **Reduce Motion**, **Reduce Transparency**, and **Dynamic Type (AX3+)**. | Navigation and playback survive live Look switches; Squared keeps all 3 `NavigationStack`s mounted so Search query/results and scroll positions persist across tab switches; tab reselect pops deep stacks and scrolls to top (`1pt` top anchor); Starry Night pauses twinkling under Reduce Motion; glass becomes opaque under Reduce Transparency; no clipped text or <44pt tap targets. | Visual glitches, stuck Squared drag sheet, lost Search text on tab switch, broken tab-reselect scroll-to-top, unreadable Dynamic Type, or broken VoiceOver labels. |
| 20 | **7-Day Re-Sign Persistence (Follow-Up)** | Re-sign and overwrite `Astral-unsigned.ipa` in place using the **same Apple ID, bundle ID, and sideloading tool** (do not uninstall first). | App launches with saved `WKWebsiteDataStore.default()` session cookies, `UserDefaults` (`LookStore`, last provider), and (once wired) `KeychainSecretStore` items preserved. | Whether cookies or Keychain items were wiped on overwrite (record AltStore vs Sideloadly and whether bundle ID changed). |

---

## Part 2: What Only a Real Physical iOS Device Can Confirm

Unit tests, Node.js bridge checks, macOS `xcodebuild`, and the iOS Simulator **cannot** validate the behaviors below. Do not mark v1 done until a physical iPhone (iOS 16.0+) confirms each item:

1. **Sideloading, Free Apple ID Provisioning, App Icon & 7-Day Re-Sign Persistence**
   - AltStore and Sideloadly signing of `Astral-unsigned.ipa` under real free Apple ID limits (7-day expiry, 3-app / 10-App-ID cap), iOS 16+ Developer Mode, and certificate trust.
   - Real SpringBoard, App Switcher, Spotlight, and Settings rendering of the compiled `Build/Assets.xcassets` (`AppIcon.appiconset`) placeholder icon.
   - In-place re-sign persistence of `WKWebsiteDataStore.default()` cookies, `UserDefaults`, and `Keychain` items across 7-day refreshes.
2. **Live Provider Sign-In & Embedded `WKWebView` Auth Policies**
   - Whether Google accepts or blocks `accounts.google.com` login inside `WKWebView` (`403 disallowed_useragent` risk), and whether real Spotify/Google 2FA and OAuth popups complete via `WKUIDelegate`.
   - Real cookie extraction (`SAPISID` / `__Secure-3PAPISID`), cold-kill session restoration via the off-sheet `1×1` `HostedWebView`, and `WKWebsiteDataStore.default().removeData(ofTypes:modifiedSince:)` async behavior on iOS 16+ (verify in current Apple docs) preventing re-login race conditions on Sign Out.
3. **Live Provider Catalog APIs, Query Hashes & Session Renewal**
   - Whether bundled Spotify Pathfinder persisted query hashes (`SpotifyWebSession.swift`) and YouTube Music `WEB_REMIX` + `SAPISIDHASH` calls still match current live provider servers (tests only use static JSON fixtures).
   - Real expired-credential detection (`401` / auth failure) and single-retry session renewal against live provider endpoints.
4. **Protected Provider Audio Playback & EME/DRM Inside `WKWebView`**
   - Real Spotify Web Player EME/DRM playback and YouTube Music watch-page audio playback (the iOS Simulator lacks physical DRM pipelines and real audio hardware).
   - iOS `WKWebView` autoplay policy (`mediaTypesRequiringUserActionForPlayback = []`), audio/JS timer survival inside the hidden `1×1` `HostedWebView`, real free-tier ad playback & ad-to-track transitions, and real HTML5 `ended` event reliability on track completion and replay of the same media element.
   - *Fallback gate:* If live provider web players fail to play or pause when locked on real iPhones, an authorized native `AVPlayer` full-track media source remains an open requirement.
5. **Background Audio Continuation & WebKit Suspension Under Screen Lock**
   - Whether iOS allows `WKWebView` audio from Spotify and YouTube Music to continue after backgrounding and locking the screen (with `UIBackgroundModes: [audio]`, `AVAudioSession(.playback)`, and paused 1s JS polling).
   - Whether `allowsPictureInPictureMediaPlayback = false` prevents a `1×1` PiP window on YouTube Music without hurting background audio continuation.
   - Whether JavaScript transport commands from the Lock Screen still execute while locked, and whether push-driven `ended` auto-advances across track boundaries while locked (Spotify in-page `PlayerAPI.play` vs YouTube Music watch-page navigation).
6. **Physical Lock Screen, Control Center, AirPlay & Hardware Media Keys**
   - Real `MPNowPlayingInfoCenter` display and whether WebKit's built-in HTML5 `MediaSession` flickers or overwrites Astral's metadata despite hijack re-assertion.
   - Exact iOS 16+ Lock Screen and Control Center `MPRemoteCommand.isEnabled` UI behavior (Next/Previous/Scrubber enabling, disabling during ads, 3-second Previous rule; verify in current Apple docs).
   - Physical Bluetooth/wired headphone play/pause/next/previous buttons and AirPlay output routing.
7. **Real Audio Interruptions & Hardware Route Disconnects**
   - Unplugging wired headphones or disconnecting Bluetooth earbuds (`AVAudioSession.routeChangeNotification` `.oldDeviceUnavailable`) pausing both web and native audio before sound leaks to the speaker.
   - Real phone calls, FaceTime, Siri, and timer alarms (`AVAudioSession.interruptionNotification` `.began` / `.ended` + `.shouldResume`) pausing cleanly and resuming only when appropriate.
8. **Live External Lyrics Endpoints & Real-Time Sync Feel**
   - Live reachability, HTTP status/headers, and rate limits of Spicy Lyrics, AMLL TTML DB, LRCMux, Unison, and LRCLIB on real iOS networking (tests mock `LyricsHTTPClient`).
   - Subjective word/line highlight accuracy against the 10 Hz playback clock on real web-player audio, tap-to-seek latency, and real-network Airplane Mode / **Try Again** recovery.
9. **On-Device Graphics, Gestures, Accessibility & Hardware AudioUnit DSP**
   - 60/120 Hz thermals and frame pacing for Starry Night `Canvas`/`TimelineView` and Squared ambient backdrop, `.ultraThinMaterial` contrast, Squared 3-stage drag-to-expand feel, `List` `.onMove`/`.deleteDisabled` ergonomics, Dynamic Type AX3+, and VoiceOver focus order.
   - Hardware `AudioToolbox` / `AVAudioUnitEQ` graph execution (Automix EQ tests currently guard against headless-simulator hangs via `XCTSkip`).

---

## Part 3: Existing Unit Tests & Automated Checks Across All Folders

### High-Level Summary by Folder

| Folder | Owner | Test Harness | Test Files | Test Methods | Execution Status | CI Coverage |
|---|---|---|---:|---:|---|---|
| `sol-b 25%/` | Agy1 (Agy2/Codex fixes) | None | 0 | 0 | N/A (app-target simulator launch smoke only) | Simulator smoke launches UI for 12s in Claude's `"iOS tests and simulator smoke"` workflow; no UI unit tests. |
| `CC 25%/` | Claude | None | 0 | 0 | N/A | Compiled via app target only. |
| `sol-a 25%/` | Codex (Agy2/Codex) | SwiftPM (`Package.swift`, `.iOS(.v15)`) + Node.js (`Checks/`) | 4 Swift + 1 JS | 23 Swift + 5 JS | Swift: passed 23/23 across 3 CI Simulator runs (`18:55`); latest `21:38` Swift edits await next CI run. JS: **5/5 passed** locally on Node v24.17.0. | SwiftPM suite runs on iPhone Simulator in Claude's `"iOS tests and simulator smoke"` workflow (`Build/ios-unsigned-ipa.yml` builds `.ipa` only). |
| `sol-c 25%/` | Agy2 | SwiftPM (`Package.swift`, `.iOS(.v15), .macOS(.v12)`) | 9 Swift | 42 Swift | Updated locally (Automix EQ `XCTSkip` split + deterministic ExtensionRuntime tests + Claude's `21:30` `JSContext` exception-handler fix); **unbuilt locally**, awaiting fresh multi-run CI confirmation. | Runs on iPhone Simulator in Claude's `"iOS tests and simulator smoke"` workflow (`Build/ios-unsigned-ipa.yml` builds `.ipa` only). |

> **CI pipeline note:** `sol-c 25%/Build/ios-unsigned-ipa.yml` is the standalone unsigned `.ipa` build workflow and does not run unit tests. Claude's separate GitHub Actions workflow (`"iOS tests and simulator smoke"`) executes the Codex and Agy2 SwiftPM suites on an iPhone Simulator (required for `sol-a 25%/Package.swift`, which is iOS-only and cannot run bare macOS `swift test`) plus a 12-second simulator launch smoke test. `sol-a 25%/Checks/ProviderBridges.test.js` runs locally in Node.js.

---

### Folder 1: `sol-b 25%/` (UI)
- **Unit tests:** **None.**
- **What is uncovered:** All UI stores and views (`SessionStore`, `CatalogStore`, `PlaybackStore`, `CatalogRegistry`, `AppRouter`, `LookStore`, `WordSyncedLyricsView`, `LiveLyricsTimelineProvider`, `ProviderSignInSheetView`, `SquaredFloatingChrome`, etc.) have zero automated XCTest or XCUITest coverage. Store logic (cookie-clear sign-out gating, session/request-ID catalog guards, occurrence-scoped seeks, collection first-playable selection, queue moves/removals, and lyrics ad-suspension/re-keying) is verified only by static review, simulator launch smoke, and Part 1 manual testing.

---

### Folder 2: `CC 25%/` (Contracts & Dashboard)
- **Unit tests:** **None.**
- **What is uncovered:** `Contracts/Contracts.swift` (`TrackItem(_: CatalogSong)` FNV-1a accent hashing & duration conversion, `MediaCardItem(_: CatalogCollection)`, `PlaybackSnapshot` initializers including Spotify `ad` mapping) is checked only when compiled in the combined app target.

---

### Folder 3: `sol-a 25%/` (Core)

#### SwiftPM Target: `CoreTests` (`sol-a 25%/Package.swift`, `platforms: [.iOS(.v15)]`)
*Must run on an **iOS Simulator** (via `xcodebuild test`), NOT bare macOS `swift test`, because `Core/` uses iOS-only `AVAudioSession` and `WKWebViewConfiguration.allowsInlineMediaPlayback`.*

1. **`sol-a 25%/Tests/CoreTests.swift`** (138 lines, **7 tests**):
   - `testSearch`, `testSpotifyCollectionShapes`, `testSpotifyCollectionsParseAlbumsAndPlaylists`, `testMatchingPanel`, `testYouTubeSearchSkipsDuplicateAndInvalidRows`, `testDispatchFailureCompletesCallOnce`, `testPageReset`.
   - **Really covers:** Real JSON parsing in `CatalogRead` (Spotify track/album/playlist search & collection browsing, invalid ID & episode filtering, YouTube Music `playlistPanelVideoRenderer` and `musicResponsiveListItemRenderer` parsing, deduplication, unplayable rows) and real `PageChannel` generation/reset/single-completion state machine.
   - **Does NOT cover:** Live HTTP (`URLSession`), current live provider schemas or query hashes, `WKWebView` JS execution, or `PageChannel` 15-second timeout expiry.

2. **`sol-a 25%/Tests/PlaybackQueueTests.swift`** (66 lines, **3 tests**):
   - `testQueuePreservesOccurrencesAndSkipsUnavailableTracks`, `testQueueEditsKeepCurrentOccurrence`, `testEnqueueBeforePlayAndPlayNext`.
   - **Really covers:** Pure-Swift `AstralPlaybackQueue` index math: duplicate track occurrences, skipping `playable == false` tracks, `hasPreviousPlayable`, 3-second Previous restart threshold (`3.0` vs `3.001`), `enqueue(playNext:)`, `move(from:to:)`, `remove(at:)` (including rejecting removal of current index), and bounds checking.
   - **Does NOT cover:** Audio playback, UI queue synchronization, or shuffle/repeat (not implemented in Core).

3. **`sol-a 25%/Tests/ServiceTests.swift`** (68 lines, **3 tests**):
   - `testInvalidQueueDoesNotStartProviderOrDiscardExistingEntries`, `testNativeQueueRequiresExplicitLocalOrSecureMedia`, `testUnavailableSelectionAndInvalidSeekAreRejectedBeforeNavigation`.
   - **Really covers:** Pre-navigation validation guards on `AstralCoreService` (`wrongProvider`, cleartext `http://` rejection vs `file://` and `https://`, unplayable track rejection, `.nan` seek rejection, malformed YouTube ID rejection, `stop()` clearing queue).
   - **Does NOT cover:** Actual `AstralCoreService` sign-in (`restoreSession`/`beginSignIn`), catalog calls, `startNative` (`SingleTrackPlayer`), web playback start/pause/restart sequencing, `monitorWebPlayback`, `NowPlayingControls`, `AVAudioSession`, background poll suspension, or `PlaybackSnapshot` projection (omitted under `#if !SWIFT_PACKAGE` in SwiftPM).

4. **`sol-a 25%/Tests/SessionTests.swift`** (160 lines, **10 tests**):
   - `testProviderErrors`, `testReadKeepsPartialDataButRejectsAuthFailuresAndMissingData`, `testDirectSpotifyTokenSupplierRefreshesOnceWithoutReplayingOnFailure`, `testRetryAfterExpiryUsesNewCredentialsOnce`, `testRetryStopsAndRequiresSignIn`, `testForbiddenIsNotRetried`, `testBridgeIgnoresOldGenerationAndMapsSessionExpiry`, `testCancelledReadDoesNotRefresh`, `testCancelledRequestIgnoresLateReplyAndLeavesNextRequestUsable`, `testNavigationBetweenReplyAndResumeInvalidatesResult`.
   - **Really covers:** GraphQL/InnerTube error classification (`CatalogRead.checked`), partial-data preservation, single-retry-then-signOut policy in `authenticatedRead` and `SpotifySession`, cancellation preventing refresh, stale `PageChannel` generation filtering, and `401 -> .expiredSession` mapping.
   - **Does NOT cover:** Real `ProviderPage` (`WKWebView` navigation, redirect handling, `WKUIDelegate` popups, `renewSession`), real `YouTubeMusicSession` cookie/`SAPISIDHASH` generation, live `SpotifyWebSession` bridge, or `SingleTrackPlayer` (`AVPlayer`, KVO, interruptions, route changes).

#### Node.js Script: `sol-a 25%/Checks/ProviderBridges.test.js`
- **Runner:** `node --test Checks/ProviderBridges.test.js` (**5 tests**; **5/5 passed** locally on Node v24.17.0).
  1. `"Spotify keeps token values in the page and reports expired reads"`
  2. `"Spotify interpolates active progress and scopes transport and end events"`
  3. `"YouTube Music transports affect only the selected track"`
  4. `"Spotify bridge rejects invalid inputs and absorbs ended errors"`
  5. `"YouTube Music bridge rejects invalid inputs and handles absent player"`
- **Really covers:** Extracts the real inline JS bridge strings from `SpotifyWebSession.swift` and `YouTubeMusicSession.swift` and runs them inside `node:vm`, verifying token isolation, 5 allowlisted Spotify operations, `401` redaction, elapsed-time interpolation, URI/`videoID`-scoped transport, ad blocking of `seek`/`ended`, malformed input rejection, and absent-player resilience.
- **Does NOT cover:** Real `WKWebView` DOM/React internals on live `open.spotify.com` / `music.youtube.com`, real EME/audio playback, or Swift compilation.

---

### Folder 4: `sol-c 25%/` (Storage, Pass, Lyrics, Lossless, Automix, Extensions)

#### SwiftPM Target: `Agy2Tests` (`sol-c 25%/Package.swift`, `platforms: [.iOS(.v15), .macOS(.v12)]`)
*9 files, **42 test methods** total. Latest local edits (Automix EQ `XCTSkip` split, deterministic `ExtensionRuntimeTests`, and Claude's `21:30` default `JSContext.exceptionHandler` crash fix) await fresh multi-run CI confirmation.*

1. **`sol-c 25%/Tests/StorageTests.swift`** (176 lines, **6 tests**):
   - `testSafeFileStoreAtomicWriteAndBackup`, `testSettingsProfileScopingAndPassExportFiltering`, `testOfflineTrackStoreRecoveryAndAccountParking`, `testOfflineTrackStoreCorruptPrimitiveArrayDoesNotCrash`, `testPlaybackCacheStoreLruEviction`, `testLocalPlaylistsListenHistoryAndOutbox`.
   - **Really covers:** Real temp-directory atomic writes, `.bak` corrupt-JSON recovery, orphan audio recovery, primitive-array crash guard, SHA-256 account parking/claiming, LRU cache eviction, path-traversal extension blocking, local playlists, listen history 30s threshold + artist splitting, outbox persistence, and `AppSettings` profile scoping / `:pass` exclusion filtering.
   - **Does NOT cover:** Real `UserDefaults` (uses `InMemoryPreferenceStore`), iOS sandbox protection classes, or real network sync.

2. **`sol-c 25%/Tests/OfflineCryptoTests.swift`** (85 lines, **3 tests**):
   - `testInMemorySecretStoreAndSealedSecretBoxRoundTrip`, `testBigEndianCounterWrapAround`, `testOfflineCryptoFileRoundTripAndRandomAccessSeek`.
   - **Really covers:** CryptoKit `AES.GCM` (`SealedSecretBox` + AAD), 128-bit big-endian CTR counter wrap-around, and CommonCrypto AES-256-CTR file I/O (`"MSE1"` header, idempotent `encryptInPlace`, chunked decrypt, unaligned random-access reads + EOF clamp).
   - **Does NOT cover:** Real iOS/macOS Keychain Services (`KeychainSecretStore` bypassed via `InMemorySecretStore`), Android-generated `"MSE1"` cross-platform test vectors, or `AVPlayer` streaming decryption.

3. **`sol-c 25%/Tests/EqualizerAndAudioEffectsTests.swift`** (93 lines, **3 tests**):
   - `testEqCurveBookAndCodecRoundTrip`, `testEqualizerPrefPerRoutePersistenceAndLegacyFallback`, `testAudioEffectsPrefSnappingPresetsAndMalformedEntryRecovery`.
   - **Really covers:** `EqCurveBook`, `EqCodec` (including Android `+`-space decoding), `EqualizerPref` legacy migration & per-route state, and `AudioEffectsPref` malformed JSON recovery, preset rules, and pitch semitone math.
   - **Does NOT cover:** Real `UserDefaults` (uses `InMemoryPreferenceStore`), real `AVAudioEngine` DSP, or `AVAudioSession` route detection.

4. **`sol-c 25%/Tests/PassPayloadTests.swift`** (203 lines, **5 tests**):
   - `testPassPayloadFullRoundTrip`, `testDecodesAndroidMinimalJsonWithDefaultsAndUnknownKeys`, `testExclusionListsMatchAndroidPassAndroid`, `testFilteredTransferAndStoreRoundTrip`, `testExtensionFilesBundleAndCookieHelpers`.
   - **Really covers:** `:pass` v1 JSON serialization, Android `encodeDefaults = false` fixture compatibility, `PassExclusionFilter` blocklists & path-traversal filtering, `PassCookie` <-> `HTTPCookie` conversion, and real temp-dir extension-file collection/application.
   - **Does NOT cover:** Real `UserDefaults`, real `WKHTTPCookieStore`, or LAN/QR transfer transport.

5. **`sol-c 25%/Tests/PassCryptoTests.swift`** (55 lines, **2 tests**):
   - `testPassCryptoSealAndOpenPayload`, `testPassCryptoRejectsWrongTokenWrongKeyAndTamperedCiphertext`.
   - **Really covers:** CryptoKit P-256 ECDH (91-byte SPKI DER), HKDF-SHA256, AES-256-GCM (12-byte nonce + tag) seal/open and tamper/wrong-token/wrong-key rejection.
   - **Does NOT cover:** Cross-platform test vector sealed by Android's Kotlin `PassCrypto`.

6. **`sol-c 25%/Tests/LyricsTests.swift`** (428 lines, **9 tests**):
   - `testStandardLrcMultiTagOffsetAndBreaks`, `testEnhancedLrcWordAndSyllableParsing`, `testYrcAndKrcWordTimedParsers`, `testDisplayTimelineInterludesAndLetterSynthesis`, `testLrcLibExactAndSearchFallback`, `testProviderChainPreferenceAndCircuitBreaker`, `testTtmlWordSyncedDuetBackingAndHeadTranslation`, `testLyricsMatchAndVersions`, `testSpicyAmllLrcMuxAndUnisonProviders`.
   - **Really covers:** LRC, Enhanced LRC, YRC, KRC, and Apple TTML XML parsing; `LyricsTimelineBuilder` interludes, dot timings, and LTR/RTL letter synthesis; `LyricsMatch` / `LyricsVersions`; mocked `LrcLibLyricsProvider`, `SpicyLyricsProvider`, `AMLLLyricsProvider`, `LrcMuxLyricsProvider`, `UnisonLyricsProvider`, non-Spotify URI skipping in Spotify-only providers, and `LyricsProviderChain` circuit breaker.
   - **Does NOT cover:** Live HTTP requests (uses `MockLyricsHTTPClient`), `LiveLyricsTimelineProvider` caching, or SwiftUI `WordSyncedLyricsView` rendering/ad suspension.

7. **`sol-c 25%/Tests/LosslessTests.swift`** (89 lines, **2 tests**):
   - `testRegistryAesGcmRoundTripAndCaching`, `testMatcherFlacHeaderInspectionAndDashRemux`.
   - **Really covers:** CryptoKit AES-GCM registry decrypt/encrypt, ISRC/metadata matching, synthetic FLAC `STREAMINFO` duration/preview checks, DASH `<MPD>` segment expansion, and `dfLa`/`mdat` -> `fLaC` remuxing.
   - **Does NOT cover:** Live network requests (`StubLosslessHTTPClient`), real FLAC/MP4 files, or cache TTL/backoff timing.

8. **`sol-c 25%/Tests/AutomixTests.swift`** (194 lines, **5 tests**):
   - `testCamelotWheelTempoMatchAndKeyDistance`, `testBeatMatchedBlendPlanAndLevels`, `testCustomTransitionAndDSPHelpers`, `testDeckEQBandsAndDeadband`, `testDeckEQAttachesToAStartableEngine`.
   - **Really covers:** Camelot harmonic distance, half/double-time tempo matching, `MixPlanner` blend curves, `CustomTransition` `.rise` curves, `Accelerate` `vDSP.rootMeanSquare`, pure-Swift Radix-2 FFT on a synthetic cosine, plus isolated `AVAudioUnitEQ` band/deadband/clamp checks and manual-rendering `AVAudioEngine` attachment (verify `enableManualRenderingMode` in current Apple docs) guarded with `XCTSkip` (`runOrSkip`) if a headless simulator hangs or cannot start an audio engine.
   - **Does NOT cover:** Real audio file decoding, BPM/key/vocal detection, live dual-deck `AVAudioEngine` playback, or `AVAudioUnitTimePitch` (left as TODO pending Apple docs verification).

9. **`sol-c 25%/Tests/ExtensionRuntimeTests.swift`** (306 lines, **7 tests**):
   - `testManifestValidationAndHostMatching`, `testJavaScriptCoreLyricsHookStorageHttpAndSandbox`, `testSandboxBlocksEvalAndDisallowedHost`, `testHttpCallCountBudgetIsEnforced`, `testCooperativeDeadlineUsesInjectedClock`, `testStuckHostCallbackTimesOutAndPoisonsRuntime`, `testReentrantCallFromHostCallbackIsRejectedInsteadOfDeadlocking`.
   - **Really covers:** Manifest validation, SSRF private-IP & allowlist host checks, Apple `JavaScriptCore` (`JSVirtualMachine`/`JSContext`/`JSExport`) lyrics hook + CryptoKit `sha256`, `eval()` blocking, disallowed-host rejection, `maxHttpCalls` quota enforcement, deterministic cooperative deadline enforcement via injected `ExtensionClock`, stuck-callback timeout + runtime poisoning, and re-entrant host-callback deadlock rejection.
   - **Does NOT cover:** Real HTTP (`httpHandler` is stubbed), disk-backed extension storage, non-lyrics hooks, `nowPlaying`/`control`/`pagePost` bridges, or hard CPU preemption of a tight pure-JS infinite loop without host calls (no public Apple `JavaScriptCore` preemption API exists).
