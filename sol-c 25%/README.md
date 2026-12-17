# Astral iOS — Storage, Settings, `:pass`, Lyrics, Lossless, Automix & Extensions (`sol-c 25%`)

> **Status: unbuilt.** Written on Windows without Xcode or a macOS Swift compiler. Must be verified in GitHub Actions on a macOS runner before merging into the shared Xcode project.

## Files & Target Integration

For the iOS 16.0+ Xcode app target, include `Storage/*.swift`, `Pass/*.swift`, `Lyrics/*.swift`, `Lossless/*.swift`, `Automix/*.swift`, and `Extensions/*.swift` (exclude `Package.swift` and `Tests/`, which are an isolated iOS 15+ / macOS 12+ SwiftPM test harness). `Pass/PassPayload.swift` guards `import AstralStorage` with `#if canImport(AstralStorage)` so all modules compile both in SwiftPM and in a single flat Xcode app target.

### 1. Storage & Settings (`Storage/*.swift`) — Accepted Contract
- [SafeFileStore.swift](Storage/SafeFileStore.swift) — Atomic file writes (`Data.write(to:options:.atomic)`) with `.bak` option, JSONL append, `isExcludedFromBackup`, `StorageDirectories`, `CacheUsage`, cache clearing.
- [SettingsStore.swift](Storage/SettingsStore.swift) — Suite-scoped key-value persistence (`PreferenceStore`, `UserDefaultsPreferenceStore`, `InMemoryPreferenceStore`) preserving Android `SharedPreferences` suite/key names, `ProfileScope` `key@profile` scoping, `:pass` `PassPrefValue` (`b`/`i`/`l`/`f`/`s`/`ss`) filtering, and reactive `AppSettings` `ObservableObject`.
- [OfflineTrackStore.swift](Storage/OfflineTrackStore.swift) — Offline tracks/episodes index (`offline/index.json` + `.bak` recovery, `recovered/` stray staging, `CryptoKit` SHA-256 per-account parking/claiming).
- [PlaybackCacheStore.swift](Storage/PlaybackCacheStore.swift) — Preloaded playback cache (`playback_cache/index.json`), LRU byte-cap eviction, cancellable cooldown purge.
- [LocalLibraryStore.swift](Storage/LocalLibraryStore.swift) — `LocalPlaylistsStore`, `ListenHistoryStore` (JSONL + stats/recap/streak + account parking), and `LibraryOutboxBook`.
- [KeychainSecretStore.swift](Storage/KeychainSecretStore.swift) — Verified Security framework `KeychainSecretStore` (`kSecClassGenericPassword`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, `SecRandomCopyBytes`), `InMemorySecretStore`, and `CryptoKit` `AES.GCM` `SealedSecretBox`.
- [OfflineCrypto.swift](Storage/OfflineCrypto.swift) — Android-compatible `"MSE1"` + 16-byte IV + CommonCrypto AES-256-CTR (`kCCModeCTR`, `kCCModeOptionCTR_BE`) streaming encrypt/decrypt, `encryptInPlace`, 128-bit big-endian counter seek, and `OfflineEncryptedFileReader`.
- [EqualizerAndAudioEffects.swift](Storage/EqualizerAndAudioEffects.swift) — `EqBands`, `SpatialBounds`, `EqPreset` (15 curves), `EqTuning`, `EqCurve`, `EqUserPreset`, per-route `EqCurveBook`, Android-compatible `EqCodec`, reactive `EqualizerPref` (`equalizer_prefs`), `EffectPreset`, and reactive `AudioEffectsPref` (`audio_effects`).

### 2. `:pass` Export/Import & End-to-End Crypto (`Pass/*.swift`)
- [PassPayload.swift](Pass/PassPayload.swift) — Codable JSON v1 `PassPayload`, `PassExtension`, `PassCookie` (`parseCookieHeader`, `toSetCookieHeader`, `toHTTPCookie`), `PassExclusionFilter` (`NOT_SENT`, `NOT_SENT_PARTS`, `OWN_KEYS`, safe extension file paths), plus `collectExtensionFiles(from:)` / `applyExtensionFiles(to:)` staging.
- [PassCrypto.swift](Pass/PassCrypto.swift) — Verified CryptoKit NIST P-256 ECDH (`derRepresentation` X.509 SPKI), RFC 5869 HKDF-SHA256 (`info = "orpheon-pass-v1"`), and AES-256-GCM (`box = ciphertext || tag`, AAD = token) wire-compatible with Android `PassCrypto.kt`.

