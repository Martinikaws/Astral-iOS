# Astral iOS Port — CarPlay Design Note (Post-v1 Stretch Goal)

> **Status:** Design note only (**unbuilt**, no CarPlay code added to any folder). CarPlay is **out of scope for v1** (per Decisions) and is **blocked on Apple entitlement approval** plus reliable background/headless native audio playback.
>
> **API verification policy:** Core CarPlay symbols verified against Apple Developer Documentation are noted explicitly; any method signature, property, constant, or behavioral detail not directly confirmed is marked **`verify in current Apple docs`**.

---

## 1. Entitlement & Sideloading Reality (Hard Blocker)

Apple restricts CarPlay to approved apps. A music/audio app requires the **`com.apple.developer.carplay-audio`** entitlement, which **cannot be self-enabled in Xcode**.

### What Apple Approval Requires
1. A **paid Apple Developer Program account** ($99/year). Account Holder / Admin submits a manual request at Apple's CarPlay request portal (`https://developer.apple.com/contact/carplay/`), selecting the **Audio** category and describing the app's purpose and template UI.
2. **Manual Apple review:** Apple reviews each request manually (typically days to weeks) and may reject apps that do not meet CarPlay App Programming Guide rules or lack a legitimate App Store / distribution rationale.
3. **Provisioning tie-in:** Once approved, Apple enables the CarPlay Audio capability on the requesting team's Developer Portal. It must be enabled on an **explicit App ID**, baked into regenerated **provisioning profiles**, and declared in the target's `.entitlements` file (`com.apple.developer.carplay-audio` = `true`).

### What This Means for Sideloading (AltStore / Sideloadly)
- **Free Apple IDs ("Personal Team") CANNOT obtain or sign `com.apple.developer.carplay-audio`.** Neither AltStore nor Sideloadly can grant a restricted Apple entitlement; attempting to sign an `.ipa` containing `com.apple.developer.carplay-audio` with a free Apple ID will fail signing or strip the entitlement, and iOS will **not** display Astral on a vehicle's CarPlay screen.
- **Unsigned `.ipa` distribution:** Because `com.apple.developer.carplay-audio` is bound to an approved team's provisioning profile, an unsigned `.ipa` sideloaded by an end user with their own free Apple ID will **not** have CarPlay on a physical car head unit. Only builds signed by an Apple-approved paid developer account (e.g., via TestFlight, App Store, or Ad Hoc/Development profile from that approved team) will appear in real CarPlay.
- **Local simulator testing (macOS only):** While waiting for (or without) approval, developers on macOS can prototype and test CarPlay templates in Xcode's **CarPlay Simulator** (external display window; *verify exact Xcode Simulator menu path and whether a mock/unsigned entitlement works in Simulator in current Apple docs*).

---

## 2. Architectural Prerequisite Specific to Astral

CarPlay frequently launches an audio app **headlessly in the background** while the iPhone screen is locked (when the driver taps Astral on the car dashboard or presses Play).

- **v1 limitation:** Astral's v1 provider playback (`SpotifyWebSession` / `YouTubeMusicSession`) plays audio through an embedded `WKWebView` page player, which does **not** guarantee background continuation or headless lock-screen startup on iOS.
- **Consequence for CarPlay:** Even with the entitlement approved, CarPlay playback will only be dependable for **native `AVPlayer` audio** (`SingleTrackPlayer` / `AstralCoreService.play(_:authorizedURL:)` — e.g., offline downloaded tracks or a future provider-authorized native stream). CarPlay should therefore be sequenced **after** native offline/authorized playback is wired, and must degrade gracefully when the user is signed out or only web playback is available (showing a clear message to open Astral on iPhone).

---

## 3. App Target, `Info.plist`, and Entitlements Changes

When CarPlay is later enabled (in a CarPlay-enabled build configuration or target variant, so free-account unsigned `.ipa` builds do not include an unsignable entitlement):

1. **Framework dependency (`Build/project.yml`):**
   - Link `CarPlay.framework` (`- sdk: CarPlay.framework`).
2. **Entitlements file (e.g. `Astral.entitlements`, separate from unsigned free-sideload config):**
   ```xml
   <key>com.apple.developer.carplay-audio</key>
   <true/>
   ```
