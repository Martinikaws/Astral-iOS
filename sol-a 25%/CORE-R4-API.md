# Astral Core API · Round 4 (Jam, Spotify Connect, profiles, Friend Activity)

Status: unbuilt (written on Windows without a Swift compiler). The bridge JS was checked offline with
`node Tests/Fixtures/Round4Bridge.cjs`. Nothing has run against a live Spotify page.

Everything goes through the Spotify Web Player page that the WKWebView already hosts, as Android
v1.1.13 does (`SpotifyMore.kt`: `SpotifyJam`, `SpotifyDevices`, `SpotifyUsers`). The page's token stays
in the page. Core only sends whitelisted bridge commands, and the page builds every spclient URL
itself from validated ids. YouTube Music sessions get none of this.

## Binding (already wired)

`CC 25%/Contracts/Round4Services.swift` holds `CoreRound4Services`. It conforms to Agy1's
`JamServiceProtocol`, `ConnectServiceProtocol` and `SocialProfileServiceProtocol`.
`AstralApp.bindCoreStores()` calls `CoreRound4Services.attach(core, jam:connect:social:)` whenever the core changes. That call:
- clears all three stores;
- attaches the services to a Spotify core only;
- leaves `service == nil` otherwise, so the UI hides Jam, Connect and profiles.

## Core API

```swift
// On @MainActor public final class AstralCoreService
public private(set) lazy var social: CoreSocial

@MainActor public final class CoreSocial {
    public var jamSession: CoreJamSession? { get }      // last read for this account
    public var devices: [CoreConnectDevice] { get }     // Connect's shared device state

    // Jam
    public func jamAvailability() async -> CoreJamAvailability
    public func refreshJam() async throws -> CoreJamSession?          // nil: in no Jam
    public func startJam() async throws -> CoreJamSession
    public func joinJam(token: String) async throws -> CoreJamSession
    public func setJamGuestControls(_ allowed: Bool) async throws -> CoreJamSession  // always throws .unsupported
    public func removeJamMember(id: String) async throws -> CoreJamSession           // host only; re-read to confirm
    public func leaveJam() async throws
    public func endJam() async throws                                   // host only
    public func jamInviteURL() async throws -> URL?
    public func jamQueue() async throws -> [String]?                    // queued track URIs; nil: page cannot say
    public func addToJamQueue(trackURI: String) async throws

    // Spotify Connect
    public func connectDevices() async throws -> [CoreConnectDevice]
    public func transferPlayback(to id: String, play: Bool) async throws
    public func setDeviceVolume(percent: Int, id: String) async throws  // other devices only

    // Profiles and Friend Activity
    public func currentProfile() async throws -> CoreUserProfile        // plan "Premium"/"Free" when known
    public func userProfile(id: String) async throws -> CoreUserProfile
    public func friendActivity() async throws -> [CoreFriendActivity]   // latest first
}

public enum CoreJamAvailability { case available, restrictedFreeAccount, unsupportedProvider, unavailable(String) }
public enum SocialFailure: LocalizedError { case unsupported(String), unconfirmed }
```

Also defined: `CoreJamSession` (id, joinToken, members, isOwner, queueOnly, listensHere), `CoreJamMember`,
`CoreConnectDevice` (volume 0...1), `CoreUserProfile`, `CorePublicPlaylist` and `CoreFriendActivity`.

## Where each answer comes from

| Feature | Page source | Notes |
| --- | --- | --- |
| Jam availability | `SocialConnectAPI.getEnabled` plus GraphQL `accountAttributes.product` | ENABLED/AVAILABLE → available. RESTRICTED/DISABLED → restricted for a known free account, available for a known Premium account (Android finding), otherwise `unavailable`. A page without `SocialConnectAPI` → `unavailable`. |
| Current Jam | `GET social-connect/v2/sessions/current` | A 404 is `nil`, not an error. |
| Start | `SocialConnectAPI.createSession`, else `GET …/v2/sessions/current_or_new?activate=true`, then a full re-read | |
| Join | `POST …/v3/sessions/join` with `LISTEN_AND_CONTROL`, then `CONTROL` after a 403, sending the page's own device id | Swift supplies the two attempt UUIDs (no `crypto.randomUUID` on iOS 15.0). In CONTROL mode the bridge waits up to 6 s for the host's device. |
| Leave / end | `POST …/v3/sessions/{id}/leave`, `DELETE …/v3/sessions/{id}` | |
| Remove guest | `SocialConnectAPI.removeSessionMember(username)`, then re-read | If the member is still listed, it throws `.unconfirmed`. |
| Invite link | `SocialConnectAPI.getShortInviteLink`, else `https://open.spotify.com/socialsession/<token>` | Only spotify.link, spotify.app.link and open.spotify.com links are kept. |
| Shared queue | `PlayerAPI.getQueue().queued`, `PlayerAPI.addToQueue` | The count shows only when it is above 0 (one-line change in JamSheetView). |
| Guest controls | Read from `queue_only_mode` | No setter in the reference. Writing throws `.unsupported`. |
| Devices | `ConnectDevicesAPI.getDevices(true)` | Invalid ids are dropped. |
| Transfer | `ConnectTransferAPI.transferPlayback(id, {playOnTransfer})` | |
| Remote volume | `PUT connect-state/v1/connect/volume/from/{own}/to/{id}` with the volume from 0 to 65535 | Never for the local device: use the system volume there. |
| Friend Activity | `presence-view/v1/buddylist`, guc-spclient first, then spclient | Rows without a track are dropped. |
| Profiles | `user-profile-view/v3/profile/{username}` | |

