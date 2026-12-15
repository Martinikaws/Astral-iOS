# Astral iOS feature parity with Android v1.1.13

Static review completed 2026-12-15. Android sources and release history are from the read-only `D:/Projects/Astral/artifacts/ios-ref-v1.1.13` snapshot. Android file names refer to that snapshot, whose source modules live under its `base/` directory. Changelog versions refer to the snapshot's `CHANGELOG.md`. The workspace's older `D:/Projects/Astral/base` checkout was excluded.

iOS paths below use `UI/` for `Agy1 25%/UI/`, `Core/` for `Codex 30%/Core/`, and `Data/` for `Agy2 25%/`. The shared models and protocols are in `Claude 20%/Contracts/Contracts.swift`. Target inclusion follows `Data/Build/project.yml`, which currently targets iOS 15.0 and excludes Lossless and Automix.

**Device evidence.** The only device result recorded is that Spotify sign-in failed before the December 14 fix. On an iOS 15 iPhone, the provider login completed and Astral timed out. The Spotify desktop user agent change is present in `Core/ProviderPage.swift`. Post-fix sign-in, audio on older WebKit, and every other feature remain unverified on hardware. The project note records a green CI run for build 49404979019.

**Status.** DONE means a real implementation is reachable through the iOS UI or from normal playback for system features. It describes the capability in that row. PARTIAL means limited, placeholder, sample-backed, or unwired code. MISSING means the capability has no substantive iOS implementation. NOT ON IOS marks the Android-specific mechanism, with the closest Apple-platform equivalent where applicable. A dash means no relevant iOS file was found. S/M/L are rough effort bands for verification, remaining parity or a platform counterpart. Owner is the lead for the capability. UI, service, and integration file boundaries are assigned below.

## Status totals

| DONE | PARTIAL | MISSING | NOT ON IOS | Total |
| ---: | ---: | ---: | ---: | ---: |
| 13 | 56 | 26 | 6 | 101 |

Counts are per checklist row. Related behaviors share rows.

## Accounts

| Feature | Android source | iOS status | iOS file | Size | Owner | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| Provider choice, guest mode and first-run setup | `WelcomeScreen.kt`, `SetupScreen.kt` | PARTIAL | `UI/Screens/OnboardingView.swift` | M | Agy1 | Spotify and YouTube Music routes are live. Android has a real account-free mode. The iOS offline preview uses sample data in debug builds. Full setup choices are absent. |
| Spotify Web Player sign-in | `AccountProviderSignIn.kt`, `LoginHelp.kt` | PARTIAL | `Core/ProviderPage.swift`, `UI/Screens/ProviderSignInSheetView.swift` | M | Codex | Live WebKit path. Desktop UA fix is present. The iPhone timed out before the fix. Sign-in and audio still need a device retest. |
| YouTube Music sign-in and session binding | `AccountProviderSignIn.kt` | DONE | `Core/YouTubeMusicSession.swift`, `UI/State/SessionStore.swift` | S | Codex | Live provider-specific session and sign-in route. |
| Restore, cancel and sign out | `AccountsList.kt`, `AccountProviderSignIn.kt` | DONE | `UI/State/SessionStore.swift`, `UI/App/AstralApp.swift` | S | Codex | Restore remounts WebKit for the single active session. Sign-out clears provider website data and UI state. |
| Multiple saved Spotify accounts, switch/remove and plan badge | `AccountsList.kt` | MISSING | `UI/State/SessionStore.swift` | L | Codex | One service and provider marker. Account header has no real profile or plan. |
| Use another device to sign in and transfer settings (`:pass`) | `PassScreens.kt`, CHANGELOG v1.0.5 | PARTIAL | `Data/Pass/PassPayload.swift`, `Data/Pass/PassCrypto.swift` | L | Agy2 | Payload and crypto exist. QR/peer flow, pairing UI and import/export are absent. |

## Home

| Feature | Android source | iOS status | iOS file | Size | Owner | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| Personalized Home, shortcuts, filters and refresh | `HomeViewModel.kt`, `HomeScreen.kt` | PARTIAL | `UI/Screens/HomeView.swift`, `UI/State/CatalogStore.swift` | L | Codex | Refresh reaches real searches for seeded shelves. Quick Picks/shortcuts are sample-only and podcast facet has no live feed. |
| Browse albums and playlists and start a track | `ContextScreen.kt`, `SquaredCollectionScreen.kt` | DONE | `UI/Screens/DetailPlaceholderViews.swift`, `Core/SpotifyWebSession.swift`, `Core/YouTubeMusicSession.swift` | S | Codex | Selected catalog cards reach live track lists and playback. Full collection load and detail actions are tracked below. |
| Discover categories, Made for You, new releases and charts | `DiscoverScreens.kt`, `CategoryViewModel.kt` | PARTIAL | `UI/State/CatalogStore.swift`, `UI/Screens/DetailPlaceholderViews.swift` | L | Codex | Static category labels lead to text search. Provider shelves and category paging are absent. |
| Home profile menu, profile and Friend Activity | `ImmersiveHomeProfile.kt`, `ImmersiveActivityScreens.kt`, `ProfileScreen.kt` | PARTIAL | `UI/Screens/HomeView.swift`, `UI/Screens/SettingsView.swift` | L | Codex | Settings entry and generic account summary exist. No live profile, friends or activity. |

## Search

