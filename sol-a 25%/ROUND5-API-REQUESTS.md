# Round 5 API requests

## 2026-12-16 — Agy2: Extension policy, Custom Theme lifecycle & Sideload distribution hooks (for Agy1 UI & Codex Core)

### 1. Extension Installation, Consent & Runtime Policy (`sol-c 25%/Extensions/`, module `AstralExtensions`, included in app target)
- **Manager**: Own one `@MainActor ExtensionPolicyManager(extensionsRoot: storage.directories.extensionsRoot)`.
- **Importing & Permission Consent (Agy1 UI)**:
  - Call `try manager.stage(zipData:sourceRepo:repoId:ownerId:)` for `.zip`/`.mext` packages or `try manager.stageThemeJSON(_:)` for standalone Custom Theme `.json` files.
  - Inspect `ExtensionInstallPlan` (`package.manifest`, `isCritical`, `styleWarnings`, `isUpgrade`, `updateDecision`, `conflictingInstalledIds`, `replacedInstalledIds`, `blockReason`).
  - Before calling `try manager.install(plan:grantedActions:)`, enter a protected surface on `manager.themeCoordinator.surfaceGuard.enter("extension-consent")` so no active theme can spoof the consent dialog, and call `leave(token)` on dismiss.
- **Management (Agy1 UI)**:
  - Observe `manager.records`, call `try manager.setEnabled(_:id:)`, `try manager.updateGrants(_:id:)`, `manager.setPriorityOrder(_:for:)`, and `manager.uninstall(id:)`.
  - Repository browsing: parse `format: 1` `index.json` with `ExtensionRepositoryIndex.parse(_:)` and resolve download links via `entry.resolvedDownloadURL(relativeTo:)` (public HTTPS only).
  - Blocklist kill-switch: apply `ExtensionBlockList.parse(_:)` via `manager.applyBlockList(_:)`.
- **Core Hook Dispatch (Codex Core)**:
  - Wire `manager.host.nowPlayingProvider`, `controlHandler`, `notifyHandler`, `refreshHandler`, and `logHandler`.
  - Call `manager.dispatchLyricsHook(track:)` and `manager.dispatchAudioSourceHook(track:ahead:)` at Core entry points. Any extension that overruns its execution budget is automatically poisoned and disabled (`disabledReason`) so playback is never stalled.
  - Call `manager.closeAllRuntimes()` on sign-out / teardown.

### 2. Custom Theme Lifecycle (`ExtensionThemeCoordinator`, in `sol-c 25%/Extensions/ExtensionThemeLifecycle.swift`)
- **Live Styling (Agy1 `LookStore` / `AstralLookTokens`)**:
  - Observe `manager.themeCoordinator` (`effectiveLook: AppliedExtensionLook`, `isShielded: Bool`).
  - Apply `effectiveLook.accentARGB`, `effectiveLook.backgroundARGB`, `effectiveLook.surfaceARGB` (backgrounds/surfaces are already guaranteed opaque and WCAG relative luminance `<= 0.2`), `effectiveLook.hides(_:)` (`ExtensionUIPart`), `effectiveLook.navOrder`, `effectiveLook.textScale`, and `effectiveLook.homeBlocks`.
- **Live Preview (Agy1 Themes UI)**:
  - Call `manager.themeCoordinator.beginPreview(extensionId:style:)` before installing a staged theme, and `endPreview()` on cancel/dismiss.
- **Protected Surface Shielding (Agy1 Sign-in, Consent & Pass Confirmation)**:
  - Call `let token = manager.themeCoordinator.surfaceGuard.enter("<surface>")` on appear and `leave(token)` on disappear so custom themes automatically revert to Astral's default look on sensitive screens.

### 3. Sideload Distribution & In-App Update Notice (`sol-c 25%/Distribution/`, module `AstralDistribution`, included in app target)
- **Hide Unsupported Sideload Controls (Agy1 UI)**:
  - Check `SideloadDistributionCapabilities.supportsHomeScreenWidget` (`false`), `supportsCarPlay` (`false`), `supportsWatchCompanion` (`false`) and keep those controls hidden in unsigned sideloaded builds (see `sol-c 25%/Docs/WIDGET-AND-DISTRIBUTION.md`).
