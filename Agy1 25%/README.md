# Astral for iOS — `Agy1 25%` UI Skeleton

> **Status: Unbuilt** — Authored on Windows and **not yet compiled with Xcode / `swiftc` on macOS**. Every `.swift` file carries an explicit `// Unbuilt: not yet compiled with Xcode / swiftc on macOS.` banner at the top.

This folder contains the iOS 16.0+ SwiftUI UI layer (the `Agy1 25%` milestone) for the Astral iOS rewrite. It provides a navigable end-to-end shell backed by local mock data (`MockCatalog`) and `@EnvironmentObject` state stores (`AppRouter`, `SessionStore`, `PlaybackStore`, `LookStore`), styled with the active **Astral Basic** and **Starry Night** Looks, reusable `AsyncImage`-based artwork views, a `WKWebView` provider sign-in sheet, and explicit accessibility labels across interactive controls.

## Directory Structure

```text
Agy1 25%/
├── README.md
└── UI/
    ├── App/
    │   └── AstralApp.swift                 # App entry point, explicit @StateObject init, RootFlowView
    ├── Components/
    │   └── AstralArtworkView.swift         # AsyncImage artwork view with gradient + SF Symbol fallback
    ├── Models/
    │   └── MockModels.swift                # Canonical mock models (optional artworkURL) & MockCatalog
    ├── State/
    │   └── AppState.swift                  # AppTab, AppRoute, AppRouter, SessionStore, PlaybackStore
    ├── Theme/
    │   ├── AstralLook.swift                # AstralLookID, AstralLookTokens (Basic & Starry Night), LookStore
    │   └── StarryNightBackdropView.swift   # Animated starfield Canvas/TimelineView (Reduce Motion aware) + chrome helpers
    ├── Navigation/
    │   └── MainShellView.swift             # 3-tab NavigationStack shell, iOS 16 toolbarBackground, MiniPlayerBar inset
    ├── Player/
    │   ├── MiniPlayerBar.swift             # Persistent mini-player bar above tabs
    │   └── NowPlayingSheetView.swift       # Full-screen Now Playing controls, scrubber, Queue & Lyrics sheets
    └── Screens/
        ├── OnboardingView.swift            # Provider sign-in launcher (WebKit sheet) / offline welcome flow
        ├── ProviderSignInSheetView.swift   # WKWebView UIViewRepresentable sign-in sheet for Spotify / YouTube Music
        ├── HomeView.swift                  # Greeting, filter chips, 2-col shortcuts, horizontal shelves
        ├── SearchView.swift                # .searchable bar, browse category grid, track & catalog results
        ├── LibraryView.swift               # Filter chips, Quick Access links, filtered collection entries
        ├── DetailPlaceholderViews.swift    # TrackRowView + Collection, Artist, Category, Simple detail views
        └── SettingsView.swift              # Account, Appearance & Look picker, Playback placeholders, About
```

## iOS 16.0+ SwiftUI & WebKit Assumptions

- **Deployment target**: iOS 16.0+ (confirmed in project decisions).
- **Verified iOS 16.0+ APIs only**: Uses `NavigationStack`, `NavigationPath`, `ObservableObject` / `@EnvironmentObject` / `@Published` (with explicit `import Combine`), `AsyncImage` / `AsyncImagePhase`, `TimelineView(.animation(minimumInterval:paused:))`, `Canvas`, `UIViewRepresentable` wrapping `WKWebView` (`WKWebsiteDataStore.default()`, `WKNavigationDelegate` async `decidePolicyFor`, `WKUIDelegate`), `.toolbarBackground(_:for:)`, `.toolbarColorScheme(.dark, for:)`, `.presentationDetents([.medium, .large])`, `.scrollContentBackground(.hidden)`, `.fontWeight(_:)`, `.tracking(_:)`, and `URL.host(percentEncoded: false)`.
- **No iOS 17-only APIs**: Deliberately avoids `@Observable`, `.topBarTrailing`, `ContentUnavailableView`, `toolbarBackgroundVisibility`, and iOS 17 `onChange` overloads.
- **Accessibility**: Interactive controls declare explicit `.accessibilityLabel(...)` (and `.accessibilityHint(...)` / `.accessibilityAddTraits(.isSelected)` where appropriate); decorative SF Symbols, artwork, and the starfield backdrop are `.accessibilityHidden(true)`. The Starry Night starfield respects `@Environment(\.accessibilityReduceMotion)` by pausing `TimelineView`, rendering static stars at midpoint opacity, and omitting shooting stars.
- **Mock data mode**: All catalog shelves, search queries, library lists, accounts, and playback state remain bound to local mock types (`MockCatalog` and `PlaybackStore`) until Claude's `Contracts/` folder is wired. `ProviderSignInSheetView` presents the real provider web URL (`open.spotify.com` / `music.youtube.com`) in `WKWebView` using `WKWebsiteDataStore.default()` while completing V1 mock session handoff.

## Looks System

- **Astral Basic** (`.basic`): Active — deep midnight blue surfaces (`#0A1422`, `#152238`, `#1D2E4A`) with warm starlight accents (`#FFF3C4`).
- **Starry Night** (`.starryNight`): Active — animated night-sky starfield (`#000000` -> `#142B44`, 55 twinkling stars + 3 periodic shooting stars, static under Reduce Motion), translucent navy veil, translucent navy cards (`#152238` @ 85%), faint gold hairline (`#FFF3C4` @ 16%), and light airy titles (`.light` weight, `0.6pt` tracking).
- **Squared** (`.squared`): Stubbed in Settings as **Coming next** (not yet started).

## Next Planned Milestones

1. **macOS / Xcode Verification**: Compile all 16 Swift files in GitHub Actions on macOS runners, verify Swift 5.9/6 diagnostics, live `WKWebView` sign-in cookie persistence, VoiceOver focus order, and Dynamic Type behavior.
2. **Contracts & Core Wiring**: Adopt Claude's `Contracts/` module and connect real catalog/session/playback (`Codex 30%`) and persistence/lyrics (`Agy2 25%`).
3. **Squared Look**: Implement the **Squared** Look (floating glass chrome, ambient artwork backdrop, multi-stage player) behind `LookStore`.

## License

GPL-3.0 (matching the Astral project license).
