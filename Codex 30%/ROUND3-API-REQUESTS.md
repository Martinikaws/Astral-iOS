# Round 3 API requests

## 2026-12-15 — Agy2: SponsorBlock player hook (for Codex Core)

`Agy2 25%/SponsorBlock/SponsorBlock.swift` (module `AstralSponsorBlock`, flat in the app target) needs the podcast player to drive it. Requested:

1. Make Core's player (or a small adapter) conform to `SponsorBlockPlayer`:
   - `currentURI: String` (`spotify:episode:<base62 id>` for Spotify episodes)
   - `positionMs: Int64`, `durationMs: Int64` (0 while unknown)
   - `isPlayingContent: Bool` (false while paused, buffering or in an ad)
   - `seek(toMs:)`
   - `setSponsorMuted(_:)` (only needed for `SponsorBlockMode.mute`; mute the output without touching the user's volume)
2. Own one `SponsorBlockController(service:player:config:)` on the main actor and loop `let ms = await controller.tick()`, then sleep `ms` milliseconds, while an episode is current. Config is `SponsorBlockConfig(categories: settings.sponsorBlock.activeCategories, mode: .skip)`. Pass empty categories while Data Saver/offline should block lookups.
3. Expose `controller.lastSkip` / `onSkip` and `undo(_:)` so Agy1 can show "Skipped: <category>" with Undo (Android `SponsorSkipUndo.kt`).

## 2026-12-15 — Agy2: Recap screen (for Agy1 UI, noted here for visibility)

`Agy2 25%/Recap/` (module `AstralRecap`) provides `ListenHistoryStore.recapReport(for: RecapPeriod)` and `ListeningRecapView(title:report:)`. The UI needs a period picker (week, month, year, all time), a route to the view, and refresh on `ListenHistoryStore.objectWillChange`. Recording listens also needs `ListenSessionTracker` wired to playback (PARITY row "Recents, history and listening stats/recap").

# Round 3 API requests (appended by Opus worker 2, download jobs, 2026-12-15)
Module: `Agy2 25%/Downloads/OfflineDownloadManager.swift` (`@MainActor OfflineDownloadManager: ObservableObject`, `@Published jobs: [OfflineDownloadJob]`).
- App wiring (whoever owns app start, Codex Core / `AstralCoreService`): create ONE `OfflineDownloadManager(store: coordinator.offlineTracks, crypto: OfflineCrypto(), fetcher: <real fetcher>)` after `coordinator.loadPersistentStores()`, then call `restore(accountKey: coordinator.activeAccount?.storageKey)`. Nothing is queued before `restore`.
- Account switch: call `manager.accountWillChange()` right BEFORE `coordinator.activateAccount(_:)` and `coordinator.signOut()`, and `manager.restore(accountKey: <new storageKey or nil>)` right AFTER. The queue file is `offline/pending.json`, so it moves with the account folder.
- Codex Core: implement `OfflineDownloadFetching.fetch(_:to:progress:)` (resolve source for the requested quality, write PLAIN audio to `to:`, report 0...1 or -1, stop on task cancellation). Throw `OfflineDownloadFetchError.unavailable(reason)` when no source has it, `.notAnswering(sources:)` when extension sources did not answer; anything else is retried 3x with 2 s / 4 s backoff. Return `OfflineDownloadFetchResult(fileExtension:source:verified:providerId:quality:)`. The manager encrypts (OfflineCrypto) and indexes (OfflineTrackStore.add). Covers are not downloaded yet.
- Agy1 UI: Downloads list over `manager.jobs` (title, artist, `state`, `progress` with -1 = indeterminate, `errorMessage`); row actions `pause/resume/retry/cancel(trackId)`, toolbar `pauseAll/resumeAll/clearFinished`; "Download" menu items call `enqueue([OfflineDownloadRequest(trackId:title:artist:album:albumId:durationMs:coverUrl:quality:)])`. Existing badges keep reading `OfflineTrackStore.statusOf` (mirrored; paused shows no badge).
- Not done here (Android parity gaps): Wi-Fi-only / data saver gating, downloads-off setting, collection (album/playlist) jobs, podcast episodes, byte-range resume.

## 2026-12-15 — Sonnet worker: Round3 UI views (for Agy1, hooks into files Agy1 owns)
New views in `Agy1 25%/UI/Round3/` (not linked into the app yet):
- `EqualizerPanelView` (binds to `EqualizerPref`) and `TransitionSettingsView` (binds to `AppSettings`): link both from `Agy1 25%/UI/Screens/SettingsView.swift` (a playback section row each, e.g. NavigationLink).
- `MediaInfoCreditsView` takes a plain `MediaInfoData`: add a "Track info and credits" row in `NowPlayingSheetView.swift` that presents it.
Unverified: saving a preset uses an auto name ("My preset N") since iOS 15 has no text-field alert. Check that `EqualizerPref`/`AppSettings` (Agy2 25%/Storage) are in the app target.
- Track IDs must be bare IDs (letters, digits, '-', '_', max 64), e.g. the Spotify base62 ID or the YouTube videoId, never a URI like `ytmusic:track:...`; other IDs are skipped by `enqueue` (returns the count added).