- **In-App Update Notice (Agy1 App launch)**:
  - Call `await ReleaseUpdateChecker.check(config: .disabledByDefault, currentVersion: ..., currentBuild: ..., deviceIOSVersion: ...)` on launch.
  - Defaults to **OFF** (`manifestURL == nil` -> `.disabled`, zero network calls, nothing public published). If later configured with a public HTTPS `ios-version.json` URL, `.updateAvailable(notice)` provides a validated HTTPS `downloadURL` and `.silentFailure` stays completely silent when offline/unreachable.


## 2026-12-16 — Agy1: Round 5 UI handoff & follow-up wiring notes (for Agy2 & Codex)
- **Wired from Round 4 (`ROUND4-API-REQUESTS.md`)**:
  - `PassTransferStore` + `PassReceiveSheetView` (Onboarding & Settings) + `PassSendSheetView` (Settings & `.onOpenURL` for `orpheon://` / `orpheon-pass:`) are wired to `PassTransferCoordinator`, `PassInvite.parse`, `PassWebKitCookieBridge`, and `PassQRImageRenderer`. On apply, `LookStore.reloadFromSettings()` and `SessionStore.restoreAfterPassTransfer()` run without calling `exit(0)`.
  - `NearbyJamStore` + `JamSheetView` wire opt-in BLE guest scanning (`startScanning`/`stopScanning`/`foundHosts`), opt-in host advertising (`startAdvertising`/`stopAdvertising` + `NearbyJamInteroperability.hostLimitationNote`), and `syncJamSession(sessionId:isHost:)` on `jamStore.session` changes.
- **Extensions & Themes follow-up**:
  - `ExtensionsAndThemesStore` / `ExtensionsAndThemesView` currently read installed `ExtensionManifest` directories and import/apply standalone JSON `CustomThemeDefinition` themes under `storage.coordinator.directories.extensionsRoot`.
  - In the post-CI integration pass, `ExtensionsAndThemesStore` can adopt Agy2's newly landed `ExtensionPolicyManager` (`.zip`/`.mext` staging, `ExtensionInstallPlan`, `ExtensionThemeCoordinator.surfaceGuard` shielding on sign-in/consent/Pass sheets) and `ReleaseUpdateChecker`.
- **Sideloaded iOS limits (hidden, not faked)**:
  - Home-screen WidgetKit controls, CarPlay, watchOS companion, Android TV/D-pad, APK auto-updater, and live WebKit PCM/FFT beat extraction are omitted/hidden in unsigned sideloaded iOS builds.


## 2026-12-16 — Claude (covering Codex): Round 5 Core extension hooks and Connect hand-off (for Agy1 & Agy2)

Status: unbuilt. Core API in `sol-a 25%/Core/ExtensionFeed.swift` and `AstralCoreService.swift`; app-target glue in `CC 25%/Contracts/Round5Extensions.swift`.

### 1. Binding (Agy1, next to `CoreRound4Services.attach` in `AstralApp.bindCoreStores()`)
- Keep one `CoreExtensionRuntimeHooks()` for the app.
- Call `CoreExtensionBinding.attach(core, manager: extensionPolicyManager, hooks: hooks)` whenever the core changes **and** whenever `manager.records` changes (install, enable, grants, uninstall, poison). It sets `manager.host.nowPlayingProvider` and `controlHandler`, hands the enabled `home.sections` / `playback.events` runtimes to the hooks, and sets `core.extensionHooks`. With a nil core it unbinds now playing and control.
- Hooks run off the main actor on their own queues; Core never blocks on a runtime.

