# Astral iOS Port — Reviewer 3 (Agy2) Full Technical Review

- **Reviewer:** Agy2 (Reviewer 3 of 3)
- **Date:** 2026-12-15
- **Scope:** `Agy2 25%` (Storage, Lyrics, Extensions, Pass, Automix, Lossless, Diagnostics, Tests, Build/project.yml/Info.plist/workflows), `Codex 30%/Tests`, `Codex 30%/Checks`, `Claude 20%/CI`, `Claude 20%/UITests`, Release sample/debug exposure, unsigned `.ipa` installability, and open-status verification of `INTEGRATION-AUDIT.md` and `REVIEW-AGY1-CODEX.md`.
- **Method:** Static end-to-end code review (Phase 1) followed by mandatory re-verification of every finding against source lines (Phase 2). No source code was modified and no git commands were run.
- **Hardware status:** Nothing has run on a real device or with a real account. Real sign-in, WebKit audio/DRM, background playback, Lock Screen controls, Keychain survival across re-signing, and live lyrics network calls remain **UNVERIFIED**.

---

## Final Counts (After Phase 2)

| Severity | Confirmed | Withdrawn | Unverified (Hardware/Runtime) |
|---|---:|---:|---:|
| **BLOCKER** | **0** | 0 | — |
| **IMPORTANT** | **13** | 0 | — |
| **NIT** | **5** | 0 | — |
| **Hardware / Runtime Gates** | — | — | **4** |

*(One Phase 1 hypothesis—that lyrics retry could get stuck on a cached `.notFound`—was disproved during Phase 2 before filing: `WordSyncedLyricsView.swift:185` and `TabletLyricsView.swift:213` both call `await provider.invalidateCache(forTrackID: trackID)` before incrementing `reloadNonce`.)*

---

## Executive Answers to Key Review Questions

### 1. Can the unsigned `.ipa` install and run?
- **Packaging (`Agy2 25%/Build/project.yml`, `ios-unsigned-ipa.yml`):** Valid for sideloading. `xcodebuild` compiles `Release` for `iphoneos`, strips `_CodeSignature`, and zips `Payload/Astral.app` into `Astral-unsigned.ipa`. `Info.plist` includes `UIBackgroundModes: [audio]`, `UILaunchScreen: {}`, iPhone/iPad orientations, and `Assets.xcassets/AppIcon.appiconset` (1024×1024 universal icon). Zero iOS 16+-only APIs were found in `Agy2 25%`.
- **Direct install:** No—iOS refuses unsigned binaries. It must be re-signed locally with AltStore or Sideloadly (`Agy2 25%/Build/SIDELOAD.md`).
- **Real-device launch, iOS 15 runtime, background audio, and 7-day re-sign persistence:** **UNVERIFIED** (CI only boots the latest iOS simulator, never iOS 15, and no physical device run has occurred post-fix).

### 2. Does anything shipped in Release builds expose sample or debug features?
- **Sample data / offline preview:** Properly gated behind `#if DEBUG` (`SessionStore.swift:26-32, 81-84, 139-153`; `CatalogStore.swift:61-67`; `WordSyncedLyricsView.swift:46-50`; `TabletLyricsView.swift:66-70`). A Release build cannot enter `-astralPreview` or the offline sample-data provider.
- **Still exposed in Release builds:**
  1. `AstralDiagnosticsConfig.isEnabled = true` (`Agy2 25%/Diagnostics/DiagnosticsConfig.swift:15`) ships "Send Logs", ring-buffer logging, and MetricKit collection in Release builds (useful for initial hardware testing, must be flipped before public release).
  2. `SettingsView.swift:237-246, 264` displays developer placeholder copy in Release (`"Playback (Placeholder)"`, `"Lossless / Auto — Core pending"`, `"Pending Agy2"`, `"Astral for iOS (unbuilt)"`).

