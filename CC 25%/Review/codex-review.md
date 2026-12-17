# Astral iOS port review · Codex

15 December 2026 · iOS 15.0 and later · Android reference v1.1.13 · Both passes complete

**Ready for a controlled device test with a disposable account. Round 1 remains open.** The one proven blocker is confined to the standard phone queue before the first play. Add two songs then try to start that queue (P1). The most consequential account risk is L1. **Add to Liked Songs can request removal of a song already saved on Spotify.** Avoid a personal library for the first run.

| Phase 2 result | BLOCKER | IMPORTANT | NIT | Total |
|---|---:|---:|---:|---:|
| CONFIRMED from code | 1 | 29 | 9 | 39 |
| UNVERIFIED | 0 | 3 | 1 | 4 |
| WITHDRAWN | 0 | 0 | 0 | 0 |
| **Open including unverified** | **1** | **32** | **10** | **43** |

**What these counts mean.** CONFIRMED describes the implementation and the stated sequence of inputs. It does not certify a real provider response, an iOS behavior or incident frequency. UNVERIFIED identifies a dependency whose behavior could disprove the concern. No whole-app launch, sign-in or audio blocker was proven. P6 and S1–S9 concern inactive or unwired code. For a first device session prioritize P1, L1–L6, A1–A3, A6, P2–P4 and D1–D2. Inspect any diagnostic archive locally before sharing.

### Review basis

- I traced the live paths in `sol-a 25%/Core`, `CC 25%/Contracts`, `sol-b 25%/UI/State` and `sol-c 25%/{Storage,Lyrics,Diagnostics}`. I followed adjacent UI callers, tests and build declarations for integration evidence. Bare Swift filenames refer to their unique location in these folders or the named UI subfolder. `Tests/` refers to the owning module’s tests. `AppUpdateChecker.swift` is under UI/State.
- Android citations refer to the read-only tree `D:/Projects/Astral/artifacts/ios-ref-v1.1.13/base/`. `player-bridge.js` is in `api-spotify/src/main/resources/bridge/`. `SpotifyLibrary.kt` and `gql/` are in `api-spotify/src/main/kotlin/app/myspoti/spotify/`. Android `di/` and `data/` are in `app/src/main/java/com/music/spotui/`.
- The supplied baseline was a successful Actions build, 33 Core and 52 Agy2 tests, simulator launch, and an iPad tour with sample data. I did not rebuild, run tests, sign in, contact providers or play audio. Actual authentication, session cookies, protected media (DRM), audible playback, background execution, interruptions and system controls are **UNVERIFIED** on every device and OS version.
- Phase 1 recorded 38 candidates. Phase 2 reopened the cited code, checked alternative routes, cancellation guards, retries and tests, then added and separately rechecked L6, L7, A7, R4 and Y6. The entries below combine the original observation with the second-pass decision. No candidate was withdrawn. The historical audit tables at the end distinguish old issues from current findings and are excluded from the counts.

### What the checklist means for testing

| `sol-a 25%/PARITY-1.1.13.md` | What is reachable |
|---|---|
| 23–26, 227–231 · Account | Welcome starts the provider sheet at `OnboardingView.swift:106–113`. Launch restores at `AstralApp.swift:107–109` and `SessionStore.swift:80–95`. The same provider page sends its result back through `ProviderPage.swift:263–275`, `AstralCoreService.swift:146–174` and `SessionStore.swift:191–195,214–235`. Preview sign-in is DEBUG-only at 81–84,139–153. Check real sign-in separately from search and sound. |
| 34–35, 43, 64 · Catalog | Live search and collection opening exist. Home uses search-based shelves. The artwork promise at 43 is incomplete (A4). Spotify detail fetches one page (A7). Partial errors and background track changes can hide results (A2, A5). |
| 53–55 · Library | **The checklist understates the current write path.** Spotify exposes reads and track writes at `ProviderSession.swift:32–41`, `AstralCoreService.swift:265–291` and `SpotifyWebSession.swift:129–154,202–218`. YouTube Music exposes neither capability. Local session recents do not prove durable history. See L1–L7. |
| 74, 87–90 · Player and queue | A selected track enables the player and queue sheet. The idle phone queue has no usable start path (P1). Selection is occurrence-based once accessible. |
| 97–100 · Lyrics | Phone and tablet live paths reach network providers. Real timing and recording choice still need comparison to the sound. See Y1–Y6. |
| 107–114, 187–188 · Audio and system controls | Web commands and command registration exist. A successful command reply alone does not establish that protected audio starts or keeps playing. See P2–P5. The native URL path at `AstralCoreService.swift:420–425` does not rescue a normal web track. |
| 55, 67, 121–124, 242–243 · Persistence and updates | Local history, playlist, offline and cache helpers are separate from live web playback. The update URL remains unset. Treat S1–S9 and P6 as work before integration. |

## Queue, playback and system controls

### P1 · BLOCKER · CONFIRMED · On the standard phone layout a queue built before the first play cannot be opened or started.

`PlaybackQueue.swift:54` · From a fresh session choose Add to Queue twice in Screens/DetailPlaceholderViews.swift:174–185. PlaybackStore.swift:1162–1172 and AstralCoreService.swift:332–338 insert both entries. PlaybackQueue.swift:19–22,31,54–56 leaves index nil. PlaybackStore.swift:266–277,494–497 has no current track and refuses Play. Player/MiniPlayerBar.swift:19–20,56–58 hides the entry to the player. Navigation/MainShellView.swift:141–201 and AppState.swift:38–46 have no independent queue route. Tapping a song instead calls PlaybackStore.swift:418–459 and AstralCoreService.swift:320–328,513 with a replacement list. This only blocks building and using a queue while idle.

**Phase 2** — I checked for a second entry point. Core can select queue.nextIndex and Tests/PlaybackQueueTests.swift:57–63 exercises that manually. The standard phone UI can reach neither that call nor the queue sheet with no current song. This is a blocker for the idle queue only.

**Suggested fix** — Expose a queue action whenever entries exist. Let Play call the existing Core resume path at AstralCoreService.swift:377–383 or select a queued index. Preserve both entries. Test fresh launch, append B then A, open queue and start B.

### P2 · IMPORTANT · CONFIRMED · A track started in the background stays in the opening state until foreground sync.

`AstralCoreService.swift:845` · A remote Next or end event goes through 553–575,657–667,434–461. begin sets .opening at 514 and the start acknowledgement only binds controls and starts monitoring. At 695–704,731–737 this means paused metadata with play, pause and seek disabled. The only web reading replacement at 930 requires a read, suppressed at 845 in the background until 820–830. Ads that clear the controls at 650–653 face the same gap. The code path is conditional on receiving events while locked. Real lock-screen behavior is untested.

**Phase 2** — Rechecked every call to readWebState. Only the foreground notification and the foreground-only monitor replace .opening. The page’s ready and ended callbacks do not publish a playing reading. The defect in the app’s command state is proven. System behavior and audio remain unverified.

