# Astral iOS — Physical Device QA Checklist (Rounds 1–5 & Release Gate)

> **Purpose:** Actionable hardware verification checklist covering sideloading, sign-in, catalog, playback, offline/local files, lyrics, iPad layouts, Round 4 social/device features (Jam, Nearby Bluetooth, Pass transfer, Spotify Connect), and Round 5 customization, extensions, themes, and release checks.
>
> **Scope notes:**
> - **Home-screen WidgetKit extension is OUT** for unsigned sideloaded builds (requires a second App ID + App Group entitlement unavailable on free Apple IDs; see `sol-c 25%/Docs/WIDGET-AND-DISTRIBUTION.md`).
> - **CarPlay is OUT** until Apple approves the `com.apple.developer.carplay-audio` entitlement on a paid Apple Developer account (see `sol-c 25%/Docs/CARPLAY.md`). Do not expect CarPlay in unsigned sideloaded builds.
> - **watchOS** is out of scope for the main iOS target (requires a separate watchOS companion target).
> - **Release UI must show zero sample/placeholder data.** Verify on a Release `.ipa` (never rely on DEBUG `-astralPreview`).

---

## 1. Test Run Header & Device Matrix

Record one column per device tested before marking any row PASS:

| Field | Device 1 (Legacy WebKit) | Device 2 (Current iPhone) | Device 3 (iPad) | Peer Device (Android v1.1.13) |
| --- | --- | --- | --- | --- |
| **Model** | e.g., iPhone SE / iPhone 8 | e.g., iPhone 15 / 16 | e.g., iPad Air / Pro | e.g., Pixel / Samsung |
| **OS Version** | iOS 15.x | iOS 17.1+ / 18.x | iPadOS 15.x–18.x | Android 12–15 |
| **Build / CI Run ID** | | | | Astral v1.1.13 |
| **Signing Tool & Account** | AltStore / Sideloadly (Free / Paid) | | | N/A |
| **Spotify Tier** | Free / Premium | Free / Premium | Free / Premium | Free / Premium |
| **YouTube Music Tier** | Free / Premium | Free / Premium | Free / Premium | Free / Premium |
| **Date & Tester** | | | | |

---

## 2. Sideloading, Permissions & Launch

| ID | Check | Steps | Expected Result | Result (P/F/N/A) | Notes |
| --- | --- | --- | --- | --- | --- |
| **QA-01** | Unsigned `.ipa` install & icon | Sideload Release `.ipa` via AltStore or Sideloadly. | Installs cleanly with no entitlement or `Info.plist` errors. Astral app icon renders on Home Screen, Spotlight, and Settings. | | |
| **QA-02** | First launch & zero sample data | Trust developer profile, launch Astral. | Opens Onboarding (`Spotify` / `YouTube Music`). **No** offline/sample preview button or mock tracks appear in Release builds. | | |
| **QA-03** | Opt-in permission hygiene | Launch fresh install and complete sign-in without opening Nearby Jam, Pass, or Voice Search. | **No** Bluetooth, Local Network, Microphone, or Speech permission alerts appear on launch. Prompts appear only when the user opts into that feature. | | |
| **QA-04** | 7-day re-sign persistence | Overwrite install in place with the same Apple ID, bundle ID, and sideloading tool. | Saved WebKit session cookies, `UserDefaults`, Keychain secrets, local imports, and offline index survive intact. | | |

---

## 3. Accounts, Sign-In, Restore & Sign-Out

| ID | Check | Steps | Expected Result | Result (P/F/N/A) | Notes |
| --- | --- | --- | --- | --- | --- |
| **QA-05** | Spotify sign-in (iOS 15 & iOS 17+) | Tap **Spotify**, complete login (including 2FA / OAuth popups). | Desktop Safari UA on `open.spotify.com` exposes `PlayerAPI`; sign-in completes without timing out; sheet dismisses into `MainShellView`. **Record iOS 15 sign-in separately from iOS 15 audio.** | | |
| **QA-06** | YouTube Music sign-in | Tap **YouTube Music**, sign in with Google account. | Login completes (note immediately if Google returns `403 disallowed_useragent`), `SAPISID` / `LOGGED_IN` detected, enters `MainShellView`. | | |
| **QA-07** | Sign-in Cancel & swipe-dismiss | Open sign-in sheet, dismiss once via **Cancel** and once by **swiping down**. | Both call `cancelSignIn()`, clear connecting spinner, discard unfinished service, and leave no delayed auto-sign-in. | | |
| **QA-08** | Cold-kill restore | Force-quit Astral from App Switcher and relaunch. | Restores signed-in session automatically; tapping **Sign In Manually** cancels restore cleanly. | | |
| **QA-09** | Sign-out isolation | Navigate deep in a tab, tap **Sign Out** in Settings, immediately try tapping a provider button. | Playback stops, provider buttons stay disabled until `WKWebsiteDataStore` removal finishes, navigation resets to root, and liked/recent/account-scoped caches clear. | | |

