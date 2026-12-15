# Astral iOS Review — Plain-English Summary (Build, Tests, Packaging & Agy2 Modules)

**Bottom line:** There are **0 blockers** in the build setup, packaging, tests, diagnostics, or Agy2 modules. The app should build into an unsigned `.ipa`, sideload via AltStore or Sideloadly, and hide all sample/debug modes in Release builds. However, **13 important issues** (mostly CI safety gaps, lyrics latency, and unwired storage races) and **4 untested real-device areas** remain.

---

## Blockers
- **None** in this review area (0 blockers, 13 important issues, 5 nits).

---

## Important Things to Know Before Testing

1. **Green CI checks can hide failures.** The test workflow lets every test and build step fail without failing the overall job, and it never runs the JavaScript bridge tests. The iPad UI tour test also has zero pass/fail checks—it only takes screenshots, so it passes even if a screen is blank.
2. **The bundle ID is still a placeholder (`com.example.astral`).** You can sideload with it today, but changing it later will wipe your saved app data on the phone and use another slot of your free Apple ID's weekly app limit. Pick your real bundle ID before sharing test builds.
3. **Release builds hide sample data, but keep "Send Logs" and placeholder Settings text.** Users cannot open the debug sample-data mode in Release builds. "Send Logs" is intentionally left on for your device testing (remember to turn it off before a public release), and Settings still shows a few "Placeholder / Pending" labels.
4. **Live lyrics may feel slow on the first few songs.** The lyrics lookup tries `api.spicylyrics.org` first without an API key (an endpoint Android doesn't use). If that server rejects or hangs, every song waits up to 8 seconds before falling back to working sources until it cools down.
5. **Unit tests don't cover real Apple services yet.** The 33 Core tests and 52 Agy2 tests genuinely test parsing, queues, encryption, and zip logs, but they use in-memory fakes—they never test real iOS Keychain, real UserDefaults, real WebKit sign-in, or real audio playback.
6. **Future storage/offline code has a few concurrency bugs.** Two race conditions in the unwired offline encryption and playback cache code, plus missing thread-safety annotations in Storage/Equalizer, should be fixed before those features are turned on.

---

## What to Test on a Real Device First

1. **Sideload & cold launch on your iOS 15 iPhone:** Re-sign `Astral-unsigned.ipa` with AltStore or Sideloadly, trust the certificate, and confirm the app launches cleanly (CI only tests on a modern iOS 18 simulator, never iOS 15).
2. **Spotify & YouTube Music sign-in + audio playback:** Sign in, play a song, seek, and skip. Verify audio actually plays on iOS 15 WebKit.
3. **Lock screen & background audio:** Lock the phone while a song is playing. Confirm audio keeps playing and Lock Screen / Control Center buttons (play, pause, next, scrub) work.
4. **Live lyrics speed & sync:** Open Lyrics on a real Spotify track and check whether it loads quickly or stalls waiting on the first provider, and whether tapping a line seeks the song.
5. **Send Logs:** Tap **Send Logs** in Settings (or on an error) and open the exported `.zip` to verify it contains `summary.json` and `app.log` with no cookies, tokens, or email addresses.
6. **7-day re-sign check (later):** Re-sign in place without deleting the app and verify your login stays intact.
