// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
//
// Per-period listening recap on top of ListenHistoryStore (Storage/LocalLibraryStore.swift),
// following Astral Android v1.1.13 StatsScreens.kt / CHANGELOG v1.0.11. Aggregation stays in the store.

import Foundation
#if canImport(AstralStorage)
import AstralStorage
#endif

/// Open-ended periods ending now. Closed past periods (e.g. "last month") are not offered:
/// `ListenHistoryStore.recap(sinceMs:)` has no upper bound.
public enum RecapPeriod: String, CaseIterable, Sendable {
    case week
    case month
    case year
    case allTime

    /// Start of the calendar week/month/year containing `nowMs` (week start follows `calendar.firstWeekday`).
    public func startMs(nowMs: Int64, calendar: Calendar = .current) -> Int64 {
        let component: Calendar.Component
        switch self {
        case .allTime: return 0
        case .week: component = .weekOfYear
        case .month: component = .month
        case .year: component = .year
        }
        let now = Date(timeIntervalSince1970: TimeInterval(nowMs) / 1000.0)
        guard let interval = calendar.dateInterval(of: component, for: now) else { return 0 }
        return Int64(interval.start.timeIntervalSince1970 * 1000)
    }
}

/// Plain data for a recap screen: listening time, plays, top tracks/artists/albums, streak.
public struct RecapReport: Equatable, Sendable {
    public let period: RecapPeriod
    public let startMs: Int64
    public let recap: ListenRecap
    public let streakDays: Int

    public init(period: RecapPeriod, startMs: Int64, recap: ListenRecap, streakDays: Int) {
        self.period = period
        self.startMs = startMs
        self.recap = recap
        self.streakDays = streakDays
    }
}

extension ListenHistoryStore {
    public func recapReport(
        for period: RecapPeriod,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        calendar: Calendar = .current
    ) -> RecapReport {
        let start = period.startMs(nowMs: nowMs, calendar: calendar)
        return RecapReport(
            period: period,
            startMs: start,
            recap: recap(sinceMs: start),
            streakDays: listeningStreak(nowMs: nowMs, calendar: calendar)
        )
    }
}
