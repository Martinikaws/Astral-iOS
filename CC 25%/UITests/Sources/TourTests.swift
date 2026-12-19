// SPDX-License-Identifier: GPL-3.0-only
import XCTest

/// Walks the installed app and saves screenshots plus the accessibility tree of each screen to SHOT_DIR
/// (passed as TEST_RUNNER_SHOT_DIR). Never fails on a missing element: the point is to see the screens.
/// No real account is used: the sign-in sheet is only opened, and the sample-data mode is entered with the
/// debug launch argument -astralPreview.
final class TourTests: XCTestCase {
    private let bundleID = "com.example.astral"
    private var shotDir: String { ProcessInfo.processInfo.environment["SHOT_DIR"] ?? NSTemporaryDirectory() }
    private var step = 0

    override func setUp() {
        continueAfterFailure = true
        try? FileManager.default.createDirectory(atPath: shotDir, withIntermediateDirectories: true)
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        step += 1
        let tag = String(format: "%02d-%@", step, name)
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? png.write(to: URL(fileURLWithPath: shotDir + "/" + tag + ".png"))
        try? app.debugDescription.write(toFile: shotDir + "/" + tag + ".txt", atomically: true, encoding: .utf8)
    }

    @discardableResult
    private func tap(_ app: XCUIApplication, _ label: String, wait: TimeInterval = 3) -> Bool {
        let predicate = NSPredicate(format: "label CONTAINS[c] %@", label)
        let candidates = [app.buttons.matching(predicate).firstMatch,
                          app.staticTexts.matching(predicate).firstMatch,
                          app.otherElements.matching(predicate).firstMatch]
        let deadline = Date().addingTimeInterval(wait)
        repeat {
            for element in candidates where element.exists && element.isHittable {
                element.tap()
                return true
            }
            usleep(300_000)
        } while Date() < deadline
        return false
    }

    private func pause(_ seconds: UInt32 = 2) { sleep(seconds) }

    func testSignInScreens() {
        let app = XCUIApplication(bundleIdentifier: bundleID)
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "App did not reach foreground on launch")
        pause(4)
        shot(app, "welcome")
        let openedSpotify = tap(app, "Spotify")
        XCTAssertTrue(openedSpotify, "Expected Spotify sign-in button on Welcome screen")
        if openedSpotify {
            pause(10)
            shot(app, "spotify-sign-in-sheet")
            let cancelled = tap(app, "Cancel")
            XCTAssertTrue(cancelled, "Expected Cancel button on Spotify sign-in sheet")
            pause(2)
        }
        app.terminate()
    }

    func testSampleDataTour() {
        let app = XCUIApplication(bundleIdentifier: bundleID)
        app.launchArguments = ["-astralPreview"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "App did not reach foreground in -astralPreview mode")
        pause(5)
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            if XCUIDevice.shared.orientation != orientation { XCUIDevice.shared.orientation = orientation }
            pause(3)
            let tag = orientation == .portrait ? "portrait" : "landscape"
            shot(app, "\(tag)-home")
            let openedSearch = tap(app, "Search")
            XCTAssertTrue(openedSearch, "Expected Search tab in \(tag) sample-data tour")
            if openedSearch { pause(2); shot(app, "\(tag)-search") }
            let openedLibrary = tap(app, "Library")
            XCTAssertTrue(openedLibrary, "Expected Library tab in \(tag) sample-data tour")
            if openedLibrary { pause(2); shot(app, "\(tag)-library") }
            let returnedHome = tap(app, "Home")
            XCTAssertTrue(returnedHome, "Expected Home tab in \(tag) sample-data tour")
            if returnedHome { pause(2) }
            if tap(app, "Starlight Drift") {
                pause(3)
                shot(app, "\(tag)-after-tap-track")
                if tap(app, "Now Playing", wait: 2) || tap(app, "Expand", wait: 2) {
                    pause(3)
                    shot(app, "\(tag)-player")
                    if tap(app, "Queue", wait: 2) {
                        pause(2); shot(app, "\(tag)-player-queue")
                        _ = tap(app, "Close queue", wait: 2) || tap(app, "Done", wait: 2) || tap(app, "Close", wait: 2)
                        pause(2)
                    }
                    if tap(app, "Lyrics", wait: 2) {
                        pause(2); shot(app, "\(tag)-player-lyrics")
                        _ = tap(app, "Close lyrics", wait: 2)
                        pause(2)
                    }
                    _ = tap(app, "Dismiss Now Playing", wait: 2)
                    pause(2)
                }
            }
            if tap(app, "Settings", wait: 2) { pause(2); shot(app, "\(tag)-settings") }
        }
        XCUIDevice.shared.orientation = .portrait
        app.terminate()
    }
}