**Suggested fix** — Trigger a bounded state read or use provider change events on track start, ad exit and command completion even in background. Keep generation checks and avoid treating suspension as failure. Test Next then Pause without unlocking.

### P3 · IMPORTANT · UNVERIFIED · Automatic advance depends on a single page event.

`SpotifyWebSession.swift:438` · Spotify at 427–450 drops ended when item identity already changed or duration is zero. YouTubeMusicSession.swift:40–49 also reads identity at event time. AstralCoreService.swift:69–77 ignores mismatched events. Polling at 850–872,898–909,923–944 either ends playback after 20 misses or keeps the old paused song indefinitely. No end recovery exists. Android di/SongPlayer.kt:608–615 explicitly refreshes an overdue item. Whether the providers deliver reliable end events and playable protected audio is unverified.

**Phase 2** — Checked for another completion signal. The native finish callback and the deferred pendingWebEnd path do not recover a lost web event. Only hardware can establish whether real providers miss or reorder it.

**Suggested fix** — Associate completion with the selected item and revision. Reconcile a missed end using provider completion evidence and a bounded state refresh. Avoid advancing on manual pause, ads or buffering. Test natural endings and duplicate tracks.

### P4 · IMPORTANT · CONFIRMED · Headphone removal can be ignored while starting or seeking.

`AstralCoreService.swift:758` · The web route handler at 751–760 returns during a track change or ad and silently drops a failed pause. During transport, 584 throws busy. The opening state also throws at 586. No pending route pause is retained. An interruption end at 789–793 can likewise lose a resume. Native SingleTrackPlayer.swift:135–147 has its own path, unused by normal UI. Actual speaker output and interruption handling depend on device behavior.

**Phase 2** — Checked the independent native observer and the busy/starting guards. Neither retries a dropped web pause. Automatic system handling could mask it on hardware.

**Suggested fix** — Latch a pause for the active revision on route loss, clear resume intent and honor it when the operation settles. Reconcile state before resuming after an interruption. Verify at low volume.

### P5 · NIT · CONFIRMED · Remote commands report success before the app accepts them.

`NowPlayingControls.swift:59` · At 49–59,69–73 the handler returns success before its task checks generation or availability. AstralCoreService.swift:657–671 then schedules another task that can discard a stale action or fail. The return value cannot distinguish a rejected command.

**Phase 2** — The explicit enabled flags now exist. A valid-looking event still exits with success before the generation, availability or revision checks run.

**Suggested fix** — Reject stale or disabled actions synchronously using a safe snapshot where possible, report success only for accepted work and reconcile failures with the player. For platform callback constraints, verify in current Apple docs.

### P6 · NIT · CONFIRMED · The manifest size check happens after the entire response is downloaded.

`AppUpdateChecker.swift:231` · The 16 KiB check at 24,64–65 rejects an oversized payload only after 231–242 buffers it. The default URL is nil at 22 and 176–179 exits, as anticipated by PARITY-1.1.13.md:242–243. There is no live update check today.

**Phase 2** — Request timeouts limit waiting time only. No notice can trigger with the current nil URL. The size issue is dormant.

**Suggested fix** — Before enabling the endpoint, enforce the byte cap while receiving data and cancel oversized responses. Test malformed, large and newer manifests.

## Spotify library and saved songs

### L1 · IMPORTANT · CONFIRMED · An empty heart labelled Add can remove a saved song.

`PlaybackStore.swift:835` · New search and detail rows have no membership preflight. PlaybackStore.swift:275–279,636–659 treats unknown as an empty heart. Screens/DetailPlaceholderViews.swift:127–160,196–209 offers Add. At 802–846 an unknown status triggers a lookup and negates its result. If Spotify returns true, the app requests removal through SpotifyWebSession.swift:208,387–388. This reverses an explicit action.

**Phase 2** — Searched all callers for preloading. Only current-track checks and loaded Liked Songs seed membership. A fresh saved search hit can still present Add, read true and send remove. The Android bridge at player-bridge.js:548–550 confirms the add/remove distinction.

**Suggested fix** — Pass the desired saved state from the action. While unknown show Check or disable editing until membership is loaded. Treat an already satisfied Add as success. Test a saved search hit before opening Liked Songs.

### L2 · IMPORTANT · CONFIRMED · Checking a saved song can insert it as a new like and inflate the total.

`PlaybackStore.swift:727` · A passive check on a current track at 275–279,694–703,725–727 calls the same commit at 900–909 as a write. AstralApp.swift:132–137 forwards both. With page one of 60 loaded, play an already saved song from page two. LibraryStore.swift:587–596 prepends it and changes 60 to 61. The actual list did not change.

**Phase 2** — The flag announceResult changes feedback only. A passive true result still invokes the insertion callback, and Screens/LikedSongsView.swift:40–46 uses the inflated total.

**Suggested fix** — Separate membership observation from a confirmed mutation. Only a genuine transition should change the ordered feed and count.

### L3 · IMPORTANT · CONFIRMED · Removing a saved song from page one skips the next unseen song.

`LibraryStore.swift:600` · At 587–604 the feed changes but nextOffset does not. After removing one of 30 loaded songs, the old 31st moves to offset 29. Lines 472–478,517 start at 30. Catalog.swift:367–372 and Android SpotifyLibrary.kt:135–146 use raw server row offsets, so deduplication cannot recover the skipped row.

**Phase 2** — The footer at Screens/LikedSongsView.swift:459–475 can fetch more automatically, but that fetch still uses the stale cursor. A manual reset repairs the omission. The defect requires the provider list to reflect the deletion before paging.

**Suggested fix** — Invalidate and refetch the visible range after writes or rebase the raw cursor when the provider has reflected the change. Test 31 tracks and remove one from page one.

### L4 · IMPORTANT · CONFIRMED · A late page can undo a confirmed heart change on screen.

`LibraryStore.swift:555` · The fetch snapshots rows at 504, suspends at 517 and replaces them at 554–566. applyConfirmedTrackLikeChange at 587–604 neither invalidates the request token nor merges pending changes. A delayed pre-unlike result also calls PlaybackStore.swift:679–689, which replaces .notLiked with .liked. Refresh sends only positive memberships, so a complete empty refresh never clears old positives.

**Phase 2** — Checked request identity and cancellation. Tokens catch replacement fetches and account changes. A write during a page fetch leaves the token unchanged. The positive-only callback also skips an empty final result.

**Suggested fix** — Version list reads against writes, merge confirmed changes until reflected, and reconcile absent IDs on complete refresh only. Test a delayed page and a refresh after an external removal.

### L5 · IMPORTANT · CONFIRMED · A failed check after a successful write can leave a stale actionable heart.