### 3. Do the tests really test what they claim?
- **`Codex 30%/Checks/ProviderBridges.test.js`:** Genuinely extracts and executes the real inline JS bridge scripts from `SpotifyWebSession.swift` and `YouTubeMusicSession.swift` in Node `vm` against mock DOM/React/ytcfg objects. **Gap:** Never executed by CI.
- **`Codex 30%/Tests/` (Core 33 tests):** Genuinely verify JSON/catalog parsing, `AstralPlaybackQueue` invariants, `PageChannel` generation/reset/cancellation, `authenticatedRead` retry/expiry, and `SpotifyWebSession.writeTrackLike` confirmation polling. **Gap:** Zero coverage of `WKWebView`/`ProviderPage` navigation, `SingleTrackPlayer` (`AVPlayer`/`AVAudioSession`), `NowPlayingControls`, or `AstralCoreService.monitorWebPlayback`.
- **`Agy2 25%/Tests/` (Agy2 52 tests):** Genuinely verify parsers (LRC/Enhanced LRC/YRC/KRC/TTML), mock-HTTP `LyricsProviderChain`, CommonCrypto AES-256-CTR seek/encryption, CryptoKit P-256/HKDF/AES-GCM `PassCrypto`, atomic file writes/recovery/LRU eviction, JavaScriptCore `ExtensionRuntime` sandbox/budgets, and `LogRedactor`/`AppLogStore`/`MetricKitDiagnosticsStore`/`DiagnosticArchiveBuilder` PKZIP output. **Gap:** Never test `UserDefaultsPreferenceStore` or `KeychainSecretStore` (only in-memory fakes), and include tests for `Lossless` and `Automix` which are excluded from the app target.
- **`Claude 20%/UITests/Sources/TourTests.swift`:** **Does not assert anything.** Zero `XCTAssert*` calls; failed taps are silently ignored; passes even if screens are blank or missing.

---

## Detailed Findings (Phase 2 Verified)

### IMPORTANT (13 CONFIRMED)

#### I-1. CI test & smoke workflow always reports green even when tests or builds fail — **CONFIRMED**
- **Location:** `Claude 20%/CI/ios-tests-and-smoke.yml:36, 47, 58, 70, 81, 99, 119, 143, 156-170`
- **What the code does:** Every test and build step (`t_core`, `t_agy2`, `build_sim`, `smoke`, `tour`, `simzip`) sets `continue-on-error: true`. The final `Summary` step only prints outcomes to `$GITHUB_STEP_SUMMARY` and exits `0`.
- **Why it breaks:** A broken unit test suite or simulator compile failure still produces a green GitHub Actions checkmark, masking regressions.
- **Suggested fix:** Add a final gate step after `Upload logs and screenshots` that checks `steps.t_core.outcome == 'success' && steps.t_agy2.outcome == 'success' && steps.build_sim.outcome == 'success'` and exits `1` otherwise (keeping logs uploaded via `if: always()`).

#### I-2. `ProviderBridges.test.js` is never run in CI — **CONFIRMED**
- **Location:** `Claude 20%/CI/ios-tests-and-smoke.yml:1-179`, `Codex 30%/Checks/ProviderBridges.test.js:1-249`
- **What the code does:** `ProviderBridges.test.js` validates the real embedded JS bridges in `SpotifyWebSession.swift` and `YouTubeMusicSession.swift`, but neither CI workflow invokes `node "Codex 30%/Checks/ProviderBridges.test.js"`.
- **Why it breaks:** Regressions in the injected Spotify/YouTube Music JS bridge scripts (syntax errors, GraphQL op hashes, transport guards, token leakage) go undetected in CI.
- **Suggested fix:** Add a `node "Codex 30%/Checks/ProviderBridges.test.js"` step to `ios-tests-and-smoke.yml` and include it in the final pass/fail gate.

