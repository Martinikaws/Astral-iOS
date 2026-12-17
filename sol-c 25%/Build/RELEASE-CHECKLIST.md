# Astral iOS — Release Preflight Checklist (Unsigned Sideloaded `.ipa`)

Run every item below before sharing an `Astral-unsigned.ipa` release build.

## 1. Build & Packaging (`sol-c 25%/Build/project.yml` & `ios-unsigned-ipa.yml`)
- [ ] **Bundle ID finalized:** Replace `com.example.astral` with the permanent reverse-DNS bundle ID (`PRODUCT_BUNDLE_IDENTIFIER` and `options.bundleIdPrefix`). Never change it after users install, or in-place 7-day re-signing will break data preservation.
- [ ] **Version & Build bumped:** Update `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml`.
- [ ] **Diagnostics flag reviewed:** Confirm whether `ASTRAL_ENABLE_DIAGNOSTICS` in `SWIFT_ACTIVE_COMPILATION_CONDITIONS` should remain enabled (pre-release QA builds) or be removed (public Release).
- [ ] **Zero paid-only entitlements:** Confirm `project.yml` has **no** App Groups (`com.apple.security.application-groups`), **no** CarPlay (`com.apple.developer.carplay-audio`), **no** Push Notifications (`aps-environment`), and **no** embedded `.appex` (WidgetKit/Watch) targets so free Apple IDs can sideload via AltStore and Sideloadly without errors.
- [ ] **Unsigned verification:** Confirm `ios-unsigned-ipa.yml` strips `Payload/Astral.app/_CodeSignature` and records the `shasum -a 256` digest of `Astral-unsigned.ipa`.
- [ ] **App Icon verified:** Confirm `Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png` is final artwork (opaque RGB, no alpha channel) and compiles cleanly via `actool`.

## 2. Privacy, Backup Exclusions & Credentials
- [ ] **Zero real credentials or tokens:** Confirm no Spotify/Google/GitHub tokens, cookies, or private repo URLs exist anywhere in source or `Info.plist`.
- [ ] **Opt-in permission strings only:** `NSBluetoothAlwaysUsageDescription`, `NSLocalNetworkUsageDescription`, `NSCameraUsageDescription`, `NSSpeechRecognitionUsageDescription`, and `NSMicrophoneUsageDescription` are present, and **none** trigger a system prompt on cold launch.
- [ ] **Backup exclusions verified:**
  - `offline/`, `offline-accounts/`, and `local_audio/` are marked `isExcludedFromBackup = true` (`SafeFileStore.swift`).
  - `KeychainSecretStore` uses `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` (never synced to iCloud Keychain or unencrypted backups).
  - `WKWebsiteDataStore.default()` login cookies are cleared on Sign Out (`SessionStore.swift`).
  - `DiagnosticArchiveBuilder` / `LogRedactor` redacts cookies, Bearer tokens, `SAPISID`, and Pass secrets before export.

## 3. Release UI & Sideload Honesty
- [ ] **Zero sample data in Release:** Launch a `Release` build (not `DEBUG`) and verify no offline preview button, mock tracks, mock library rows, or placeholder podcasts appear.
- [ ] **Hidden unsupported controls:** Confirm Home-screen widget (`SideloadDistributionCapabilities.supportsHomeScreenWidget == false`), CarPlay, watchOS, and unauthorized provider full-track download buttons are hidden.
- [ ] **Update notice default OFF:** Confirm `ReleaseUpdateConfig.disabledByDefault` (`manifestURL == nil`) is active until the project publishes a public `ios-version.json` URL; confirm zero launch-time update network requests while disabled.

## 4. CI & Hardware Sign-Off
- [ ] **SwiftPM suites green:** `sol-a 25%`, `sol-b 25%`, and `sol-c 25%` (`Agy2Tests`, including `ExtensionPolicyAndThemeTests` and `ReleaseUpdateCheckerTests`) pass on macOS CI.
- [ ] **App build green:** `xcodebuild` succeeds for both `Debug` and `Release` (`iphoneos`, iOS 15.0 deployment target).
- [ ] **Hardware QA completed:** Record real device results in `sol-c 25%/Docs/DEVICE-QA.md` for iOS 15 iPhone, current iPhone (iOS 17.1+), iPad, and Android v1.1.13 peer. Keep hardware and entitlement outcomes explicit in `sol-a 25%/PARITY-1.1.13.md`.