| Feature | Android source | iOS status | iOS file | Size | Owner | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| Debounced live search for songs, albums and playlists | `SearchViewModel.kt`, `SearchScreen.kt` | DONE | `UI/Screens/SearchView.swift`, `Core/Catalog.swift` | S | Codex | Selected provider, artwork, retry, playable rows and collection navigation. |
| Artists, profiles, podcasts, episodes and result type filters | `SearchScreen.kt`, `SearchViewModel.kt` | PARTIAL | `UI/Screens/SearchView.swift`, `Core/Catalog.swift` | L | Codex | Live catalog exposes songs, albums and playlists. Artist drill-in elsewhere uses a name query. |
| Mixed Spotify and account-free YouTube songs/uploads | CHANGELOG v1.1.2, `MixedSearch.kt` | PARTIAL | `Core/YouTubeMusicSession.swift`, `UI/State/CatalogStore.swift` | L | Codex | One selected provider at a time. Needs source labels, recording deduplication, anonymous playback and mixed-source queue routing. |
| Recent searches, trending/suggested or cloud-synced entries | `SearchScreen.kt`, `README.md` | PARTIAL | `Data/Storage/SettingsStore.swift`, `UI/State/SearchSupportStore.swift`, `UI/Screens/SearchView.swift` | M | Codex | Local recent-search history UI and persistence (`AppSettings.recentSearchItems`) wired in Search (unbuilt). Trending/suggested and cloud sync remain open. |
| Voice search | `VoiceSearch.kt` | PARTIAL | `UI/State/VoiceSearchController.swift`, `UI/Screens/SearchView.swift` | M | Agy1 | iOS 15+ voice entry UI and `Speech.framework` controller wired with runtime Info.plist safety check (unbuilt). Needs `Speech.framework` + usage descriptions in `project.yml` and device check. |

## Library

| Feature | Android source | iOS status | iOS file | Size | Owner | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| Provider collection list, saved albums and followed artists/shows | `LibraryViewModel.kt`, `LibraryScreeen.kt` | PARTIAL | `UI/Screens/LibraryView.swift` | L | Codex | Sample rows appear in preview. The live provider list is empty. |
| Liked Songs and saving tracks to the account | `LibraryExtras.kt`, `TrackSaved.kt` | PARTIAL | `UI/State/PlaybackStore.swift`, `UI/Screens/LibraryView.swift` | M | Codex | Live likes are session-local and cleared with session state. |
| Recents, history and listening stats/recap with play counts | `RecentlyPlayedScreen.kt`, `StatsScreens.kt`, CHANGELOG v1.0.11 | PARTIAL | `UI/State/PlaybackStore.swift`, `Data/Storage/LocalLibraryStore.swift` | M | Agy2 | Live session recents and separate durable history/recap code. No connection between them or stats UI. |
| Filters, list/grid, sorting, folders, pins and custom order | `LibraryScreeen.kt`, `ImmersiveLibraryScreen.kt` | PARTIAL | `UI/Screens/LibraryView.swift`, `UI/State/LibraryOrganizationStore.swift`, `Data/Storage/SettingsStore.swift` | L | Agy1 | Persisted list/grid, sort modes, pins, folders, and custom order wired via `LibraryOrganizationStore` (unbuilt; needs macOS CI and device check). |
| Artist/album detail, discography, artist follow and radio from context | `ArtistScreen.kt`, `ContextScreen.kt`, `ImmersiveArtistReleasesScreen.kt` | PARTIAL | `UI/Screens/DetailPlaceholderViews.swift`, `Core/SpotifyWebSession.swift` | L | Codex | Album tracks are live. The artist page searches by name. Discography, follow and radio are absent. |
| Hide/unhide and 30-day snooze | `HiddenSongUndo.kt`, CHANGELOG v1.0.8 | PARTIAL | `Data/Storage/SettingsStore.swift` | M | Agy2 | Hidden-song persistence helpers only. No UI, playback filtering or snooze flow. |

## Playlists and editing

| Feature | Android source | iOS status | iOS file | Size | Owner | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| Playlist contents, playback and long collections | `ContextScreen.kt`, `PlaylistOptionsSheet.kt` | PARTIAL | `Core/SpotifyWebSession.swift`, `UI/Screens/DetailPlaceholderViews.swift` | M | Codex | Live tracks play. Spotify browse requests one bounded page from Core. |
| Create, rename, delete, change cover/description/privacy and follow | `PlaylistOptionsSheet.kt`, `LibraryScreeen.kt` | PARTIAL | — | L | Codex | Requires live provider mutations and ownership checks. |
| Add/remove/reorder tracks, find in playlist and bulk add | `AddToPlaylistSheet.kt`, `AddSongsScreen.kt`, `AddCollectionToPlaylistSheet.kt`, `FindInList.kt` | PARTIAL | — | L | Codex | Includes YouTube Music owned playlists and save/reconnect feedback in v1.0.11. |
| Local playlists and deferred library edits | `LibraryExtras.kt`, `LibraryScreeen.kt` | PARTIAL | `Data/Storage/LocalLibraryStore.swift` | M | Agy2 | Local playlist and outbox stores exist without a live library route. |
| Mix playlist chip and explicit Mix play | CHANGELOG v1.0.8, v1.0.10, `SpotifyMixChoice.kt` | PARTIAL | `Data/Automix/MixPlanner.swift`, `UI/Screens/DetailPlaceholderViews.swift` | L | Codex | Planner exists outside app target. No playlist Mix metadata or launch action. |

## Now playing