#### I-3. UI tour test suite contains zero assertions — **CONFIRMED**
- **Location:** `Claude 20%/UITests/Sources/TourTests.swift:27-41, 45-96`
- **What the code does:** `TourTests` has zero `XCTAssert*` / `XCTFail` calls. `tap(_:_:wait:)` returns `Bool`, and every call site uses `if tap(...)` or `_ = tap(...)`, silently continuing when elements are absent.
- **Why it breaks:** `testSignInScreens` and `testSampleDataTour` report PASS even if the app crashes on launch, shows an empty screen, or fails to open the Spotify sign-in sheet.
- **Suggested fix:** Assert `app.wait(for: .runningForeground, timeout: 10)` and add `XCTAssertTrue` checks for core screens (Welcome, Spotify sign-in sheet, Home, Search, Library, Now Playing) while keeping screenshot capture on failure.

#### I-4. Placeholder bundle ID `com.example.astral` in `project.yml` — **CONFIRMED**
- **Location:** `Agy2 25%/Build/project.yml:40, 137`
- **What the code does:** Sets `bundleIdPrefix: com.example` and `PRODUCT_BUNDLE_IDENTIFIER: com.example.astral`.
- **Why it breaks:** While AltStore/Sideloadly rewrite the bundle ID with a team suffix, changing `com.example.astral` later creates a separate app container on-device (losing user settings/data) and consumes another slot of the free Apple ID 10-App-IDs/week quota.
- **Suggested fix:** Choose and commit the real reverse-DNS bundle identifier (and update `TourTests.swift:9` to match) before distributing the first sideloadable `.ipa`.

#### I-5. Diagnostics (`Send Logs`) enabled unconditionally in Release builds — **CONFIRMED**
- **Location:** `Agy2 25%/Diagnostics/DiagnosticsConfig.swift:15` (consumed at `AstralApp.swift:28`, `SettingsView.swift:42`)
- **What the code does:** `public static let isEnabled: Bool = true` with no `#if DEBUG` or build-configuration flag.
- **Why it breaks:** Public Release builds will record on-disk diagnostic logs, subscribe to MetricKit, and expose "Send Logs" UI unless manually flipped before release. (Acceptable for initial hardware test builds, but easy to forget for public release.)
- **Suggested fix:** Gate via a dedicated build flag (e.g., `ASTRAL_ENABLE_DIAGNOSTICS`) or `#if DEBUG`, and explicitly document when to flip it for public distribution.

#### I-6. `SpicyLyricsProvider` is first in the live lyrics chain with an unauthenticated endpoint absent from Android v1.1.13 — **CONFIRMED** (live server behavior **UNVERIFIED**)
- **Location:** `Agy2 25%/Lyrics/WordSyncedProviders.swift:14, 27, 46-56, 728-739` (wired via `WordSyncedLyricsProtocol.swift:352`); cf. Android `LyricsApi.kt` (no `api.spicylyrics.org` calls)
- **What the code does:** `LyricsProviderChain.fullChain()` places `SpicyLyricsProvider` (`https://api.spicylyrics.org/v1/lyrics/{trackId}`) first with `apiKeyProvider = { nil }`. Live lyrics are claimed **DONE** in `PARITY-1.1.13.md:97`.
- **Why it breaks:** Every Spotify track lookup hits `api.spicylyrics.org` without credentials before reaching AMLL/LRCMux/Unison/LRCLIB. If the endpoint rejects unauthenticated requests, fails DNS, or hangs, users pay up to 8s latency per lookup (for the first 3 failures before the 60s circuit breaker trips).
- **Suggested fix:** Verify `api.spicylyrics.org` reachability/auth requirements on device, or move `AMLLLyricsProvider` / `LrcMuxLyricsProvider` / `UnisonLyricsProvider` ahead of `SpicyLyricsProvider` when no API key is configured.

