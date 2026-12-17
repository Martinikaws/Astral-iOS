# Astral for iOS — `sol-b 25%` UI Layer

> **Status: Uncompiled locally on Windows** — Local edits on Windows are not compiled here (there is no local macOS/Xcode/Swift toolchain); compilation and CI checks run only in macOS CI. Individual `.swift` files retain their `// Unbuilt: not yet compiled with Xcode / swiftc on macOS.` header banner.

This folder contains the iOS 15.0+ SwiftUI UI layer (`sol-b 25%`) for Astral for iOS across **27 `.swift` files**. It wires the app shell, Looks, catalog browsing, search, playback, queue, podcasts, and word-synced lyrics to live core (`AstralCoreService`) and lyrics (`LyricsProviderChain`) services via `Contracts.swift`, while retaining mock catalogs and timelines for SwiftUI previews, tests, and `#if DEBUG` offline preview mode.

## Directory Structure (27 `.swift` Files)

```text
sol-b 25%/
├── README.md
└── UI/
    ├── App/
    │   └── AstralApp.swift                      # App entry point, RootFlowView, store lifecycle & core wiring
    ├── Components/
    │   ├── AstralArtworkView.swift              # AsyncImage artwork view with gradient + SF Symbol fallback
    │   ├── CompatibilityHelpers.swift           # iOS 15.0+ stack NavigationView host, modal nav wrapper & #available(iOS 16.0, *) helpers
    │   └── PlaybackErrorBanner.swift            # Dismissible inline playback error banner
    ├── Lyrics/
    │   ├── WordSyncedLyricsProtocol.swift       # Timeline protocol, LiveLyricsTimelineProvider, MockLyricsTimelineProvider
    │   └── WordSyncedLyricsView.swift           # Word-synced lyrics display with active-line/word highlight & seek
    ├── Models/
    │   ├── MockModels.swift                     # Canonical UI models & MockCatalog (previews, tests, DEBUG offline mode)
    │   └── PodcastModels.swift                  # Podcast episode/show models & MockPodcastCatalog
    ├── Navigation/
    │   ├── MainShellView.swift                  # 3-tab AstralNavigationHost (iOS 15+ stack NavigationView) shell, tab-reselect pop/scroll, mini-player inset
    │   └── SquaredFloatingChrome.swift          # Squared Look floating glass tab bar & 3-stage drag-to-expand player chrome
    ├── Player/
    │   ├── MiniPlayerBar.swift                  # Persistent mini-player bar above tabs
    │   ├── NowPlayingSheetView.swift            # Full-screen Now Playing controls, scrubber, reorderable Queue & Lyrics sheets
    │   └── PodcastPlayerView.swift              # Podcast player variant (skip ±15s, speed selector, sleep timer, episode notes)
    ├── Screens/
    │   ├── DetailPlaceholderViews.swift         # TrackRowView + Collection, Artist, Category, Simple detail views
    │   ├── HomeView.swift                       # Greeting, filter chips, shortcuts grid, horizontal shelves
    │   ├── LibraryView.swift                    # Filter chips, Quick Access links, collection entries
    │   ├── OnboardingView.swift                 # Provider sign-in launcher (WebKit sheet) & DEBUG offline entry
    │   ├── ProviderSignInSheetView.swift        # WKWebView UIViewRepresentable sign-in sheet for Spotify / YouTube Music
    │   ├── SearchView.swift                     # Debounced .searchable bar, browse category grid, track & catalog results
    │   └── SettingsView.swift                   # Account, Appearance & Look picker, Playback placeholders, About
    ├── State/
    │   ├── AppState.swift                       # AppTab, AppRoute, AppRouter ([AppRoute] stacks, tab-reselect pop-to-root & scroll-to-top)
    │   ├── CatalogStore.swift                   # Live AstralCoreService home/search/detail catalog store + mock fallback
    │   ├── PlaybackStore.swift                  # Live AstralCoreService playback, queue reordering, likes & history store
    │   └── SessionStore.swift                   # Live AstralCoreService provider session, sign-in & sign-out lifecycle
    └── Theme/
        ├── AstralLook.swift                     # AstralLookID, AstralLookTokens (Basic, Starry Night, Squared), LookStore
        ├── SquaredAmbientBackdropView.swift     # Artwork-driven ambient gradient backdrop for the Squared Look
        └── StarryNightBackdropView.swift        # Animated starfield Canvas/TimelineView (Reduce Motion aware) + chrome helpers
```

## Live Core & Lyrics Wiring

- **Core & Contracts**: `SessionStore`, `CatalogStore`, and `PlaybackStore` bind directly to `AstralCoreService` and shared models defined in `Contracts.swift`, handling provider `WKWebView` sign-in (`open.spotify.com` / `music.youtube.com`), home shelves, debounced catalog search, collection/artist/category loading, and playback controls.
- **Word-Synced Lyrics**: `LiveLyricsTimelineProvider` fetches real timed lyrics through `LyricsProviderChain.fullChain()`.
- **Mock / Offline Scope**: `MockCatalog`, `MockPodcastCatalog`, and `MockLyricsTimelineProvider` are used only for SwiftUI previews, unit/UI tests, and `#if DEBUG` offline preview mode (when no live provider is connected).

## Active Looks

All three Looks are active and switchable live from **Settings → Appearance & Look**:

