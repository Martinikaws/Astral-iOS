# Astral iOS Review — Agy1 (UI, iPad Layout, Player, Send Logs, Update Notice, Build & Diagnostics)

- **Reviewer:** Agy1 (Reviewer 2 of 2)
- **Date:** 2026-12-15
- **Scope:** `sol-b 25%/UI/**` (excluding `UI/State`, though state stores were traced end-to-end), `sol-c 25%/Build/**`, `sol-c 25%/Diagnostics/**`.
- **Target:** iOS 15.0+ (single-target app built via GitHub Actions).
- **Hardware status:** Nothing in this snapshot has been run on a real device or with a real account. Real Spotify/YouTube sign-in, WebKit audio/DRM on iOS 15, background playback, Lock Screen/Control Center controls, and `MPVolumeView` hardware rendering remain **UNVERIFIED**.

---

## Final Counts (After Phase 2 Re-Verification)

| Severity | Confirmed | Unverified | Withdrawn | Total |
|---|---:|---:|---:|---:|
| **BLOCKER** | 0 | 0 | 0 | **0** |
| **IMPORTANT** | 3 | 0 | 0 | **3** |
| **NIT** | 7 | 1 | 0 | **8** |

---

## Verdict on Readiness for Device Testing

No code-level blockers were found in the UI, iPad layout, Send Logs, Update Notice, Build, or Diagnostics layers:
- **iOS 15.0+ availability:** All iOS 16+ SwiftUI modifiers (`toolbarBackground`, `toolbarColorScheme`, `presentationDetents`, `scrollContentBackground`, `scrollDismissesKeyboard`) are properly gated inside `sol-b 25%/UI/Components/CompatibilityHelpers.swift:141-215`. Navigation uses `AstralNavigationHost` (`NavigationView` + `.navigationViewStyle(.stack)`), and Send Logs uses `UIActivityViewController` (no unguarded `ShareLink`). Zero iOS 17+ APIs and zero force unwraps/casts (`as!`, `try!`, `!.`) exist in the reviewed UI files.
- **Hidden `WKWebView` handoff:** `AstralApp.swift:79-86` keeps `core.signInView` attached to the window hierarchy (`1×1`, `opacity(0.01)`) whenever `!session.isSignInSheetPresented`, resolving the earlier off-window WebKit suspension blocker (`C-2`).
- **Send Logs:** `AstralDiagnosticsConfig.isEnabled` is `true`; `LogRedactor` redacts cookies, tokens, auth headers, passwords, emails, and URL query strings at write time and again on export; zip creation runs off-main via `Task.detached` (`SendLogsSupport.swift:96`) and sets `popoverPresentationController` on iPad (`SendLogsSupport.swift:172-181`).
- **Update Notice:** Switch is cleanly OFF (`AppUpdateChecker.manifestURL == nil` at `AppUpdateChecker.swift:22`); `checkOnLaunch()` performs zero network activity and `UpdateNoticeBanner` renders nothing.
- **Parity checklist (`sol-a 25%/PARITY-1.1.13.md`):** All 13 rows marked **DONE** are genuinely reachable from the UI (with real-account/audio/background/Lock Screen behaviors **UNVERIFIED** on hardware). Note that iPad Squared 40/60 split dock (`TabletLayout.swift:167-216`, `TabletDockView.swift:628-677`), Squared wide player sleeve shuffle/repeat (`TabletSquaredNowPlayingView.swift:788-870`), and Starry wide lyrics `sharedBackdrop` (`TabletNowPlayingView.swift:1181,1226`, `TabletLyricsView.swift:262,746`) are already implemented beyond what `PARITY-1.1.13.md` marked PARTIAL.

---

## Findings (Post-Phase 2)

### Blockers
*(None in UI / Build / Diagnostics scope. Hardware sign-in, WebKit audio/DRM on iOS 15, background playback, and Lock Screen controls are UNVERIFIED until tested on a physical device.)*

### Important