---

## 4. Catalog, Search, Library & Playlists

| ID | Check | Steps | Expected Result | Result (P/F/N/A) | Notes |
| --- | --- | --- | --- | --- | --- |
| **QA-10** | Home shelves & refresh | Open Home, wait for shelves, pull to refresh. | Live shelves populate with artwork; network error shows clear retry state. | | |
| **QA-11** | Search debounce & stale-request guard | Type a query, rapidly change it twice, test typed filters / mixed search (where enabled), check recent searches. | Only latest query results render; recent searches persist across relaunch. | | |
| **QA-12** | Collection paging & first playable | Open a long album/playlist (including one with an unavailable first track or duplicate tracks) and tap **Play**. | Paging loads additional tracks; Play starts at first playable entry; duplicate rows select independently. | | |
| **QA-13** | Provider Library & Like persistence | Open Library, like/unlike a track, force-quit and relaunch. | Saved albums/playlists/Liked Songs load from provider; confirmed like/unlike survives reload; failed mutation surfaces error. | | |
| **QA-14** | Local playlists & deferred outbox | Create/edit a local playlist; test offline library edit and reconnect. | Local playlists persist per account; outbox retries cleanly on reconnect without leaking across accounts. | | |

---

## 5. Playback, Queue, Background Audio, Podcasts & Radio

| ID | Check | Steps | Expected Result | Result (P/F/N/A) | Notes |
| --- | --- | --- | --- | --- | --- |
| **QA-15** | Full-track Spotify & YTM audio (iOS 15 vs iOS 17.1+) | Play a full song from `0:00` to natural end on both iOS 15 (< 17.1, no `ManagedMediaSource`) and iOS 17.1+. | Audio is audible, scrubber tracks smoothly, natural end advances once. **If iOS 15 signs in but cannot play audio, record exact OS version and WebKit error.** | | |
| **QA-16** | Transport, seek, queue & ads | Test Pause, Resume, Seek, Next, Previous (>3s restarts, ≤3s previous), queue reorder/remove, Play Next, and Free-tier ad break. | Delayed seeks stay scoped to current occurrence; ads show `"Ad"` badge and disable seek/transport/lyrics; stopping during load leaves no stray audio. | | |
| **QA-17** | Lock Screen & Control Center | Lock device during playback (1-track and multi-track queues). Test Play/Pause/Next/Previous/Scrubber. | `MPNowPlayingInfoCenter` shows title, artist, elapsed/duration; enabled buttons match queue bounds; commands work while locked. | | |
| **QA-18** | Background audio (60s + track end) | Background Astral for 60s, lock screen, let track finish naturally, then return to foreground. | Record separately for **Spotify Web**, **YouTube Music Web**, and **Native `AVPlayer` (local/offline)**. Confirm no 1×1 PiP window on YTM and clean foreground resync. | | |
| **QA-19** | Route disconnect & interruptions | Unplug headphones / disconnect Bluetooth; trigger a phone call, Siri, or timer alarm. | Audio pauses immediately on `.oldDeviceUnavailable` (no speaker leak) and pauses on `.began`, resuming on `.ended` only when `.shouldResume` is set and no ad is active. | | |
| **QA-20** | Podcasts & SponsorBlock | Open a podcast show, play an episode, change playback speed, let a SponsorBlock segment trigger, tap **Undo**. | Speed applies, sponsor segment skips cleanly, **Undo** seeks back to segment start, toast dismisses cleanly. | | |
| **QA-21** | Live Radio | Browse/search stations, play a live stream, favorite/unfavorite. | Stream plays audibly, scrubber/seek is disabled for live radio, favorites and recents persist. | | |

