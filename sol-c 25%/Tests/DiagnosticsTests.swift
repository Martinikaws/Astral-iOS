// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)

import Foundation
import XCTest
@testable import AstralDiagnostics

final class DiagnosticsTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("AstralDiagnosticsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    // MARK: - LogRedactor tests

    func testRedactsCookiesAndCookieHeaders() {
        let header = "Request failed Cookie: sp_dc=AQB_SECRET_COOKIE_123; sp_t=abc987; SAPISID=xyz/123"
        let redactedHeader = LogRedactor.redact(header)
        XCTAssertFalse(redactedHeader.contains("AQB_SECRET_COOKIE_123"))
        XCTAssertFalse(redactedHeader.contains("abc987"))
        XCTAssertFalse(redactedHeader.contains("xyz/123"))
        XCTAssertTrue(redactedHeader.contains("Cookie: [REDACTED]"))

        let setCookie = "Response Set-Cookie: __Secure-3PAPISID=topsecret42; Path=/; HttpOnly"
        let redactedSetCookie = LogRedactor.redact(setCookie)
        XCTAssertFalse(redactedSetCookie.contains("topsecret42"))
        XCTAssertTrue(redactedSetCookie.contains("Set-Cookie: [REDACTED]"))

        let inlineCookies = "Values sp_dc=my_sp_dc_val and SAPISID=my_sapisid_val and LOGIN_INFO=my_login_info"
        let redactedInline = LogRedactor.redact(inlineCookies)
        XCTAssertFalse(redactedInline.contains("my_sp_dc_val"))
        XCTAssertFalse(redactedInline.contains("my_sapisid_val"))
        XCTAssertFalse(redactedInline.contains("my_login_info"))
        XCTAssertTrue(redactedInline.contains("sp_dc=[REDACTED]"))
        XCTAssertTrue(redactedInline.contains("SAPISID=[REDACTED]"))
        XCTAssertTrue(redactedInline.contains("LOGIN_INFO=[REDACTED]"))
    }

    func testRedactsAuthorizationHeadersAndTokens() {
        let authHeader = "Authorization: Bearer super_secret_access_token_999; status=401"
        let redactedAuth = LogRedactor.redact(authHeader)
        XCTAssertFalse(redactedAuth.contains("super_secret_access_token_999"))
        XCTAssertTrue(redactedAuth.contains("Authorization: [REDACTED]"))
        XCTAssertTrue(redactedAuth.contains("status=401"))

        let sapisidHeader = "Authorization: SAPISIDHASH 1730000000_0123456789abcdef0123456789abcdef01234567"
        let redactedSapisid = LogRedactor.redact(sapisidHeader)
        XCTAssertFalse(redactedSapisid.contains("0123456789abcdef"))
        XCTAssertTrue(redactedSapisid.contains("Authorization: [REDACTED]"))

        let bareTokens = "Auth Bearer tok_live_123456 and Basic dXNlcjpwYXNz and SAPISIDHASH 1700_deadbeef"
        let redactedBare = LogRedactor.redact(bareTokens)
        XCTAssertFalse(redactedBare.contains("tok_live_123456"))
        XCTAssertFalse(redactedBare.contains("dXNlcjpwYXNz"))
        XCTAssertFalse(redactedBare.contains("1700_deadbeef"))
        XCTAssertTrue(redactedBare.contains("Bearer [REDACTED]"))
        XCTAssertTrue(redactedBare.contains("Basic [REDACTED]"))
        XCTAssertTrue(redactedBare.contains("SAPISIDHASH [REDACTED]"))

        let jwt = "Session eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c expired"
        let redactedJWT = LogRedactor.redact(jwt)
        XCTAssertFalse(redactedJWT.contains("eyJhbGci"))
        XCTAssertTrue(redactedJWT.contains("[REDACTED_JWT]"))
        XCTAssertTrue(redactedJWT.contains("expired"))

        let extraHeaders = "x-access-token: sec_acc_1 client-token=sec_cli_2 refresh_token=sec_ref_3"
        let redactedExtra = LogRedactor.redact(extraHeaders)
        XCTAssertFalse(redactedExtra.contains("sec_acc_1"))
        XCTAssertFalse(redactedExtra.contains("sec_cli_2"))
        XCTAssertFalse(redactedExtra.contains("sec_ref_3"))
    }

    func testRedactsPasswordsAndEmailsInPlainTextAndJSON() {
        let plain = "Sign-in user alice.tester+ios@example.com password=MySuperSecret!123 pwd='AnotherSecret'"
        let redactedPlain = LogRedactor.redact(plain)
        XCTAssertFalse(redactedPlain.contains("alice.tester"))
        XCTAssertFalse(redactedPlain.contains("example.com"))
        XCTAssertFalse(redactedPlain.contains("MySuperSecret"))
        XCTAssertFalse(redactedPlain.contains("AnotherSecret"))
        XCTAssertTrue(redactedPlain.contains("[REDACTED_EMAIL]"))
        XCTAssertTrue(redactedPlain.contains("password=[REDACTED]"))
        XCTAssertTrue(redactedPlain.contains("pwd=[REDACTED]"))

        let json = #"{"email": "bob@music.org", "password": "hunter2", "access_token": "abc.def.ghi", "status": "ok"}"#
        let redactedJSON = LogRedactor.redact(json)
        XCTAssertFalse(redactedJSON.contains("bob@music.org"))
        XCTAssertFalse(redactedJSON.contains("hunter2"))
        XCTAssertFalse(redactedJSON.contains("abc.def.ghi"))
        XCTAssertTrue(redactedJSON.contains(#""email":"[REDACTED]""#))
        XCTAssertTrue(redactedJSON.contains(#""password":"[REDACTED]""#))
        XCTAssertTrue(redactedJSON.contains(#""access_token":"[REDACTED]""#))
        XCTAssertTrue(redactedJSON.contains(#""status": "ok""#))
    }

    func testRedactsFullURLsToHostAndPathOnly() {
        let signInURL = "Loaded https://accounts.spotify.com/login?continue=https%3A%2F%2Fopen.spotify.com%2F&code=secret_oauth_code#frag"
        let redactedSignIn = LogRedactor.redact(signInURL)
        XCTAssertEqual(redactedSignIn, "Loaded accounts.spotify.com/login")
        XCTAssertFalse(redactedSignIn.contains("?"))
        XCTAssertFalse(redactedSignIn.contains("secret_oauth_code"))
        XCTAssertFalse(redactedSignIn.contains("#frag"))

        let userInfoURL = "Proxy https://alice:secretpass@open.spotify.com/collection/tracks?offset=0&access_token=xyz"
        let redactedUserInfo = LogRedactor.redact(userInfoURL)
        XCTAssertEqual(redactedUserInfo, "Proxy open.spotify.com/collection/tracks")
        XCTAssertFalse(redactedUserInfo.contains("alice"))
        XCTAssertFalse(redactedUserInfo.contains("secretpass"))
        XCTAssertFalse(redactedUserInfo.contains("offset=0"))

        let barePath = "Redirected to /callback?code=12345&state=abcdef"
        let redactedBare = LogRedactor.redact(barePath)
        XCTAssertEqual(redactedBare, "Redirected to /callback")
        XCTAssertFalse(redactedBare.contains("12345"))

        let safeSummary = LogRedactor.safeURLSummary(
            URL(string: "https://user:pw@music.youtube.com/watch?v=dQw4w9WgXcQ&list=PL123#t=30")
        )
        XCTAssertEqual(safeSummary, "music.youtube.com/watch")
        XCTAssertEqual(LogRedactor.safeURLSummary(nil), "none")
    }

    func testPreservesSafeDiagnosticTextAndSanitizesControlCharacters() {
        let safe = "[open.spotify.com] playback start mode=web trackURI=spotify:track:4cOdK2wGLETKBW3PvgPWqT"
        XCTAssertEqual(LogRedactor.redact(safe), safe)

        let injected = "Line one\nFAKE [ERROR] injected\r\nLine two"
        let redacted = LogRedactor.redact(injected)
        XCTAssertFalse(redacted.contains("\n"))
        XCTAssertFalse(redacted.contains("\r"))
        XCTAssertEqual(redacted, "Line one FAKE [ERROR] injected Line two")

        let longText = String(repeating: "a", count: 200)
        let capped = LogRedactor.redact(longText, maxLength: 64)
        XCTAssertEqual(capped.count, 64)
        XCTAssertTrue(capped.hasSuffix("…"))

        // Redaction must be idempotent (re-redacting on export produces the exact same output).
        let once = LogRedactor.redact("Authorization: Bearer secret123; Cookie: sp_dc=abc; x-access-token: def")
        let twice = LogRedactor.redact(once)
        XCTAssertEqual(once, twice)
        XCTAssertFalse(once.contains("[REDACTED]]"))
    }

    // MARK: - AppLogStore tests

    func testAppLogStoreRedactsAtWriteTimeCapsRingBufferAndCappedFile() throws {
        let logFile = tempRoot.appendingPathComponent("diagnostics/app.log")
        let store = AppLogStore(
            fileURL: logFile,
            maxEntries: 5,
            maxFileBytes: 1200,
            isEnabled: true
        )

        store.log(
            category: .signIn,
            level: .info,
            message: "Opened https://accounts.spotify.com/login?code=secret999 for tester@example.com Cookie: sp_dc=leak123"
        )

        let firstEntries = store.recentLines()
        XCTAssertEqual(firstEntries.count, 1)
        XCTAssertTrue(firstEntries[0].contains("accounts.spotify.com/login"))
        XCTAssertFalse(firstEntries[0].contains("secret999"))
        XCTAssertFalse(firstEntries[0].contains("tester@example.com"))
        XCTAssertFalse(firstEntries[0].contains("leak123"))

        let diskText = try String(contentsOf: logFile, encoding: .utf8)
        XCTAssertFalse(diskText.contains("secret999"))
        XCTAssertFalse(diskText.contains("tester@example.com"))
        XCTAssertFalse(diskText.contains("leak123"))

        // Overflow both ring buffer (5 entries) and file cap (1200 bytes).
        for index in 1...40 {
            store.log(
                category: .playback,
                level: .info,
                message: "Playback event \(index) payload=\(String(repeating: "x", count: 60))"
            )
        }

        let recent = store.recentLines()
        XCTAssertEqual(recent.count, 5)
        XCTAssertTrue(recent.first?.contains("Playback event 36") == true)
        XCTAssertTrue(recent.last?.contains("Playback event 40") == true)

        let attrs = try FileManager.default.attributesOfItem(atPath: logFile.path)
        let size = (attrs[.size] as? NSNumber)?.intValue ?? Int.max
        XCTAssertLessThanOrEqual(size, 1200)

        let persisted = store.exportLogText()
        XCTAssertTrue(persisted.contains("Playback event 40"))
        // Persisted file should survive a fresh store instance pointed at the same file.
        let reloaded = AppLogStore(fileURL: logFile, maxEntries: 5, maxFileBytes: 1200, isEnabled: true)
        XCTAssertTrue(reloaded.exportLogText().contains("Playback event 40"))
    }

    func testAppLogStoreDisabledSwitchWritesNothing() {
        let logFile = tempRoot.appendingPathComponent("disabled/app.log")
        let store = AppLogStore(fileURL: logFile, maxEntries: 10, maxFileBytes: 4096, isEnabled: false)

        store.log(category: .app, level: .info, message: "Should not be recorded")
        XCTAssertTrue(store.recentLines().isEmpty)
        XCTAssertEqual(store.exportLogText(), "")
        XCTAssertFalse(FileManager.default.fileExists(atPath: logFile.path))
    }

    // MARK: - MetricKitDiagnosticsStore tests

    func testMetricKitStoreSavesDeduplicatesRedactsAndCapsPayloads() throws {
        let dir = tempRoot.appendingPathComponent("metrickit", isDirectory: true)
        let store = MetricKitDiagnosticsStore(directory: dir, maxPayloads: 2, maxPayloadBytes: 4096, isEnabled: true)

        let payload1 = Data(#"{"crashDiagnostics":[{"callStackTree":{"email":"user@example.com"}}]}"#.utf8)
        let saved1 = store.savePayloadData(payload1, timestamp: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertNotNil(saved1)

        // Identical payload must be deduplicated.
        let duplicate = store.savePayloadData(payload1, timestamp: Date(timeIntervalSince1970: 1_700_000_010))
        XCTAssertNil(duplicate)
        XCTAssertEqual(store.savedPayloadFiles().count, 1)

        if let saved1 {
            let savedData = try Data(contentsOf: saved1)
            let savedString = try XCTUnwrap(String(data: savedData, encoding: .utf8))
            XCTAssertFalse(savedString.contains("user@example.com"))
            // Must remain valid JSON after redaction.
            XCTAssertNoThrow(try JSONSerialization.jsonObject(with: savedData))
        }

        let payload2 = Data(#"{"hangDiagnostics":[{"duration":2500}]}"#.utf8)
        let payload3 = Data(#"{"cpuExceptionDiagnostics":[{"cpuTime":99}]}"#.utf8)
        XCTAssertNotNil(store.savePayloadData(payload2, timestamp: Date(timeIntervalSince1970: 1_700_000_020)))
        XCTAssertNotNil(store.savePayloadData(payload3, timestamp: Date(timeIntervalSince1970: 1_700_000_030)))

        // Cap of 2 keeps the two newest payloads.
        XCTAssertEqual(store.savedPayloadFiles().count, 2)

        let disabledStore = MetricKitDiagnosticsStore(
            directory: tempRoot.appendingPathComponent("mk-disabled", isDirectory: true),
            isEnabled: false
        )
        XCTAssertNil(disabledStore.savePayloadData(payload1))
        XCTAssertTrue(disabledStore.savedPayloadFiles().isEmpty)
    }

    // MARK: - DiagnosticArchiveBuilder tests

    func testBuildZipCreatesValidPKZipArchiveAndStagingContainsRequiredMetadata() throws {
        let logStore = AppLogStore(
            fileURL: tempRoot.appendingPathComponent("logs/app.log"),
            maxEntries: 50,
            maxFileBytes: 64 * 1024,
            isEnabled: true
        )
        logStore.log(category: .signIn, level: .info, message: "Spotify signInState connecting -> failed")
        logStore.log(
            category: .playback,
            level: .error,
            message: "Failed with Authorization: Bearer top_secret_tok for user@example.com"
        )

        let metricKitStore = MetricKitDiagnosticsStore(
            directory: tempRoot.appendingPathComponent("mk", isDirectory: true),
            isEnabled: true
        )
        metricKitStore.savePayloadData(Data(#"{"crashDiagnostics":[]}"#.utf8))

        let snapshot = DiagnosticStateSnapshot(
            device: DeviceDiagnosticsInfo(
                appName: "Astral",
                bundleIdentifier: "com.example.astral",
                appVersion: "0.1.0",
                appBuild: "42",
                modelIdentifier: DeviceDiagnosticsInfo.hardwareModelIdentifier(),
                systemName: "iOS",
                systemVersion: "15.8",
                osVersionString: "Version 15.8",
                isSimulator: true
            ),
            signIn: SignInDiagnosticState(
                authStage: "welcome",
                provider: "spotify",
                coreSignInState: "failed",
                isRestoring: false,
                isSigningOut: false,
                isSignInSheetPresented: true,
                signInFailure: "pageLoadTimedOut",
                lastError: "Failed at https://accounts.spotify.com/login?code=secret for alice@example.com"
            ),
            playback: PlaybackDiagnosticState(
                mode: "live",
                isPlaying: false,
                isBuffering: false,
                isAdPlaying: false,
                hasCurrentTrack: true,
                currentTrackURI: "spotify:track:4cOdK2wGLETKBW3PvgPWqT",
                queueCount: 3,
                currentQueueIndex: 0,
                positionSeconds: 12,
                durationSeconds: 213,
                playbackFailure: "playerUnavailable",
                errorMessage: "Player unavailable"
            )
        )

        // Verify staged contents directly.
        let stageDir = tempRoot.appendingPathComponent("stage-check", isDirectory: true)
        let summary = try DiagnosticArchiveBuilder.populateStagingDirectory(
            stageDir,
            snapshot: snapshot,
            logStore: logStore,
            metricKitStore: metricKitStore
        )
        XCTAssertEqual(summary.device.appVersion, "0.1.0")
        XCTAssertEqual(summary.device.appBuild, "42")
        XCTAssertEqual(summary.device.systemVersion, "15.8")
        XCTAssertFalse(summary.device.modelIdentifier.isEmpty)
        XCTAssertEqual(summary.signInState.coreSignInState, "failed")
        XCTAssertEqual(summary.playbackState.playbackFailure, "playerUnavailable")
        XCTAssertEqual(summary.metricKitPayloadCount, 1)
        XCTAssertEqual(summary.logLineCount, 2)

        let summaryText = try String(contentsOf: stageDir.appendingPathComponent("summary.json"), encoding: .utf8)
        XCTAssertFalse(summaryText.contains("code=secret"))
        XCTAssertFalse(summaryText.contains("alice@example.com"))
        XCTAssertTrue(summaryText.contains("accounts.spotify.com/login"))

        let logText = try String(contentsOf: stageDir.appendingPathComponent("app.log"), encoding: .utf8)
        XCTAssertFalse(logText.contains("top_secret_tok"))
        XCTAssertFalse(logText.contains("user@example.com"))
        XCTAssertTrue(logText.contains("Authorization: [REDACTED]"))

        let mkDir = stageDir.appendingPathComponent("metrickit", isDirectory: true)
        let mkFiles = try FileManager.default.contentsOfDirectory(atPath: mkDir.path)
        XCTAssertEqual(mkFiles.count, 1)

        // Verify NSFileCoordinator(.forUploading) produces a real PKZIP archive.
        let outputDir = tempRoot.appendingPathComponent("out", isDirectory: true)
        let zipURL = try DiagnosticArchiveBuilder.buildZip(
            snapshot: snapshot,
            logStore: logStore,
            metricKitStore: metricKitStore,
            outputDirectory: outputDir,
            isEnabled: true
        )
        XCTAssertEqual(zipURL.pathExtension, "zip")
        let zipData = try Data(contentsOf: zipURL)
        XCTAssertGreaterThan(zipData.count, 32)
        // Standard PKZIP local file header signature: 0x50 0x4B 0x03 0x04 ("PK\x03\x04").
        XCTAssertEqual(Array(zipData.prefix(4)), [0x50, 0x4B, 0x03, 0x04])
    }

    func testBuildZipDisabledSwitchThrowsDisabled() {
        let snapshot = DiagnosticStateSnapshot(
            device: DeviceDiagnosticsInfo.current(),
            signIn: SignInDiagnosticState(
                authStage: "welcome",
                provider: "spotify",
                coreSignInState: "idle",
                isRestoring: false,
                isSigningOut: false,
                isSignInSheetPresented: false
            ),
            playback: PlaybackDiagnosticState(
                mode: "local",
                isPlaying: false,
                isBuffering: false,
                isAdPlaying: false,
                hasCurrentTrack: false,
                queueCount: 0,
                positionSeconds: 0,
                durationSeconds: 0
            )
        )

        XCTAssertThrowsError(
            try DiagnosticArchiveBuilder.buildZip(
                snapshot: snapshot,
                outputDirectory: tempRoot,
                isEnabled: false
            )
        ) { error in
            XCTAssertEqual(error as? DiagnosticArchiveError, .disabled)
        }
    }

    func testRedactsProviderCookiesInJSON() {
        let json = #"{"sp_dc": "secret_sp_dc_value", "sapisid": "secret_sapisid", "status": "ok"}"#
        let redacted = LogRedactor.redact(json)
        XCTAssertFalse(redacted.contains("secret_sp_dc_value"))
        XCTAssertFalse(redacted.contains("secret_sapisid"))
        XCTAssertTrue(redacted.contains(#""sp_dc":"[REDACTED]""#))
        XCTAssertTrue(redacted.contains(#""sapisid":"[REDACTED]""#))
        XCTAssertTrue(redacted.contains(#""status": "ok""#))
    }

    func testMetricKitOversizedMultibytePayloadStaysValidUTF8AndJSON() throws {
        let dir = tempRoot.appendingPathComponent("metrickit-oversized", isDirectory: true)
        let store = MetricKitDiagnosticsStore(directory: dir, maxPayloads: 2, maxPayloadBytes: 1024, isEnabled: true)

        // Multi-byte UTF-8 characters (4 bytes each) crossing the 1024-byte cap.
        let repeatedEmoji = String(repeating: "🎵", count: 600)
        let hugePayload = Data("{\"crashDiagnostics\":[{\"note\":\"\(repeatedEmoji)\"}]}".utf8)
        let savedURL = try XCTUnwrap(store.savePayloadData(hugePayload))
        let savedData = try Data(contentsOf: savedURL)

        XCTAssertLessThanOrEqual(savedData.count, 1024)
        XCTAssertNotNil(String(data: savedData, encoding: .utf8))
        let jsonObject = try XCTUnwrap(JSONSerialization.jsonObject(with: savedData) as? [String: Any])
        XCTAssertEqual(jsonObject["truncated"] as? Bool, true)

        // Ensure archive staging counts and copies the truncated valid JSON payload cleanly.
        let stageDir = tempRoot.appendingPathComponent("stage-oversized", isDirectory: true)
        let snapshot = DiagnosticStateSnapshot(
            device: DeviceDiagnosticsInfo.current(),
            signIn: SignInDiagnosticState(
                authStage: "welcome",
                provider: "spotify",
                coreSignInState: "idle",
                isRestoring: false,
                isSigningOut: false,
                isSignInSheetPresented: false
            ),
            playback: PlaybackDiagnosticState(
                mode: "local",
                isPlaying: false,
                isBuffering: false,
                isAdPlaying: false,
                hasCurrentTrack: false,
                queueCount: 0,
                positionSeconds: 0,
                durationSeconds: 0
            )
        )
        let summary = try DiagnosticArchiveBuilder.populateStagingDirectory(
            stageDir,
            snapshot: snapshot,
            logStore: AppLogStore(fileURL: tempRoot.appendingPathComponent("empty.log"), isEnabled: true),
            metricKitStore: store
        )
        XCTAssertEqual(summary.metricKitPayloadCount, 1)
    }
}