#### I-7. `SpicyLyricsProvider.detectSecondsScale` misclassifies integer millisecond timestamps ≤ 2000 as seconds — **CONFIRMED**
- **Location:** `Agy2 25%/Lyrics/WordSyncedProviders.swift:262-280`
- **What the code does:** Checks the first 12 items; if no fractional values are present and `durationMs > 10_000 && maxVal >= 1.0 && maxVal <= 2_000.0`, it returns `true` (seconds), multiplying all timestamps by `1000`.
- **Why it breaks:** If the first 12 lines/syllables use integer milliseconds ≤ 2000ms (e.g., fast intro lines), every timestamp in the track is scaled 1000× (pushing lyrics 20+ minutes into the future).
- **Suggested fix:** Inspect `maxVal` across the entire `content` array (not just `prefix(12)`) and compare against `durationMs` (e.g. `maxVal <= Double(durationMs) / 1000.0 * 1.25`).

#### I-8. TOCTOU race in `OfflineCrypto.loadOrCreateFileKey()` can permanently corrupt offline files — **CONFIRMED**
- **Location:** `Agy2 25%/Storage/OfflineCrypto.swift:50-73`
- **What the code does:** Releases `lock` at line 56 after checking `cachedKey`, then calls `secretStore.loadData` (line 58), generates a random key (line 66), and saves it (line 67) unlocked.
- **Why it breaks:** Two concurrent first-time downloads can both observe `nil` in Keychain, generate two different 32-byte AES keys, and overwrite Keychain with the second key—rendering files encrypted with the first key permanently unreadable. (Not a v1 blocker only because `OfflineCrypto` is unwired in v1.)
- **Suggested fix:** Hold `lock` (or use a dedicated serial queue) across the entire load-or-create critical section.

#### I-9. Race in `PlaybackCacheStore.schedulePurge()` can delete a freshly re-added track — **CONFIRMED**
- **Location:** `Agy2 25%/Storage/PlaybackCacheStore.swift:213-225`
- **What the code does:** Inside the purge `DispatchWorkItem`, the lock is released at line 221 after verifying the token and removing `pendingPurges[trackId]`, and then `self.removeTrack(trackId)` is called at line 223.
- **Why it breaks:** If `addTrack(_:)` runs between lines 221 and 223, `removeTrack(trackId)` immediately deletes the newly cached file and index entry. (Unwired in v1.)
- **Suggested fix:** Perform the removal inside the same `lock.withSync` block (calling a private `removeTrackLocked(trackId)` and invoking `notifyChange()` after unlocking).

#### I-10. `EqualizerPref` and `AudioEffectsPref` mutate `@Published` properties without `@MainActor` — **CONFIRMED** *(earlier `INTEGRATION-AUDIT.md` H-2 still open)*
- **Location:** `Agy2 25%/Storage/EqualizerAndAudioEffects.swift:354, 366-373, 602, 626-630`
- **What the code does:** Both `ObservableObject` classes expose `@Published` properties without `@MainActor` or locking.
- **Why it breaks:** Calling `noteRoute` or audio callbacks off the main thread causes SwiftUI main-thread publishing violations and data races, and fails Swift 6 strict concurrency.
- **Suggested fix:** Annotate `EqualizerPref`, `AudioEffectsPref`, and `AudioEffectsSink` with `@MainActor` (keeping `EqTuning`/`EqCurveBook`/`EffectPreset` as `Sendable` value snapshots for audio-thread reads).

#### I-11. Non-`Sendable` Storage `ObservableObject`s captured in `@Sendable` GCD closures — **CONFIRMED** *(earlier `INTEGRATION-AUDIT.md` C-5 still open)*
- **Location:** `Agy2 25%/Storage/SettingsStore.swift:846, 1517-1519`, `OfflineTrackStore.swift:141, 557-559`, `PlaybackCacheStore.swift:96, 213-225, 294-296`, `LocalLibraryStore.swift:100, 267-269`
- **What the code does:** Four lock-guarded `ObservableObject` classes lack `@unchecked Sendable` (and `PreferenceStore` lacks `Sendable`) while capturing `[weak self]` in `DispatchQueue.main.async` / `DispatchWorkItem`.
- **Why it breaks:** Compiles today only because `project.yml:143` pins `SWIFT_VERSION: "5.0"`; blocks enabling Swift 6 language mode or strict concurrency checks.
- **Suggested fix:** Add `Sendable` to `PreferenceStore` and `@unchecked Sendable` to the lock-protected stores (`UserDefaultsPreferenceStore`, `InMemoryPreferenceStore`, `AppSettings`, `OfflineTrackStore`, `PlaybackCacheStore`, `LocalPlaylistsStore`, `ListenHistoryStore`).