- **Astral Basic** (`.basic`): Deep midnight blue surfaces (`#0A1422`, `#152238`, `#1D2E4A`) with warm starlight accents (`#FFF3C4`).
- **Starry Night** (`.starryNight`): Animated night-sky starfield (`Canvas` + `TimelineView`, static under Reduce Motion), translucent navy veil and cards, faint gold hairlines, and light airy titles.
- **Squared** (`.squared`): Floating glass tab bar (`SquaredFloatingChrome`), artwork-driven ambient backdrop (`SquaredAmbientBackdropView`), and a 3-stage drag-to-expand player presentation.

## Key UI & Accessibility Features

- **Navigation & Queue**: Tab-reselect pops the active tab's array-backed `[AppRoute]` stack (`AstralNavigationHost`) to root or scrolls to the top when already at root; queue reordering uses occurrence-unique row identities so duplicate tracks in a queue reorder safely.
- **Player & Media**: Music `NowPlayingSheetView`, dedicated `PodcastPlayerView` variant, inline `PlaybackErrorBanner`, and `WordSyncedLyricsView`.
- **Accessibility**:
  - Explicit VoiceOver labels, hints, header/selected traits, combined container elements, and custom `.accessibilityAction(named: Text(...))` (iOS 14.0+) actions on track/queue rows.
  - Minimum 44pt×44pt hit targets across interactive buttons and controls.
  - Dynamic Type layouts adapting through AX1–AX5 accessibility sizes (single-column grids, stacked rows/actions, unwrapped multiline text with `.fixedSize(horizontal: false, vertical: true)`).
  - Respects `@Environment(\.accessibilityReduceMotion)` (static backdrops, non-animated scroll/state transitions) and `@Environment(\.accessibilityReduceTransparency)` (solid/higher-contrast surfaces and text opacities).

## iOS 15.0+ & Build Constraints

- **Deployment target**: iOS 15.0+ (Swift 5.9).
- **Guarded iOS 16+ modifiers**: iOS 16-only modifiers (`toolbarColorScheme`, `toolbarBackground`, `presentationDetents`, `presentationDragIndicator`, `scrollContentBackground`, `scrollDismissesKeyboard`) are centralized in `UI/Components/CompatibilityHelpers.swift` behind `if #available(iOS 16.0, *)`, keeping full behavior on iOS 16+ while compiling for iOS 15.0.
- **iOS 15+ stack navigation**: Navigation uses plain `[AppRoute]` arrays in `AppRouter` with `NavigationView` (`.navigationViewStyle(.stack)`) and recursive programmatic `NavigationLink(destination:isActive:label:)` in `AstralNavigationHost` and `AstralModalNavigationView`.
- **Text styling**: `astralTitleStyle(tokens:)` is on `extension Text` (using iOS 13+ `Text.fontWeight` / `Text.tracking`), and `PodcastPlayerView` calls `.tracking(0.8)` directly on `Text`.
- **No iOS 17-only APIs**: Uses `ObservableObject` / `@EnvironmentObject` / `@Published`, single-argument `.onChange(of:)`, and standard iOS 15+ SwiftUI / WebKit APIs. Avoids `@Observable`, two-argument `.onChange`, `ContentUnavailableView`, `.topBarTrailing`, and `toolbarBackgroundVisibility`.
- **Build environment**: Changes made on Windows are uncompiled locally (no Mac/Swift compiler is available here); full compilation and verification must run in macOS CI.

## Notes

- **2026-12-14 — Agy1 iOS 15.0 compatibility pass**:
  - Migrated the `sol-b 25%` UI layer from iOS 16.0+ to iOS 15.0+ across 1 new file (`UI/Components/CompatibilityHelpers.swift`) and 12 modified Swift files (`AppState`, `MainShellView`, `SquaredFloatingChrome`, `NowPlayingSheetView`, `PodcastPlayerView`, `DetailPlaceholderViews`, `HomeView`, `LibraryView`, `SearchView`, `SettingsView`, `ProviderSignInSheetView`, `StarryNightBackdropView`).
  - **`NowPlayingSheetView` (`NowPlayingQueueSheet`) & `ProviderSignInSheetView` toolbars**: Moved the conditional `if !playback.queue.isEmpty` inside `ToolbarItem(placement: .navigationBarLeading)` (avoiding iOS 16+ `ToolbarContentBuilder.buildOptional`) and split leading/trailing items into separate single-item `.toolbar` modifiers to eliminate `'ambiguous use of toolbar(content:)'` on iOS 15.0.
  - **Audit & macOS CI verification**: All 27 `.swift` files were audited for additional iOS 16-only APIs with none left unguarded. Because no Mac/Swift compiler is available locally on Windows, these changes are uncompiled here and should be verified in macOS CI and against current Apple docs for:
    1. Runtime stack push, pop, and pop-to-root behavior of `AstralNavigationHost` on iOS 15 and iOS 16+.
    2. Merged rendering of dual `.toolbar` modifiers with `.navigationBarLeading` + `.navigationBarTrailing` in `NowPlayingQueueSheet` and `ProviderSignInSheetView`.
    3. `WKWebsiteDataStore.removeData(ofTypes:modifiedSince:)` `async` overload availability on iOS 15.

## License

GPL-3.0 (matching the Astral project license).
