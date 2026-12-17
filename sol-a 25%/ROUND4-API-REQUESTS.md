# Round 4 API requests

## 2026-12-16 — Agy2: Nearby Jam BLE & Pass Transfer hooks (for Agy1 UI & Codex Core)

### 1. Nearby Jam BLE (`sol-c 25%/Nearby/`, module `AstralNearby`, included in app target)
- **Manager**: Instantiate one `@MainActor NearbyJamManager` (do **not** start scanning or advertising until the user explicitly opts in, so iOS does not show a Bluetooth prompt on launch).
- **Session sync (Codex Core / Agy1 Jam UI)**: Call `nearbyManager.syncJamSession(sessionId:isHost:)` whenever Jam session state changes (stops scanning when joining a Jam; stops advertising if the hosted Jam ends or changes).
- **Guest discovery (Agy1 UI)**: Call `nearbyManager.startScanning()` / `stopScanning()`, observe `nearbyManager.foundHosts: [NearbyHost]` (`id`, `name`, `token`) and `scanError` / `centralState`. Tapping a host joins via Codex Core's Jam join API using `host.token`.
- **Host advertising (Agy1 UI)**: Call `nearbyManager.startAdvertising(inviteLinkOrToken:hostName:sessionId:sessionJoinToken:)` / `stopAdvertising()`, observe `isAdvertising` and `advertiseError`.
- **Plain iOS interoperability limit (show in UI, do not fake)**:
  - `NearbyJamInteroperability.androidHostToIOSGuestSupported == true` (reads Android's `CBAdvertisementDataServiceDataKey` inline or reference + GATT read).
  - `NearbyJamInteroperability.iosHostToIOSGuestSupported == true` (iOS-to-iOS GATT fallback when service data is absent).
  - `NearbyJamInteroperability.iosHostToAndroidV1113GuestSupported == false` — Apple's `CBPeripheralManager` cannot advertise `CBAdvertisementDataServiceDataKey`, and Android v1.1.13 requires service data in the scan record. Surface `NearbyJamInteroperability.hostLimitationNote` in the host Nearby Jam UI so iOS hosts know to use the Jam invite link or QR code for Android v1.1.13 guests.

### 2. Pass Transfer (`sol-c 25%/Pass/`, module `AstralPass`, included in app target)
- **URL scheme & deep link (Agy1 App / Scene)**: `Build/project.yml` now registers `orpheon://` and `orpheon-pass:` in `CFBundleURLTypes` plus `NSLocalNetworkUsageDescription` and `NSBluetoothAlwaysUsageDescription`. Handle incoming URLs in `.onOpenURL` by parsing `PassInvite.parse(url.absoluteString)` and routing to a confirmation sheet before calling `send`.
- **Receive flow (Agy1 Onboarding & Settings)**:
  - Own one `@MainActor PassTransferCoordinator`.
  - Call `await coordinator.startReceiving(deviceName: UIDevice.current.name, preferenceStore: storage.preferenceStore, extensionsDirectory: storage.directories.extensionsDir, applyCookies: { cookies in await PassWebKitCookieBridge.applySpotifyCookies(cookies) }, onApplied: { summary in ... })`.
  - When `coordinator.state` is `.receiving(let invite, let expiresAt)`, render the QR via `PassQRImageRenderer.render(invite: invite)` (returns `CGImage?`).
  - In `onApplied`, reload `AppSettings` and ask Codex Core / `SessionStore` to remount/restore the provider session (iOS does not call `exit(0)` like Android).
- **Send flow (Agy1 Settings -> Transfer to another device)**:
  - Parse scanned QR text or opened link with `PassInvite.parse(_:)` (automatically rejects public IPs, unsupported versions, malformed keys/tokens, and sanitizes control/bidi characters in `invite.name`).
  - After user confirms `invite.name`, collect cookies via `await PassWebKitCookieBridge.collectSpotifyCookies()`, build payload via `PassTransferCoordinator.collectPayload(deviceName:preferenceStore:extensionsDirectory:cookies:)`, and call `await coordinator.send(invite: invite, payload: payload)`.
- **CarPlay**: Explicitly excluded from `Build/project.yml` until Apple approves `com.apple.developer.carplay-audio` (see `sol-c 25%/Docs/CARPLAY.md`).


## 2026-12-16 — Agy1: Round 4 UI protocol hooks & Info.plist requests (for Codex Core & Agy2 Build)

Since `sol-a 25%/CORE-R4-API.md` was not present during Agy1's Round 4 pass, Agy1 defined UI-owned protocols in `sol-b 25%/UI/State/Round4Stores.swift` so all Round 4 surfaces compile cleanly today and stay honest (no fake/sample data in Release) until Core conforms:

1. **Jam (`JamServiceProtocol` -> `JamStore.service`)**
   - Methods: `checkJamAvailability() async -> JamAvailabilityDecision`, `currentJamSession() async throws -> JamSessionSnapshot?`, `startJamSession() async throws -> JamSessionSnapshot`, `joinJamSession(inviteToken: String) async throws -> JamSessionSnapshot`, `setJamGuestControlsAllowed(_ allowed: Bool) async throws -> JamSessionSnapshot`, `removeJamParticipant(id: String) async throws -> JamSessionSnapshot`, `leaveJamSession() async throws`, `endJamSession() async throws`.
   - Wire `jamStore.service = core` (or an adapter) in `RootFlowView.bindCoreStores()` once Core implements Jam.
2. **Spotify Connect (`ConnectServiceProtocol` -> `ConnectStore.service`)**
   - Methods: `fetchConnectDevices() async throws -> [ConnectDeviceDescriptor]`, `transferPlayback(toDeviceID: String, play: Bool) async throws`, `setConnectDeviceVolume(_ percent: Int, deviceID: String) async throws`.
   - `ConnectStore` enforces generation-based stale-response protection (`ConnectUILogic.shouldAcceptSnapshot`) so completed transfers are not overwritten by older discovery responses.
   - Wire `connectStore.service = core` (or an adapter) in `RootFlowView.bindCoreStores()` once Core implements Connect.
3. **User Profiles & Friend Activity (`SocialProfileServiceProtocol` -> `SocialStore.service`)**
   - Methods: `fetchCurrentUserProfile() async throws -> UserProfileSnapshot`, `fetchUserProfile(userID: String) async throws -> UserProfileSnapshot`, `fetchFriendActivity() async throws -> [FriendActivityEntry]`.
   - Wire `socialStore.service = core` (or an adapter) in `RootFlowView.bindCoreStores()` once Core implements Profiles & Friend Activity.
4. **Build / Info.plist (for Agy2 `Build/project.yml`)**
   - Add `NSCameraUsageDescription` (e.g. `"Astral uses the camera to scan Jam invite and share QR codes."`) so `QRScannerCapabilities.isCameraScannerAvailable` enables the in-app QR scanner (`AVCaptureSession` is runtime-gated on this key and hidden when absent to prevent TCC crashes).
   - Register `astral` URL scheme in `CFBundleURLTypes` (alongside `orpheon`) for inbound `astral://` deep links handled by `AppRouter.handleInboundURL(_:session:playback:jam:)`.
