# Astral iOS · First device test

**One blocker on the standard iPhone layout.** Add two songs to the queue before playing anything. The queue has no way to open or start. Tapping a song replaces it. To continue testing, play a song first and then add the others.

**Use a test Spotify account.** An empty heart can say “Add to Liked Songs” for a song you already saved. Tapping it can ask Spotify to remove the song. Check the result in Spotify itself. Keep diagnostic files private. They can contain song IDs from a previous account.

The build and simulator tour are encouraging. Real sign-in, protected audio, background play and lock-screen controls have never been tested. Record the build, phone model, iOS version and the first step that fails. Start with the iOS 15 phone, then repeat on a newer iPhone and an iPad.

## Test in this order

1. **Sign in and reopen.** Cancel Spotify login once, retry, find a real playlist and relaunch. Try again offline. Repeat with YouTube Music separately. Its library is unavailable in this version.
2. **Listen.** Check actual sound at low volume. Pause, seek, skip and let a song finish. Lock the phone, press Next then Pause without unlocking, and compare the displayed song with what you hear. Disconnect headphones while a song starts.
3. **Check saved songs.** Use 31 or more disposable saved songs. Search for one before opening Liked Songs. After testing the heart, remove a song near the top, scroll and refresh. Check the count and the former 31st song. Long Spotify playlists currently show only the first 30 entries at most.
4. **Check lyrics and sign-out.** Tap a lyric and listen for the right line. Switch accounts and look for the previous library or playback history. Inspect logs locally before sharing anything.

**After two passes** · 1 blocker, 32 important issues and 10 minor issues. Code confirms 39 findings. Four remain unverified. Several storage issues concern features outside the current player.