`SpotifyWebSession.swift:215` · At 202–218 only timeout and repeated mismatches become unconfirmed. After a successful add/remove, a 429, malformed reply or provider error during contains escapes as an ordinary error. PlaybackStore.swift:859–893 restores the old state and allows a second write. Separately, Components/PlaybackErrorBanner.swift:121–140 permits repeated Refresh taps. At PlaybackStore.swift:711–715,739–742 a second refresh can save .checking as its fallback, then restore it on failure with no task left.

**Phase 2** — Tests/SpotifyLibraryTests.swift:79–142 cover rejection, stale pages and repeated mismatch, but no ordinary error after acknowledgement. Catalog.swift:95–97 and LibraryStore.swift:27–42 confirm malformed and rate-limit errors take the retry branch. The banner refresh has no in-progress guard.

**Suggested fix** — Track whether a write may have taken effect. Require reconciliation for inconclusive follow-up errors, retain auth handling and suppress overlapping refreshes. Restore the last stable state on failure.

### L6 · IMPORTANT · CONFIRMED · A player reload can leave Library showing Loading until manual refresh.

`LibraryStore.swift:409` · Start a first collection or liked-songs read at 356–360 or 517 while Spotify starts. A timeout can reopen the provider before webActive clears (AstralCoreService.swift:462–468,533–537, ProviderSession.swift:103–105, ProviderPage.swift:177–185,113–123). The new request scope cancels the read at AstralCoreService.swift:293–312 and ProviderPage.swift:144–148. Catalog.swift:87–90 maps cancellation to nil. LibraryStore.swift:409–425,568–583 clears busy flags without a result or error. LibraryView.swift:460–463 and LikedSongsView.swift:341–344 still select Loading.

**Phase 2** — A changed sign-in state could restart the view tasks. The phase callback runs synchronously while webActive is still true (ProviderPage.swift:68,219–229,332–340 and AstralCoreService.swift:68,150–153,169,534–537). Successful same-account recovery can therefore leave .signedIn unchanged. The keys at LibraryView.swift:75–80,175–176 and LikedSongsView.swift:61–62,124–125 have no page generation. Manual refresh or reentry can recover.

**Suggested fix** — For the same active account and request token, retry one interrupted read when ready or show a recoverable error. Keep genuine task cancellation silent. Test a first fetch interrupted by a playback timeout, followed by a successful reload.

### L7 · IMPORTANT · CONFIRMED · An enabled heart for another song silently ignores taps during an ad.

`PlaybackStore.swift:790` · SearchView.swift:333–334 renders TrackRowView. DetailPlaceholderViews.swift:127–159,196–209 shows the heart and menu for writable providers and disables them only while a like is pending. PlaybackStore.swift:171–174,662–668 does not include ad state in either check. Line 790 then drops the tap on any track before calling the provider or showing feedback.

**Phase 2** — Rechecked canToggleTrackLikes and the parent search path. A writable provider and an idle heart still enable the row. The ad guard runs before any feedback. The defect is conditional on the ad flag, whose live accuracy is unverified.

**Suggested fix** — Allow membership changes for unrelated catalog tracks when supported. Otherwise disable the affected actions consistently and explain when they become available. Test an ad playing while saving a different song.

## Sign-in, restore and catalog

### A1 · IMPORTANT · UNVERIFIED · YouTube accepts a page flag before checking for credentials needed to search.

`YouTubeMusicSession.swift:79` · The ready message at 74–104 requires LOGGED_IN and a client version. ProviderSession.swift:25–29 and AstralCoreService.swift:162–169 immediately publish success. Only the first read checks for a usable cookie at YouTubeMusicSession.swift:180–216. A missing cookie throws signedOut, which sends the person straight back to Welcome via AstralCoreService.swift:947–957 and SessionStore.swift:224–231. Google sign-in, redirects and cookie availability on device remain unknown.

**Phase 2** — Checked the page event, cookie lookup and renewal. The ready check and read have different prerequisites, but a real Google session may always supply the required cookie. No device failure is asserted.

**Suggested fix** — Before entering Home, verify the same credential prerequisites as a read, allow a bounded wait for cookie propagation, and keep a specific retry message on failure. Test cold launch and restore.

### A2 · IMPORTANT · CONFIRMED · Starting a YouTube song can silently cancel unrelated catalog work.

`ProviderPage.swift:117` · YouTubeMusicSession.swift:280–289 loads the watch URL. ProviderPage.swift:113–118,144–149 changes the request scope, so a pending result or error becomes CancellationError at AstralCoreService.swift:300–307. CatalogStore.swift:130–150, Screens/SearchView.swift:261–292 and Screens/DetailPlaceholderViews.swift:317–331 swallow that even if the view and term are still current. No automatic retry follows. A queue advance during a search is enough.

**Phase 2** — The scope guard in the catch block replaces even a page-change error. The search key in Screens/SearchView.swift:257–258 does not include page generation. Its nil outcome renders a one-point blank view at 317–320. A provider switch changes the key. A watch navigation leaves it unchanged.

**Suggested fix** — Distinguish a changed page from a cancelled UI task. Retry current idempotent reads once after readiness or display an explicit retry. Keep service, query and load identity checks.

### A3 · IMPORTANT · UNVERIFIED · Spotify queries depend on fixed operation hashes with no refresh path.

`SpotifyWebSession.swift:88` · The live path at 73–144,221–230,372–379 and SpotifySession.swift:14 pins search, browse and library definitions. Android gql/GqlOpsUpdater.kt:52–85 can refresh them. A provider change could break multiple screens while sign-in still succeeds. Current acceptance of the hashes and private registry at 296–323 is unknown.

**Phase 2** — All seven definitions match the supplied Android api-spotify/src/main/resources/spotify/gql-ops.json:250–252,258–260,270–272,382–384,582–584,626–628,646–648. No broken hash was found. Acceptance by the current web player and recovery after a change remain unverified.

**Suggested fix** — Verify each operation with a real account. Version the definitions, detect a rejected definition separately from sign-out and provide a tested update or recovery path.

### A4 · NIT · CONFIRMED · Search and browse always lose cover art and album details.

`Contracts.swift:34` · Catalog.swift:7–35,284–299 supplies no cover or album fields. Contracts.swift:27–39,50–61 forces empty album, false explicit and nil covers. CatalogStore.swift:168–175,204–207 uses these initializers despite PARITY-1.1.13.md:43 promising artwork. The library has separate artwork wrappers.

**Phase 2** — The separate library wrappers supply covers at Catalog.swift:324,333, but general search and browse still pass through nil. PlaybackStore.swift:266–277 also reconstructs queue items from bare songs.

**Suggested fix** — Carry optional artwork, album and explicit metadata through the catalog models and conversions. Use placeholders only where the provider omits the fields.

### A5 · IMPORTANT · CONFIRMED · Partial Spotify search errors disappear from otherwise successful results.

`AstralCoreService.swift:245` · At 212–227 and 239–262 a failed album or playlist search can be dropped, even for throttling or denied access. CatalogStore.swift:128–150 also hides a seed error whenever another shelf loaded. Users can mistake missing items for a complete search and get no retry for the missing part.

