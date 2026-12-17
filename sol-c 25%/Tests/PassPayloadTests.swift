// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)

import XCTest
@testable import AstralPass
@testable import AstralStorage

final class PassPayloadTests: XCTestCase {
    func testPassPayloadFullRoundTrip() throws {
        let original = PassPayload(
            version: 1,
            from: "iPhone 15 Pro",
            prefs: [
                "settings_prefs": [
                    "look": .string("STARRY_NIGHT"),
                    "crossfade_seconds": .int(6),
                    "autoplay_similar": .bool(true),
                    "last_sync_ms": .int64(1_700_000_000_000),
                    "gain": .float(1.5),
                    "tags": .stringSet(["alpha", "beta"]),
                ],
                "myspoti_prefs": [
                    "automix_on": .bool(true),
                ],
            ],
            extensions: [
                PassExtension(
                    id: "com.example.ext",
                    packageZip: "UEsFBgAAAAAAAAAAAAAAAAAAAAAAAA==",
                    granted: ["network", "audio"],
                    enabled: false,
                    storage: "{\"k\":\"v\"}",
                    settings: "{\"quality\":\"high\"}"
                ),
                PassExtension(
                    id: "com.example.minimal",
                    packageZip: "AAAA"
                ),
            ],
            extensionFiles: [
                "registry.json": "e30=",
                "com.example.ext/package.zip": "UEsFBgAAAAAAAAAAAAAAAAAAAAAAAA==",
            ],
            cookies: [
                PassCookie(name: "sp_dc", value: "token-value"),
                PassCookie(name: "sp_key", value: "key-value"),
            ]
        )

        let bytes = try original.toJSONBytes(sortedKeys: true)
        let decoded = try PassPayload.fromJSONBytes(bytes)
        XCTAssertEqual(decoded, original)
        XCTAssertTrue(decoded.isSupportedVersion)
    }

    func testDecodesAndroidMinimalJsonWithDefaultsAndUnknownKeys() throws {
        // Kotlin Json { encodeDefaults = false } omits version=1, empty lists/maps, default enabled=true, and empty PassPref.v.
        let androidJSON = """
        {
          "from": "Pixel 8",
          "prefs": {
            "settings_prefs": {
              "look": {"t": "s", "v": "GLASSIFY"},
              "empty_str": {"t": "s"},
              "flags": {"t": "ss", "set": ["x", "y"]},
              "empty_set": {"t": "ss"}
            }
          },
          "extensions": [
            {"id": "ext1", "packageZip": "YWJj"}
          ],
          "cookies": [
            {"name": "a", "value": "b"}
          ],
          "futureField": {"ignored": true}
        }
        """
        let decoded = try PassPayload.fromJSONBytes(Data(androidJSON.utf8))
        XCTAssertEqual(decoded.version, 1)
        XCTAssertEqual(decoded.from, "Pixel 8")
        XCTAssertEqual(decoded.prefs["settings_prefs"]?["look"], PassPrefValue.string("GLASSIFY"))
        XCTAssertEqual(decoded.prefs["settings_prefs"]?["empty_str"], PassPrefValue.string(""))
        XCTAssertEqual(decoded.prefs["settings_prefs"]?["flags"], PassPrefValue.stringSet(["x", "y"]))
        XCTAssertEqual(decoded.prefs["settings_prefs"]?["empty_set"], PassPrefValue.stringSet([]))
        XCTAssertEqual(decoded.extensions.count, 1)
        XCTAssertEqual(decoded.extensions.first?.enabled, true)
        XCTAssertEqual(decoded.extensions.first?.granted, [])
        XCTAssertNil(decoded.extensions.first?.storage)
        XCTAssertEqual(decoded.extensionFiles, [:])
        XCTAssertEqual(decoded.cookies, [PassCookie(name: "a", value: "b")])
    }

    func testExclusionListsMatchAndroidPassAndroid() {
        // Exact NOT_SENT entries
        XCTAssertFalse(PassExclusionFilter.isSuiteSent("WebViewChromiumPrefs"))
        XCTAssertFalse(PassExclusionFilter.isSuiteSent("AwOriginVisitLoggerPrefs"))
        XCTAssertFalse(PassExclusionFilter.isSuiteSent("library_outbox"))
        XCTAssertFalse(PassExclusionFilter.isSuiteSent("RecentItems"))
        XCTAssertFalse(PassExclusionFilter.isSuiteSent("myspoti_last_track"))

        // Case-insensitive NOT_SENT_PARTS substrings
        XCTAssertFalse(PassExclusionFilter.isSuiteSent("SpotiflacSession"))
        XCTAssertFalse(PassExclusionFilter.isSuiteSent("SpotiflacSession_1.2.3"))
        XCTAssertFalse(PassExclusionFilter.isSuiteSent("auth_token_store"))
        XCTAssertFalse(PassExclusionFilter.isSuiteSent("device_info"))
        XCTAssertFalse(PassExclusionFilter.isSuiteSent("android.app.prefs"))
        XCTAssertFalse(PassExclusionFilter.isSuiteSent("pass_pairing"))

        // Allowed suites & OWN_KEYS
        XCTAssertTrue(PassExclusionFilter.isSuiteSent("myspoti_prefs"))
        XCTAssertTrue(PassExclusionFilter.isSuiteSent("settings_prefs"))
        XCTAssertTrue(PassExclusionFilter.isSuiteSent("LosslessPref"))
        XCTAssertFalse(PassExclusionFilter.isKeySent(suite: "myspoti_prefs", key: "SetupDone"))
        XCTAssertTrue(PassExclusionFilter.isKeySent(suite: "myspoti_prefs", key: "automix_on"))

        // Extension file path safety
        XCTAssertTrue(PassExclusionFilter.isExtensionFilePathAllowed("registry.json"))
        XCTAssertTrue(PassExclusionFilter.isExtensionFilePathAllowed("ext1/package.zip"))
        XCTAssertFalse(PassExclusionFilter.isExtensionFilePathAllowed("../escape.txt"))
        XCTAssertFalse(PassExclusionFilter.isExtensionFilePathAllowed("/abs/path"))
        XCTAssertFalse(PassExclusionFilter.isExtensionFilePathAllowed("cache/tmp.bin"))
        XCTAssertFalse(PassExclusionFilter.isExtensionFilePathAllowed("ext1/log.txt"))
    }

