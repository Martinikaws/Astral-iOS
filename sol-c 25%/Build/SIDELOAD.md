# Sideloading Astral for iOS (`Astral-unsigned.ipa`)

> **Status: unbuilt.** No `.ipa` has been compiled on macOS or tested on a physical iPhone/iPad yet. Treat all steps below as pre-build documentation; anything marked **verify in current docs** must be checked when the first CI artifact is produced.

Astral is distributed as an **unsigned `.ipa`** built by GitHub Actions on macOS. Because iOS refuses to run unsigned binaries directly, a sideloading tool (**AltStore** or **Sideloadly**) signs the `.ipa` locally using your own Apple ID before installing it onto your device.

---

## Requirements

- An iPhone or iPad running **iOS 15.0 or later** (matches Astral's minimum deployment target).
- `Astral-unsigned.ipa` downloaded from the GitHub Actions run artifact (or future release page).
- A **Windows PC or Mac** and a **USB cable** for the initial install.
- An **Apple ID** (either a free standard Apple ID or a paid $99/year Apple Developer account).
  - *Tip:* If you prefer not to enter your primary Apple ID into third-party signing tools, you can use a secondary free Apple ID (note: Apple enforces per-device and per-account limits either way).
- **Windows users (both AltStore and Sideloadly):** Install Apple's **standalone (non-Microsoft Store)** versions of **iTunes** and **iCloud** from Apple's website — verify current Windows installer requirements in the AltStore / Sideloadly docs before installing, as Apple's newer "Apple Devices" app compatibility has changed over time (**TODO: verify in current docs**).

---

## One-time device setup

### 1. Enable Developer Mode (iOS 16+ only — skip on iOS 15)
iOS 16 and later block sideloaded apps until **Developer Mode** is enabled (iOS 15 does not have this setting):
1. After sideloading your first app (which reveals the toggle if it is hidden), open **Settings > Privacy & Security**.
2. Scroll to the bottom and tap **Developer Mode**.
3. Toggle **Developer Mode** on and restart the device when prompted.
4. After rebooting, unlock the device, tap **Turn On** on the confirmation alert, and enter your passcode.

### 2. Trust your signing certificate
Before launching Astral for the first time:
1. Open **Settings > General > VPN & Device Management**.
2. Under **Developer App**, tap your Apple ID email.
3. Tap **Trust "<your Apple ID>"** and confirm.

---

## Option A: Install with AltStore

AltStore installs a companion store app onto your iPhone via **AltServer** on your computer and can automatically refresh apps in the background whenever your iPhone and computer are on the same Wi-Fi network.

1. **Install AltServer** on your Windows PC or Mac from the official AltStore website (`altstore.io`).
   - On macOS, follow AltServer's current setup prompts (verify in current AltStore docs whether Mail plug-in or newer pairing flow is required on your macOS version — **TODO: verify in current docs**).
2. **Connect your iPhone via USB**, unlock it, and tap **Trust This Computer**.
3. **Install AltStore onto your iPhone**:
   - Click the AltServer icon in the Windows system tray or macOS menu bar.
   - Choose **Install AltStore > [Your iPhone]**.
   - Sign in with your Apple ID and password when prompted.
4. Complete **One-time device setup** above (Trust certificate; on iOS 16+, also enable Developer Mode).
5. **Install `Astral-unsigned.ipa`**:
   - Transfer `Astral-unsigned.ipa` to your iPhone (e.g., iCloud Drive, Files app, AirDrop, or downloading directly in Safari).
   - Open **AltStore** on your iPhone, go to the **My Apps** tab, and tap **+** in the top-left corner.
   - Select `Astral-unsigned.ipa`. (If prompted about App Extensions, Astral has none in v1; choose the default option.)
   - Keep your iPhone connected to the same Wi-Fi network as your computer running AltServer (or connected via USB) until signing and installation finish.
6. Launch **Astral** from the Home Screen.

---

## Option B: Install with Sideloadly

Sideloadly signs and installs the `.ipa` directly from your PC or Mac without taking up one of your 3 free-account app slots for a store app.

1. **Install Sideloadly** on your Windows PC or Mac from the official Sideloadly website (`sideloadly.io`).
2. **Connect your iPhone via USB**, unlock it, and tap **Trust This Computer**.
3. Open **Sideloadly**:
   - Confirm your iPhone appears in the **iDevice** selector.
   - Drag and drop `Astral-unsigned.ipa` into the **IPA** box (or click it to browse).
   - Enter your **Apple ID** in the Apple account field.
   - Leave signing mode on **Apple ID Sideload** (default).
   - *(Optional)* Enable Sideloadly's **Automatic Refresh** / Wi-Fi sideloading daemon if you want background re-signing over Wi-Fi (**TODO: verify exact option name in current Sideloadly docs**).
4. Click **Start** and enter your Apple ID password (and 2FA code if requested).
5. Wait until Sideloadly reports **Done**.
6. Complete **One-time device setup** above (Trust certificate; on iOS 16+, also enable Developer Mode).
7. Launch **Astral** from the Home Screen.

---

## What the 7-day free-account limit means

If you sign Astral with a **free Apple ID ("Personal Team")**, Apple enforces three hard limits on-device:

1. **7-day certificate / provisioning expiry:** Every signed app expires **7 days** after it was signed. Once expired, the app icon remains on your Home Screen, but tapping it immediately crashes or shows an "App is no longer available" error.
2. **Maximum of 3 active sideloaded apps per device:** Apple allows at most 3 active free-account sideloaded apps at once.
   - With **AltStore**, AltStore itself uses 1 slot, leaving **2 slots** for Astral and one other app. (AltStore can *deactivate* unused apps while backing up their data to free slots.)
   - With **Sideloadly**, all **3 slots** are available for your own `.ipa` files.
3. **Maximum of 10 App IDs per rolling 7-day window:** Each unique bundle ID registered on a free Apple ID counts toward a 10-ID weekly quota. Avoid changing `PRODUCT_BUNDLE_IDENTIFIER` repeatedly.

*(A paid **$99/year Apple Developer Program** account removes the 3-app cap and extends signing expiry from 7 days to **1 year**.)*

### Sideloading caveats for Astral features (verify on device)
- **Background audio (`UIBackgroundModes: audio`):** Works with free Apple IDs (it is an `Info.plist` key, not a paid-only entitlement).
- **Keychain secrets (`Storage/KeychainSecretStore.swift`):** Uses default app keychain storage (`kSecClassGenericPassword`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`) with no custom Keychain Access Group entitlement. **TODO (verify on device):** Confirm Keychain entries survive free-account 7-day re-signing in both AltStore and Sideloadly (AltStore/Sideloadly may rewrite the bundle ID with a team suffix, which is fine as long as the same tool + Apple ID is used consistently).
- **Home-screen Widget (`WidgetKit`):** Omitted from `Astral-unsigned.ipa` because WidgetKit requires a second App ID and an App Group entitlement (`com.apple.security.application-groups`) that free Apple IDs cannot provision reliably across AltStore and Sideloadly (and interactive buttons require iOS 17.0+). Use Lock Screen and Control Center controls instead (see `sol-c 25%/Docs/WIDGET-AND-DISTRIBUTION.md`).
- **CarPlay & watchOS:** Out of scope for unsigned sideloaded builds (CarPlay requires Apple entitlement approval on a paid developer account; watchOS requires a separate companion target).

### Upgrading to a newer `Astral-unsigned.ipa`
- Download the newer `Astral-unsigned.ipa` (verify its SHA-256 checksum if published).
- **Do NOT delete the installed app.** Install the newer `.ipa` over the existing app using the **same Apple ID and same sideloading tool** (AltStore **My Apps > +**, or Sideloadly **Start**). Your settings, local playlists, extensions, themes, and sign-in session are preserved.

---

## What to do when the 7 days expire

> **IMPORTANT: Do NOT delete Astral before refreshing/re-installing.** Deleting the app erases its local sandbox (settings, local playlists, listen history, offline downloads, and web cookies). Re-signing in place with the **same Apple ID and same tool** preserves all app data.

### If you use AltStore
- **Before expiry (recommended):** Keep AltServer running on your PC/Mac on the same Wi-Fi network. AltStore refreshes automatically in the background, or you can open **AltStore > My Apps** and tap **Refresh All**.
- **After expiry (Astral and/or AltStore will no longer open):**
  1. Connect your iPhone to your PC/Mac via USB.
  2. In AltServer, click **Install AltStore > [Your iPhone]** to re-sign AltStore in place (do not uninstall it first).
  3. Open **AltStore** on your iPhone, go to **My Apps**, and tap **Refresh All** (or tap the **7 days** button next to Astral).
  4. Your Astral data and settings remain intact.

### If you use Sideloadly
- **Before or after expiry:**
  1. Connect your iPhone via USB (or over Wi-Fi if Sideloadly Wi-Fi sync is enabled).
  2. Open **Sideloadly**, load the same `Astral-unsigned.ipa`, and enter the **exact same Apple ID** you used originally.
  3. Click **Start** to re-sign and overwrite the app bundle in place.
  4. Your Astral data and settings remain intact.

---

## Unverified items / TODOs
- **TODO (verify on first build):** Test installing the actual GitHub Actions `Astral-unsigned.ipa` artifact on iDroid (per Decisions) and then on a physical iPhone running iOS 15.0+.
- **TODO (verify in current docs):** Check current AltServer / Sideloadly Windows prerequisites (standalone iTunes/iCloud vs Apple Devices) and macOS pairing steps at release time.
- **TODO (verify on device):** Confirm `KeychainSecretStore` items and `WKWebsiteDataStore.default()` login cookies persist across a 7-day re-sign with both AltStore and Sideloadly.