---

## 6. Lyrics, Offline Downloads, Local Files & Audio Pipeline Limits

| ID | Check | Steps | Expected Result | Result (P/F/N/A) | Notes |
| --- | --- | --- | --- | --- | --- |
| **QA-22** | Live synced lyrics & tools | Open Lyrics on a popular track; test word/line highlight, tap-to-seek, timing offset nudge, share, and Airplane Mode retry. | Highlights track live playback; rapid skips cancel stale fetches; ads suspend lyrics; offline shows retry. | | |
| **QA-23** | Local `.lrc`/`.ttml` & `.audio` import | Import a local `.lrc`/`.ttml` file and a local `.mp3`/`.m4a` file via Files picker, then play it. | Audio copies into app-private storage (excluded from iCloud backup), plays natively via `AVPlayer` (including while locked), and displays imported lyrics. | | |
| **QA-24** | Listening Recap | Play >= 30s of multiple tracks, open Recap, switch Week / Month / Year / All Time. | Counts only tracks >= 30s (excludes podcasts and short skips); updates live. | | |
| **QA-25** | Honest `WKWebView` DSP/FLAC/Download limits | Open Equalizer, Transitions/AutoMix, Lossless/Quality, and track menus during Spotify/YTM web playback. | UI plainly states iOS cannot apply EQ/DSP/AutoMix/FLAC to `WKWebView` audio (no fake sliders claiming effect on web audio), and provider track menus do not expose unauthorized full-track download buttons. | | |

---

## 7. Round 4 — Social & Devices (Jam, Nearby BLE, Pass Transfer, Connect)

### 7.1 Jam & Nearby Bluetooth Interoperability

| ID | Check | Steps | Expected Result | Result (P/F/N/A) | Notes |
| --- | --- | --- | --- | --- | --- |
| **QA-26** | Jam lifecycle & link/QR | Start a Jam on an eligible account, copy/share link or display QR, join from a second device, add/reorder shared queue tracks, leave/end. | Free/restricted accounts get an explicit decision rather than a silent failure; shared queue stays synced; leaving/ending cleans up state. | | |
| **QA-27** | Nearby BLE: **Android host -> iOS guest** | Host a Jam on **Android v1.1.13** with Nearby Bluetooth enabled. On **iPhone/iPad**, opt into Nearby Jam scan (grant Bluetooth permission). | iOS discovers Android's `153a8725-aee0-4b6c-9dde-7caea612f282` service advertisement, decodes both **inline** (<=13B) and **reference + GATT read** (`782784d6-c67b-4bb6-8a79-111ad5aadbef`), displays host name, and tapping joins the Jam. | | |
| **QA-28** | Nearby BLE: **iOS host -> iOS guest** | Host a Jam on **iPhone 1** with Nearby Bluetooth enabled. Scan on **iPhone 2 / iPad**. | iPhone 1 publishes GATT service + characteristic; iPhone 2 connects via GATT fallback (no service data), decodes `JamInvitation`, displays host, and joins. Host disappears ~12s after advertising stops. | | |
| **QA-29** | Nearby BLE: **iOS host -> Android v1.1.13 guest** *(Known Platform Limit)* | Verify UI copy/behavior when hosting on iOS. | **Expected NOT interoperable over BLE with unpatched Android v1.1.13** (iOS `CBPeripheralManager` cannot broadcast `CBAdvertisementDataServiceDataKey`, which Android v1.1.13 requires). UI plainly directs user to share the Jam link or QR code for Android guests. | | |
| **QA-30** | Nearby BLE session guard & Bluetooth off | Join a Jam while scanning; end Jam while advertising; toggle Bluetooth off in Control Center. | Joining stops scanning immediately; ending Jam stops advertising immediately; Bluetooth off stops both cleanly with clear status message. | | |

### 7.2 Pass Transfer (`:pass`) Interoperability

