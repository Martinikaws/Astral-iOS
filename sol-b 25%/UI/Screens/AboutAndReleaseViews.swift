// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Round 5 release screens: About, GPL-3.0 Licences viewer, What's New, Logbook, and System Links.

import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - About Screen

@MainActor
struct AboutView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.tabletPageBottomClearance) private var tabletPageBottomClearance

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var versionSummary: String {
        let shortVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        let buildNumber = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(shortVersion) (\(buildNumber))"
    }

    var body: some View {
        ZStack {
            AstralLookBackdrop()

            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: tokens.spacingMedium) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(tokens.resolvedElevatedSurface(reduceTransparency: reduceTransparency))
                                    .frame(width: 48, height: 48)
                                Image(systemName: "sparkles")
                                    .font(.system(size: 22, weight: .semibold))
                                    .foregroundColor(tokens.accent)
                            }
                            .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Astral for iOS")
                                    .font(.headline)
                                    .foregroundColor(tokens.primaryText)
                                Text("Version \(versionSummary)")
                                    .font(.subheadline)
                                    .foregroundColor(tokens.secondaryText)
                            }
                        }

                        Text("Native SwiftUI rewrite targeting Android v1.1.13 parity. Free software licensed under GNU GPL-3.0-only.")
                            .font(.caption)
                            .foregroundColor(tokens.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 4)
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                } header: {
                    Text("Application")
                        .foregroundColor(tokens.secondaryText)
                }

                Section {
                    Button {
                        router.push(.whatsNew)
                    } label: {
                        Label("What's New", systemImage: "sparkles.rectangle.stack")
                            .foregroundColor(tokens.primaryText)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                    .listRowSeparatorTint(tokens.hairline)

                    Button {
                        router.push(.licenses)
                    } label: {
                        Label("Licences (GPL-3.0)", systemImage: "doc.text")
                            .foregroundColor(tokens.primaryText)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                    .listRowSeparatorTint(tokens.hairline)

                    Button {
                        router.push(.logbook)
                    } label: {
                        Label("Logbook", systemImage: "list.bullet.rectangle")
                            .foregroundColor(tokens.primaryText)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                } header: {
                    Text("Release & Diagnostics")
                        .foregroundColor(tokens.secondaryText)
                }

                Section {
                    Button {
                        openSystemSettings()
                    } label: {
                        Label("Open iOS App Settings", systemImage: "gearshape.2")
                            .foregroundColor(tokens.accent)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                    .listRowSeparatorTint(tokens.hairline)

                    if AstralDiagnosticsConfig.isEnabled {
                        SendLogsButton(source: "about", style: .settingsRow)
                            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                    }
                } header: {
                    Text("System & Support")
                        .foregroundColor(tokens.secondaryText)
                } footer: {
                    Text("Manage Bluetooth, Camera, and Local Network permissions in iOS Settings.")
                        .foregroundColor(tokens.secondaryText)
                }
            }
            .listStyle(.insetGrouped)
            .astralHideScrollContentBackground()
            .tabletCappedWidth(
                TabletWindowMetrics.maxPageWidth,
                enabled: tabletMetrics.usesTabletPageAdaptations
            )
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if tabletMetrics.usesTabletPageAdaptations && tabletPageBottomClearance > 0 {
                    Color.clear
                        .frame(height: tabletPageBottomClearance)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
        .navigationTitle("About Astral")
        .navigationBarTitleDisplayMode(.inline)
        .astralDarkNavigationBar()
    }

    private func openSystemSettings() {
        #if canImport(UIKit)
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
        #endif
    }
}

// MARK: - Licences (GPL-3.0) Viewer

@MainActor
struct LicensesView: View {
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.tabletPageBottomClearance) private var tabletPageBottomClearance

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        ZStack {
            AstralLookBackdrop()

            ScrollView {
                VStack(alignment: .leading, spacing: tokens.spacingLarge) {
                    VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                        Text("GNU General Public License v3.0")
                            .font(.title3.weight(.semibold))
                            .foregroundColor(tokens.primaryText)
                            .accessibilityAddTraits(.isHeader)

                        Text("SPDX-License-Identifier: GPL-3.0-only")
                            .font(.caption.monospaced())
                            .foregroundColor(tokens.accent)

                        Text(Self.gplV3NoticeText)
                            .font(.footnote)
                            .foregroundColor(tokens.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(tokens.spacingMedium)
                    .astralCardChrome(tokens: tokens)

                    VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                        Text("Platform & Open Protocols")
                            .font(.headline)
                            .foregroundColor(tokens.primaryText)
                            .accessibilityAddTraits(.isHeader)

                        Text(Self.attributionsText)
                            .font(.footnote)
                            .foregroundColor(tokens.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(tokens.spacingMedium)
                    .astralCardChrome(tokens: tokens)
                }
                .padding(tokens.spacingMedium)
                .padding(.bottom, tabletMetrics.usesTabletPageAdaptations ? tabletPageBottomClearance : 16)
                .tabletCappedWidth(
                    TabletWindowMetrics.maxPageWidth,
                    enabled: tabletMetrics.usesTabletPageAdaptations
                )
            }
        }
        .navigationTitle("Licences")
        .navigationBarTitleDisplayMode(.inline)
        .astralDarkNavigationBar()
    }

    private static let gplV3NoticeText = """
    Astral for iOS is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3 of the License (GPL-3.0-only).

    This program is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

    Under GPL-3.0, you are free to run, study, share, and modify this software. Any redistributed modified versions must also be licensed under GPL-3.0 with corresponding source code made available.
    """

    private static let attributionsText = """
    • Apple System Frameworks (SwiftUI, UIKit, WebKit, AVFoundation, MediaPlayer, CoreBluetooth, CoreImage, CryptoKit, Network, JavaScriptCore, Accelerate, MetricKit) — provided by iOS.
    • SponsorBlock API — community-maintained segment database queried by 4-character SHA-256 hash prefix.
    • Public Lyrics Providers (LRCLIB, Spicy Lyrics, AMLL, Unison, LRCMux) — queried only when enabled in Lyrics settings.
    • Radio Browser Directory — community-maintained internet radio station index.
    """
}

// MARK: - What's New Screen

@MainActor
struct WhatsNewView: View {
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.tabletPageBottomClearance) private var tabletPageBottomClearance

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        ZStack {
            AstralLookBackdrop()

            ScrollView {
                VStack(alignment: .leading, spacing: tokens.spacingMedium) {
                    ForEach(WhatsNewCatalog.entries) { entry in
                        VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                            Text(entry.version)
                                .font(.caption.weight(.semibold))
                                .foregroundColor(tokens.accent)

                            Text(entry.title)
                                .font(.headline)
                                .astralTitleStyle(tokens: tokens)
                                .foregroundColor(tokens.primaryText)

                            ForEach(entry.highlights, id: \.self) { bullet in
                                HStack(alignment: .top, spacing: 8) {
                                    Text("•")
                                        .foregroundColor(tokens.accent)
                                        .accessibilityHidden(true)
                                    Text(bullet)
                                        .font(.subheadline)
                                        .foregroundColor(tokens.secondaryText)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .padding(tokens.spacingMedium)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .astralCardChrome(tokens: tokens)
                    }
                }
                .padding(tokens.spacingMedium)
                .padding(.bottom, tabletMetrics.usesTabletPageAdaptations ? tabletPageBottomClearance : 16)
                .tabletCappedWidth(
                    TabletWindowMetrics.maxPageWidth,
                    enabled: tabletMetrics.usesTabletPageAdaptations
                )
            }
        }
        .navigationTitle("What's New")
        .navigationBarTitleDisplayMode(.inline)
        .astralDarkNavigationBar()
    }
}

// MARK: - Logbook Screen

@MainActor
struct LogbookView: View {
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.tabletPageBottomClearance) private var tabletPageBottomClearance

    @State private var entries: [LogbookEntry] = []
    @State private var selectedSeverity: LogbookSeverity = .all
    @State private var searchQuery: String = ""
    @State private var copiedFeedback: Bool = false

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var filteredEntries: [LogbookEntry] {
        LogbookLogic.filter(entries: entries, severity: selectedSeverity, searchQuery: searchQuery)
    }

    var body: some View {
        ZStack {
            AstralLookBackdrop()

            List {
                Section {
                    Picker("Severity", selection: $selectedSeverity) {
                        ForEach(LogbookSeverity.allCases, id: \.self) { level in
                            Text(level.displayName).tag(level)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                    .listRowSeparatorTint(tokens.hairline)

                    TextField("Filter by category or text", text: $searchQuery)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                        .foregroundColor(tokens.primaryText)
                        .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                }

                if !AstralDiagnosticsConfig.isEnabled {
                    Section {
                        Text("Diagnostic logging is disabled in this build.")
                            .font(.subheadline)
                            .foregroundColor(tokens.secondaryText)
                            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                    }
                } else if filteredEntries.isEmpty {
                    Section {
                        Text(entries.isEmpty ? "No diagnostic log entries recorded yet." : "No log entries match the current filter.")
                            .font(.subheadline)
                            .foregroundColor(tokens.secondaryText)
                            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                    }
                } else {
                    Section {
                        ForEach(filteredEntries.reversed()) { entry in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(entry.level.rawValue)
                                        .font(.caption2.weight(.bold))
                                        .foregroundColor(color(for: entry.level))
                                    Text(entry.category)
                                        .font(.caption2.monospaced())
                                        .foregroundColor(tokens.secondaryText)
                                    Spacer(minLength: 0)
                                    if !entry.timestamp.isEmpty {
                                        Text(entry.timestamp)
                                            .font(.caption2.monospaced())
                                            .foregroundColor(tokens.secondaryText)
                                            .lineLimit(1)
                                    }
                                }
                                Text(entry.message)
                                    .font(.caption.monospaced())
                                    .foregroundColor(tokens.primaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.vertical, 2)
                            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                            .listRowSeparatorTint(tokens.hairline)
                        }
                    } header: {
                        Text("\(filteredEntries.count) Entry(s) (Newest First)")
                            .foregroundColor(tokens.secondaryText)
                    }
                }

                if AstralDiagnosticsConfig.isEnabled {
                    Section {
                        Button {
                            #if canImport(UIKit)
                            UIPasteboard.general.string = AppLogStore.shared.exportLogText()
                            copiedFeedback = true
                            #endif
                        } label: {
                            Label(copiedFeedback ? "Copied Redacted Logs" : "Copy All Logs", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                                .foregroundColor(tokens.accent)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                        .listRowSeparatorTint(tokens.hairline)

                        SendLogsButton(source: "logbook", style: .settingsRow)
                            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                            .listRowSeparatorTint(tokens.hairline)

                        Button(role: .destructive) {
                            AppLogStore.shared.clear()
                            reloadEntries()
                        } label: {
                            Label("Clear Logbook", systemImage: "trash")
                        }
                        .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                    } header: {
                        Text("Actions")
                            .foregroundColor(tokens.secondaryText)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .astralHideScrollContentBackground()
            .tabletCappedWidth(
                TabletWindowMetrics.maxPageWidth,
                enabled: tabletMetrics.usesTabletPageAdaptations
            )
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if tabletMetrics.usesTabletPageAdaptations && tabletPageBottomClearance > 0 {
                    Color.clear
                        .frame(height: tabletPageBottomClearance)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
        .navigationTitle("Logbook")
        .navigationBarTitleDisplayMode(.inline)
        .astralDarkNavigationBar()
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    reloadEntries()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("Refresh logs")
            }
        }
        .onAppear {
            reloadEntries()
        }
    }

    private func reloadEntries() {
        copiedFeedback = false
        let text = AppLogStore.shared.exportLogText()
        let lines = text.isEmpty
            ? AppLogStore.shared.recentLines()
            : text.components(separatedBy: .newlines)
        entries = LogbookLogic.parse(lines: lines)
    }

    private func color(for severity: LogbookSeverity) -> Color {
        switch severity {
        case .error: return .red
        case .warning: return .orange
        case .info, .all: return tokens.accent
        }
    }
}