#### [I-1] Detail screens show empty-state "No tracks found" simultaneously while loading or showing an error — **CONFIRMED**
- **Location:** `sol-b 25%/UI/Screens/DetailPlaceholderViews.swift:374-384` (`CollectionDetailView`), `615-623` (`ArtistDetailView`), `753-761` (`CategoryDetailView`)
- **What the code does:** All three views render `DetailLoadStatus(isLoading: isLoading, errorMessage: loadError)` and unconditionally render `DetailTrackListSection(..., tracks: tracks, emptyMessage: ...)` immediately below it. When a user opens an album, playlist, artist, or category, `tracks` starts empty while `isLoading == true` (or after a failure when `loadError != nil`).
- **Why it breaks UX:** Every collection/artist/category screen flashes `"No tracks were found in this collection."` / `"No songs found..."` directly below the `"Loading…"` spinner, and keeps showing the empty-state card underneath the error card when a load fails.
- **Concrete fix:** Gate `DetailTrackListSection` in all three views with `if !tracks.isEmpty || (!isLoading && loadError == nil)`.
- **Phase 2 check:** Re-read `DetailPlaceholderViews.swift:367-385`. Still unconditional. **CONFIRMED.**

#### [I-2] `NowPlayingSheetView` omits `onSignIn` on `LibraryFeedbackBannerView` — **CONFIRMED**
- **Location:** `sol-b 25%/UI/Player/NowPlayingSheetView.swift:100-105` (cf. `sol-b 25%/UI/Navigation/MainShellView.swift:48` and `sol-b 25%/UI/Components/PlaybackErrorBanner.swift:141-162`)
- **What the code does:** `NowPlayingSheetView` is presented as a `.fullScreenCover` on iPhone (Basic & Starry Looks) and adds its own top safe-area inset with `LibraryFeedbackBannerView()` without an `onSignIn` closure.
- **Why it breaks flow:** If a user taps the heart button inside the phone full-screen player and the provider session has expired (`feedback.requiresSignIn == true`), `LibraryFeedbackBannerView` checks `else if feedback.requiresSignIn, let onSignIn` (`PlaybackErrorBanner.swift:141`) and hides the `"Sign In"` recovery button.
- **Concrete fix:** Add `@EnvironmentObject private var session: SessionStore` to `NowPlayingSheetView` (`MainShellView.swift:198` already injects `session`) and pass `LibraryFeedbackBannerView(onSignIn: { router.closeNowPlaying(); session.returnToSignIn() })`.
- **Phase 2 check:** Re-read `NowPlayingSheetView.swift:95-115`. `LibraryFeedbackBannerView()` has no `onSignIn` argument. **CONFIRMED.**

#### [I-3] `ActivityShareSheetPresenter` silently drops share presentation if top view controller is mid-transition — **CONFIRMED**
- **Location:** `sol-b 25%/UI/Components/SendLogsSupport.swift:159-169`
- **What the code does:** When `SendLogsButton` finishes building the diagnostic `.zip` and sets `exportedZipURL = zipURL`, `ActivityShareSheetPresenter.updateUIViewController` checks `guard let host = Self.topPresenter(from: uiViewController), !host.isBeingDismissed, !host.isBeingPresented else { return }`.
- **Why it is fragile:** If the user taps "Send Logs" while a modal transition is finishing (e.g., right after the sign-in sheet presents or while a sheet dismisses), `updateUIViewController` returns silently without presenting the share sheet, without retrying, without showing an error, and without clearing `exportedZipURL` (leaving the temporary `.zip` in `tmp` until the 1-hour prune).
- **Concrete fix:** When `host` is unavailable or transitioning, schedule a short bounded retry on `@MainActor` (e.g., 150 ms, up to 3 attempts) and if still unable to present, invoke `onDismiss(url)` and surface an export error message.
- **Phase 2 check:** Re-read `SendLogsSupport.swift:159-170`. Early `return` performs no retry or cleanup. **CONFIRMED.**

---

### Nits

#### [N-1] Placeholder bundle ID `com.example.astral` in `project.yml` — **CONFIRMED**
- **Location:** `sol-c 25%/Build/project.yml:40,137`
- **Detail:** `bundleIdPrefix: com.example` and `PRODUCT_BUNDLE_IDENTIFIER: com.example.astral` are still placeholders. Changing the bundle ID later after sideloading uses another free-account weekly App ID slot and resets local app data on re-sign.
- **Fix:** Pick a permanent reverse-DNS bundle ID before first sideload.

#### [N-2] Stale `iOS 16.0+` labels in `SIDELOAD.md` and `ios-unsigned-ipa.yml` — **CONFIRMED**
- **Location:** `sol-c 25%/Build/SIDELOAD.md:11,20,118`, `sol-c 25%/Build/ios-unsigned-ipa.yml:40`
- **Detail:** The target is iOS 15.0+, but the CI job title and sideload guide still state `iOS 16.0+`. Notably, Developer Mode (`SIDELOAD.md:22-27`) does not exist on iOS 15 and can confuse a tester on an iOS 15 iPhone.
- **Fix:** Update both files to say `iOS 15.0+` and note that Developer Mode is only required on iOS 16 and later.