| ID | Check | Steps | Expected Result | Result (P/F/N/A) | Notes |
| --- | --- | --- | --- | --- | --- |
| **QA-31** | Pass: **Android -> iOS** | On **iOS** (Receiver), start Pass Receive (grant Local Network permission) and display QR (`orpheon://pass?v=1&...`). Scan QR from **Android v1.1.13** (Sender) on same Wi-Fi and confirm. | Transfer completes over LAN TCP with E2E P-256 + AES-256-GCM; iOS applies transferable settings, extension files, and `.spotify.com` cookies, keeps device-local keys (`SetupDone`, `LoggedIn`, `SpotiflacSession_*`) untouched, and reloads session cleanly. | | |
| **QA-32** | Pass: **iOS -> Android** | On **Android v1.1.13** (Receiver), show Pass QR. On **iOS** (Sender), scan QR (or open `orpheon://pass?...` from iOS Camera) and confirm send. | Android receives `200 OK`, decrypts payload, applies settings/extensions/cookies, and restarts into the transferred setup. | | |
| **QA-33** | Pass: **iOS -> iOS** | Run Pass Receive on **iPad** and Pass Send on **iPhone** on the same Wi-Fi. | Transfer completes, summary shows peer name, pref suite count, extensions, and session cookie status. | | |
| **QA-34** | Pass security & error handling | (a) Cancel/regenerate QR on receiver and send to old QR; (b) scan a crafted QR with public IP (`8.8.8.8`) or `v=2`; (c) test with devices on different subnets/Wi-Fi off. | (a) Receiver returns `403` ("refused / code changed") and keeps listening for the new QR; (b) scanner rejects public IP and unsupported version immediately; (c) clear local-network timeout/error shown. | | |

### 7.3 Spotify Connect, AirPlay, Profiles & Activity

| ID | Check | Steps | Expected Result | Result (P/F/N/A) | Notes |
| --- | --- | --- | --- | --- | --- |
| **QA-35** | Spotify Connect picker & transfer | Open device picker, transfer playback to another Spotify Connect device, control Play/Pause/Volume, transfer back. | Shared device state stays consistent across picker and transport; stale poll responses do not revert a completed transfer. | | |
| **QA-36** | AirPlay & Bluetooth output switching | Switch audio output via system AirPlay route picker / Control Center during playback. | Playback continues smoothly on the chosen route without UI desync. | | |
| **QA-37** | Profile & Friend Activity | Open Profile menu and Friend Activity (where provider exposes it). | Real account profile / activity renders cleanly; unavailable endpoints show honest unavailable/empty state (no mock entries). | | |

---

## 8. iPad Layouts, Looks, Accessibility & Diagnostics

| ID | Check | Steps | Expected Result | Result (P/F/N/A) | Notes |
| --- | --- | --- | --- | --- | --- |
| **QA-38** | iPad Squared dock & resize | On iPad in **Squared** Look, test full-screen landscape/portrait and Split View (narrow vs >= 600pt × 480pt). | Wide uses 40/60 split (`>= 240pt` tabs) with centered idle tabs and no scroll-folding; narrow falls back to stacked 640/320 or compact bar with proper content clearance. | | |
| **QA-39** | Looks, Reduce Motion & Dynamic Type | Switch live between **Astral Basic**, **Starry Night**, and **Squared**; enable iOS **Reduce Motion**, **Reduce Transparency**, and **AX3+ Dynamic Type**. | Navigation and playback survive Look switches; Starry Night pauses animations under Reduce Motion; glass becomes opaque under Reduce Transparency; no clipped controls or <44pt tap targets. | | |
| **QA-40** | Send Logs & redaction | Trigger **Send Logs** in Settings and inspect exported zip/log text. | Logs export cleanly with **zero** raw Spotify/Google cookies, Bearer tokens, `SAPISID`, or Pass secrets present. | | |

---

## 9. Round 5 — Extensions, Custom Themes & Release Checks

