# Astral iOS Review — Plain-English Summary (Agy1)

**Bottom line:** No showstoppers were found in the screens, iPad layout, player UI, Send Logs, update notice, or build files. Almost all bugs from the earlier reviews have already been fixed. The app is ready for a real-device test — the biggest unknowns left are things only a real iPhone/iPad can prove (real Spotify/YouTube sign-in, audio on iOS 15, and background playback).

**Final counts (after double-checking every finding):**
- **Blockers:** 0
- **Important:** 3
- **Minor polish (Nits):** 8

---

## Blockers
None in the UI, build, or diagnostics code.

## Important Issues (Worth Fixing Soon)
1. **Empty message flashes while loading albums/playlists/artists:** When you open an album, playlist, artist, or category, the screen shows `"No tracks were found"` right underneath the `"Loading…"` spinner (and underneath error messages if loading fails).
2. **Missing "Sign In" button on like errors in the phone player:** If your session expires and you tap the Heart button inside the full-screen phone player (Basic or Starry Look), the error banner appears without the `"Sign In"` shortcut button that appears on the main screens.
3. **Send Logs can silently no-op during a screen transition:** If you tap `"Send Logs"` at the exact moment a sheet is still animating open or closed, the share sheet may not appear and no error is shown (tapping again works).

## Minor Things to Clean Up
- Replace the placeholder bundle ID (`com.example.astral`) in `project.yml` with your real one before sideloading, so 7-day re-signs keep your data.
- Update the sideload guide (`SIDELOAD.md`) and CI label from "iOS 16.0+" to "iOS 15.0+" (Developer Mode doesn't exist on iOS 15).
- Remove internal placeholder text in Settings (`"Pending Agy2"`, `"Astral for iOS (unbuilt)"`).
- Hide the `"Show All Shelves"` button on Home while shelves are still loading.

## Good News Already Working
- **Send Logs** is ON, scrubs cookies/tokens/passwords/emails before saving and again before zipping, builds the zip in the background, and works on iPad without crashing.
- **Update Notice** is cleanly OFF (zero network traffic, nothing shown).
- **iOS 15 compatibility** is clean across all screens and navigation.

---

## What to Test on a Real Device First
1. **iOS 15 iPhone — Spotify sign-in & playback:** Sign in, confirm the sheet closes cleanly into Home, search for a song/album, tap play, pause, seek, and skip. If anything fails, tap **Send Logs** to test log export.
2. **Background & Lock Screen:** Lock the phone while a track is playing and check if audio continues and Lock Screen Play/Pause/Next buttons respond.
3. **Cold relaunch & Sign Out:** Force-close and reopen Astral to verify session restore; then test **Settings → Sign Out** and sign into **YouTube Music**.
4. **iPad (if available):** Rotate between portrait and landscape in Basic, Starry Night, and Squared Looks; check the system volume slider in Starry Night Now Playing and keyboard shortcuts (`Space`, `Ctrl+Left/Right`, `Esc`).