#### I-12. `PassExclusionFilter.ownKeys` omits `"LoggedIn"` (diverges from `SettingsStore`) — **CONFIRMED**
- **Location:** `Agy2 25%/Pass/PassPayload.swift:51-53` vs `Agy2 25%/Storage/SettingsStore.swift:41-48`
- **What the code does:** `PreferenceSuite.myspotiPrefs.deviceLocalKeys` excludes `["SetupDone", "LoggedIn"]`, but `PassExclusionFilter.ownKeys` only excludes `["SetupDone"]`.
- **Why it breaks:** Callers filtering via `PassExclusionFilter.filterPreferences(_:)` leak or overwrite the device-local `LoggedIn` flag during `:pass` transfers.
- **Suggested fix:** Add `"LoggedIn"` to `PassExclusionFilter.ownKeys["myspoti_prefs"]`.

#### I-13. Storage/Crypto tests never exercise `UserDefaultsPreferenceStore` or `KeychainSecretStore` — **CONFIRMED**
- **Location:** `Agy2 25%/Tests/StorageTests.swift:41-73`, `Agy2 25%/Tests/OfflineCryptoTests.swift:8-49`
- **What the code does:** All `AppSettings` tests use `InMemoryPreferenceStore()` and all `OfflineCrypto` tests use `InMemorySecretStore()`.
- **Why it breaks:** Production `UserDefaultsPreferenceStore` (type-registry round-trip for `b`/`i`/`l`/`f`/`s`/`ss`, `removeAll`, `allValues`) and `KeychainSecretStore` (`SecItemAdd`/`SecItemUpdate`/`SecItemCopyMatching`/`SecItemDelete`) have 0% automated test coverage.
- **Suggested fix:** Add an ephemeral `UserDefaults(suiteName: "test.\(UUID().uuidString)")` round-trip test for `UserDefaultsPreferenceStore` in `StorageTests.swift`, and verify `KeychainSecretStore` on iOS Simulator/device.

---

### NIT (5 CONFIRMED)

#### N-1. Stale "iOS 16.0+" references in build workflow and sideload guide; CI never tests iOS 15 simulator — **CONFIRMED**
- **Location:** `Agy2 25%/Build/ios-unsigned-ipa.yml:40`, `Agy2 25%/Build/SIDELOAD.md:11`, `Claude 20%/CI/ios-tests-and-smoke.yml:30, 103`
- **Details:** `project.yml:42, 48, 140` targets iOS 15.0, but the workflow job title and `SIDELOAD.md` still say iOS 16.0+. `ios-tests-and-smoke.yml` picks the first available simulator (iOS 18.x on `macos-15`).
- **Suggested fix:** Update `ios-unsigned-ipa.yml:40` and `SIDELOAD.md` to iOS 15.0+ (noting Developer Mode is iOS 16+ only).

#### N-2. `OfflineTrackStore` and `PlaybackCacheStore` do not validate `file` / `fileName` against path traversal — **CONFIRMED**
- **Location:** `Agy2 25%/Storage/OfflineTrackStore.swift:214, 220, 314, 316`, `Agy2 25%/Storage/PlaybackCacheStore.swift:131, 144, 151, 196, 256`
- **Details:** `audioDir.appendingPathComponent(track.file)` and `cacheDir.appendingPathComponent(track.fileName)` trust strings loaded from `index.json` without rejecting `/` or `..`.
- **Suggested fix:** Validate `URL(fileURLWithPath: name).lastPathComponent == name && !name.contains("/") && name != ".."` on decode/load before joining or deleting.