| ID | Check | Steps | Expected Result | Result (P/F/N/A) | Notes |
| --- | --- | --- | --- | --- | --- |
| **QA-41** | Extension ZIP import & permission consent | Import a valid `.zip`/`.mext` extension via Files; also attempt a malformed ZIP (missing `manifest.json` or extra unexpected file). | Valid package displays declared actions, `why` reasons, and critical risk badges before install; malformed/unsafe ZIP is rejected cleanly with an actionable error. | | |
| **QA-42** | Extension sandbox, storage & timeout recovery | Run an installed extension hook (e.g., `lyrics`), verify `myspoti.storage` persists across relaunch, and test an extension requesting a disallowed/private host or exceeding its budget. | Allowed hosts succeed, storage survives relaunch, disallowed/private hosts (`127.0.0.1`) are blocked, and a timed-out extension is auto-disabled with a clear reason without stalling playback or UI. | | |
| **QA-43** | Extension conflicts, updates & uninstall | Install an extension declaring `conflictsWith` or `replaces` an active one; test an update adding a new host or critical action; uninstall an extension. | Replaced/conflicting extensions disable cleanly; permission-expanding updates prompt for consent; uninstall removes files, storage, and active hooks immediately. | | |
| **QA-44** | Custom Theme ZIP/JSON preview & live styling | Import a Custom Theme (`ui.style` + `ui`) as `.zip` and as standalone `.json`; tap **Preview**, then install and toggle on/off. | Preview updates accent/background/surface/hidden parts live without overwriting installed themes; bright backgrounds (luminance > 0.2) or translucent backgrounds are safely ignored; uninstall/disable restores built-in Look immediately. | | |
| **QA-45** | Protected surface theme shielding | With a Custom Theme active, open Provider Sign-In, Extension Permission Consent, or Pass Transfer Confirmation. | `ProtectedSurfaceGuard` immediately reverts the surface to Astral's unstyled default look (`AppliedExtensionLook.none`) while open, and restores the Custom Theme on dismiss. | | |
| **QA-46** | In-app update notice (off by default / silent) | Launch Release build normally (and in Airplane Mode). | With default config (`manifestURL == nil`), zero update network requests occur and no banner appears. When pointed at a test JSON in QA, newer versions surface a link to Safari and unreachable JSON fails silently. | | |
| **QA-47** | Release preflight & hidden unsupported controls | Inspect Settings, Onboarding, Home, Search, Library, and Now Playing on a **Release** `.ipa`. | Zero sample/mock entries; Home-screen widget, CarPlay, watchOS, and unauthorized provider download controls are hidden; Voice Search/Camera/Bluetooth/Local Network prompt only on opt-in. | | |
| **QA-48** | Upgrade in-place & backup exclusions | Sideload a newer build number over the installed `.ipa` using the same Apple ID & tool; verify iCloud backup size excludes `offline/` and `local_audio/`. | Existing sign-in cookies, settings, local playlists, extensions, themes, and imports survive upgrade intact; large offline/local-audio directories stay excluded from iCloud backup. | | |

---

## 10. Explicitly Out of Scope / Blocked on Sideloaded iOS

Do **not** file bugs for the items below unless the underlying platform precondition changes:

1. **Home-screen Now Playing Widget (`WidgetKit`)** — Requires a separate `.appex` Bundle ID and an App Group entitlement (`com.apple.security.application-groups`) that free Apple IDs cannot provision reliably across AltStore/Sideloadly; interactive buttons also require iOS 17.0+. Use Lock Screen / Control Center controls (`sol-c 25%/Docs/WIDGET-AND-DISTRIBUTION.md`).
2. **CarPlay** — Requires Apple approval of `com.apple.developer.carplay-audio` on a paid Developer account; cannot be signed with a free Apple ID via AltStore/Sideloadly (see `sol-c 25%/Docs/CARPLAY.md`).
3. **watchOS remote/visualizer** — Requires a separate watchOS companion target (not in iOS target scope).
4. **APNs Push Release Radar notifications** — Requires a paid Developer account, push entitlement, and push server.
5. **EQ / Audio Effects / AutoMix / Lossless FLAC on `WKWebView` streams** — iOS does not allow apps to tap/process `WKWebView` audio or substitute external FLAC streams into provider web players; native DSP applies only to local/offline `AVAudioEngine` playback.
6. **Nearby Jam BLE from iOS host -> Android v1.1.13 guest** — `CBPeripheralManager` cannot advertise `CBAdvertisementDataServiceDataKey`, and Android v1.1.13 drops scan results without service data. Use Jam invite link or QR code.
7. **Direct Spotify/YouTube full-track downloads** — Provider web playback grants no download authorization; offline downloads require an explicitly authorized local or direct HTTPS media grant.
