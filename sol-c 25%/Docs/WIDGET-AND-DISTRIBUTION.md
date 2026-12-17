# WidgetKit & Distribution Assessment for Unsigned Sideloaded iOS Builds

> **Status:** Round 5 engineering assessment (no Apple Developer Program paid account or public release host active yet).

---

## 1. Home-Screen Now Playing Widget (`WidgetKit`) — Why It Is Omitted in Unsigned Sideloaded Builds

Android's `NowPlayingWidget.kt` uses `AppWidgetProvider` inside the main APK process. On iOS, the platform counterpart is **WidgetKit**, which imposes four hard constraints on an unsigned `.ipa` sideloaded with a free Apple ID:

| Constraint | Impact on Unsigned / Free-Account Sideloading |
| --- | --- |
| **Separate App Extension Bundle ID** | A `WidgetKit` extension (`com.apple.widgetkit-extension`) is a separate `.appex` inside `PlugIns/` with its own Bundle ID (`<app-id>.widget`). Free Apple IDs are capped at **10 App IDs per 7 days** and **3 active apps**; adding an extension burns an extra App ID and increases signing failures. |
| **App Groups Entitlement Required** | A WidgetKit extension runs in a separate sandbox process and cannot read the main app's `UserDefaults` or `Application Support` without `com.apple.security.application-groups`. **Free Apple IDs cannot register App Group entitlements** with Apple. (AltStore injects a proprietary AltStore-only App Group workaround, which breaks Sideloadly and direct Xcode Personal Team builds; Sideloadly often strips extensions when re-signing on free accounts.) |
| **iOS 17.0+ Required for Interactive Buttons** | Astral targets **iOS 15.0+**. Interactive WidgetKit play/pause/next buttons (`AppIntent` / `Button(intent:)`) require **iOS 17.0+**. On iOS 15–16, a widget is display-only and can only open the app via `widgetURL`. |
| **Existing iOS 15+ System Counterpart** | `MPNowPlayingInfoCenter` + `MPRemoteCommandCenter` (`sol-a 25%/Core/NowPlayingControls.swift`) already provide a live Lock Screen and Control Center Now Playing card with artwork, scrubber, and transport controls on iOS 15+ using zero extra App IDs or entitlements. |

### Decision for Unsigned Sideloaded Builds
- **Do NOT embed a WidgetKit `.appex` target in `Astral-unsigned.ipa`.**
- Expose `SideloadDistributionCapabilities.supportsHomeScreenWidget == false` (in `sol-c 25%/Distribution/ReleaseUpdateChecker.swift`) and **hide** any "Home-screen widget" setting/control in the UI rather than showing a broken or placeholder option.
- **Future Paid-Account / TestFlight Path:** If Astral later builds with a paid **$99/year Apple Developer Program** account and an approved App Group (`group.<real-bundle-id>`), add a separate `AstralWidget` target in `project.yml` (display-only timeline on iOS 15–16, `AppIntent` play/pause/next gated behind `@available(iOS 17.0, *)`) reading a small JSON snapshot written by `NowPlayingControls` into the shared App Group container.

---

## 2. What Distribution Work **Is** Possible for an Unsigned Sideloaded App

1. **Reproducible Unsigned `.ipa` CI Pipeline (`sol-c 25%/Build/ios-unsigned-ipa.yml`):**
   - Builds `Release` for `iphoneos` (`generic/platform=iOS`, `CODE_SIGNING_ALLOWED=NO`), strips any stray `_CodeSignature`, packages `Payload/Astral.app` into `Astral-unsigned.ipa`, and outputs its SHA-256 checksum.
   - Works identically for **AltStore**, **Sideloadly**, and local Xcode re-signing.
   - Keeps `Info.plist` entitlements strictly free-account compatible (no App Groups, no CarPlay, no Push Notifications, no Associated Domains).
2. **In-App Update Notice (`sol-c 25%/Distribution/ReleaseUpdateChecker.swift`):**
   - Replaces Android's `AppUpdater.kt` (iOS does not allow self-installing `.ipa` files).
   - Reads a small public JSON file (`latestVersion`, `latestBuild`, `downloadURL`, `releaseNotes`, `minIOSVersion`) on launch when enabled, compares semver + build number, and lets the user open the release page in Safari to re-sideload the newer `.ipa`.
   - **Switched OFF by default** (`ReleaseUpdateConfig.disabledByDefault` has `manifestURL == nil`). Zero tokens in the app, zero network requests while off, completely silent if unreachable or malformed, and rejects non-HTTPS download URLs.
3. **Sideloading & 7-Day Re-Sign Documentation (`sol-c 25%/Build/SIDELOAD.md`):**
   - Documents AltStore and Sideloadly installation, iOS 16+ Developer Mode, 7-day Personal Team limits, and in-place re-signing to preserve `UserDefaults`, Keychain secrets, local imports, and WebKit login cookies.
4. **Release Preflight Checks (`sol-c 25%/Build/RELEASE-CHECKLIST.md` & `Docs/DEVICE-QA.md`):**
   - Verifies bundle ID stability, removal of `ASTRAL_ENABLE_DIAGNOSTICS` (or explicit consent for test builds), zero Release sample data, backup exclusions for large/sensitive directories, and hardware QA across iOS 15 iPhone, current iPhone, iPad, and Android v1.1.13 peer.

---

## 3. Other Platform Features Explicitly Out of Unsigned Sideloaded Scope

| Feature | Status | Reason & UI Rule |
| --- | --- | --- |
| **CarPlay** | Excluded | Requires Apple approval of `com.apple.developer.carplay-audio` on a paid Developer account (`sol-c 25%/Docs/CARPLAY.md`). Hide CarPlay UI. |
| **watchOS Companion** | Excluded | Requires a separate watchOS target and paired bundle ID. Hide Watch UI. |
| **APK Self-Updater / ABI Splits** | Not on iOS | Replaced by the optional in-app update notice (`ReleaseUpdateChecker`, OFF by default). |
| **Push Release Radar Notifications** | Excluded | Remote APNs requires a paid Developer account + push entitlement + server. Hide push toggle unless local-only background polling is later designed. |