| Feature | Android source | iOS status | iOS file | Size | Owner | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| Mini player, expanded player, artwork, metadata and transport | `AppComponents.kt`, `PlayerScreen.kt`, `SquaredPlayerScreen.kt` | DONE | `UI/Player/MiniPlayerBar.swift`, `UI/Player/NowPlayingSheetView.swift`, `UI/Navigation/MainShellView.swift` | S | Agy1 | The live playback store drives controls. Squared uses a draggable overlay. |
| Track context, artist jump, save, options and sharing | `SongOptionsSheet.kt`, `SpotifyCodeSheet.kt` | PARTIAL | `UI/Player/NowPlayingSheetView.swift`, `UI/Screens/DetailPlaceholderViews.swift` | M | Agy1 | Session likes and the track-row menu exist. Full credits, share and Spotify Code actions are absent. |
| Canvas/motion covers including Canvas behind lyrics | `CanvasPlayer.kt`, `SquaredMotionCover.kt`, CHANGELOG v1.0.7–v1.0.8 | MISSING | — | L | Agy1 | Current artwork/backgrounds are image-based. |
| Music video, provider/YouTube fallback and A/V alignment | `MusicVideo.kt` | MISSING | — | L | Codex | No music video mode. |
| Sleep timer and end-of-track timer | `PlayerSheets.kt`, CHANGELOG v1.0.8 | PARTIAL | `UI/Player/PodcastPlayerView.swift`, `UI/State/PlaybackStore.swift` | M | Agy1 | The podcast preview has a timer choice. Live stop scheduling and the Squared music timer are absent. |
| Podcast shows, episodes, playback, progress, speed and saved episodes | `ShowScreen.kt`, `EpisodeScreen.kt`, `PodcastPlayerScreen.kt` | PARTIAL | `UI/Screens/DetailPlaceholderViews.swift`, `UI/Player/PodcastPlayerView.swift`, `UI/Models/PodcastModels.swift` | L | Codex | Podcast catalog and player surfaces are preview/sample based. |
| Podcast SponsorBlock and skip undo | `SponsorSkip.kt`, `SponsorSkipUndo.kt` | PARTIAL | `Data/Storage/SettingsStore.swift` | M | Agy2 | Preference model exists. Needs playable episode timing, lookup, skip and undo. |
| Source/quality switching and audio diagnostics | `SourcePicker.kt`, `StatsForNerdsSheet.kt`, `WhySourceSheet.kt` | MISSING | — | M | Agy1 | No equivalent live diagnostics sheet. |

## Queue

| Feature | Android source | iOS status | iOS file | Size | Owner | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| View current/upcoming and tap to jump | `QueueScreen.kt`, `SquaredQueueList.kt` | DONE | `UI/Player/NowPlayingSheetView.swift`, `UI/Tablet/TabletQueueView.swift`, `Core/PlaybackQueue.swift` | S | Agy1 | Connected to live queue and active entry. |
| Play next, append, reorder and remove | `QueueScreen.kt`, `SongQueue.kt`, `SwipeToQueue.kt` | DONE | `UI/Screens/DetailPlaceholderViews.swift`, `UI/Player/NowPlayingSheetView.swift`, `Core/PlaybackQueue.swift` | S | Codex | The live track menu supports play next and append. Queue editing moves one row at a time. |
| Swipe-to-queue and Android queue/context section behavior | `SwipeToQueue.kt`, `ImmersiveQueuePanel.kt` | PARTIAL | `UI/Screens/DetailPlaceholderViews.swift`, `UI/Player/NowPlayingSheetView.swift`, `UI/Tablet/TabletQueueView.swift`, `UI/State/PlaybackStore.swift` | M | Agy1 | Leading-to-trailing swipe-to-queue gesture on track rows and `Next in Queue` (with `Clear`) vs `Next Up` sections wired (unbuilt; needs device gesture check). |
| Shuffle, repeat, Smart Shuffle and autoplay/radio continuation | `QueueScreen.kt`, CHANGELOG v1.0.11, `SettingsScreen.kt` | PARTIAL | `UI/State/PlaybackStore.swift`, `Core/PlaybackQueue.swift` | L | Codex | Live mode disables shuffle and repeat. The queue stops at the end of its entries. |
| Restore queue and playback context across launches | `SongPlayer.kt`, `LastSession.kt` | PARTIAL | `Core/PlaybackQueue.swift`, `UI/State/PlaybackStore.swift` | M | Codex | Live queue is in memory. |

## Lyrics

| Feature | Android source | iOS status | iOS file | Size | Owner | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| Live word/line sync, auto-scroll and tap-to-seek | `LyricsScreen.kt`, `ImmersiveLyricsPanel.kt` | DONE | `UI/Lyrics/WordSyncedLyricsView.swift`, `UI/Tablet/TabletLyricsView.swift`, `Data/Lyrics/WordSyncedProviders.swift` | S | Agy2 | Phone and iPad resolve real timelines, highlight words and route line taps to playback. |
| Ordered sources, versions, diagnostics and per-source consent | `LyricsApi.kt`, `LyricsSourceSheet.kt`, CHANGELOG v1.0.3, v1.0.8 | PARTIAL | `Data/Lyrics/WordSyncedProviders.swift`, `Data/Lyrics/LyricsProviderChain.swift` | L | Agy2 | Live chain includes Spicy, AMLL, Unison, LRCMux and LRCLIB. Android has additional services and user controls. |
| Enhanced local LRC/TTML, lyric caching and offline lyrics | `LocalLyricsFolder.kt`, CHANGELOG v1.0.8, v1.0.11 | PARTIAL | `Data/Lyrics/LyricsParser.swift`, `Data/Lyrics/LyricsTTMLParser.swift`, `UI/Lyrics/WordSyncedLyricsProtocol.swift` | M | Agy2 | Parser and in-memory live cache exist. No file-picker or persistent offline workflow. |
| Timing offsets, resync, translation, romanization and song meaning | `SpicyLyricsExtras.kt`, `LyricsRomanize.kt`, `MeaningSheet.kt`, CHANGELOG v1.0.8 | PARTIAL | `Data/Lyrics/LyricsTTMLParser.swift`, `UI/Lyrics/WordSyncedLyricsProtocol.swift` | L | Agy2 | Can parse supplied annotations. No user timing tools, translation/romanization workflow or meaning sheet. |
| Spicy Lyrics renderer/presets, share and lyric PiP | CHANGELOG v1.0.3, v1.0.8, `LyricsShare.kt`, `SongPip.kt` | PARTIAL | `UI/Lyrics/WordSyncedLyricsView.swift`, `UI/Tablet/TabletLyricsView.swift` | L | Agy1 | Live synced renderer exists. Android presets, share and lyric PiP are absent. |

