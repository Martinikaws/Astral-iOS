// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)

import XCTest
@testable import AstralExtensions

final class ExtensionPolicyAndThemeTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AstralExtPolicyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func sampleThemeManifestJSON(
        id: String = "io.github.example.midnight_violet",
        accent: String = "#A78BFA",
        background: String = "#090910",
        surface: String = "#131322",
        hide: [String] = ["home.dj", "player.source"],
        nav: [String] = ["home", "search", "library"],
        textScale: Double = 1.05
    ) -> Data {
        let hideJSON = hide.map { "\"\($0)\"" }.joined(separator: ",")
        let navJSON = nav.map { "\"\($0)\"" }.joined(separator: ",")
        let json = """
        {
          "id": "\(id)",
          "name": "Midnight Violet",
          "version": "1.0.0",
          "versionCode": 1,
          "apiVersion": 1,
          "author": "Astral",
          "description": "Deep cosmic dark theme.",
          "main": "main.js",
          "actions": [
            { "name": "ui.style", "why": "Apply Midnight Violet colors" }
          ],
          "ui": {
            "colors": {
              "accent": "\(accent)",
              "background": "\(background)",
              "surface": "\(surface)"
            },
            "hide": [\(hideJSON)],
            "order": { "nav": [\(navJSON)] },
            "styles": { "text": { "scale": \(textScale) } }
          }
        }
        """
        return Data(json.utf8)
    }

    private func sampleLyricsManifestJSON(
        id: String = "io.github.example.demo_lyrics",
        version: String = "1.0.0",
        versionCode: Int = 1,
        replaces: [String] = [],
        conflictsWith: [String] = [],
        hosts: [String] = ["api.example.com"]
    ) -> Data {
        let repJSON = replaces.map { "\"\($0)\"" }.joined(separator: ",")
        let confJSON = conflictsWith.map { "\"\($0)\"" }.joined(separator: ",")
        let hostJSON = hosts.map { "\"\($0)\"" }.joined(separator: ",")
        let json = """
        {
          "id": "\(id)",
          "name": "Demo Lyrics",
          "version": "\(version)",
          "versionCode": \(versionCode),
          "apiVersion": 1,
          "author": "Astral",
          "main": "main.js",
          "replaces": [\(repJSON)],
          "conflictsWith": [\(confJSON)],
          "actions": [
            { "name": "lyrics.provide", "why": "Provide synced lyrics" },
            { "name": "network", "hosts": [\(hostJSON)], "why": "Fetch lyrics" },
            { "name": "storage", "why": "Cache lyrics" }
          ]
        }
        """
        return Data(json.utf8)
    }

    // MARK: - Package ZIP & Theme JSON Tests

    func testStoredAndDeflatedZipPackageReadingAndSecurityChecks() throws {
        let manifestData = sampleThemeManifestJSON()
        let scriptData = Data("// theme\n".utf8)
        let files: [String: Data] = [
            "manifest.json": manifestData,
            "main.js": scriptData,
            "README.md": Data("# Theme\n".utf8),
        ]

        let storedZip = try ExtensionPackage.packFiles(files)
        let storedPkg = try ExtensionPackage.read(zipData: storedZip)
        XCTAssertEqual(storedPkg.manifest.id, "io.github.example.midnight_violet")
        XCTAssertTrue(storedPkg.manifest.isThemeOnly)
        XCTAssertEqual(storedPkg.packageSHA256.count, 64)

        #if canImport(Compression)
        let deflatedZip = ExtensionZipArchive.buildDeflatedZip(files: files)
        let deflatedPkg = try ExtensionPackage.read(zipData: deflatedZip)
        XCTAssertEqual(deflatedPkg.manifest, storedPkg.manifest)
        XCTAssertEqual(deflatedPkg.script, storedPkg.script)
        #endif

        // Unexpected extra file rejected.
        var withExtra = files
        withExtra["evil.sh"] = Data("echo nope".utf8)
        let extraZip = try ExtensionPackage.packFiles(withExtra)
        XCTAssertThrowsError(try ExtensionPackage.read(zipData: extraZip)) { error in
            XCTAssertEqual(error as? ExtensionPackageError, .unexpectedFiles(["evil.sh"]))
        }

        // Unsafe path rejected during packing and reading.
        XCTAssertThrowsError(try ExtensionPackage.packFiles(["../escape.js": Data()])) { error in
            XCTAssertEqual(error as? ExtensionPackageError, .unsafePath("../escape.js"))
        }

        // Corrupted CRC-32 rejected.
        var corrupted = storedZip
        corrupted[corrupted.count / 2] ^= 0xFF
        XCTAssertThrowsError(try ExtensionPackage.read(zipData: corrupted))
    }

    func testStandaloneThemeJSONImportAndRejectionOfNonTheme() throws {
        let themeData = sampleThemeManifestJSON()
        let pkg = try ExtensionPackage.readThemeJSON(themeData)
        XCTAssertEqual(pkg.manifest.id, "io.github.example.midnight_violet")
        XCTAssertTrue(pkg.manifest.isThemeOnly)
        XCTAssertEqual(pkg.manifest.ui?.colors["accent"], "#A78BFA")

        // Non-theme extension JSON must be rejected by readThemeJSON.
        let lyricsData = sampleLyricsManifestJSON()
        XCTAssertThrowsError(try ExtensionPackage.readThemeJSON(lyricsData)) { error in
            XCTAssertEqual(error as? ExtensionPackageError, .notAThemeManifest)
        }
    }

    // MARK: - Theme Composition, Luminance Guard & Protected Surface Shielding

    func testThemeCompositionLuminanceGuardAndProtectedSurfaces() async throws {
        // Bright background (#FFFFFF) and translucent surface (#80111122) must be ignored while accent applies.
        let unsafeStyle = ExtensionUIStyle(
            colors: [
                "accent": "#8B5CF6",
                "background": "#FFFFFF",
                "surface": "#80111122",
            ],
            hide: ["home.dj", "unknown.part"],
            order: ["nav": ["library", "home", "search"]],
            textScale: 1.1
        )
        XCTAssertTrue(unsafeStyle.problems().isEmpty)
        XCTAssertGreaterThanOrEqual(unsafeStyle.warnings().count, 3)

        let darkStyle = ExtensionUIStyle(
            colors: [
                "accent": "#1ED760",
                "background": "#0A0A12",
                "surface": "#141422",
            ],
            hide: ["player.source"],
            order: ["nav": ["home", "search", "library"]],
            textScale: 0.95
        )

        // Priority: unsafeStyle first (accent wins, navOrder wins, textScale wins; background/surface fall through to darkStyle).
        let composed = AppliedExtensionLook.compose([
            ("ext.first", unsafeStyle),
            ("ext.second", darkStyle),
        ])
        XCTAssertEqual(composed.accentARGB, 0xFF8B_5CF6)
        XCTAssertEqual(composed.backgroundARGB, 0xFF0A_0A12)
        XCTAssertEqual(composed.surfaceARGB, 0xFF14_1422)
        XCTAssertEqual(composed.hidden, [.homeDJ, .playerSource])
        XCTAssertEqual(composed.navOrder, ["library", "home", "search"])
        XCTAssertEqual(composed.textScale, 1.1)

        // Coordinator preview + protected surface shielding.
        await MainActor.run {
            let guardObj = ProtectedSurfaceGuard()
            let coord = ExtensionThemeCoordinator(surfaceGuard: guardObj)
            coord.updateInstalledThemes([("ext.second", darkStyle)])
            XCTAssertEqual(coord.effectiveLook.accentARGB, 0xFF1E_D760)
            XCTAssertFalse(coord.isShielded)

            // Live preview overrides installed look without mutating it.
            coord.beginPreview(extensionId: "ext.preview", style: unsafeStyle)
            XCTAssertEqual(coord.effectiveLook.accentARGB, 0xFF8B_5CF6)

            // Protected surface (e.g. sign-in or consent dialog) shields all custom styling.
            let token = guardObj.enter("provider-sign-in")
            XCTAssertTrue(coord.isShielded)
            XCTAssertEqual(coord.effectiveLook, .none)

            guardObj.leave(token)
            XCTAssertFalse(coord.isShielded)
            XCTAssertEqual(coord.effectiveLook.accentARGB, 0xFF8B_5CF6)

            coord.endPreview()
            XCTAssertEqual(coord.effectiveLook.accentARGB, 0xFF1E_D760)
        }
    }

    // MARK: - Update Consent Gate, BlockList & Repository Index

    func testUpdateConsentGateDecisions() {
        let base = ExtensionAcceptedSnapshot(
            id: "io.github.example.ext",
            version: "1.0.0",
            versionCode: 1,
            author: "Alice",
            repo: "alice/ext",
            actions: [
                ExtensionActionRequest(name: "lyrics.provide", why: "Fetch lyrics"),
                ExtensionActionRequest(name: "network", why: "API", hosts: ["api.example.com"]),
            ],
            scriptSHA256: "aaa",
            repoId: "repo-1",
            ownerId: "owner-1"
        )

        // 1. Harmless version bump with same permissions & non-sensitive rights -> Wait (<24h), then Apply (>=24h).
        let harmless = ExtensionAcceptedSnapshot(
            id: "io.github.example.ext",
            version: "1.0.1",
            versionCode: 2,
            author: "Alice",
            repo: "alice/ext",
            actions: base.actions,
            scriptSHA256: "bbb",
            repoId: "repo-1",
            ownerId: "owner-1"
        )
        let firstSeen: Int64 = 1_000_000
        XCTAssertEqual(
            ExtensionUpdateGate.decide(accepted: base, next: harmless, firstSeenMs: firstSeen, nowMs: firstSeen + 1_000),
            .wait(untilEpochMs: firstSeen + ExtensionUpdateGate.delayMs)
        )
        XCTAssertEqual(
            ExtensionUpdateGate.decide(accepted: base, next: harmless, firstSeenMs: firstSeen, nowMs: firstSeen + ExtensionUpdateGate.delayMs),
            .apply
        )

        // 2. Repository transfer (ownerId changed) -> Block.
        let hijacked = ExtensionAcceptedSnapshot(
            id: base.id,
            version: "1.0.2",
            versionCode: 3,
            author: "Alice",
            repo: "alice/ext",
            actions: base.actions,
            scriptSHA256: "ccc",
            repoId: "repo-1",
            ownerId: "owner-999"
        )
        if case .block(let reason) = ExtensionUpdateGate.decide(accepted: base, next: hijacked) {
            XCTAssertTrue(reason.contains("owner id"))
        } else {
            XCTFail("Expected block on ownerId change")
        }

        // 3. New host & changed why -> Ask.
        let expanded = ExtensionAcceptedSnapshot(
            id: base.id,
            version: "1.1.0",
            versionCode: 4,
            author: "Alice",
            repo: "alice/ext",
            actions: [
                ExtensionActionRequest(name: "lyrics.provide", why: "Changed reason"),
                ExtensionActionRequest(name: "network", why: "API", hosts: ["api.example.com", "extra.example.com"]),
            ],
            scriptSHA256: "aaa",
            repoId: "repo-1",
            ownerId: "owner-1"
        )
        if case .ask(let changes) = ExtensionUpdateGate.decide(accepted: base, next: expanded) {
            XCTAssertTrue(changes.contains(where: { $0.kind == .why && $0.key == "lyrics.provide" }))
            XCTAssertTrue(changes.contains(where: { $0.kind == .host && $0.key == "extra.example.com" }))
        } else {
            XCTFail("Expected ask on new host & changed why")
        }

        // 4. Code change in a sensitive extension (critical action) -> Ask with code diff.
        let sensitiveBase = ExtensionAcceptedSnapshot(
            id: "io.github.example.audio",
            version: "1.0.0",
            versionCode: 1,
            author: "Alice",
            actions: [ExtensionActionRequest(name: "audio.source", why: "Stream audio")],
            scriptSHA256: "oldhash"
        )
        let sensitiveNext = ExtensionAcceptedSnapshot(
            id: "io.github.example.audio",
            version: "1.0.1",
            versionCode: 2,
            author: "Alice",
            actions: [ExtensionActionRequest(name: "audio.source", why: "Stream audio")],
            scriptSHA256: "newhash"
        )
        let codeDiff = ExtensionCodeDiff.compute(old: ["main.js": "a\nb"], new: ["main.js": "a\nc\nd"])
        XCTAssertEqual(codeDiff.added, 2)
        XCTAssertEqual(codeDiff.removed, 1)
        if case .ask(let changes) = ExtensionUpdateGate.decide(accepted: sensitiveBase, next: sensitiveNext, code: codeDiff) {
            XCTAssertTrue(changes.contains(where: { $0.kind == .code && $0.critical && $0.addedLines == 2 && $0.removedLines == 1 }))
        } else {
            XCTFail("Expected ask for code change in sensitive extension")
        }
    }

    func testBlockListAndRepositoryIndexResolution() throws {
        let blockJSON = Data("""
        {
          "blocked": [
            { "id": "io.bad.all", "reason": "Malicious" },
            { "id": "io.bad.one", "sha256": ["deadbeef"], "reason": "Bad release" }
          ],
          "flagged": [
            { "id": "io.warn.ext", "reason": "Unmaintained" }
          ]
        }
        """.utf8)
        let list = try ExtensionBlockList.parse(blockJSON)
        XCTAssertNotNil(list.blocks(id: "io.bad.all", sha256: "anything"))
        XCTAssertNotNil(list.blocks(id: "io.bad.one", sha256: "DEADBEEF"))
        XCTAssertNil(list.blocks(id: "io.bad.one", sha256: "other"))
        XCTAssertNotNil(list.flags(id: "io.warn.ext"))

        let indexJSON = Data("""
        {
          "format": 1,
          "name": "Test Repo",
          "extensions": [
            {
              "id": "io.github.example.midnight_violet",
              "name": "Midnight Violet",
              "version": "1.0.0",
              "author": "Astral",
              "url": "releases/theme-1.0.0.zip",
              "sha256": "abc123"
            },
            {
              "id": "io.github.example.local_bad",
              "name": "Local Bad",
              "version": "1.0.0",
              "author": "Astral",
              "url": "http://127.0.0.1/evil.zip"
            }
          ]
        }
        """.utf8)
        let repo = try ExtensionRepositoryIndex.parse(indexJSON)
        let baseURL = URL(string: "https://extensions.example.com/index.json")!
        XCTAssertEqual(
            repo.extensions[0].resolvedDownloadURL(relativeTo: baseURL)?.absoluteString,
            "https://extensions.example.com/releases/theme-1.0.0.zip"
        )
        XCTAssertNil(repo.extensions[1].resolvedDownloadURL(relativeTo: baseURL))
    }

    // MARK: - Policy Manager Lifecycle, Conflicts, Blocklist & Hook Dispatch

    @MainActor
    func testPolicyManagerInstallReloadConflictsBlocklistAndLyricsDispatch() throws {
        let dir = try makeTempDir()
        let manager = ExtensionPolicyManager(extensionsRoot: dir)
        manager.host.httpTransportOverride = { _, _ in
            ExtensionHTTPResponse(status: 200, body: #"{"line":"Policy Works"}"#)
        }

        // Install a Custom Theme JSON -> automatically updates themeCoordinator.
        let themePlan = try manager.stageThemeJSON(sampleThemeManifestJSON())
        try manager.install(plan: themePlan)
        XCTAssertEqual(manager.themeCoordinator.effectiveLook.accentARGB, 0xFFA7_8BFA)
        XCTAssertTrue(manager.themeCoordinator.effectiveLook.hides(.homeDJ))

        // Install a lyrics extension ZIP and dispatch its hook.
        let lyricsScript = """
        myspoti.provide('lyrics', function(track) {
          var r = myspoti.http.get('https://api.example.com/l');
          var d = r.json();
          myspoti.storage.set('last', track.id);
          return { provider: 'Demo', synced: true, lines: [{ time: 500, text: d.line }] };
        });
        """
        let lyricsZip = try ExtensionPackage.packFiles([
            "manifest.json": sampleLyricsManifestJSON(id: "io.github.example.lyrics_a"),
            "main.js": Data(lyricsScript.utf8),
        ])
        let lyricsPlan = try manager.stage(zipData: lyricsZip)
        try manager.install(plan: lyricsPlan)

        let track = ExtensionTrackInfo(id: "t42", uri: "spotify:track:t42", title: "Star", artist: "A")
        let result = manager.dispatchLyricsHook(track: track)
        XCTAssertEqual(result?.lines.first?.text, "Policy Works")
        XCTAssertEqual(manager.host.storage(extensionId: "io.github.example.lyrics_a").get(key: "last"), "\"t42\"")

        // Install a conflicting extension -> disables lyrics_a automatically.
        let conflictingZip = try ExtensionPackage.packFiles([
            "manifest.json": sampleLyricsManifestJSON(
                id: "io.github.example.lyrics_b",
                conflictsWith: ["io.github.example.lyrics_a"]
            ),
            "main.js": Data("// noop".utf8),
        ])
        let conflictPlan = try manager.stage(zipData: conflictingZip)
        XCTAssertEqual(conflictPlan.conflictingInstalledIds, ["io.github.example.lyrics_a"])
        try manager.install(plan: conflictPlan)
        XCTAssertFalse(manager.records.first(where: { $0.id == "io.github.example.lyrics_a" })?.enabled ?? true)

        // Trying to re-enable lyrics_a while lyrics_b is active throws conflictActive.
        XCTAssertThrowsError(try manager.setEnabled(true, id: "io.github.example.lyrics_a")) { err in
            XCTAssertEqual(err as? ExtensionPolicyError, .conflictActive(["io.github.example.lyrics_b"]))
        }

        // Apply blocklist -> disables lyrics_b immediately.
        let disabled = manager.applyBlockList(ExtensionBlockList(blocked: [
            ExtensionBlockList.BlockedEntry(id: "io.github.example.lyrics_b", reason: "Policy test")
        ]))
        XCTAssertEqual(disabled, ["io.github.example.lyrics_b"])
        XCTAssertFalse(manager.records.first(where: { $0.id == "io.github.example.lyrics_b" })?.enabled ?? true)

        // Reload a fresh manager from the same directory -> persisted records and theme survive.
        manager.closeAllRuntimes()
        let reloaded = ExtensionPolicyManager(extensionsRoot: dir)
        XCTAssertEqual(reloaded.records.count, 3)
        XCTAssertEqual(reloaded.themeCoordinator.effectiveLook.accentARGB, 0xFFA7_8BFA)

        // Uninstall theme -> effectiveLook resets to .none.
        reloaded.uninstall(id: "io.github.example.midnight_violet")
        XCTAssertEqual(reloaded.themeCoordinator.effectiveLook, .none)
        reloaded.closeAllRuntimes()
    }
}