**Phase 2** — The partial-result predicate excludes sign-in, cancellation and page changes. It permits rate limits and permission failures. Successful rows carry no warning field.

**Suggested fix** — Return the successful rows with per-section error state. Offer retry for the failed part and preserve rate-limit handling.

### A6 · IMPORTANT · CONFIRMED · A failed restore silently returns to the ordinary Welcome screen.

`SessionStore.swift:233` · AstralCoreService.swift:158–161,170–174 records a cause, but SessionStore.swift:214–235 only ends restoration on failure. App/AstralApp.swift:89–100 shows Screens/OnboardingView.swift:17–59 with no status, restore retry or failure explanation. Its button at 106–113 starts interactive sign-in. Expiration also drops the core and its message at SessionStore.swift:224–231.

**Phase 2** — Looked for a root alert, a restore action and a Welcome message. The interactive sheet can explain its own failure. A failed automatic restore has no corresponding presentation.

**Suggested fix** — Keep a sanitized restore outcome in SessionStore and offer retry for transient failures separately from interactive sign-in. Test offline relaunch, expired sessions and user cancellation.

### A7 · IMPORTANT · CONFIRMED · A long playlist presents its first page as the whole collection.

`SpotifyWebSession.swift:100` · AstralCoreService.swift:230–235 calls Spotify browse with defaults of offset 0 and limit 30. Catalog.swift:278–281 discards the total and later pages. Contracts.swift:12–15 and CatalogStore.swift:193–207 return only songs. DetailPlaceholderViews.swift:285–286,354–383,1002–1005,1028–1030 counts and plays that subset through PlaybackStore.swift:410–415. Thirty unavailable items can even hide playable songs on page two. Android SpotifyLibrary.kt:218–227 returns a page and next offset. PARITY-1.1.13.md:64 acknowledges the limit.

**Phase 2** — The separate library list paginates. Opening a playlist goes through browse instead and drops paging metadata. The Play and Shuffle actions pass only that array. The implementation meets the limited browse claim at parity line 35, but the displayed count is misleading.

**Suggested fix** — Return the total and next offset. Show the loaded count accurately, let people load more and continue playback across pages. Until then label the subset. Test a 31-song playlist and a first page with no playable songs.

## Lyrics

### Y1 · IMPORTANT · CONFIRMED · Malformed lyric timing can terminate the app.

`LyricsTTMLParser.swift:186` · A finite clock component at 174–186 can still exceed Int64 after conversion. For example, 1e20 seconds passes isFinite. WordSyncedProviders.swift:285,429,477–478,543–544 and LyricsProviderChain.swift:177 also convert unchecked values. LyricsParser.swift:105–131,269,333–337 accepts extreme signed offsets or adds unchecked times. A Swift arithmetic trap bypasses provider fallback. These paths consume third-party data, including TTML at WordSyncedProviders.swift:359–365.

**Phase 2** — The finite-number check occurs before scaling and never checks Int64 range. A begin value of 1e20s is finite. Subtracting an offset of Int64.min from a valid positive timestamp also overflows. These are deterministic invalid-input cases, with no evidence of how often providers send them.

**Suggested fix** — Use one checked time conversion with finite, nonnegative and realistic duration bounds before integer conversion. Use checked arithmetic for offsets and ends. Reject malformed rows and test extreme numeric values.

### Y2 · IMPORTANT · CONFIRMED · The fallback can display lyrics from another recording.

`LyricsProviderChain.swift:174` · The LRCLIB record at 126–131 omits title, artist and album. Lines 152–154 accept an exact response unchecked, and 173–187 choose by duration tolerance and sync alone. With unknown duration all candidates qualify. Android data/api/LyricsApi.kt:874–895 validates identity and ranks closer matches. Wrong lines also drive seek at UI/Lyrics/WordSyncedLyricsView.swift:656.

**Phase 2** — The request includes artist and title, but nothing verifies the returned identities. The search comparator only prefers synchronized rows. Android checks returned identities in both branches. A mismatched live response remains unobserved.

**Suggested fix** — Decode identity, reuse the existing song/version matching helpers and rank the closest valid recording. Test same length, different artist, live version and missing duration.

### Y3 · IMPORTANT · CONFIRMED · A temporary provider failure can be cached as no lyrics.

`LyricsProviderChain.swift:367` · Lines 318–370 throw only when every candidate throws. One miss plus a timeout returns nil. LRCLIB search at 168–171 treats even a server failure as a miss, and WordSyncedProviders.swift:51–53 counts access rejection as absence. UI/Lyrics/WordSyncedLyricsProtocol.swift:346–352,376–408 caches .notFound with no expiry. Manual retry at WordSyncedLyricsView.swift:180–187 can invalidate it.

**Phase 2** — Cancellation propagates and a usable fallback wins. The uncovered case is at least one miss, at least one error and no usable result. Failure count then falls short of candidate count. The bounded cache and manual retry help only after eviction or explicit invalidation.

**Suggested fix** — Separate definitive misses from failed or incomplete lookups. Cache only definitive negatives with an expiry, show retry for partial outages and keep a usable fallback when available.

### Y4 · NIT · CONFIRMED · Enhanced LRC drops text before the first word tag.

`LyricsParser.swift:428` · Lines 415–464 only collect text after each angle-bracket timestamp. Lines 145–156,192–203 keep only those words. In [00:01.00]Hello <00:02.00>world the displayed text becomes world. The same issue affects a prefix before the first timed TTML span at LyricsTTMLParser.swift:364–370,452–455,498–510.

**Phase 2** — The plain line fallback works when there are no timed words. With one valid timed word, the output uses words only. TTML keeps the prefix in leadPlain, but selects fgWords at 497–508. The all-timed fixture at sol-c 25%/Tests/LyricsTests.swift:343–361 does not exercise a prefix.

**Suggested fix** — Preserve any nonblank prefix from the line start until the first timed word or fall back to line timing. Add a mixed timed and untimed fixture.

### Y5 · IMPORTANT · CONFIRMED · The timing heuristic can multiply millisecond timestamps by 1,000.

`WordSyncedProviders.swift:278` · Spicy parsing at 116–117,262–285 treats startMs as a unitless sample but does not sample endMs. One line with startMs 1500 and endMs 3500 for a three-minute song becomes 1500–3500 seconds. LRCMux at 461–478,530–545 infers units only from line bounds, so word-only millisecond timings can be multiplied again. This agrees with agy2 I-7 and N-3. Live responses are unknown.

**Phase 2** — Recomputed both scaling branches. The Spicy sampling list omits endMs and the line reader applies the chosen multiplier even to explicitly named millisecond fields. LRCMux passes its line-only scale directly into parseWords. The frequency of these formats is unverified.

**Suggested fix** — Honor explicit unit suffixes, normalize each provider format, include word timings in fallback inference and reject implausible timelines against track duration.