#### N-3. `LrcMuxLyricsProvider.parseResponse` ms-vs-seconds heuristic ignores word timestamps and tracks >1000s — **CONFIRMED**
- **Location:** `Agy2 25%/Lyrics/WordSyncedProviders.swift:461-466`
- **Details:** `toMs` inspects only line-level `start`/`end` (`maxTime > 1_000.0 ? 1.0 : 1_000.0`). If a payload only provides word-level timestamps, `maxTime` is `0` (`toMs = 1000`); if a track is >16m40s in seconds, `maxTime > 1000` (`toMs = 1`).
- **Suggested fix:** Include word timestamps when computing `maxTime` and compare against `query.durationMs` when available.

#### N-4. `ExtensionRuntime.runWithTimeout` closure parameter still lacks `@Sendable` — **CONFIRMED** *(partial remainder of `INTEGRATION-AUDIT.md` C-4)*
- **Location:** `Agy2 25%/Extensions/ExtensionRuntime.swift:619`
- **Details:** The mutable-var data race from `INTEGRATION-AUDIT.md` C-4 was fixed with `CallRendezvous`, but `block: @escaping (JSContext) throws -> String?` still omits `@Sendable` (Swift 6 strict-concurrency error).
- **Suggested fix:** Mark `block` as `@escaping @Sendable (JSContext) throws -> String?`.

#### N-5. `MetricKitDiagnosticsStore` byte-prefix truncation can split UTF-8 or produce invalid JSON — **CONFIRMED**
- **Location:** `Agy2 25%/Diagnostics/MetricKitDiagnosticsStore.swift:72-73`
- **Details:** `Data(sanitizedData.prefix(maxPayloadBytes))` slices raw UTF-8 bytes when a MetricKit payload exceeds 512 KiB.
- **Suggested fix:** Truncate on a valid UTF-8 scalar boundary (or append a truncation notice).

---

## Status of Earlier Audit Findings (`INTEGRATION-AUDIT.md` & `REVIEW-AGY1-CODEX.md`)