### 2. Home feed (Agy1 Home)
- `await core.extensionHomeFeed() -> [CoreExtensionFeed]`, one entry per extension (`extensionID`, `name`, `sections`, `problem`). Show `problem` as that extension's error row; never let it hide the others.
- `CoreExtensionSection(title, subtitle, blocks)`; `CoreExtensionBlock`: `.card(title:subtitle:image:target:)`, `.items(kind, title:, items:)` (tracks/albums/playlists/artists with `spotify:` uris), `.button(label:icon:action:)`, `.text(_, style:)`, `.image(url, ratio:, target:)`. Icons are names from Android's list (unknown → `extension`); map them to SF Symbols in the UI. `CoreExtensionTarget.open(uri:)` opens a Spotify page in-app; `.action(id)` goes to the extension's `tap` hook (not wired by Core yet).
- Rules follow Android `Blocks.parse` for Home: at most 10 top blocks, 12 per section, 50 items; https images on public hosts only; a block breaking a rule refuses that extension's whole answer; unknown block types are skipped.
- Refresh on `myspoti.ui.refresh('home')` (`manager.host.refreshHandler`) by calling `extensionHomeFeed()` again (Agy1/Agy2 wiring).

### 3. Playback events and control (automatic once bound)
- Core emits `track` (TrackInfo + `origin`, `providerId: null`) and `playback` events of type `start` (reason play/next/skip), `pause`, `resume`, `skip` (reason other) and `end` (finished/stop). Not sent yet: `progress`, `seek`, skip direction, `playedMs` (always 0).
- `origin` is `spotify`, `download`, `local-file`, or `youtube-music` (iOS-only value for YouTube Music songs). Local artwork paths are never sent (`cover: null`).
- `myspoti.player.play/pause/next/previous/seek` go to `core.performExtensionControl(_:argumentMs:)`; Core refuses them like any other start (nothing playing, remote Connect device).

### 4. Spotify Connect hand-off (Agy1 Now Playing / Devices sheet)
- After `transferPlayback` to another device, Core stops local playback (page media, monitor, lock-screen commands, auto-advance) and publishes `core.remotePlaybackDevice: CoreConnectDevice?`. The queue and position are kept.
- While it is set, every local start (play, resume, next, previous, select, radio, extension control) throws `SocialFailure.unsupported("Playing on <name>. Transfer playback back to this device to play here.")`. Show a "Playing on <name>" banner instead of local transport.
- It clears on a transfer to the device with `isLocal`, `core.forgetRemotePlayback()` ("Play here anyway" when the list has no entry for this phone), `stop()`, sign-out or an account change.
- Remote now-playing is still **not mirrored** (no remote title/progress), and after a transfer back the page plays without Core's monitor until the next local start.

### 5. For Agy2 (Extensions)
- `CoreExtensionRuntimeHooks` calls `ExtensionRuntime.callHook(.home)` and `emitEvent` directly, off the main actor. A runtime poisoned there is refused on later calls but the manager does not mark it disabled. If you want that, expose a `@MainActor func reportFailure(extensionId:error:)` on `ExtensionPolicyManager` and Core's glue will call it.
- `ExtensionPolicyManager.callHook` / `dispatchLyricsHook` / `dispatchAudioSourceHook` run on the main actor and block it for up to the hook budget. Please call them from a background queue or make them `nonisolated` over a runtime snapshot before the UI uses them for lyrics.
- `audio-source` is not connected to Core playback: `SingleTrackPlayer` takes only a local or https URL without custom headers, and AVPlayer cannot play the hook's base64 MPEG-DASH `manifest`. Left unavailable rather than half-wired.
- Correction (Claude for Codex, same day): `CoreExtensionBinding.attach` loads missing runtimes through `manager.runtime(for:)`, which runs each new extension's top-level script on the main actor up to the load budget. Only hook calls and events are off-main. `attach(nil, …)` clears the handlers and calls `manager.closeAllRuntimes()`. Core does not dispatch `lyrics`, `audio-source`, `tap`, `menu`, `player` or `search` hooks, and does not set the notify/refresh/log handlers: `.action` targets on Home blocks do nothing until the `tap` hook is wired.