#### [N-3] Raw byte-prefix truncation in `MetricKitDiagnosticsStore` can corrupt multi-byte UTF-8 — **CONFIRMED**
- **Location:** `sol-c 25%/Diagnostics/MetricKitDiagnosticsStore.swift:71-76` (read at `sol-c 25%/Diagnostics/DiagnosticArchiveBuilder.swift:398-403`)
- **Detail:** `Data(sanitizedData.prefix(maxPayloadBytes))` slices raw UTF-8 bytes at 512 KB. If a payload exceeds 512 KB and the cutoff lands inside a multi-byte UTF-8 character, `String(data: data, encoding: .utf8)` in `DiagnosticArchiveBuilder` returns `nil` and silently skips that MetricKit file on export.
- **Fix:** Trim trailing incomplete UTF-8 continuation bytes after `prefix(maxPayloadBytes)` (or decode with `String(decoding:as:UTF8.self)` on export).

#### [N-4] `HomeView` empty card shows "Show All Shelves" button while still loading — **CONFIRMED**
- **Location:** `sol-b 25%/UI/Screens/HomeView.swift:329-332,366-389`
- **Detail:** While `catalog.isLoadingHome == true` and `visibleShelves.isEmpty`, `emptyShelvesCard` displays `"Loading…"` alongside a `"Show All Shelves"` button that is a no-op when `selectedFilter == .all`.
- **Fix:** Hide the action button while `catalog.isLoadingHome` (or only show it when `catalog.homeError != nil || selectedFilter != .all`).

#### [N-5] Release UI displays internal placeholder text ("Pending Agy2", "(unbuilt)") — **CONFIRMED**
- **Location:** `sol-b 25%/UI/Screens/SettingsView.swift:239-243,264`
- **Detail:** Settings shows `"Playback (Placeholder)"`, `"Lossless / Auto — Core pending"`, `"Transitions & AutoMix: Pending Agy2"`, and `"Astral for iOS (unbuilt)"` in Release builds.
- **Fix:** Replace with clean user-facing labels (e.g., `"Coming soon"` and the bundle version from `Bundle.main`).

#### [N-6] `CategoryDetailView` omits `.tabletCappedWidth` on iPad — **CONFIRMED**
- **Location:** `sol-b 25%/UI/Screens/DetailPlaceholderViews.swift:728-769`
- **Detail:** Unlike `CollectionDetailView` (`line 393`), `ArtistDetailView` (`line 631`), and `SimpleDestinationView` (`line 843`), `CategoryDetailView` does not apply `.tabletCappedWidth(TabletWindowMetrics.maxPageWidth, enabled: tabletMetrics.usesTabletPageAdaptations)`.
- **Fix:** Add `.tabletCappedWidth(TabletWindowMetrics.maxPageWidth, enabled: tabletMetrics.usesTabletPageAdaptations)` to the inner `VStack`.

#### [N-7] `LikedSongsView` uses `id: \.element.id` in `ForEach` — **CONFIRMED**
- **Location:** `sol-b 25%/UI/Screens/LikedSongsView.swift:420`
- **Detail:** `ForEach(Array(tracks.enumerated()), id: \.element.id)` can emit duplicate-ID warnings if paging shifts offsets and returns a repeated track ID (unlike `DetailPlaceholderViews.swift:1086` and `SearchView.swift:333`, which use `id: \.offset`).
- **Fix:** Change `id: \.element.id` to `id: \.offset`.

#### [N-8] `LookStore` still uses UI-only `UserDefaults` key & iOS 15 `List` hides backdrop — **UNVERIFIED** (visual impact on iOS 15) / **CONFIRMED** (open from earlier audit M-4)
- **Location:** `sol-b 25%/UI/Theme/AstralLook.swift:181-184`; `sol-b 25%/UI/Screens/SettingsView.swift:48`, `sol-b 25%/UI/Player/NowPlayingSheetView.swift:599`, `sol-b 25%/UI/Tablet/TabletQueueView.swift:491`
- **Detail:**
  1. `LookStore` persists to `"astral.ui.look"` instead of `AppSettings.look` (`:pass` Android raw values). Works across launches locally; only matters when `:pass` transfer is wired.
  2. `.astralHideScrollContentBackground()` (`CompatibilityHelpers.swift:187-193`) only runs on iOS 16.0+. On iOS 15, `List` in Settings and Queue renders its opaque system dark background over `AstralLookBackdrop()`. Readable in dark mode, but Starry/Squared backdrops won't show through on iOS 15 (**UNVERIFIED** on iOS 15 hardware).