## Playback and audio

| Feature | Android source | iOS status | iOS file | Size | Owner | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| Spotify/YouTube web playback, transport and seek | `SpotifyPlayer.kt`, `SongPlayer.kt` | DONE | `Core/AstralCoreService.swift`, `Core/SpotifyWebSession.swift`, `Core/YouTubeMusicSession.swift`, `UI/State/PlaybackStore.swift` | S | Codex | Normal UI reaches provider bridge, progress and seek. Device playback remains unverified. |
| Native Spotify engine, source order, prewarm/reconnect and fallback | `NativeEngine.kt`, `SourceOrder.kt`, CHANGELOG v1.0.10–v1.1.13 | PARTIAL | `Core/SingleTrackPlayer.swift`, `Core/AstralCoreService.swift` | L | Codex | The native player accepts an authorized URL. The UI uses provider web playback. Android Widevine engine and reporting path do not run on iOS. |
| Isolation of failed native playback state reports | CHANGELOG v1.1.13, `NativeEngine.kt` | MISSING | `Core/AstralCoreService.swift` | M | Codex | Android's native report stream has no iOS counterpart yet. Carry forward the requirement that a failed report leaves later events and seeks operational. |
| Lossless FLAC, SpotiFLAC setup and quality by network/source | `SpotiflacScreen.kt`, `QualityPickers.kt`, CHANGELOG v1.0.8 | PARTIAL | `Data/Lossless/LosslessRegistry.swift`, `Data/Storage/SettingsStore.swift`, `UI/Screens/SettingsView.swift` | L | Agy2 | The app target excludes the resolver. Settings has a placeholder for quality. |
| Playback ad controls and skip recovery | CHANGELOG v1.0.11, `AdBlock.kt` | PARTIAL | `Core/AstralCoreService.swift`, `Core/SpotifyWebSession.swift` | M | Codex | Ad-aware state and transport guards exist. Android blocking and remote muting are absent. |
| Crossfade, AutoMix preparation and playback DSP | CHANGELOG v1.0.5, v1.0.7, `AutoMix.kt` | PARTIAL | `Data/Automix/MixPlanner.swift`, `Data/Automix/AutomixDSP.swift` | L | Agy2 | Planner/DSP helpers outside app target. No live dual-deck engine. |
| Experimental transition editor, custom curves and preview | `TransitionEditorScreen.kt`, CHANGELOG v1.0.5 | PARTIAL | `Data/Automix/AutomixModels.swift`, `Data/Storage/SettingsStore.swift` | L | Agy2 | The models and setting exist. The editor, preview and saved-pair playback path are absent. |
| Per-output EQ, speed/pitch, reverb, karaoke and presets | `EqualizerScreen.kt`, `AudioEffectsSheet.kt`, CHANGELOG v1.0.7 | PARTIAL | `Data/Storage/EqualizerAndAudioEffects.swift`, `UI/Screens/SettingsView.swift` | L | Agy2 | Helpers exist. No active DSP routing or reachable controls. |

## Offline/downloads

| Feature | Android source | iOS status | iOS file | Size | Owner | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| Download tracks, albums/playlists and podcast episodes | `OfflineDownloader.kt`, `PodcastDownloader.kt`, `DownloadBadge.kt` | MISSING | `Data/Storage/OfflineTrackStore.swift` | L | Agy2 | Index exists. No user-triggered transfer, collection jobs, progress or retries. |
| Downloads library, playback, deletion/recovery and account isolation | `DownloadsScreen.kt`, `DeletedDownloads.kt` | PARTIAL | `Data/Storage/OfflineTrackStore.swift`, `Data/Storage/OfflineCrypto.swift`, `Core/SingleTrackPlayer.swift` | L | Agy2 | Index, staging/parking and crypto exist. No Downloads UI or live offline playback path. |
| Streaming cache, preload, size limits and purge | `README.md`, CHANGELOG v1.0.4, v1.0.10 | PARTIAL | `Data/Storage/PlaybackCacheStore.swift`, `Data/Storage/SettingsStore.swift` | L | Agy2 | Cache eviction and settings exist. Preloading and storage controls are absent. |
| Local audio import, metadata matching and playback | `LocalFilesScreen.kt`, `LocalFileMatch.kt` | PARTIAL | `Core/SingleTrackPlayer.swift` | M | Agy2 | Authorized-URL player exists. No Files import, local-file library or matching. |
| Offline mode, data saver and Wi-Fi-only downloads | `SettingsScreen.kt`, `DataSaver.kt`, `DownloadPref.kt` | PARTIAL | `Data/Storage/SettingsStore.swift` | M | Agy2 | Preferences exist in part. Current UI/playback/downloads do not apply the policies. |

## Jam

