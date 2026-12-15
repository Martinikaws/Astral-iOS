// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)

import XCTest
import AstralRecap
import AstralStorage

final class RecapTests: XCTestCase {
    private var tempRoot: URL!
    private var calendar: Calendar!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("AstralRecapTests-\(UUID().uuidString)", isDirectory: true)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        cal.firstWeekday = 2 // Monday
        calendar = cal
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
        try super.tearDownWithError()
    }

    private func ms(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Int64 {
        let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
        return Int64(date.timeIntervalSince1970 * 1000)
    }

    func testPeriodStartsFollowCalendar() {
        let now = ms(2026, 12, 15, 12) // Tuesday
        XCTAssertEqual(RecapPeriod.week.startMs(nowMs: now, calendar: calendar), ms(2026, 12, 14))
        XCTAssertEqual(RecapPeriod.month.startMs(nowMs: now, calendar: calendar), ms(2026, 12, 1))
        XCTAssertEqual(RecapPeriod.year.startMs(nowMs: now, calendar: calendar), ms(2026, 1, 1))
        XCTAssertEqual(RecapPeriod.allTime.startMs(nowMs: now, calendar: calendar), 0)
    }

    func testReportCountsOnlyListensInPeriod() {
        let dirs = StorageDirectories(
            applicationSupportRoot: tempRoot.appendingPathComponent("support", isDirectory: true),
            cachesRoot: tempRoot.appendingPathComponent("caches", isDirectory: true)
        )
        let history = ListenHistoryStore(directories: dirs)
        let utc = calendar.timeZone
        let listens: [(Int64, String, String)] = [
            (ms(2026, 12, 14, 10), "Week Song", "Artist A"),
            (ms(2026, 12, 2, 10), "Week Song", "Artist A"),
            (ms(2026, 3, 1, 10), "Year Song", "Artist B"),
            (ms(2025, 6, 1, 10), "Old Song", "Artist C"),
        ]
        for (at, title, artist) in listens {
            history.record(ListenRecord(atMs: at, key: title, title: title, artist: artist, playedMs: 120_000, source: .spotify), timeZone: utc)
        }
        let now = ms(2026, 12, 15, 12)

        let week = history.recapReport(for: .week, nowMs: now, calendar: calendar)
        XCTAssertEqual(week.recap.listens, 1)
        XCTAssertEqual(week.recap.minutes, 2)
        XCTAssertEqual(week.streakDays, 1)

        let month = history.recapReport(for: .month, nowMs: now, calendar: calendar)
        XCTAssertEqual(month.recap.listens, 2)
        XCTAssertEqual(month.recap.topTracks.first?.name, "Week Song")
        XCTAssertEqual(month.recap.topTracks.first?.count, 2)

        let year = history.recapReport(for: .year, nowMs: now, calendar: calendar)
        XCTAssertEqual(year.recap.listens, 3)
        XCTAssertEqual(year.recap.topArtists.map(\.name), ["Artist A", "Artist B"])

        let all = history.recapReport(for: .allTime, nowMs: now, calendar: calendar)
        XCTAssertEqual(all.recap.listens, 4)
        XCTAssertEqual(all.recap.minutes, 8)
        XCTAssertEqual(all.period, .allTime)
    }
}