---

## Status of Earlier Audit Findings (in Agy1's Scope)

### From `sol-c 25%/Build/INTEGRATION-AUDIT.md`
- **H-3** (Duplicate `WKWebView` sign-in flow): **FIXED** (`ProviderSignInSheetView.swift:163` hosts `core.signInView`).
- **H-4** (UI mock-only / unwired to Core): **FIXED** (`AstralApp.swift:128-146`).
- **M-4** (`LookStore` not backed by `AppSettings`): **STILL OPEN** (`AstralLook.swift:181-184`, tracked as **N-8**).
- **L-3** (`Sendable` on `MockModels`): **FIXED** (`MockModels.swift:6,58,66`).
- **L-4** (Missing `Assets.xcassets` / `AppIcon`): **FIXED** (`project.yml:94,147`).

### From `sol-c 25%/Docs/REVIEW-AGY1-CODEX.md`
- **C-2** (`core.signInView` detached from window hierarchy): **FIXED** (`AstralApp.swift:79-86`).
- **H-1** (Dismissed `PlaybackErrorBanner` reappears every second): **FIXED** (`PlaybackStore.swift:125,248,311-316`).
- **H-3** (Swipe-down on `ProviderSignInSheetView` skips `cancelSignIn()`): **FIXED** (`OnboardingView.swift:49-54`).
- **H-4** (Sign-out leaves stale state): **FIXED** (`SettingsView.swift:80-83`, `PlaybackStore.swift:238-244`).
- **M-1** (Non-`@MainActor` closures in `DetailPlaceholderViews` & `LibraryView`): **FIXED** (`DetailPlaceholderViews.swift:1127`, `LibraryView.swift:278`).
- **M-2** (Duplicate track IDs / queue tap rebuilds queue): **FIXED** (`NowPlayingSheetView.swift:576,664`, `DetailPlaceholderViews.swift:1086`, `SearchView.swift:333`; minor holdover in `LikedSongsView.swift:420` -> **N-7**).
- **M-3** (`isBuffering` / `isAdPlaying` not shown or enforced): **FIXED** across phone and iPad players.
- **M-4** (Squared tab switch destroys tab state): **FIXED** (`MainShellView.swift:95-139`).
- **M-5** (`removeQueueItems` misreports `busy`): **FIXED** (`PlaybackStore.swift:1047-1055`).
- **M-6** (YouTube 3 sequential searches): **FIXED** (`CatalogStore.swift:168` calls `core.searchCatalog(term)`).
- **M-8** (`PlaybackErrorBanner` overlaps nav bar): **FIXED** (`MainShellView.swift:45-50`).
- **L-1** (`AstralCardChromeModifier` lacks `@MainActor`): **FIXED** (`StarryNightBackdropView.swift:312`).
- **L-5** (`WordSyncedLyricsView` defaults to mock; `LookStore` UI-only defaults): **PARTIALLY FIXED** (`WordSyncedLyricsView.swift:46-50` now uses `LiveLyricsTimelineProvider.shared` in live/Release mode; `LookStore` remains **N-8**).

---

## Hardware-Only / Unverified Items to Check on Device
1. **iOS 15 real Spotify & YouTube Music sign-in and audio playback** (including hidden `1×1` `WKWebView` handoff when the sign-in sheet closes and `MainShellView` appears).
2. **Background audio & Lock Screen / Control Center controls** (`UIBackgroundModes: audio` is present in `project.yml:117-118`, but WebKit background media behavior on iOS 15+ must be verified on hardware).
3. **iPad `MPVolumeView` system volume slider** (`TabletNowPlayingView.swift:1806-1820` — hidden in Simulator; verify appearance and alignment on a real iPad, verify in current Apple docs).
4. **Sideloading & 7-day re-sign persistence** (`Keychain` + `WKWebsiteDataStore.default()` cookies across AltStore / Sideloadly re-signs).