| Feature | Android source | iOS status | iOS file | Size | Owner | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| Start, availability and direct Spotify fallback | `JamUi.kt`, CHANGELOG v1.0.12, v1.1.2 | MISSING | — | L | Codex | Preserve explicit free/restricted account decisions and provider fallback for eligible accounts. |
| Join via link, copy/share invite and QR scanner/display | `JamUi.kt` | MISSING | — | M | Agy1 | Requires Core join/invite and platform link routing. |
| Session roster, host controls, shared queue, leave/end | `JamUi.kt`, `SpotifyMore.kt` | MISSING | — | L | Codex | No Jam model, provider operations or synchronized control surface. |
| Opt-in nearby Bluetooth invitation/discovery | `NearbyJamBluetooth.kt`, `NearbyJamUi.kt`, CHANGELOG v1.0.8 | MISSING | — | L | Agy2 | Needs iOS Bluetooth integration and interoperability checks. |

## Spotify Connect

| Feature | Android source | iOS status | iOS file | Size | Owner | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| Device enumeration, transfer, remote transport and volume | `PlayerSheets.kt`, `SpotifyPlayer.kt` | MISSING | `UI/Tablet/TabletNowPlayingView.swift` | L | Codex | Tablet dialog is a local-device placeholder. AirPlay is a separate system route. |
| Shared lookup, stale response protection and remote mirror/ad behavior | CHANGELOG v1.1.13, v1.0.11, `SpotifyPlayer.kt` | MISSING | — | L | Codex | Share discovery state across picker and transport. Protect a completed transfer from older results. |
| Soloist paired receiver, auto-start/recovery and Wi-Fi change | CHANGELOG v1.0.8, v1.0.10, `ReceiverSetupDialog.kt` | MISSING | — | L | Codex | Requires receiver design compatible with iOS lifecycle and provider constraints. |
| LAN discovery, Sonos local, desktop consent and pairing code | `LanDiscovery.kt`, `SonosLocal.kt`, `DesktopConsent.kt`, `ConnectCode.kt` | MISSING | — | L | Codex | No LAN integrations or pairing UI. |

## Extensions and feed

| Feature | Android source | iOS status | iOS file | Size | Owner | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| JS manifest runtime, host permissions/settings/storage and quotas | `FEED-EXTENSIONS.md`, `ExtensionsScreen.kt` | PARTIAL | `Data/Extensions/ExtensionManifest.swift`, `Data/Extensions/ExtensionRuntime.swift`, `Data/Extensions/ExtensionHooksAndHost.swift` | L | Agy2 | Runtime is in the build. The runtime lacks loader and host wiring. Its call timeout cannot preempt a tight JavaScript loop. |
| Browse/install/import/update/remove extensions and grant consent | `ExtensionsScreen.kt`, `ExtensionDetail.kt`, `ExtensionUpdates.kt` | MISSING | — | L | Agy2 | No store/index UI, ZIP management or permission review. |
| Extension feed, page blocks, row actions and audio/lyrics hooks | `FEED-EXTENSIONS.md`, `ExtensionPage.kt` | PARTIAL | `Data/Extensions/ExtensionHooksAndHost.swift` | L | Agy2 | Hook types/runtime exist. Feed, menus, source selection, downloads and lyrics do not consume them. |
| Custom Themes ZIP/JSON install, preview and live styling | `FEED-EXTENSIONS.md`, CHANGELOG v1.0.2 | MISSING | `UI/Theme/AstralLook.swift` | L | Agy2 | Built-in Look tokens exist without extension theme loader or application. |

## Looks and appearance

| Feature | Android source | iOS status | iOS file | Size | Owner | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| Astral Basic, Starry Night and Squared Look selection | `LookPref.kt`, CHANGELOG v1.0.7 | DONE | `UI/Theme/AstralLook.swift`, `UI/Screens/SettingsView.swift` | S | Agy1 | Three live Looks stored and applied app-wide. Individual gaps are listed separately. |
| Astral Interactive, Spotifusion, Glassify, LiquidMusic and Cupertino | `LookPref.kt`, CHANGELOG v1.0.2, v1.0.6 | MISSING | `UI/Theme/AstralLook.swift` | L | Agy1 | Five Looks are absent. Use visually distinct implementations for proprietary references. |
| Accent, AMOLED, fonts, stars over other Looks and glass controls | `LookPref.kt`, `SettingsScreen.kt`, `SquaredGlassSettings.kt` | PARTIAL | `UI/Theme/AstralLook.swift`, `UI/Theme/StarryNightBackdropView.swift`, `Data/Storage/SettingsStore.swift` | L | Agy1 | Built-in tokens and reduced-motion/transparency adaptations. Android customization is largely unwired. |
| Cover glow/full bleed, animated startup and per-Look detail polish | `CoverGlow.kt`, `AstralBootSplash.kt`, CHANGELOG v1.0.8 | PARTIAL | `UI/Theme/SquaredAmbientBackdropView.swift`, `UI/Screens/DetailPlaceholderViews.swift` | M | Agy1 | Static artwork ambience exists. Missing Android's full set of visuals and boot animation. |
| Visual performance Auto/Full/Reduced and screen/thermal pacing | CHANGELOG v1.1.13, `PerformanceTier.kt`, `PlaybackVisibility.kt` | MISSING | `UI/Theme/StarryNightBackdropView.swift`, `Core/AstralCoreService.swift` | L | Agy1 | Some views already adapt motion or pause with lifecycle changes. A shared visual tier and thermal cadence are absent. |

## Tablet layout