### Y6 · IMPORTANT · CONFIRMED · Lyrics can send song details to sources regardless of saved preferences.

`WordSyncedProviders.swift:733` · WordSyncedLyricsView.swift:42–50 and WordSyncedLyricsProtocol.swift:351–353,376–396 use the full chain. WordSyncedProviders.swift:14,34–52,728–738 first sends an eligible Spotify track ID to api.spicylyrics.org without a configured key. Later requests can send title and artist at 396–410,604–605. SettingsStore.swift:736–739,1266–1282 stores switches for LRCMux and Unison, but LyricsProviderChain.swift:318–335 considers only availability and query support. Android data/api/LyricsApi.kt:565–573,1174 gates extra sources. The user cannot rely on a stored opt-out. Live delivery and endpoint acceptance are unverified.

**Phase 2** — A cache hit or unavailable provider can skip a request. Neither is a preference check. Source names, query support, the default nil key and the network call at LyricsProviderChain.swift:73–81 are explicit. No claim is made that the endpoint currently works or that a user has already changed these settings.

**Suggested fix** — Apply saved source choices before making requests. Disclose what each service receives and keep unconfigured sources disabled until validated. Test with a recording HTTP client that disabled providers receive zero requests.

## Diagnostics and privacy

### D1 · IMPORTANT · CONFIRMED · A later account can export the previous account’s track identifiers.

`AstralCoreService.swift:437` · Each web play writes a timestamped full URI at 435–438 via 1003–1007. DiagnosticsConfig.swift:15 enables logging. AppLogStore.swift:29–37,69–75,113–138 keeps a shared disk file. SessionStore.swift:164–177 clears website data only after UI teardown. DiagnosticArchiveBuilder.swift:375–389 re-redacts the shared file, but LogRedactor.swift:25–74 has no track rule. Components/SendLogsSupport.swift:64–76 includes the current URI too. Sharing is manual.

**Phase 2** — Both log passes run the same filter. A Spotify URI survives it. The shared file is size-limited, but sign-out clears website data without clearing app.log. A new export can include earlier entries until rotation. No automatic upload was found.

**Suggested fix** — Log provider and a short per-session reference instead of stable track IDs. Rotate or partition files at account boundaries, exclude old sessions by default and disclose the exact contents before sharing. Inspect a local archive with two test accounts.

### D2 · IMPORTANT · CONFIRMED · The redaction guarantee is stronger than the implemented filtering.

`LogRedactor.swift:60` · SettingsView.swift:257 promises that sensitive values never appear. The JSON rule at 60 omits provider cookie keys. The bare assignment rule at 66 expects an immediate separator after the name and misses a quoted JSON key such as {"sp_dc":"example"}. ProviderPage.swift:54–65 and AstralCoreService.swift:1022–1034 also keep entire URL paths, where an opaque segment need not match any pattern. No actual credential in a live payload was observed.

**Phase 2** — Header, query and ordinary assignment rules cover common forms. The closing quote after a JSON key prevents the bare-key rule from matching, and the quoted-key list excludes sp_dc. This proves a filter gap only. Exposure of a real secret is unverified.

**Suggested fix** — Use an allowlist for sign-in routes and exported fields, redact parsed structured keys recursively and test quoted and escaped inputs. Limit the promise to what is verified and offer local inspection.

### D3 · IMPORTANT · CONFIRMED · Large crash reports become invalid JSON or disappear from the archive.

`MetricKitDiagnosticsStore.swift:73` · Lines 59–79,91–95 cut the redacted bytes at 512 KiB and save the prefix as .json. DiagnosticArchiveBuilder.swift:396–403 skips invalid UTF-8 but copies incomplete valid UTF-8 and counts it as a payload. Raw text replacements can also damage JSON syntax.

**Phase 2** — The 512 KiB default at MetricKitDiagnosticsStore.swift:20–21 is a byte cap. An oversized JSON string cut mid-value lacks a closing quote. Archive creation decodes text without JSON validation, and silently skips undecodable bytes.

**Suggested fix** — Preserve valid structured JSON. Remove whole optional fields or save a compact size and omission record. Validate before counting, and test a long multibyte string crossing the cap.

### D4 · NIT · CONFIRMED · Past crash reports are processed synchronously on launch.

`MetricKitDiagnosticsStore.swift:200` · App/AstralApp.swift:7–8,28–35 starts collection on the main actor. At 186–201,221–235 every prior report is serialized and then redacted and hashed at 59–94, even before deduplication. AppLogStore.swift:99–115 also performs synchronous disk work for Core events. The impact on iOS 15 launch time is unmeasured.

**Phase 2** — The start guard prevents repeat registration. The first call still handles the backlog inline before returning, including de-duplication work. A visible delay is unverified.

**Suggested fix** — Move serialized data handling and ordered file writes off the UI thread, retain a flush point for export, and time startup with a full diagnostic history. For framework isolation constraints, verify in current Apple docs.

## Storage helpers outside live playback

### S1 · IMPORTANT · CONFIRMED · Statistics count the first qualifying listen twice.

`LocalLibraryStore.swift:588` · At 574–591 record appends to the log and cached history before building missing stats. Lines 818–850 read that same listen into the rebuilt snapshot, then 589 adds it again. A new 120-second listen gives one history row and four minutes of statistics. Tests/StorageTests.swift:161–167 checks only history and artists.

**Phase 2** — A successful append is visible to both cached and uncached rebuilds. The total used at 719–720 includes both additions. A pre-existing stats snapshot avoids this specific double count.

**Suggested fix** — Load or rebuild the prior snapshot before a successful append, then increment once. Test clean storage, a deleted stats file, account restore and reopening.

### S2 · IMPORTANT · CONFIRMED · Parking history can delete the only copy after a failed transfer.

`LocalLibraryStore.swift:885` · At 874–885 a failed move falls through to optional read and append. Even if either fails, the source is removed. Lines 611–638 then clear or stamp ownership regardless. Also 858–865 maps distinct keys such as a:b and a_b to the same file. These helpers are dormant.

**Phase 2** — The successful move returns early. The deletion risk is in the fallback. Android data/local/ListenHistory.kt:108–112 deletes after an append that can throw. The Swift fallback suppresses the throw and continues.

**Suggested fix** — Propagate failures, preserve the original until the destination commits, and only then change ownership. Use distinct encoded or hashed account IDs. Test failed append and colliding keys.

### S3 · IMPORTANT · CONFIRMED · Losing both download indexes triggers deletion of surviving media.

`OfflineTrackStore.swift:457` · With both index files absent, 454–459 synthesizes a complete empty primary. Lines 255–275 then sweep all audio, covers and lyrics at 496–502. Unlike malformed-index recovery at 276–289, no files are set aside. Android data/offline/OfflineStore.kt:161–168,310 has the same assumption.