3. **`Info.plist` keys:**
   - Keep `UIBackgroundModes: [audio]` (already present in `sol-c 25%/Build/project.yml`).
   - Add `UIApplicationSceneManifest` with `UIApplicationSupportsMultipleScenes: true` and `UISceneConfigurations`:
     - `CPTemplateApplicationSceneSessionRoleApplication` containing:
       - `UISceneClassName`: `CPTemplateApplicationScene`
       - `UISceneConfigurationName`: e.g. `CarPlay Configuration`
       - `UISceneDelegateClassName`: `$(PRODUCT_MODULE_NAME).CarPlaySceneDelegate`
     - `UIWindowSceneSessionRoleApplication` for the iPhone/iPad scene.
     - **Important SwiftUI lifecycle note:** `AstralApp` currently uses the SwiftUI `@main struct AstralApp: App` lifecycle (`WindowGroup`). Mixing a SwiftUI `App` entry point with an explicit `UIApplicationSceneManifest` in `Info.plist` (or supplying a `UIApplicationDelegateAdaptor` returning a `UISceneConfiguration` in `application(_:configurationForConnecting:options:)` — *verify exact delegate method & SwiftUI interaction in current Apple docs*) has subtle iOS 16 behavior — **verify exact SwiftUI `App` + `CPTemplateApplicationSceneDelegate` registration pattern in current Apple docs** before implementing.

---

## 4. Template Hierarchy Design (Browse & Now Playing)

CarPlay audio apps are **strictly template-driven** (no arbitrary SwiftUI/UIKit views on the car display). All UI is constructed via `CarPlay.framework` templates managed by a `CPInterfaceController` handed to a `@MainActor` `CarPlaySceneDelegate` conforming to `CPTemplateApplicationSceneDelegate`.

### 4.1 Scene Lifecycle & Shared Core Ownership
- **Single shared core:** Both the phone UI (`AstralApp`) and `CarPlaySceneDelegate` must observe the **same** `@MainActor` app container (`SessionStore`, `CatalogStore`, `PlaybackStore`, `AstralCoreService`, and `LocalPlaylistsStore` / `OfflineTrackStore`) so starting a track on CarPlay updates the phone UI and vice versa.
- **Connect:** `templateApplicationScene(_:didConnect:)` receives `CPInterfaceController`, stores it weakly/strongly for the scene lifetime, configures `CPNowPlayingTemplate.shared`, and calls `setRootTemplate(_:animated:completion:)` with the root `CPTabBarTemplate`.
- **Disconnect:** `templateApplicationScene(_:didDisconnectInterfaceController:)` *(verify exact method signature in current Apple docs)* tears down Combine/state observers and releases the `CPInterfaceController` reference without stopping active audio playback.

### 4.2 Root Navigation: `CPTabBarTemplate`
Keep root tabs within `CPTabBarTemplate.maximumTabCount` (Apple enforces a strict runtime cap — typically 4 tabs for audio apps; exceeding `maximumTabCount` throws an exception). Recommended 3–4 tabs:

| Tab | Template | Data Source | Behavior |
|---|---|---|---|
| **Home / Explore** | `CPListTemplate` | `CatalogStore.shelves` (albums/playlists) or offline-safe picks | Grouped into `CPListSection`s using `CPListItem` rows (or `CPListImageRowItem` for compact horizontal cover rows — *verify iOS 16 `CPListImageRowItem` initializer & element subclasses in current Apple docs*). Tapping a collection loads tracks via `CatalogService.browse(_:)` and pushes a track `CPListTemplate`. |
| **Library** | `CPListTemplate` | `LocalPlaylistsStore`, `OfflineTrackStore` (native-playable offline tracks), Liked Songs, Recently Played | Prioritizes locally cached / offline tracks that play natively through `SingleTrackPlayer` (`AVPlayer`), plus Liked Songs and Recently Played lists. |
| **Now Playing** *(optional tab vs pushed)* | `CPNowPlayingTemplate.shared` | Driven automatically by `MPNowPlayingInfoCenter.default()` and `MPRemoteCommandCenter.shared()` | Displays current track metadata, artwork, elapsed time, and transport controls. *(Verify in current Apple docs whether audio apps should include `CPNowPlayingTemplate.shared` as a tab, rely on the system Now Playing bar button, or push it via `CPInterfaceController.pushTemplate(_:animated:completion:)` while guarding against pushing it when already top-most.)* |

*Note on Search:* CarPlay intentionally restricts free-text keyboard input while driving (and `CPSearchTemplate` is only allowed for certain categories — **verify in current Apple docs** whether `CPSearchTemplate` is permitted for `com.apple.developer.carplay-audio` apps or if voice/Siri `INPlayMediaIntent` *(verify in current Apple docs)* is required instead).