### `Agy2 25%/Build/INTEGRATION-AUDIT.md`
| ID | Summary | Current Status | Proof (`file:line`) |
|---|---|---|---|
| **C-1** | `NowPlayingControls.deinit` `@MainActor` error | **RESOLVED** | `Codex 30%/Core/NowPlayingControls.swift:37, 189-207` (`RemoteCommandTargets`) |
| **C-2** | `AstralCoreService.deinit` `@MainActor` error | **RESOLVED** | `Codex 30%/Core/AstralCoreService.swift:974, 996` (non-isolated holders) |
| **C-3** | `PageChannel` `DispatchQueue.main.asyncAfter` | **RESOLVED** | `Codex 30%/Core/PageChannel.swift` (no `asyncAfter` remains) |
| **C-4** | `ExtensionRuntime` captured `var` race + `@Sendable` | **PARTIALLY OPEN** | Race fixed via `CallRendezvous` (`ExtensionRuntime.swift:544, 642`); `@Sendable` still missing on `block` (`line 619`, **N-4**) |
| **C-5** | Storage `ObservableObject`s non-`Sendable` | **STILL OPEN** | `SettingsStore.swift:846`, `OfflineTrackStore.swift:141`, `PlaybackCacheStore.swift:96`, `LocalLibraryStore.swift:100` (**I-11**) |
| **H-1** | `Contracts.swift` hardcodes `isAd: false` | **RESOLVED** | `Claude 20%/Contracts/Contracts.swift:80` (`isAd: state.ad`) |
| **H-2** | `EqualizerPref` / `AudioEffectsPref` missing `@MainActor` | **STILL OPEN** | `Agy2 25%/Storage/EqualizerAndAudioEffects.swift:354, 602` (**I-10**) |
| **H-3** | Duplicate `WKWebView` sign-in sheet | **RESOLVED** | `Agy1 25%/UI/Screens/ProviderSignInSheetView.swift` hosts `core.signInView` |
| **H-4** | UI not wired to `Contracts.swift` / `AstralCoreService` | **RESOLVED** | `AstralApp.swift:128-146`, `SessionStore.swift`, `CatalogStore.swift`, `PlaybackStore.swift` |
| **M-1** | `CatalogService` missing `@MainActor` | **RESOLVED** | `Claude 20%/Contracts/Contracts.swift:11` |
| **M-2** | `SingleTrackPlayer` captures `[weak item]` | **RESOLVED** | `Codex 30%/Core/SingleTrackPlayer.swift` (no `weak item` remains) |
| **M-4** | `LookStore` / `SessionStore` unbridged to `AppSettings` | **STILL OPEN** | `Agy1 25%/UI/State/SessionStore.swift:62-63` (TODO comment) |
| **M-5** | `Contracts.swift` drops album/artwork/explicit & unclamped duration | **STILL OPEN** | `Claude 20%/Contracts/Contracts.swift:34-38, 57-60` |
| **L-3** | `PlaybackSnapshot` missing explicit `Sendable` | **STILL OPEN** | `Claude 20%/Contracts/Contracts.swift:68` |
| **L-4** | Missing `Assets.xcassets` / `AppIcon` | **RESOLVED** | `Agy2 25%/Build/Assets.xcassets/AppIcon.appiconset`, `project.yml:94, 147` |

### `Agy2 25%/Docs/REVIEW-AGY1-CODEX.md`
| ID | Summary | Current Status | Proof (`file:line`) |
|---|---|---|---|
| **C-1** | `Codex 30%/Package.swift` fails bare macOS `swift test` | **STILL OPEN (by design)** | `Codex 30%/Package.swift:7` (`platforms: [.iOS(.v15)]`; CI uses `xcodebuild test` on iOS Simulator) |
| **C-2** | `core.signInView` detached from window hierarchy | **RESOLVED** | `Agy1 25%/UI/App/AstralApp.swift:79-86` (`1×1` hidden `HostedWebView`) |
| **H-1** | Dismissed `PlaybackErrorBanner` reappears every second | **RESOLVED** | `Agy1 25%/UI/State/PlaybackStore.swift:125, 311-312` (`lastSeenCoreError`) |
| **H-3** | Swiping down sign-in sheet skips `cancelSignIn()` | **RESOLVED** | `Agy1 25%/UI/Screens/OnboardingView.swift:49-54` (`onDismiss:`) |
| **H-5** | `NowPlayingControls` never toggles `isEnabled` | **RESOLVED** | `Codex 30%/Core/NowPlayingControls.swift:145-165` |
| **L-5** | Lyrics & Settings unbridged to `Agy2 25%` | **PARTIALLY RESOLVED** | Lyrics wired (`WordSyncedLyricsView.swift:47-49`, `TabletLyricsView.swift:67-69`); `LookStore`/`SessionStore` still unbridged |

---

## UNVERIFIED Hardware & Runtime Checklist
1. **Unsigned `.ipa` sideload & launch on iOS 15 hardware** (`project.yml`, `ios-unsigned-ipa.yml`, `SIDELOAD.md`).
2. **Background audio (`UIBackgroundModes: audio`) + Lock Screen / Control Center controls** during `WKWebView` playback on iOS 15.
3. **Keychain (`KeychainSecretStore`) & `WKWebsiteDataStore.default()` cookie survival** across 7-day AltStore/Sideloadly re-signing.
4. **Live lyrics provider reachability & latency** (`api.spicylyrics.org`, AMLL, LRCMux, Unison, LRCLIB) on a real network.