| Feature | Android source | iOS status | iOS file | Size | Owner | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| Adaptive Basic rail, Starry sidebar, tab state and capped content | `WindowSize.kt`, `MyNavHost.kt`, CHANGELOG v1.0.6 | DONE | `UI/Tablet/TabletLayout.swift`, `UI/Tablet/TabletShellView.swift`, `UI/Tablet/TabletPageLayout.swift` | S | Agy1 | The main shell selects tablet UI by window metrics. Live tabs share the same stores. |
| Squared tablet dock, bottom clearance and narrow fallback | `SquaredTabletDock.kt`, `SquaredShell.kt`, CHANGELOG v1.0.12, v1.1.2 | PARTIAL | `UI/Tablet/TabletDockView.swift`, `UI/Tablet/TabletShellView.swift`, `UI/Navigation/MainShellView.swift` | M | Agy1 | Wide 40/60 split (`>= 240 pt` tabs), centered idle, stacked 640/320 fallback, revised clearance, disabled large-window folding, and compact resize sync implemented with unit tests (unbuilt; needs iPad device verification). |
| Wide Squared player lyrics-side transport group | `SquaredPlayerScreen.kt`, CHANGELOG v1.0.11 | PARTIAL | `UI/Tablet/TabletSquaredNowPlayingView.swift`, `UI/State/PlaybackStore.swift` | M | Agy1 | Shuffle/repeat flank transport over sleeve (`>= 276 pt`) or sit below (`< 276 pt`) with Smart Shuffle long-press hook (`QueueModeServiceProtocol`); awaiting live Core shuffle/repeat and device check. |
| Immersive/Starry wide player shared cover/lyrics backdrop | `ImmersivePlayer.kt`, `ImmersiveLyricsPanel.kt`, CHANGELOG v1.0.11 | PARTIAL | `UI/Tablet/TabletNowPlayingView.swift`, `UI/Tablet/TabletLyricsView.swift` | M | Agy1 | Two/three-pane shell exists. Wide lyric backdrop still needs matching treatment. |
| iPad queue, lyrics, keyboard shortcuts and system volume | `WindowSize.kt`, `MainActivity.kt`, `ImmersivePlayer.kt` | DONE | `UI/Tablet/TabletQueueView.swift`, `UI/Tablet/TabletLyricsView.swift`, `UI/Tablet/TabletShellView.swift`, `UI/Tablet/TabletNowPlayingView.swift` | S | Agy1 | Live queue/lyrics, keyboard transport and system volume code are reachable. |
| Cupertino sidebar/categories and Android mouse context behaviors | `CupertinoSideBar.kt`, `WindowSize.kt`, CHANGELOG v1.0.6 | MISSING | `UI/Tablet/TabletDockView.swift` | L | Agy1 | Requires the Cupertino Look, content routes and native pointer context menus. |

## Settings

| Feature | Android source | iOS status | iOS file | Size | Owner | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| Playback, quality, sources, lyrics, podcasts, display and language settings | `SettingsScreen.kt`, `SquaredSettingsScreen.kt` | PARTIAL | `UI/Screens/SettingsView.swift`, `Data/Storage/SettingsStore.swift` | L | Agy1 | Look/account/About reachable. Playback values are placeholders. Most stored preferences are unwired. |
| Energy Saver, background policy and media-button behavior | `SettingsScreen.kt`, `PlaybackService.kt` | PARTIAL | `Data/Storage/SettingsStore.swift`, `Core/NowPlayingControls.swift` | M | Agy2 | Media commands work in code. Android's selectable energy, keep-playing and headset policies are unwired. |
| Storage/cache management, network policy and experimental controls | `SettingsScreen.kt`, `TransitionEditorScreen.kt` | PARTIAL | `Data/Storage/SettingsStore.swift`, `Data/Storage/SafeFileStore.swift` | M | Agy2 | Storage and policy helpers exist. App routes and consumers are missing. |
| About, licences, What's New, Support and Logbook | `AboutSheet.kt`, `LicensesSheet.kt`, `WhatsNewScreen.kt`, CHANGELOG v1.0.10 | PARTIAL | `UI/Screens/SettingsView.swift` | M | Agy1 | Simple About and licence label. Missing bundled licence viewer, release notes, Support and logs UI. |

## System integration

