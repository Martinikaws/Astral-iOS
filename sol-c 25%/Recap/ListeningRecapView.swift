// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
//
// Minimal, iOS 15-safe recap list that takes plain data. Styling, period picker and navigation
// belong to the UI owner (Agy1); copy is English and not yet localized.

#if canImport(SwiftUI)
import SwiftUI
#if canImport(AstralStorage)
import AstralStorage
#endif

public struct ListeningRecapView: View {
    public let title: String
    public let report: RecapReport
    public let maxItems: Int

    public init(title: String, report: RecapReport, maxItems: Int = 5) {
        self.title = title
        self.report = report
        self.maxItems = max(1, maxItems)
    }

    public var body: some View {
        List {
            Section {
                statRow("Minutes listened", value: report.recap.minutes)
                statRow("Plays", value: Int64(report.recap.listens))
                if report.streakDays > 0 {
                    statRow("Day streak", value: Int64(report.streakDays))
                }
            } header: {
                Text(title)
            }
            if report.recap.listens == 0 {
                Text("No listening recorded for this period yet.")
                    .foregroundColor(.secondary)
            } else {
                ranked("Top tracks", report.recap.topTracks)
                ranked("Top artists", report.recap.topArtists)
                ranked("Top albums", report.recap.topAlbums)
            }
        }
    }

    private func statRow(_ label: LocalizedStringKey, value: Int64) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(verbatim: "\(value)")
                .font(.body.monospacedDigit())
                .foregroundColor(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func ranked(_ heading: LocalizedStringKey, _ items: [RankedListenItem]) -> some View {
        if !items.isEmpty {
            Section {
                // Names can repeat across items, so rows are keyed by position.
                ForEach(Array(items.prefix(maxItems).enumerated()), id: \.offset) { index, item in
                    HStack(spacing: 12) {
                        Text(verbatim: "\(index + 1)")
                            .font(.body.monospacedDigit())
                            .foregroundColor(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: item.name).lineLimit(1)
                            if !item.subtitle.isEmpty {
                                Text(verbatim: item.subtitle)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        Text("\(item.count) plays · \(item.minutes) min")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text(heading)
            }
        }
    }
}
#endif