### 3. Word-Synced Lyrics (`Lyrics/*.swift`) — Pure Swift, No UI
- [LyricsTimeline.swift](Lyrics/LyricsTimeline.swift) — `LyricsSyncType`, `LyricsLineRole`, `LyricsLetter`, `LyricsWord`, `LyricsLine`, `LyricsTimeline`, active line/word clock queries, and `LyricsTimelineBuilder` (interludes, 3-dot timing, RTL detection, held-word letter synthesis).
- [LyricsParser.swift](Lyrics/LyricsParser.swift) — Standard LRC, Enhanced LRC (`<mm:ss.xx>`), NetEase YRC, Kugou KRC, plain text, and `parseAuto` (including TTML auto-detection).
- [LyricsTTMLParser.swift](Lyrics/LyricsTTMLParser.swift) — `LyricsMatch`, `LyricsVersions`, and Foundation `XMLParser`-based Apple Music / AMLL / Unison TTML parser (word spans, glued syllables, `ttm:agent` duet alignment, `ttm:role="x-bg"` backing vocals, head & inline translations/romanizations).
- [LyricsProviderChain.swift](Lyrics/LyricsProviderChain.swift) — Injectable `LyricsHTTPClient`, `LyricsProvider`, `LrcLibLyricsProvider`, and actor `LyricsProviderChain` with circuit-breaker health.
- [WordSyncedProviders.swift](Lyrics/WordSyncedProviders.swift) — `SpicyLyricsProvider`, `AMLLLyricsProvider`, `LrcMuxLyricsProvider`, `UnisonLyricsProvider`, and `LyricsProviderChain.fullChain(...)`.

### 4. Lossless Sources (`Lossless/*.swift`)
- [LosslessModels.swift](Lossless/LosslessModels.swift) — `LosslessTrackInfo`, `LosslessFile`, `LosslessResolveResult`, `LosslessTidalHit`, `DashFlacPlan`, `LosslessMatcher`, `TidalManifestParser`, and `FlacHeaderInspector` (STREAMINFO duration preview check, `dfLa`/`mdat` extraction, pure-Swift DASH-to-FLAC remux).
- [LosslessRegistry.swift](Lossless/LosslessRegistry.swift) — Actor `LosslessRegistry` (CryptoKit `SHA256` + `AES.GCM` rotating community endpoint blob with 30m cache / 5m backoff and defaults) and actor `LosslessSourceResolver`.

### 5. AutoMix (`Automix/*.swift`)
- [AutomixModels.swift](Automix/AutomixModels.swift) — `PhaseStats`, `BeatGrid`, `SectionDetector`, `TrackAnalysis` (Camelot key, bar/phrase lookup, `withSung`, 10 Hz waveform synthesis & resampling), `DurationBounds`, `MixPlan`, and `CustomTransition`.
- [MixPlanner.swift](Automix/MixPlanner.swift) — Pure-Swift transition planner (Camelot wheel & key distance, 0.5x/1x/2x tempo match, bar-integrated vocal overlap & co-vocal stats, blend/filtered-fade/cut/fade planning, skip planning).
- [AutomixDSP.swift](Automix/AutomixDSP.swift) — Verified Apple `AVAudioUnitEQ` 2-shelf `AutomixDeckEQ` (180 Hz low shelf, 2500 Hz high shelf), verified `Accelerate` `vDSP.rootMeanSquare` loudness/10 Hz envelope extractor, and pure-Swift Radix-2 FFT. (Live `AVAudioUnitTimePitch` time-stretching left as TODO pending Apple doc verification.)

### 6. JavaScript Extensions Runtime (`Extensions/*.swift`)
- [ExtensionManifest.swift](Extensions/ExtensionManifest.swift) — `ExtensionAction` (26 actions), `ExtensionHook`, `ExtensionEvent`, `ExtensionExecutionBudget` / `ExtensionHookBudgets`, `ExtensionManifest` validation & wildcard host matching, and `ExtensionNetGuard` (SSRF private/loopback IP blocking & header sanitization).
- [ExtensionHooksAndHost.swift](Extensions/ExtensionHooksAndHost.swift) — `ExtensionTrackInfo`, `ExtensionLyricsResult`, `ExtensionAudioStream`, `ExtensionHTTPRequest`/`Response`, `ExtensionStorage` / `InMemoryExtensionStorage` (512 KB cap), `ExtensionHost`, and `DefaultExtensionHost`.
- [ExtensionRuntime.swift](Extensions/ExtensionRuntime.swift) — Verified `JavaScriptCore` (`JSVirtualMachine`, `JSContext`, `@objc JSExport`, `JSValue(newErrorFromMessage:in:)`) sandbox with Astral's `myspoti` prelude (size guards, `eval`/`Function` disabled, CryptoKit `util.*` hashes), cooperative deadline & quota enforcement on every host call, and worker-queue timeout race.
  - **Known Apple platform limitation**: Public `JavaScriptCore` exposes no API to preemptively interrupt a pure-JS tight infinite loop without host calls (`JSContextGroupSetExecutionTimeLimit` is private and not used).