## Stale results

- **Account switch.** Every call goes through `AstralCoreService.catalog`, whose request scope throws `CancellationError` for an answer that arrives after an account change. `CoreSocial` also checks the account identifier before and after each call. It forgets the cached Jam, the listening-in id and the devices in two places: `bindQueueAccount`'s account-change branch and `endProviderSession`.
- **Late device lists.** `ConnectRoute` bumps a revision on every read, transfer and forget. A device list read before a transfer, or before a newer read, is dropped, and the newer state is returned in its place. Agy1's `ConnectStore` has its own generation check on top.
- **Writes.** Join, leave, end, transfer and volume never repeat after a token renewal. Only reads share catalog's single renewal.
- **Refusals and slow joins.** An endpoint 401 after a fresh token check is reported as a refusal, never as a sign-out. A join or start that outlasts the page's 15 s answer window is confirmed by re-reading the current Jam, or else throws `.unconfirmed`.

## LAN/Sonos, Cast and Soloist on iOS (not implemented this round; UI keeps them hidden)

- **LAN discovery and Sonos.** Android (`LanDiscovery.kt`, `Zeroconf.kt`, `LanLogin.kt`, `SonosLocal.kt`) browses Spotify Connect devices on the network. To log a device into the account, it gets a token for that device's client id from Spotify's device-auth, using the web token, and sends it with ZeroConf `addUser`. Sonos asks for a minted code instead. After a transfer, it presses play over UPnP AVTransport on port 1400.
  - **On iOS this is possible in principle.** It needs `NSBonjourServices` for `_spotify-connect._tcp` (NWBrowser, no multicast entitlement), plain HTTP to the device, and the page token for device-auth. `NSLocalNetworkUsageDescription` is already set.
  - **Not done this round.** The device-auth and `addUser` exchange would need a live device to check it, so it is not attempted blind. Devices already signed in to the account still appear through Connect above.
- **Google Cast.** Android (`CastPlayback.kt`) does not cast Spotify: Spotify Connect does that. It casts its own non-Spotify audio (downloads, local files, extension streams) to the Default Media Receiver, speaking the Cast protocol itself and serving the files from the phone.
  - **On iOS this is possible in principle,** without the Google SDK: a TLS socket on port 8009 through Network.framework, plus a local HTTP server and the local-network prompt.
  - **Out of scope here.** Spotify web streams are not URL-addressable, so this would cover only local and offline files. Not implemented. Cast devices that Spotify lists show up as Connect devices of type `castAudio`.
- **Soloist (paired receiver).** It needs a long-running background receiver that keeps the Spotify engine alive.
  - iOS suspends a WKWebView page in the background unless audio is playing.
  - A sideloaded app cannot run a background network listener or auto-start.
  - Verdict: not possible. The UI should keep it hidden.

## Unfinished / risks

- **Unbuilt.** Nothing has been compiled or run. `Round4SocialTests.swift` (XCTest) still needs macOS CI.
- **Not checked live.** The bridge relies on these page services: `SocialConnectAPI`, `ConnectDevicesAPI`, `ConnectTransferAPI` and `PlayerAPI.getQueue`/`addToQueue`. Their shapes come from the Android reference only. A missing service makes the call report unsupported.
- **Device volume scale.** `getDevices` volume is assumed to be 0 to 1. A value from 1 to 65535 is scaled, as a guess. This needs checking on a live page.
- **Remote playback is not mirrored.** After a transfer to another device, Core's local transport, queue advance and track-end logic still follow the local page. Remote now-playing state is not mirrored.
- **Friend Activity fallback.** The protobuf `listening-activity/v1/feed` fallback (Android, used when the buddylist is empty) is not ported.
- **Social actions.** Followers/following lists, follow and block are not ported.
- **Nearby Jam.** Calling `NearbyJamManager.syncJamSession` from the Jam UI is Agy1's wiring.
