// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Round 5 Extensions & Custom Themes management surface.

import Foundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct ExtensionsAndThemesView: View {
    @EnvironmentObject private var extensionsStore: ExtensionsAndThemesStore
    @EnvironmentObject private var storage: AppStorageStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.tabletPageBottomClearance) private var tabletPageBottomClearance

    @State private var isThemeImporterPresented: Bool = false
    @State private var inspectingExtension: InstalledExtensionItem?

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        ZStack {
            AstralLookBackdrop()

            List {
                if let error = extensionsStore.errorMessage, !error.isEmpty {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundColor(.orange)
                            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                    }
                }

                if let status = extensionsStore.statusMessage, !status.isEmpty {
                    Section {
                        Label(status, systemImage: "checkmark.circle.fill")
                            .font(.subheadline)
                            .foregroundColor(tokens.accent)
                            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                    }
                }

                customThemesSection
                installedExtensionsSection
                extensionFeedNoticeSection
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
        .navigationTitle("Extensions & Themes")
        .navigationBarTitleDisplayMode(.inline)
        .astralDarkNavigationBar()
        .onAppear {
            extensionsStore.attach(storage: storage)
        }
        .fileImporter(
            isPresented: $isThemeImporterPresented,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let first = urls.first {
                    extensionsStore.importCustomTheme(from: first)
                }
            case .failure(let error):
                extensionsStore.errorMessage = error.localizedDescription
            }
        }
        .sheet(item: $inspectingExtension) { item in
            ExtensionPermissionsSheetView(item: item)
                .environmentObject(extensionsStore)
                .environmentObject(lookStore)
        }
    }

    private var customThemesSection: some View {
        Section {
            if let active = lookStore.activeCustomTheme {
                HStack(spacing: tokens.spacingSmall) {
                    themeSwatch(for: active)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(active.name)
                            .font(.body.weight(.semibold))
                            .foregroundColor(tokens.primaryText)
                        Text("Active Custom Theme")
                            .font(.caption)
                            .foregroundColor(tokens.accent)
                    }
                    Spacer(minLength: 0)
                    Button("Clear") {
                        lookStore.applyCustomTheme(nil)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(tokens.accent)
                    .buttonStyle(.plain)
                }
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                .listRowSeparatorTint(tokens.hairline)
            }

            if extensionsStore.customThemes.isEmpty {
                Text("No custom themes imported yet. Import a JSON theme file to preview and apply custom colors live.")
                    .font(.subheadline)
                    .foregroundColor(tokens.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                    .listRowSeparatorTint(tokens.hairline)
            } else {
                ForEach(extensionsStore.customThemes) { theme in
                    let isApplied = lookStore.activeCustomTheme?.id == theme.id
                    HStack(spacing: tokens.spacingSmall) {
                        themeSwatch(for: theme)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(theme.name)
                                .font(.body.weight(.semibold))
                                .foregroundColor(tokens.primaryText)
                            Text(theme.author.isEmpty ? "v\(theme.version)" : "\(theme.author) · v\(theme.version)")
                                .font(.caption)
                                .foregroundColor(tokens.secondaryText)
                        }
                        Spacer(minLength: 0)
                        Button(isApplied ? "Active" : "Apply") {
                            lookStore.applyCustomTheme(theme)
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(isApplied ? tokens.secondaryText : tokens.accent)
                        .buttonStyle(.plain)
                        .disabled(isApplied)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            extensionsStore.removeCustomTheme(theme, lookStore: lookStore)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                    .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                    .listRowSeparatorTint(tokens.hairline)
                }
            }

            Button {
                isThemeImporterPresented = true
            } label: {
                Label("Import Theme JSON…", systemImage: "square.and.arrow.down")
                    .font(.body.weight(.semibold))
                    .foregroundColor(tokens.accent)
            }
            .buttonStyle(.plain)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
        } header: {
            Text("Custom Themes")
                .foregroundColor(tokens.secondaryText)
        } footer: {
            Text("Themes override colors and corner radii live on top of your selected Look. Custom themes are included when transferring with Pass.")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private func themeSwatch(for theme: CustomThemeDefinition) -> some View {
        let bg = CustomThemeParser.parseHexColor(theme.backgroundHex).map { Color(hex: $0.rgb) } ?? .black
        let accent = CustomThemeParser.parseHexColor(theme.accentHex).map { Color(hex: $0.rgb) } ?? tokens.accent
        return ZStack {
            Circle()
                .fill(bg)
                .frame(width: 30, height: 30)
                .overlay(Circle().stroke(tokens.hairline, lineWidth: 1))
            Circle()
                .fill(accent)
                .frame(width: 14, height: 14)
        }
        .accessibilityHidden(true)
    }

    private var installedExtensionsSection: some View {
        Section {
            if extensionsStore.extensions.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("No Extensions Installed")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(tokens.primaryText)
                    Text("Extensions placed in Astral's extensions folder (or transferred via Pass) appear here for permission review and activation.")
                        .font(.caption)
                        .foregroundColor(tokens.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            } else {
                ForEach(extensionsStore.extensions) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.manifest.name)
                                    .font(.body.weight(.semibold))
                                    .foregroundColor(tokens.primaryText)
                                Text("\(item.manifest.author) · v\(item.manifest.version)")
                                    .font(.caption)
                                    .foregroundColor(tokens.secondaryText)
                            }
                            Spacer(minLength: 8)
                            Toggle(
                                "",
                                isOn: Binding(
                                    get: { item.isEnabled },
                                    set: { extensionsStore.setExtensionEnabled($0, id: item.id) }
                                )
                            )
                            .labelsHidden()
                            .tint(tokens.accent)
                            .accessibilityLabel("Enable \(item.manifest.name)")
                        }

                        if !item.manifest.description.isEmpty {
                            Text(item.manifest.description)
                                .font(.caption)
                                .foregroundColor(tokens.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        HStack(spacing: tokens.spacingMedium) {
                            Button {
                                inspectingExtension = item
                            } label: {
                                Label("Permissions (\(item.manifest.actions.count))", systemImage: "checkmark.shield")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(tokens.accent)
                            }
                            .buttonStyle(.plain)

                            Spacer(minLength: 0)

                            Button(role: .destructive) {
                                extensionsStore.removeExtension(id: item.id)
                            } label: {
                                Label("Remove", systemImage: "trash")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.top, 2)
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                    .listRowSeparatorTint(tokens.hairline)
                }
            }
        } header: {
            Text("Installed Extensions")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private var extensionFeedNoticeSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Label("Extension Feed & Hooks", systemImage: "puzzlepiece.extension")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(tokens.primaryText)
                Text("Extensions run in an isolated JavaScriptCore sandbox. Remote ZIP store installation and live hook execution are gated until the package installer and Core hook bridge are enabled.")
                    .font(.caption)
                    .foregroundColor(tokens.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
        } header: {
            Text("Extension Runtime")
                .foregroundColor(tokens.secondaryText)
        }
    }
}

@MainActor
private struct ExtensionPermissionsSheetView: View {
    let item: InstalledExtensionItem
    @EnvironmentObject private var extensionsStore: ExtensionsAndThemesStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var currentItem: InstalledExtensionItem {
        extensionsStore.extensions.first(where: { $0.id == item.id }) ?? item
    }

    var body: some View {
        NavigationView {
            ZStack {
                AstralLookBackdrop()

                List {
                    Section {
                        if currentItem.manifest.actions.isEmpty {
                            Text("This extension requests no privileged actions.")
                                .font(.subheadline)
                                .foregroundColor(tokens.secondaryText)
                                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                        } else {
                            ForEach(currentItem.manifest.actions, id: \.name) { req in
                                let action = ExtensionAction(rawValue: req.name)
                                let isCritical = action?.level == .critical
                                let isGranted = currentItem.grantedActions.contains(req.name)
                                Toggle(
                                    isOn: Binding(
                                        get: { isGranted },
                                        set: { extensionsStore.grantAction(req.name, forExtensionID: currentItem.id, granted: $0) }
                                    )
                                ) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(req.name)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundColor(tokens.primaryText)
                                            if isCritical {
                                                Text("CRITICAL")
                                                    .font(.caption2.weight(.bold))
                                                    .foregroundColor(.orange)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(Capsule().fill(Color.orange.opacity(0.18)))
                                            }
                                        }
                                        if !req.why.isEmpty {
                                            Text(req.why)
                                                .font(.caption)
                                                .foregroundColor(tokens.secondaryText)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                }
                                .tint(tokens.accent)
                                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                                .listRowSeparatorTint(tokens.hairline)
                            }
                        }
                    } header: {
                        Text("Requested Permissions")
                            .foregroundColor(tokens.secondaryText)
                    }
                }
                .listStyle(.insetGrouped)
                .astralHideScrollContentBackground()
            }
            .navigationTitle(currentItem.manifest.name)
            .navigationBarTitleDisplayMode(.inline)
            .astralDarkNavigationBar()
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}
