// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)

import XCTest
@testable import AstralDistribution

final class ReleaseUpdateCheckerTests: XCTestCase {
    func testSideloadDistributionCapabilitiesHonesty() {
        XCTAssertFalse(SideloadDistributionCapabilities.supportsHomeScreenWidget)
        XCTAssertFalse(SideloadDistributionCapabilities.supportsCarPlay)
        XCTAssertFalse(SideloadDistributionCapabilities.supportsWatchCompanion)
        XCTAssertTrue(SideloadDistributionCapabilities.supportsLockScreenNowPlaying)
        XCTAssertFalse(SideloadDistributionCapabilities.isUpdateNoticeEnabled())
    }

    func testDisabledByDefaultPerformsZeroNetworkCalls() async {
        final class Counter: @unchecked Sendable {
            var calls = 0
        }
        let counter = Counter()
        let result = await ReleaseUpdateChecker.check(
            config: .disabledByDefault,
            currentVersion: "0.1.0",
            currentBuild: 1,
            fetcher: { _, _ in
                counter.calls += 1
                return Data()
            }
        )
        XCTAssertEqual(result, .disabled)
        XCTAssertEqual(counter.calls, 0)

        // Non-HTTPS manifest URL is also treated as disabled.
        let httpConfig = ReleaseUpdateConfig(manifestURL: URL(string: "http://example.com/ios-version.json"))
        XCTAssertNil(httpConfig.manifestURL)
    }

    func testVersionComparisonAndUpdateDetection() async {
        XCTAssertLessThan(ReleaseUpdateChecker.compareVersions("1.1.13", "1.2.0"), 0)
        XCTAssertEqual(ReleaseUpdateChecker.compareVersions("1.1.13", "1.1.13"), 0)
        XCTAssertGreaterThan(ReleaseUpdateChecker.compareVersions("2.0.0", "1.9.9"), 0)
        XCTAssertEqual(ReleaseUpdateChecker.compareVersions("1.2.0-beta.1", "1.2.0"), 0)

        let cfg = ReleaseUpdateConfig(manifestURL: URL(string: "https://example.com/ios-version.json"))
        let newerJSON = Data("""
        {
          "latestVersion": "1.2.0",
          "latestBuild": 12,
          "downloadURL": "https://example.com/releases/v1.2.0",
          "releaseNotes": "Round 5 release",
          "minIOSVersion": "15.0"
        }
        """.utf8)

        let updateRes = await ReleaseUpdateChecker.check(
            config: cfg,
            currentVersion: "1.1.13",
            currentBuild: 10,
            deviceIOSVersion: "15.8",
            fetcher: { _, _ in newerJSON }
        )
        if case .updateAvailable(let notice) = updateRes {
            XCTAssertEqual(notice.latestVersion, "1.2.0")
            XCTAssertEqual(notice.latestBuild, 12)
            XCTAssertEqual(notice.downloadURL.absoluteString, "https://example.com/releases/v1.2.0")
            XCTAssertEqual(notice.releaseNotes, "Round 5 release")
        } else {
            XCTFail("Expected updateAvailable, got \(updateRes)")
        }

        // Same version, newer build -> update available.
        let buildBump = await ReleaseUpdateChecker.check(
            config: cfg,
            currentVersion: "1.2.0",
            currentBuild: 11,
            deviceIOSVersion: "15.8",
            fetcher: { _, _ in newerJSON }
        )
        if case .updateAvailable = buildBump {} else {
            XCTFail("Expected updateAvailable on build bump")
        }

        // Same version & same build -> upToDate.
        let currentRes = await ReleaseUpdateChecker.check(
            config: cfg,
            currentVersion: "1.2.0",
            currentBuild: 12,
            deviceIOSVersion: "15.8",
            fetcher: { _, _ in newerJSON }
        )
        XCTAssertEqual(currentRes, .upToDate)

        // Device below minIOSVersion -> upToDate (do not nag user with incompatible update).
        let ios16Only = Data("""
        {
          "latestVersion": "2.0.0",
          "latestBuild": 20,
          "downloadURL": "https://example.com/releases/v2.0.0",
          "minIOSVersion": "16.0"
        }
        """.utf8)
        let gatedRes = await ReleaseUpdateChecker.check(
            config: cfg,
            currentVersion: "1.2.0",
            currentBuild: 12,
            deviceIOSVersion: "15.8",
            fetcher: { _, _ in ios16Only }
        )
        XCTAssertEqual(gatedRes, .upToDate)
    }

    func testSilentFailureOnUnreachableOrUnsafeDownloadURL() async {
        let cfg = ReleaseUpdateConfig(manifestURL: URL(string: "https://example.com/ios-version.json"))

        // Network failure -> silentFailure.
        let netFail = await ReleaseUpdateChecker.check(
            config: cfg,
            currentVersion: "1.0.0",
            currentBuild: 1,
            fetcher: { _, _ in throw URLError(.notConnectedToInternet) }
        )
        XCTAssertEqual(netFail, .silentFailure)

        // Insecure http:// download URL -> silentFailure.
        let insecureJSON = Data("""
        {
          "latestVersion": "2.0.0",
          "latestBuild": 20,
          "downloadURL": "http://example.com/insecure.ipa"
        }
        """.utf8)
        let insecureRes = await ReleaseUpdateChecker.check(
            config: cfg,
            currentVersion: "1.0.0",
            currentBuild: 1,
            fetcher: { _, _ in insecureJSON }
        )
        XCTAssertEqual(insecureRes, .silentFailure)
    }
}