**Phase 2** — Checked the backup path and completeness flag. The special missing-both case explicitly constructs the primary URL, satisfying the sweep condition. The malformed-index test does not cover this.

**Suggested fix** — Only treat the directory as a fresh install when it contains no media. Otherwise quarantine unlisted files and offer recovery. Include lyrics and a missing-both-indexes fixture.

### S4 · IMPORTANT · CONFIRMED · An unreadable owner marker lets another account claim downloads.

`OfflineTrackStore.swift:405` · Lines 520–527 collapse unreadable and missing owners to nil and ignore write failures. Lines 400–406,433–435 then return ready even if the new stamp failed. At 387–389,437–441 only statusMap is cleared, retaining notAnsweringMap. SessionStore.swift:240–248 supplies a provider-only identifier and does not currently bind these helpers.

**Phase 2** — Checked the ordinary A → B → A path in Tests/StorageTests.swift:118–124. It assumes successful I/O and deliberately adopts existing data when unowned. The owner read helper cannot tell an I/O failure from that case. No live cross-account downloads are claimed.

**Suggested fix** — Require a stable per-account identifier. Quarantine ambiguous ownership, propagate stamp and move errors, and clear all per-account memory atomically when switching. Test failed stamps and two accounts on the same provider.

### S5 · IMPORTANT · CONFIRMED · Concurrent first use can create different keys for the same downloads.

`OfflineCrypto.swift:56` · The lock at 50–72 only covers the in-memory cache. Two first callers can both observe no key, generate different keys and save them. KeychainSecretStore.swift:100–122 updates duplicates, so one caller can encrypt with a superseded key. Decrypt at 126–136 also creates a key if missing and checks only magic. Android data/offline/OfflineCrypto.kt:46 serializes creation.

**Phase 2** — The duplicate-key path explicitly updates data. A lock on individual reads and writes cannot select one winner. The issue is reproducible by interleaving two legitimate callers, independent of hardware.

**Suggested fix** — Use atomic create-if-absent with the winner read back across instances. Load only on decrypt and report missing or invalid keys. Verify encrypted data integrity and test two concurrent first callers.

### S6 · IMPORTANT · CONFIRMED · A delayed purge can erase a replacement cache entry.

`PlaybackCacheStore.swift:223` · At 215–223 the timer checks and removes its token under the lock, releases the lock, then removes by track ID at 192–198. An add at 168–173 in between installs a new entry the old timer deletes.

**Phase 2** — The serial timer queue does not serialize public addTrack calls. Once the token is removed, an add cannot cancel the work that has already passed the check.

**Suggested fix** — Check the token and remove the matching map entry and file in one locked operation. Notify after unlocking. Test replacement precisely between validation and deletion.

### S7 · IMPORTANT · CONFIRMED · Stored filenames can direct cleanup outside the intended media folder.

`OfflineTrackStore.swift:314` · Decoded file and cover strings at 98–106 go straight to 214–221,257,314–316. PlaybackCacheStore.swift:69,130–133,168–172,196,256 likewise trusts fileName. The validation at 157–165 only applies when constructing a new cache URL. A corrupt index can point removal at unrelated app data. No external import route is assumed.

**Phase 2** — Rechecked both decoding and direct insertion. The only identifier guard in the offline URL helpers covers lyrics. Neither cache nor offline deletion verifies that a stored name denotes a regular file in its own directory.

**Suggested fix** — Require a single valid leaf filename, verify the resolved parent and file type for reads and deletes, and quarantine invalid entries. Apply the same rule to the raw owner at OfflineTrackStore.swift:411,520–523.

### S8 · IMPORTANT · CONFIRMED · One failed read can cause the next playlist edit to overwrite saved playlists.

`LocalLibraryStore.swift:233` · At 231–244 loaded is set before reading, decoding or checking the schema. After a temporary failure or newer schema, 247–259 mutates an empty map and overwrites the original. Errors are suppressed.

**Phase 2** — The save helper uses atomic replacement but its backup flag defaults to false at SafeFileStore.swift:32–48. There is no guard against replacing a newer version after a failed decode.

**Suggested fix** — Distinguish a missing file from an unreadable or newer file, reject edits until loaded, retain a backup and surface failed saves.

### S9 · NIT · CONFIRMED · Audio preference updates still have no main-actor guarantee.

`EqualizerAndAudioEffects.swift:439` · The observable classes at 354–373,602–630 mutate published state directly at 436–443,729–755. No live route callback using them was found. This is the remaining integration risk from INTEGRATION-AUDIT H-2, with no demonstrated thread violation in the current app.

**Phase 2** — Neither class nor the mutating methods are isolated. There is no observed background UI update in this build. This confirms the missing guarantee only.

**Suggested fix** — Isolate the observable preferences and UI callbacks on the main actor before wiring them to audio notifications. Keep file operations separate.

## State, settings and concurrency

### R1 · NIT · UNVERIFIED · Storage notifications still cross queues without explicit isolation.

`SettingsStore.swift:1517` · INTEGRATION-AUDIT C-5’s pattern remains in SettingsStore.swift:846,1513–1519, LocalLibraryStore.swift:100,263–269, OfflineTrackStore.swift:141,553–559 and PlaybackCacheStore.swift:96,213–225,290–296. Locks protect several maps, but the observable objects are captured by asynchronous closures. Build/project.yml:143 selects Swift 5. No strict Swift 6 failure or live race was demonstrated.

**Phase 2** — Rechecked all four classes and the Swift 5 setting. The captures remain, but the old prediction of a specific compiler failure needs the target’s strict Swift 6 build.

**Suggested fix** — Separate locked storage from a main-actor observer and verify in a strict-concurrency CI configuration before migrating. Do not blanket-mark the stores safe.

### R2 · NIT · CONFIRMED · The UI and settings transfer use separate keys for provider and appearance.

`SessionStore.swift:63` · SessionStore.swift:63,87,221 uses astral.ui.lastProvider. Theme/AstralLook.swift:183–191,206–209 persists astral.ui.look. SettingsStore.swift:878–886,1477–1479 uses look and account_provider. Relaunch can restore UI preferences, but a settings transfer would read different values. See Y6 for the distinct network impact of disconnected lyrics settings.

**Phase 2** — Checked defaults and AppSettings accessors independently. They do persist, under different keys. Neither app startup nor the live lyrics provider reads the transferable equivalents.

**Suggested fix** — Define one mapping and migration for UI preferences and consult source choices when building the lyrics chain. A transferred preference must never act as proof of sign-in.

### R3 · NIT · CONFIRMED · Search and membership caches grow throughout a long session.

`PlaybackStore.swift:22` · The shared registry at 16–42 retains every distinct result registered by CatalogStore.swift:168–175,204–207 and LibraryStore.swift:365–366,522–523. Like dictionaries at 96–97,120–126,679–689 also accumulate. PlaybackStore.swift:182–191,224–234 clears them on service change. They remain between searches. Memory use has not been measured.