| Feature | Android source | iOS status | iOS file | Size | Owner | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| Lock Screen/Control Center media card, remote commands and background audio | `PlaybackService.kt`, CHANGELOG v1.0.4 | DONE | `Core/NowPlayingControls.swift`, `Core/AstralCoreService.swift`, `Data/Build/project.yml` | S | Codex | Live playback publishes metadata and registers commands. WebKit background behavior needs device checks. |
| AirPlay/Bluetooth/system route selection and interruption recovery | `AudioRoute.kt`, `PlaybackService.kt` | PARTIAL | `Core/ProviderPage.swift`, `Core/SingleTrackPlayer.swift`, `UI/Tablet/TabletNowPlayingView.swift` | M | Codex | WebKit allows AirPlay. Native playback handles route changes and the iPad UI provides system volume. The tablet picker directs users to Control Center. |
| Spotify share/deep links and inbound links to app routes | `MainActivity.kt`, `SpotifyCodeSheet.kt` | MISSING | `UI/State/AppState.swift`, `Data/Build/project.yml` | M | Agy1 | Internal routing only. Register and validate inbound media/Jam links as appropriate. |
| Home-screen now-playing widget | `NowPlayingWidget.kt` | MISSING | — | M | Agy2 | WidgetKit provides the platform counterpart. Actions depend on the deployment target. |
| Google Cast discovery and playback | `CastDiscovery.kt`, `CastPlayback.kt` | MISSING | — | L | Codex | Google Cast or system AirPlay cover different receivers. |
| Android Auto library/search/transport | CHANGELOG v1.0.6 | NOT ON IOS | `Data/Docs/CARPLAY.md` | L | Agy2 | CarPlay audio is the equivalent and requires Apple entitlement approval and provisioning. [Apple CarPlay entitlement setup](https://developer.apple.com/documentation/carplay/preparing-your-ios-app-for-carplay-development) |
| Experimental immersive Android Auto lyrics surface | CHANGELOG v1.0.7, `AstralCarAppService.kt` | NOT ON IOS | `Data/Docs/CARPLAY.md` | L | Agy2 | Android navigation-category surface. Standard CarPlay audio templates are the candidate for car playback. [Apple CarPlay templates](https://developer.apple.com/documentation/carplay/) |
| Wear OS phone remote and visualizer | CHANGELOG v1.0.4, `WatchActivity.kt` | NOT ON IOS | — | L | Agy2 | Equivalent would be a separate watchOS companion. |
| Android TV shell and D-pad controls | `TvNowPlaying.kt`, `AndroidManifest.xml` | NOT ON IOS | — | L | Agy1 | Equivalent would be a separate tvOS target. AirPlay can cover output. |
| APK updater, ABI installs and side-by-side Android beta | `AppUpdater.kt`, CHANGELOG v1.0.5, v1.2.1-beta.1 | NOT ON IOS | `Data/Build/SIDELOAD.md`, `Data/Build/ios-unsigned-ipa.yml` | M | Agy2 | Use signed iOS distribution or TestFlight. The unsigned IPA workflow is for sideload preparation. |
| Android foreground service/notification channels, widget intents and DeX/orientation policy | `PlaybackService.kt`, `MainActivity.kt`, `NowPlayingWidget.kt` | NOT ON IOS | `Core/NowPlayingControls.swift`, `UI/Tablet/TabletLayout.swift` | S | Codex | Counterparts are system media controls, app lifecycle and adaptive iPad windows. |
| Android app backup exclusions and device-local credentials | CHANGELOG v1.0.5, `AndroidManifest.xml` | PARTIAL | `Data/Storage/SafeFileStore.swift`, `Data/Storage/KeychainSecretStore.swift`, `Core/ProviderPage.swift` | M | Agy2 | Storage/Keychain primitives exist. Audit active WebKit account data and app data backup policy. |

## Other

| Feature | Android source | iOS status | iOS file | Size | Owner | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| Live Radio browse/search, favorites and last ten stations | `RadioBrowserApi.kt`, `LiveRadioScreen.kt`, CHANGELOG v1.0.11 | MISSING | — | L | Codex | No station directory or live-stream route. |
| Beat-synced BackMusic/Visualizer Modules tab | `ModulesScreen.kt`, `TrackAudioSync.kt`, CHANGELOG v1.0.2 | MISSING | — | L | Agy1 | No Modules tab, audio-analysis feed or visualizers. |
| Foreground music haptics | CHANGELOG v1.0.8 | MISSING | — | M | Agy1 | Add an opt-in and device-capability checks. |
| Release radar/notifications and deep links to new content | `SettingsScreen.kt`, `DiscoverScreens.kt` | MISSING | — | M | Agy2 | No release notification preference or delivery. |
| Public release packaging and install flow | `README.md`, CHANGELOG v1.0.5 | PARTIAL | `Data/Build/project.yml`, `Data/Build/SIDELOAD.md`, `Data/Build/ios-unsigned-ipa.yml` | M | Agy2 | iOS build packaging exists. Signing, upgrade/install and distribution acceptance remain open. |

## Tablet changes since v1.0.7.1

`IPAD-SPEC.md` still describes the older Squared stacked dock, three-button landscape transport and earlier Immersive lyric treatment. The v1.1.13 snapshot establishes these updates:

- **Squared dock** (v1.0.12, reiterated in v1.1.2). The split is available only in a large window (at least 600 dp wide and 480 dp tall) and when the tabs' share is at least 240 dp. The dock applies system insets and 16 dp side margins, then uses 40% of the width after the 8 dp gap for tabs and gives the rest to the player. Center the tabs when idle. Below the fit cutoff in a large window, stack the player over the tabs and cap their widths at 640 and 320 dp. Use the same cutoff for content clearance, taking the taller item in the split or summing both heights plus the gap when stacked. The large-window dock disables scroll folding, including in its stacked fallback. Smaller windows use the regular folding bar. Current iPad code stacks and folds its tablet dock. Sources `SquaredTabletDock.kt:26–89`, `SquaredShell.kt:163,188–198,231–248,416–434`, `UI/Tablet/TabletDockView.swift:600–629`, `UI/Tablet/TabletShellView.swift:112–116,145–168`.
- **Squared wide player** (v1.0.11). Shuffle and repeat flank the transport over the left sleeve while lyrics or another panel occupies the right. When the measured sleeve is under 276 dp, shuffle and repeat move below the sleeve. Spotify playlist/Liked Songs Smart Shuffle uses a long press where the route supports it. The iPad's two-pane UI has previous/play/next and needs both the layout change and live mode actions. Sources `SquaredPlayerScreen.kt:1733–1785,2948–3048`, `UI/Tablet/TabletSquaredNowPlayingView.swift:718–911`, `UI/State/PlaybackStore.swift:118–122`.
- **Immersive/Starry wide lyrics** (v1.0.11). The player and lyric pane share the player backdrop. Android passes `sharedBackdrop = true` in both the two- and three-pane paths and suppresses the classic lyric panel's separate background. Check both iPad layouts with lyrics open. Sources `ImmersivePlayer.kt:897–990`, `ImmersiveLyricsPanel.kt:190–196,325–333`, `UI/Tablet/TabletNowPlayingView.swift:1134–1200,1652–1684`.
- **Features now visible in tablet layouts.** Squared gets the profile layout and playlist Mix entry, and wide lyrics inherit the newer source diagnostics, timing, share and Canvas improvements. v1.1.13 adds Visual performance and screen/thermal cadence for Canvas, lyrics and progress, including on tablets. These requirements affect the existing adaptive layouts. Sources `CHANGELOG.md` v1.0.8, v1.0.10, v1.1.13, `PerformanceTier.kt`, `PlaybackVisibility.kt`.

## Work split

**File ownership for all rounds.** Codex edits `Codex 30%/Core/**`, `Codex 30%/Tests/**` and its package manifest. Agy1 edits `Agy1 25%/UI/**` and owns all user-facing surfaces, including those backed by Codex and Agy2. Agy2 edits `Agy2 25%/**` and owns the build, storage, media helpers, auxiliary targets and device test plan. `Claude 20%/Contracts/Contracts.swift` is the current shared baseline. Use additive service interfaces within the owning directory. If a shared contract needs a change, agree the shape with Claude before consumers wire it. Each owner can implement and verify against fixtures or a test service while the adjacent piece is in flight. Merge providers/helpers before dependent UI wiring.

### Round 1 — Sign in, browse, play, verify a real library

| Owner | Files and self-contained task | Acceptance |
| --- | --- | --- |
| Codex | `Core/ProviderPage.swift`, `Core/ProviderSession.swift`, `Core/SpotifyWebSession.swift`, `Core/Catalog.swift`, `Core/AstralCoreService.swift` and Core tests. Preserve the desktop Spotify page behavior and expose actionable sign-in/play failures. Stabilize Spotify restore, catalog reads and playback. Add a first authenticated library slice for saved albums/playlists and Liked Songs, plus one explicit like/unlike operation. Expose read/write capability, pagination and error states through Core-owned interfaces. | Fixtures cover success, empty results, expiration/retry and a failed mutation. Old requests cannot publish into a different session. Live search can open an album/playlist and start a track. A confirmed like survives reload through the provider. |
| Agy1 | `UI/App/AstralApp.swift`, `UI/State/{SessionStore,CatalogStore,PlaybackStore}.swift`, `UI/Screens/{OnboardingView,ProviderSignInSheetView,HomeView,SearchView,LibraryView,DetailPlaceholderViews}.swift` and `UI/Player/**` as needed. Wire the first-run and restore states, replace ambiguous timeout copy with the actual failure, and connect library/like to the Core interfaces. Keep the existing live search-backed Home usable while personal shelves land in Round 2. | Fresh install reaches Home after sign-in. Search → album or playlist → play opens Now Playing, with pause, seek and next. Library shows provider entries, opens a playlist, confirms save/un-save or shows an error, and clears on sign-out. Loading, empty, unsupported and retry states are distinguishable. Release UI shows no sample entries. |
| Agy2 | `Data/Build/project.yml`, `Data/Build/ios-unsigned-ipa.yml`, `Data/Docs/TEST-PLAN.md` and `Data/Storage/**` if needed. Produce an installable signed test build using the existing pipeline and authorized signing setup. Document and run or coordinate the smoke matrix. Verify app-target inclusion and preserve account isolation for app-owned persisted data. | Record build, device model, OS and outcome for the original iOS 15 phone class, a current iPhone and an iPad. Run clean Spotify sign-in, retry, cancel, relaunch/restore, browse, play/pause/seek/next, lock/unlock, library refresh and sign-out. Smoke YouTube Music independently. Log sign-in and audio separately, especially below iOS 17.1. Add an iPad navigation/resize pass and phone regression. |

Round 1 closes when the Spotify sign-in → browse → playback → provider library path passes on hardware and the outcome on the original iOS 15 class is recorded. If older WebKit signs in but cannot play, record the affected OS range and the resulting support decision before claiming playback support there. Simulator smoke covers launch and integration.

### Rounds 2–5

| Round | Codex | Agy1 | Agy2 |
| --- | --- | --- | --- |
| 2 — Everyday catalog and library | Add personal Home, category and artist routes, and mixed Spotify/YouTube search with deduplication and source-aware playback. Add collection paging, library and playlist writes, and queue modes and restore. | Wire real shelves, search types/labels/history/voice entry, library organization, playlist editing and queue gestures. Apply the Squared dock and wide-player updates. Verify resize and compact fallback. | Persist recent searches, history and local playlists. Connect the account-scoped storage and outbox, then verify migration and retry behavior. |
| 3 — Playback depth, lyrics and offline | Add podcast and radio catalog/playback, source selection/quality, authorized local handoff and recovery. Carry forward native reporting isolation wherever reporting is introduced. | Add download/local-file surfaces, podcast and radio routes, lyric tools, media/credits, EQ and transition surfaces, and playback settings. Apply wide lyric backdrop and visual cadence. | Wire download jobs, crypto/cache, offline index, file imports, history/recap, lyrics providers/cache/import, SponsorBlock and audio DSP/AutoMix/FLAC into the target as applicable. Own visual preference persistence. |
| 4 — Social and devices | Add the Jam lifecycle and shared queue, and Connect discovery and transfer with shared state and stale-result protection. Add profiles and Friend Activity. Assess LAN/Sonos, Cast and Soloist. | Jam and device UI, links/QR, profiles and activity. Wire playback/output errors and source diagnostics. | Nearby invitation interoperability, Pass transfer and device QA. Scope CarPlay after Apple approval and watchOS only as a companion target. |
| 5 — Customization and release | Connect extension feed and playback hooks at Core entry points, finish outstanding provider features and regression checks. | Add the remaining Looks, appearance options and Modules. Wire extension/theme surfaces, system links, About, licences, What's New and Logbook. | Extension installation/runtime policy and theme lifecycle, widget/distribution work and release checks. Keep hardware or entitlement outcomes explicit in the parity report. |

## Added 2026-12-15: in-app update notice (replaces the APK updater)
On launch, read a small public JSON file (latest version, build, download link) and show a banner or dialog if newer. No token in the app (Astral-iOS is private). Hosting location: waiting on the person. Client code goes in the next UI round; it stays silent if the file is unreachable.
