# Astral iOS port

Native Swift/SwiftUI port of the Astral Android app. GPL-3.0 ([LICENSE](LICENSE)).

## Looking for new maintainers

The original author has stopped developing this port. You are welcome to fork it, open issues and pull requests, or carry it on.

## Status (version 1.1.13, unfinished)

In the last CI run ("iOS tests and simulator smoke", 19 December 2026):

- Passed: simulator build, launch smoke test, iPad check, core tests, provider bridge tests, UI logic tests.
- **Failed:** the `sol-c 25%` test suite (storage, lyrics, extensions) and the screenshot tour UI test.

The unsigned IPA workflow has built successfully at least once, on an earlier commit.

Not verified on a physical iPhone: sign-in and playback. Under iDroid on Android, selected songs stayed on the loading spinner (cause unknown). The interface also differs noticeably from the Android app.

## Where to start

- The two failing checks above.
- [`sol-c 25%/Docs/DEVICE-QA.md`](sol-c%2025%25/Docs/DEVICE-QA.md): what still needs checking on a device.
- [`sol-a 25%/ROUND5-API-REQUESTS.md`](sol-a%2025%25/ROUND5-API-REQUESTS.md): hooks that are not wired yet.
- [`Notes/Astral iOS port.md`](Notes/Astral%20iOS%20port.md): development log with decisions and open questions.

## Layout

Folder names are historical, and build paths depend on them.

| Folder | Contents |
| --- | --- |
| `sol-a 25%` | Core: sign-in, catalog, playback |
| `sol-b 25%` | SwiftUI interface |
| `sol-c 25%` | Storage, lyrics, extensions, `Build/` |
| `CC 25%` | Shared contracts and CI helpers |

## Building

Run the **Build iOS Unsigned IPA** workflow (manual) in your fork, then sideload the `.ipa` with AltStore or Sideloadly; see [`sol-c 25%/Build/SIDELOAD.md`](sol-c%2025%25/Build/SIDELOAD.md). The bundle id is a placeholder, so choose your own.
