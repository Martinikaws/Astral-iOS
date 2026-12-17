# Astral iOS port

Native Swift/SwiftUI rewrite of the Astral Android app, GPL-3.0. Status: **unbuilt**, nothing here has been compiled yet.

- `sol-b 25%` SwiftUI interface, `sol-a 25%` core (sign-in, catalog, playback), `sol-c 25%` storage, lyrics, extensions and `Build/`, `CC 25%` shared contracts.
- `Notes/Astral iOS port.md` is the shared log: decisions, who did what, open questions. Read it first.
- Build: run the "Build iOS Unsigned IPA" workflow (manual), then sideload the .ipa with AltStore or Sideloadly (see `sol-c 25%/Build/SIDELOAD.md`).
- Bundle id is a placeholder until the owner picks one.