**Phase 2** — Checked all clearing paths and the 50-item recents cap at PlaybackStore.swift:319–324. The cap applies only to recents. Registry growth is within one session and is separate from the resolved cross-session bug.

**Suggested fix** — Bound disposable entries by recency and pin those referenced by visible pages, queue and pending operations. Profile a long browsing session before setting the cap.

### R4 · NIT · CONFIRMED · The catalog contract cannot substitute for the live service in state tests.

`Contracts.swift:12` · Contracts.swift:11–23 covers basic search and browse only. CatalogStore.swift:38,69–71,80–85,168 calls combined search on the concrete service. SessionStore.swift:45,182–189 constructs it directly. LibraryStore.swift:161,209 and PlaybackStore.swift:117,182 require that same final class (AstralCoreService.swift:12–13). A fake implementing CatalogService cannot drive the account, membership or page races above through those stores.

**Phase 2** — The service conforms at AstralCoreService.swift:1072 and some private helpers take the protocol. The stores still require a concrete instance, and the protocol has no combined search, library or authorization methods. This affects testability only.

**Suggested fix** — Introduce a small injectable interface for each tested operation, starting with membership reads and writes plus paged reads. Use controlled delayed responses for L1–L6. Keep the existing live implementation.

## Earlier findings rechecked

The IDs in these tables belong to the earlier documents. Closed means the cited implementation pattern has changed. Open items refer to this report’s finding IDs where they affect the reviewed flows. Build-host assumptions, optional annotations and adjacent UI history are contextual checks, outside the defect count.

### sol-c 25%/Build/INTEGRATION-AUDIT.md

| Earlier ID and line | Disposition and current evidence |
|---|---|
| C-1 (37), C-2 (44), C-3 (51) | Closed for the reported patterns. `NowPlayingControls.swift:37,189–206` owns registrations with a separate cleanup object. `AstralCoreService.swift:48,968–979` puts tasks in a holder. `PageChannel.swift:91–108` creates a main-actor timeout task and cancels it on removal. |
| C-4 (64) | `Extensions/ExtensionRuntime.swift` is outside this review. No independent disposition. |
| C-5 (74) | Open as R1. The captures remain at `SettingsStore.swift:1517`, `LocalLibraryStore.swift:267`, `OfflineTrackStore.swift:557` and `PlaybackCacheStore.swift:294`. A strict Swift 6 failure is UNVERIFIED. `Build/project.yml:143` uses Swift 5. |
| H-1 (89) | Closed. Both initializers pass `state.ad` at `Contracts.swift:77–87`. The live read reaches `PlaybackStore.swift:283–289`. |
| H-2 (96) | Open as S9. Mutable published audio settings at `EqualizerAndAudioEffects.swift:354–373,436–443,602–630,729–755` still lack isolation. |
| H-3 (103), H-4 (114) | Closed for UI wiring. `ProviderSignInSheetView.swift:163–165` and `AstralApp.swift:79–85` host the same Core view. `SessionStore.swift:182–195` creates and observes Core. `AstralApp.swift:20–25,128–145` attaches real stores. |
| M-1 (129), M-2 (136) | Closed. `Contracts.swift:11–15` isolates CatalogService. `SingleTrackPlayer.swift:75–104,193–198` checks item generation and retrieves the current item on the main actor. |
| M-3 (143) | No collision established. The two nested playback types are qualified at `Contracts.swift:78,83`. |
| M-4 (153) | Partly open as R2. The Look now persists at `AstralLook.swift:183–191,206–209`. Provider, Look and storage keys still differ. `PlaybackStore.swift:102,952–954` changes local speed separately from `EqualizerAndAudioEffects.swift:370,626`. |
| M-5 (163) | Open as A4. `Contracts.swift:27–39,50–61` still substitutes missing metadata outside the library wrappers. |
| L-1 (176) | Closed in the scoped files. Explicit imports at `SingleTrackPlayer.swift:5–8`, `AstralCoreService.swift:2–8`, `ProviderPage.swift:3–4`, `ProviderSession.swift:2–3`, `SpotifyWebSession.swift:4–5`, `YouTubeMusicSession.swift:4–6` and all six State files. See the UI note below. |
| L-2 (191) | Compatibility paths remain. `ProviderPage.swift:327–328` and `ProviderSession.swift:47–48` guard newer host access. `SafeFileStore.swift:41` still uses URL.path. No iOS 15 failure was established. Specific SDK warnings are UNVERIFIED. |
| L-3 (211) | Partly addressed. `MockModels.swift:74,109` explicitly declares Sendable. `Contracts.swift:68` lacks the explicit annotation. No unsafe transfer of this internal value was found. Check strict builds before adding annotations. |
| L-4 (221) | The missing-resource declaration has changed. `Build/project.yml:94,147` includes the asset catalog and names AppIcon. Packaged appearance was outside scope. |

### sol-c 25%/Docs/REVIEW-AGY1-CODEX.md