### 4.3 Browse & Drill-Down Flow (`CPListTemplate`)
- **Signed-out state:** If `SessionStore.authStage != .signedIn` and no offline tracks exist, show a single `CPListTemplate` empty state (`emptyViewTitleVariants` / `emptyViewSubtitleVariants` — *verify exact property names in current Apple docs*) instructing the driver to sign in on iPhone (never present a `WKWebView` login screen on CarPlay).
- **Item limits:** CarPlay enforces maximum list section/item counts (`CPListTemplate.maximumSectionCount` / `CPListTemplate.maximumItemCount` — *verify exact static property names in current Apple docs*) and a shallow template stack depth (typically max 5 templates). Always slice catalog arrays to the runtime limit before constructing `CPListSection`s.
- **Row selection:** Each `CPListItem` sets a `handler` closure (`item.handler = { item, completion in ... }` — *verify exact closure signature and `@MainActor` isolation in current Apple docs*):
  - **Collection item (album/playlist):** Calls `CatalogService.browse(_:)`, builds a child `CPListTemplate` of track `CPListItem`s, pushes it via `CPInterfaceController.pushTemplate(_:animated:completion:)` *(verify async overload availability on iOS 16 in current Apple docs)*, then invokes `completion()`.
  - **Track item:** Calls `PlaybackStore.play(track, queue: tracks)` (or `AstralCoreService.play(_:startingAt:)`), shows the playing indicator (`isPlaying` on `CPListItem` — *verify exact property name in current Apple docs*), presents/pushes `CPNowPlayingTemplate.shared` if not already visible, and invokes `completion()`.
- **Artwork:** Downscale artwork `UIImage` to CarPlay's `CPListItem.maximumImageSize` *(verify exact property name in current Apple docs)* before assigning so CarPlay does not drop oversized images or consume excess memory.

### 4.4 Now Playing Template (`CPNowPlayingTemplate.shared`)
`CPNowPlayingTemplate.shared` is a system-managed singleton that automatically mirrors `MPNowPlayingInfoCenter.default().nowPlayingInfo` and `MPRemoteCommandCenter.shared()` — which **`sol-a 25%/Core/NowPlayingControls.swift` already drives**.

- **Metadata & artwork:** Extend `NowPlayingControls.publish(...)` (post-v1, once `CatalogSong` gains `artworkURL`) to populate `MPMediaItemPropertyArtwork` (`MPMediaItemArtwork`, *verify exact initializer and sizing guidance in current Apple docs*) in addition to title, artist, duration, elapsed time, playback rate, queue index, and queue count.
- **Up Next Queue:**
  - Set `CPNowPlayingTemplate.shared.isUpNextButtonEnabled = true` and customize `upNextTitle` *(verify exact property name in current Apple docs)* when `queue.entries.count > 1`.
  - Register a `CPNowPlayingTemplateObserver` (`add(_:)` / `remove(_:)` — *verify exact method names in current Apple docs*) implementing `nowPlayingTemplateUpNextButtonTapped(_:)` to push a `CPListTemplate` listing `AstralCoreService.queue.entries` (tapping a row calls `core.select(at: index)`).
- **Optional Now Playing action buttons:**
  - Use `CPNowPlayingTemplate.shared.updateNowPlayingButtons(_:)` *(verify exact method signature in current Apple docs)* with standard CarPlay buttons such as `CPNowPlayingPlaybackRateButton` (for podcasts), `CPNowPlayingShuffleButton`, `CPNowPlayingRepeatButton`, or `CPNowPlayingImageButton` (e.g., Like/Heart) — *verify each button class name, initializer, and iOS 16 availability in current Apple docs*.
  - Hide or disable buttons while `PlaybackSnapshot.isAd == true`.
- **Album/Artist button:** Optionally set `isAlbumArtistButtonEnabled` *(verify exact property name and `nowPlayingTemplateAlbumArtistButtonTapped(_:)` delegate method in current Apple docs)* once album/artist detail browsing exists in Core.

---

## 5. Summary of Preconditions Before Writing Any CarPlay Code

1. **Paid Apple Developer Program enrollment** and **approved `com.apple.developer.carplay-audio` entitlement** from Apple (keep a separate XcodeGen target/config without CarPlay entitlements for free-ID unsigned `.ipa` sideloading).
2. **Reliable native background audio** (offline encrypted tracks via `OfflineTrackStore` + `SingleTrackPlayer`, or a future provider-authorized native stream) so CarPlay works when the iPhone is locked.
3. **Shared app-level state container** accessible from both `AstralApp` and `CarPlaySceneDelegate`, plus `NowPlayingControls` artwork (`MPMediaItemArtwork`) and explicit `MPRemoteCommand.isEnabled` updates.
4. **Verification in current Apple docs** for every CarPlay symbol marked above and testing in Xcode's CarPlay Simulator on macOS before testing in a vehicle.
