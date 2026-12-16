// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Round 3 Listening Recap route with RecapPeriod picker over Agy2's ListeningRecapView & ListenHistoryStore.

import Foundation
import SwiftUI

@MainActor
struct RecapScreenView: View {
    @ObservedObject var history: ListenHistoryStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.tabletPageBottomClearance) private var tabletPageBottomClearance

    @State private var selectedPeriod: RecapPeriod = .month

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        let report = history.recapReport(for: selectedPeriod)
        let sectionTitle = RecapPeriodDisplayLogic.sectionTitle(for: selectedPeriod.rawValue)

        ZStack {
            AstralLookBackdrop()

            VStack(spacing: 0) {
                Picker("Recap Period", selection: $selectedPeriod) {
                    ForEach(RecapPeriod.allCases, id: \.self) { period in
                        Text(RecapPeriodDisplayLogic.shortTitle(for: period.rawValue))
                            .tag(period)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, tokens.spacingMedium)
                .padding(.vertical, tokens.spacingSmall)
                .accessibilityLabel("Recap time period")

                recapList(title: sectionTitle, report: report)
            }
            .tabletCappedWidth(
                TabletWindowMetrics.maxPageWidth,
                enabled: tabletMetrics.usesTabletPageAdaptations
            )
        }
        .navigationTitle("Listening Recap")
        .navigationBarTitleDisplayMode(.inline)
        .astralDarkNavigationBar()
    }

    @ViewBuilder
    private func recapList(title: String, report: RecapReport) -> some View {
        let view = ListeningRecapView(title: title, report: report, maxItems: 10)
            .listStyle(.insetGrouped)
            .astralHideScrollContentBackground()

        if tabletMetrics.usesTabletPageAdaptations {
            view.safeAreaInset(edge: .bottom, spacing: 0) {
                if tabletPageBottomClearance > 0 {
                    Color.clear
                        .frame(height: tabletPageBottomClearance)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        } else {
            view
        }
    }
}