| Earlier ID and line | Disposition and current evidence |
|---|---|
| Old build errors (10–18) | Still resolved in source. `OnboardingView.swift:110`, `ProviderSignInSheetView.swift:163–165`, `PlaybackStore.swift:129–135` and `CatalogStore.swift:48–49` use the current calls and initialize registries inside initializers. |
| C-1 (35) | A bare macOS host build remains UNVERIFIED. `sol-a 25%/Package.swift:7` declares iOS 15. `SingleTrackPlayer.swift:27` and `ProviderPage.swift:76–83` depend on mobile framework behavior. The reported iOS build succeeds. Keep the iOS destination for this check. |
| C-2 (42) | The detached-view claim is closed. `AstralApp.swift:79–85` mounts the small web view outside the sheet. `ProviderSignInSheetView.swift:163–165` mounts it during login. Media eligibility and actual restore remain UNVERIFIED. |
| H-1 (53) | Closed. `PlaybackStore.swift:246–249,310–315` remembers dismissed playback errors and deduplicates messages. `AstralCoreService.swift:947–962` separates playback failures. |
| H-2 (62) | Closed for redirects while loading. `ProviderPage.swift:159–174,219–230` retains the load identity. A fresh navigation after readiness can interrupt an unrelated operation (A2, L6). |
| H-3 (69) | Closed. `OnboardingView.swift:49–55` invokes cancellation on dismissal, and `SessionStore.swift:128–136` checks whether login already completed. |
| H-4 (83) | Closed for the listed UI data. `PlaybackStore.swift:182–191,224–234`, `LibraryStore.swift:209–223` and `CatalogStore.swift:69–75` clear session state. The separate disk log survives (D1). |
| H-5 (90) | Closed for missing enable flags. `NowPlayingControls.swift:141–165` updates them. Background readiness is a separate issue (P2). |
| H-6 (97) | The cited same-Spotify race is addressed. `AstralCoreService.swift:493–501` skips the page pause during that handoff. `ProviderSession.swift:68–75` waits for outstanding pauses using `ProviderPage.swift:187–199`. Audio remains UNVERIFIED. |
| M-1 (108) | Closed at the cited callbacks. `DetailPlaceholderViews.swift:1127` and `LibraryView.swift:278` explicitly isolate them. |
| M-2 (117) | Closed for search, detail and the queue. `SearchView.swift:333–334` and `DetailPlaceholderViews.swift:1086–1087` use indices. `PlaybackStore.swift:390–405,477–484` and `NowPlayingSheetView.swift:576,663–664` select occurrences without rebuilding. See the duplicate-ID cross-check below. |
| M-3 (124) | Buffering and ad controls now exist at `PlaybackStore.swift:283–289,578–579` and `NowPlayingSheetView.swift:185,350–365`. L7 covers a remaining silent action outside the player. |
| M-4 (131) | The old teardown pattern is gone. `MainShellView.swift:96–138` retains inactive stacks. `AppState.swift:50–53` stores separate paths. Visual behavior was outside scope. |
| M-5 (138) | Closed. `PlaybackStore.swift:1045–1056` checks for the current entry separately and forwards other failures. |
| M-6 (145) | Closed. `AstralCoreService.swift:252–253` calls `YouTubeMusicSession.swift:115–117` once for songs and collections. |
| M-7 (152) | Addressed for timeout and malformed reads. `AstralCoreService.swift:855–871` tolerates four consecutive transient errors of these two kinds. Other errors can still end playback. |
| M-8 (159) | The presentation now reserves a top inset at `MainShellView.swift:45–50`. No device layout claim. |
| L-1 (170), L-2 (177) | The modifier is isolated at `StarryNightBackdropView.swift:312–313`. State imports Foundation at `AppState.swift:5`, `SessionStore.swift:8`, `CatalogStore.swift:9`, `LibraryStore.swift:9`, `AppUpdateChecker.swift:9` and `PlaybackStore.swift:10`. Adjacent `SettingsView.swift:3` and `PlaybackErrorBanner.swift:3` still import SwiftUI alone. No compile failure established. |
| L-3 (184) | Closed. `ProviderPage.swift:332–340,367–376` cancels the ready timeout on invalidation and holder deallocation. |
| L-4 (191) | Partly open as R4. Basic methods accept the contract. `CatalogStore.swift:38,80–85,168` still requires the concrete service for combined search. |
| L-5 (198) | Partly open as R2 and Y6. Live lyrics now use the full provider chain at `WordSyncedLyricsView.swift:46–50`, `TabletLyricsView.swift:66–70` and `WordSyncedLyricsProtocol.swift:351–353,396`. Settings remain separate. |
| L-6 (205) | The old mock-only description is gone at `sol-b 25%/README.md:5–7`. Its file count still says 27 against 41 Swift files under UI at review time. A documentation-only follow-up is to omit the hardcoded count. |

### Checks that changed the interpretation

- **Duplicate rows.** `agy-review.md:94–97` correctly identifies URI-based row identity at `LikedSongsView.swift:420`. The suggested duplicate from a shifted page is not established. `LibraryStore.swift:504–505,528,591–593` filters IDs across pages and checks before inserting. The remaining paging risks are omissions, count changes and stale membership (L2–L4).
- **Other overlapping reviews.** The byte cap reported at `agy-review.md:74` and `agy2-review.md:151` is D3. I rated it IMPORTANT because it can destroy the crash evidence needed from a test device. `agy2-review.md:79–109,136–145` overlaps Y6, Y5, S5–S7, S9 and R1. The source order, key creation race and purge race are demonstrable. Endpoint response, a live thread violation and a particular Swift 6 failure are unverified. These overlaps count once here.
- **Lifetime and concurrency.** `ProviderPage.swift:343–358` uses a weak receiver. `AstralApp.swift:132–141` uses weak links between library and playback. `SingleTrackPlayer.swift:247–255,272–296` clears observers, and `PageChannel.swift:91–108` removes replies and cancels timeouts. I found no proven permanent retention cycle in these paths. A task may hold an owner through an await. R3 concerns retained data, separate from a reference cycle.
- **Force unwraps and numeric limits.** `AppUpdateChecker.swift:169` and `WordSyncedProviders.swift:455–458` guard the unwrapped options. `EqualizerAndAudioEffects.swift:241–244` looks up keys from the same immutable map. `LyricsParser.swift:21–42`, `LyricsTTMLParser.swift:13,106–114,158` and `LogRedactor.swift:204–208` compile fixed patterns. I found no input-controlled regex failure. Y1 identifies a separate input-driven numeric trap. Spotify seek has an upper bound at `SpotifyWebSession.swift:274–278,290`.
- **iOS 15.** Additional host fallbacks are at `SingleTrackPlayer.swift:45–46`, `AstralCoreService.swift:1028–1032` and `AppUpdateChecker.swift:138–141`. The sign-out action calls the default website store at `SessionStore.swift:254–258`. I found no proven availability blocker. For SDK isolation, availability of individual overloads and constraints on media callbacks, verify in current Apple docs. Runtime evidence still needs the target phone.

## Suggested acceptance run

Record the build, hardware, OS, provider and first failing step. Distinguish seeing the login page, authenticating, retrieving account data, hearing audio, playing while locked and accepting a remote command. Run on the original iOS 15 phone class, a current iPhone and an iPad as requested in `PARITY-1.1.13.md:227–231`. Use the same short test playlist on each device.

1. With an expendable Spotify account, dismiss sign-in mid-flow, retry, search a distinctive title and open a real playlist. Kill and reopen the app, then repeat offline and after session expiry. Check that failed restore has a recovery action. Repeat independently for YouTube Music, where an unsupported library is expected.
2. Before starting any track, append two songs on a standard phone layout. Check whether both are accessible. Then start a song normally to continue testing. Try duplicate tracks, reorder, Play Next, remove and a playlist with at least 31 songs.
3. At low volume, verify audible start, pause, seek and natural advance. Lock the phone and try Next then Pause, seek, a natural ending and headset removal. Check what is audible against the system card before unlocking. Repeat across an interruption and an ad where available. On YouTube Music, let a queued track change during search.
4. Save at least 31 disposable tracks beforehand. Search for a saved track before opening Liked Songs. Verify any change in the provider’s own client. Remove a first-page song, fetch the next page, refresh, then relaunch. Check totals, the former 31st song and a late page during a mutation. Verify sign-out and a different account.
5. Check lyrics against a known recording, tap a line, retry after a network interruption, then switch songs quickly. Inspect the local diagnostic archive after switching accounts. Look for prior track IDs, sign-in details and unreadable reports. Do not send it as part of this test.

**Final Phase 2 count · 1 BLOCKER, 32 IMPORTANT, 10 NIT.** Of 43 findings, 39 are CONFIRMED, 4 are UNVERIFIED (A1, A3, P3 and R1), and 0 are WITHDRAWN.