    func testFilteredTransferAndStoreRoundTrip() throws {
        let sourceStore = InMemoryPreferenceStore()
        let sourceSettings = AppSettings(store: sourceStore)
        sourceSettings.look = .squared
        sourceSettings.setupDone = true
        sourceSettings.automixEnabled = true

        let rawPayload = PassPayload(
            from: "iPhone",
            prefs: [
                "settings_prefs": ["look": .string("SQUARED")],
                "myspoti_prefs": [
                    "SetupDone": .bool(true),
                    "LoggedIn": .bool(true),
                    "automix_on": .bool(true),
                ],
                "SpotiflacSession_1.0": ["session_secret": .string("secret")],
                "RecentItems": ["items": .string("[]")],
            ],
            extensionFiles: [
                "registry.json": "e30=",
                "../evil": "YmFk",
                "cache/file": "Y2FjaGU=",
                "ext/log.txt": "bG9n",
            ],
            cookies: PassCookie.parseCookieHeader("sp_dc=abc=123; invalid; =empty; sp_t=xyz")
        )

        let filtered = rawPayload.filteredForTransfer()
        XCTAssertNil(filtered.prefs["SpotiflacSession_1.0"])
        XCTAssertNil(filtered.prefs["RecentItems"])
        XCTAssertNil(filtered.prefs["myspoti_prefs"]?["SetupDone"])
        XCTAssertNil(filtered.prefs["myspoti_prefs"]?["LoggedIn"])
        XCTAssertFalse(PassExclusionFilter.isKeySent(suite: "myspoti_prefs", key: "LoggedIn"))
        XCTAssertEqual(filtered.prefs["myspoti_prefs"]?["automix_on"], PassPrefValue.bool(true))
        XCTAssertEqual(filtered.extensionFiles, ["registry.json": "e30="])
        XCTAssertEqual(filtered.cookies, [
            PassCookie(name: "sp_dc", value: "abc=123"),
            PassCookie(name: "sp_t", value: "xyz"),
        ])

        let exported = PassPayload.export(from: "iPhone", preferenceStore: sourceStore)
        let bytes = try exported.toJSONBytes()
        let decoded = try PassPayload.fromJSONBytes(bytes)

        let targetStore = InMemoryPreferenceStore()
        let targetSettings = AppSettings(store: targetStore)
        decoded.applyPreferences(to: targetStore)
        XCTAssertEqual(targetSettings.look, .squared)
        XCTAssertTrue(targetSettings.automixEnabled)
        XCTAssertFalse(targetSettings.setupDone)
    }

    func testExtensionFilesBundleAndCookieHelpers() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("astral-pass-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let srcDir = tempRoot.appendingPathComponent("src-ext", isDirectory: true)
        let dstDir = tempRoot.appendingPathComponent("dst-ext", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir.appendingPathComponent("ext1", isDirectory: true), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: srcDir.appendingPathComponent("cache", isDirectory: true), withIntermediateDirectories: true)

        try Data("{\"extensions\":[]}".utf8).write(to: srcDir.appendingPathComponent("registry.json"))
        try Data("zipbytes".utf8).write(to: srcDir.appendingPathComponent("ext1/package.zip"))
        try Data("ignore-log".utf8).write(to: srcDir.appendingPathComponent("ext1/log.txt"))
        try Data("ignore-cache".utf8).write(to: srcDir.appendingPathComponent("cache/tmp.bin"))

        let collected = try PassPayload.collectExtensionFiles(from: srcDir)
        XCTAssertEqual(Set(collected.keys), ["registry.json", "ext1/package.zip"])

        let payload = PassPayload(from: "iPhone", extensionFiles: collected)
        let written = try payload.applyExtensionFiles(to: dstDir)
        XCTAssertEqual(written, 2)
        XCTAssertEqual(try String(contentsOf: dstDir.appendingPathComponent("registry.json")), "{\"extensions\":[]}")
        XCTAssertEqual(try String(contentsOf: dstDir.appendingPathComponent("ext1/package.zip")), "zipbytes")

        let cookie = PassCookie(name: "sp_dc", value: "abc123")
        XCTAssertEqual(cookie.toSetCookieHeader(), "sp_dc=abc123; Domain=.spotify.com; Path=/; Max-Age=31536000; Secure")
        XCTAssertNotNil(cookie.toHTTPCookie())
    }
}
