// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

@MainActor
struct SettingsView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var lookStore: LookStore
    @EnvironmentObject private var storage: AppStorageStore
    @EnvironmentObject private var passStore: PassTransferStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.tabletPageBottomClearance) private var tabletPageBottomClearance

    init() {}

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        ZStack {
            AstralLookBackdrop()

            settingsList
                .tabletCappedWidth(
                    TabletWindowMetrics.maxPageWidth,
                    enabled: tabletMetrics.usesTabletPageAdaptations
                )
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .astralDarkNavigationBar()
        .sheet(isPresented: $passStore.isReceiveSheetPresented) {
            PassReceiveSheetView()
                .environmentObject(passStore)
                .environmentObject(storage)
                .environmentObject(lookStore)
                .environmentObject(session)
        }
    }

    @ViewBuilder
    private var settingsList: some View {
        let baseList = List {
            accountSection
            passTransferSection
            appearanceSection
            appearanceOptionsSection
            extensionsSection
            playbackSection
            lyricsSettingsSection
            sponsorBlockSection
            offlineAndRecapSection
            if AstralDiagnosticsConfig.isEnabled {
                diagnosticsSection
            }
            aboutSection
        }
        .listStyle(.insetGrouped)
        .astralHideScrollContentBackground()

        if tabletMetrics.usesTabletPageAdaptations {
            baseList
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if tabletPageBottomClearance > 0 {
                        Color.clear
                            .frame(height: tabletPageBottomClearance)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
        } else {
            baseList
        }
    }

    private var accountSection: some View {
        Section {
            if let account = session.currentAccount {
                accountHeaderRow(for: account)

                settingsInfoRow(title: "Provider", value: account.provider.displayName)
                settingsInfoRow(title: "Plan", value: account.planLabel)
            } else {
                settingsInfoRow(
                    title: "Account Status",
                    value: session.selectedProvider.displayName
                )
            }

            Button(role: .destructive) {
                playback.stopAndClear()
                library.clearAll()
                storage.signOutAccount()
                router.reset()
                session.signOut()
            } label: {
                Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
            }
            .accessibilityLabel("Sign Out")
            .accessibilityHint("Stops playback, clears the saved provider session and returns to sign-in")
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)
        } header: {
            Text("Account")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private func accountHeaderRow(for account: AccountSummary) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                    accountAvatar(for: account)
                    accountIdentity(for: account)
                }
            } else {
                HStack(spacing: tokens.spacingMedium) {
                    accountAvatar(for: account)
                    accountIdentity(for: account)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(account.handle.isEmpty ? account.displayName : "\(account.displayName), \(account.handle)")
        .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
        .listRowSeparatorTint(tokens.hairline)
    }

    private func accountAvatar(for account: AccountSummary) -> some View {
        ZStack {
            Circle()
                .fill(tokens.accent)
                .frame(width: 44, height: 44)

            Image(systemName: account.provider.systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(tokens.onAccent)
        }
        .accessibilityHidden(true)
    }

    private func accountIdentity(for account: AccountSummary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(account.displayName)
                .font(.headline)
                .foregroundColor(tokens.primaryText)

            Text(account.handle)
                .font(.subheadline)
                .foregroundColor(tokens.secondaryText)
        }
    }

    private var appearanceSection: some View {
        Section {
            ForEach(AstralLookID.allCases, id: \.self) { look in
                let isActive = lookStore.activeLook == look

                Button {
                    if look.isImplemented {
                        lookStore.selectLook(look)
                    }
                } label: {
                    Group {
                        if dynamicTypeSize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                                lookDescription(for: look)
                                lookStatusIndicator(for: look, isActive: isActive)
                            }
                        } else {
                            HStack(spacing: tokens.spacingMedium) {
                                lookDescription(for: look)
                                Spacer(minLength: tokens.spacingSmall)
                                lookStatusIndicator(for: look, isActive: isActive)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!look.isImplemented)
                .accessibilityLabel(lookAccessibilityLabel(for: look, isActive: isActive))
                .accessibilityHint(
                    look.isImplemented
                        ? "Applies the \(look.displayName) Look"
                        : "Planned for a future session and not yet selectable"
                )
                .accessibilityAddTraits(isActive ? .isSelected : [])
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                .listRowSeparatorTint(tokens.hairline)
            }
        } header: {
            Text("Appearance & Look")
                .foregroundColor(tokens.secondaryText)
        } footer: {
            Text("All 8 Looks can be switched live without losing your navigation or playback state.")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private var passTransferSection: some View {
        Section {
            Button {
                passStore.isSendSheetPresented = true
            } label: {
                Label("Transfer to Another Device (Pass)", systemImage: "paperplane")
                    .foregroundColor(tokens.primaryText)
            }
            .buttonStyle(.plain)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            Button {
                passStore.isReceiveSheetPresented = true
            } label: {
                Label("Receive from Another Device (Pass)", systemImage: "qrcode")
                    .foregroundColor(tokens.primaryText)
            }
            .buttonStyle(.plain)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
        } header: {
            Text("Device Transfer")
                .foregroundColor(tokens.secondaryText)
        } footer: {
            Text("End-to-end encrypted local Wi-Fi transfer of settings, custom themes, extensions, and Spotify session cookies.")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private var appearanceOptionsSection: some View {
        let isPhone: Bool = {
            #if canImport(UIKit)
            return UIDevice.current.userInterfaceIdiom == .phone
            #else
            return false
            #endif
        }()

        return Section {
            Picker(
                "Accent Color",
                selection: Binding(
                    get: { lookStore.accentPresetID },
                    set: { lookStore.selectAccentPreset($0) }
                )
            ) {
                Text("Look Default").tag(AccentColorPreset.lookDefaultID)
                ForEach(AccentColorPreset.presets) { preset in
                    Text(preset.name).tag(preset.id)
                }
            }
            .foregroundColor(tokens.primaryText)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            Toggle(
                "AMOLED Pure Black",
                isOn: Binding(
                    get: { lookStore.amoledBlackEnabled },
                    set: { lookStore.setAmoledBlack($0) }
                )
            )
            .tint(tokens.accent)
            .foregroundColor(tokens.primaryText)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            Picker(
                "Font Style",
                selection: Binding(
                    get: { lookStore.fontStyle },
                    set: { lookStore.setFontStyle($0) }
                )
            ) {
                ForEach(AppFontStyle.allCases) { style in
                    Text(style.displayName).tag(style)
                }
            }
            .foregroundColor(tokens.primaryText)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            Toggle(
                "Stars Over Other Looks",
                isOn: Binding(
                    get: { lookStore.starsOverlayEnabled },
                    set: { lookStore.setStarsOverlay($0) }
                )
            )
            .tint(tokens.accent)
            .foregroundColor(tokens.primaryText)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            Toggle(
                "Shooting Stars",
                isOn: Binding(
                    get: { lookStore.shootingStarsEnabled },
                    set: { lookStore.setShootingStars($0) }
                )
            )
            .tint(tokens.accent)
            .foregroundColor(tokens.primaryText)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            Toggle(
                "Ambient Cover Glow",
                isOn: Binding(
                    get: { lookStore.coverGlowEnabled },
                    set: { lookStore.setCoverGlow($0) }
                )
            )
            .tint(tokens.accent)
            .foregroundColor(tokens.primaryText)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            if tokens.usesAmbientArtworkBackdrop {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Glass & Glow Intensity")
                            .foregroundColor(tokens.primaryText)
                        Spacer(minLength: 0)
                        Text("\(Int((lookStore.glassIntensity * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(tokens.secondaryText)
                    }
                    Slider(
                        value: Binding(
                            get: { lookStore.glassIntensity },
                            set: { lookStore.setGlassIntensity($0) }
                        ),
                        in: 0.35...1.0,
                        step: 0.05
                    )
                    .tint(tokens.accent)
                }
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                .listRowSeparatorTint(tokens.hairline)
            }

            Picker(
                "Visual Performance",
                selection: Binding(
                    get: { lookStore.visualPerformanceOverride },
                    set: { lookStore.setVisualPerformance($0) }
                )
            ) {
                Text("Auto").tag(VisualPerformanceOverride.auto)
                Text("Full").tag(VisualPerformanceOverride.full)
                Text("Reduced").tag(VisualPerformanceOverride.reduced)
            }
            .foregroundColor(tokens.primaryText)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            Toggle(
                "Show Modules Tab",
                isOn: Binding(
                    get: { storage.settings.modulesTabEnabled },
                    set: { enabled in
                        storage.settings.modulesTabEnabled = enabled
                        if !enabled && router.selectedTab == .modules {
                            router.selectedTab = .home
                        }
                    }
                )
            )
            .tint(tokens.accent)
            .foregroundColor(tokens.primaryText)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            Button {
                router.push(.modules)
            } label: {
                settingsLinkRow(title: "Open Visualizer Modules", value: "")
            }
            .buttonStyle(.plain)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            if isPhone {
                Toggle(
                    "Foreground Music Haptics",
                    isOn: Binding(
                        get: { lookStore.musicHapticsEnabled },
                        set: { lookStore.setMusicHaptics($0) }
                    )
                )
                .tint(tokens.accent)
                .foregroundColor(tokens.primaryText)
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            }
        } header: {
            Text("Customization & Performance")
                .foregroundColor(tokens.secondaryText)
        } footer: {
            Text("Auto visual performance adapts frame rates to Low Power Mode, device thermals, and iOS Reduce Motion.")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private var extensionsSection: some View {
        Section {
            Button {
                router.push(.extensionsAndThemes)
            } label: {
                settingsLinkRow(
                    title: "Extensions & Custom Themes",
                    value: lookStore.activeCustomTheme?.name ?? ""
                )
            }
            .buttonStyle(.plain)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
        } header: {
            Text("Extensions & Themes")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private func lookDescription(for look: AstralLookID) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(look.displayName)
                .font(.body.weight(.semibold))
                .foregroundColor(
                    look.isImplemented ? tokens.primaryText : tokens.secondaryText
                )
                .multilineTextAlignment(.leading)

            Text(look.summary)
                .font(.caption)
                .foregroundColor(tokens.secondaryText)
                .multilineTextAlignment(.leading)
        }
    }

    @ViewBuilder
    private func lookStatusIndicator(for look: AstralLookID, isActive: Bool) -> some View {
        if look.isImplemented {
            if isActive {
                HStack(spacing: 6) {
                    Text("Active")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(tokens.accent)

                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(tokens.accent)
                        .accessibilityHidden(true)
                }
            } else {
                Text("Available")
                    .font(.caption)
                    .foregroundColor(tokens.secondaryText)
            }
        } else {
            Text("Coming next")
                .font(.caption2.weight(.semibold))
                .foregroundColor(tokens.secondaryText)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(tokens.resolvedElevatedSurface(reduceTransparency: reduceTransparency))
                )
        }
    }

    private var equalizerSummary: String {
        guard storage.equalizer.enabled else { return "Off" }
        return storage.equalizer.preset.rawValue
            .replacingOccurrences(of: "_", with: " ")
            .capitalized
    }

    private var transitionSummary: String {
        switch storage.settings.transitionMode {
        case .off:
            return "Off"
        case .crossfade:
            return "Crossfade (\(storage.settings.crossfadeSeconds) s)"
        case .automix:
            return "AutoMix"
        }
    }

    private var playbackSection: some View {
        Section {
            NavigationLink {
                EqualizerPanelView(pref: storage.equalizer)
            } label: {
                settingsLinkRow(title: "Equalizer", value: equalizerSummary)
            }
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            NavigationLink {
                TransitionSettingsView(settings: storage.settings)
            } label: {
                settingsLinkRow(title: "Transitions & AutoMix", value: transitionSummary)
            }
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            Toggle(
                "Autoplay Similar Songs",
                isOn: Binding(
                    get: { storage.settings.autoplaySimilar },
                    set: { enabled in
                        storage.settings.autoplaySimilar = enabled
                        playback.setAutoplay(enabled)
                    }
                )
            )
            .tint(tokens.accent)
            .foregroundColor(tokens.primaryText)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            Toggle(
                "Data Saver",
                isOn: Binding(
                    get: { storage.settings.dataSaverEnabled },
                    set: { enabled in
                        storage.settings.dataSaverEnabled = enabled
                        playback.refreshStreamingQuality()
                    }
                )
            )
            .tint(tokens.accent)
            .foregroundColor(tokens.primaryText)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)
        } header: {
            Text("Playback")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private var lyricsSettingsSection: some View {
        Section {
            Toggle(
                "Word-by-Word Sync",
                isOn: Binding(
                    get: { storage.settings.lyricsWordSync },
                    set: { storage.settings.lyricsWordSync = $0 }
                )
            )
            .tint(tokens.accent)
            .foregroundColor(tokens.primaryText)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            Toggle(
                "Keep Screen On in Lyrics",
                isOn: Binding(
                    get: { storage.settings.lyricsKeepScreenOn },
                    set: { storage.settings.lyricsKeepScreenOn = $0 }
                )
            )
            .tint(tokens.accent)
            .foregroundColor(tokens.primaryText)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            Toggle(
                "Extra Lyrics Sources",
                isOn: Binding(
                    get: { storage.settings.lyricsExtraSources },
                    set: { storage.settings.lyricsExtraSources = $0 }
                )
            )
            .tint(tokens.accent)
            .foregroundColor(tokens.primaryText)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)
        } header: {
            Text("Lyrics")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private var sponsorBlockSection: some View {
        let sb = storage.settings.sponsorBlock
        return Section {
            Toggle(
                "Skip Podcast Sponsors",
                isOn: Binding(
                    get: { sb.enabled },
                    set: { enabled in
                        var next = storage.settings.sponsorBlock
                        next.enabled = enabled
                        storage.settings.sponsorBlock = next
                    }
                )
            )
            .tint(tokens.accent)
            .foregroundColor(tokens.primaryText)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            if sb.enabled {
                sponsorBlockCategoryToggle(
                    "Sponsor Segments",
                    isOn: Binding(
                        get: { sb.sponsor },
                        set: { value in
                            var next = storage.settings.sponsorBlock
                            next.sponsor = value
                            storage.settings.sponsorBlock = next
                        }
                    )
                )
                sponsorBlockCategoryToggle(
                    "Self-Promotion",
                    isOn: Binding(
                        get: { sb.selfPromo },
                        set: { value in
                            var next = storage.settings.sponsorBlock
                            next.selfPromo = value
                            storage.settings.sponsorBlock = next
                        }
                    )
                )
                sponsorBlockCategoryToggle(
                    "Intros & Outros",
                    isOn: Binding(
                        get: { sb.introOutro },
                        set: { value in
                            var next = storage.settings.sponsorBlock
                            next.introOutro = value
                            storage.settings.sponsorBlock = next
                        }
                    )
                )
                sponsorBlockCategoryToggle(
                    "Interaction Reminders",
                    isOn: Binding(
                        get: { sb.interaction },
                        set: { value in
                            var next = storage.settings.sponsorBlock
                            next.interaction = value
                            storage.settings.sponsorBlock = next
                        }
                    )
                )
            }
        } header: {
            Text("Podcast SponsorBlock")
                .foregroundColor(tokens.secondaryText)
        } footer: {
            Text("Queries SponsorBlock by 4-character SHA-256 hash prefix for Spotify podcast episodes.")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private func sponsorBlockCategoryToggle(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .tint(tokens.accent)
            .foregroundColor(tokens.primaryText)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)
    }

    private var offlineAndRecapSection: some View {
        Section {
            Button {
                router.push(.recap)
            } label: {
                settingsLinkRow(title: "Listening Recap", value: "")
            }
            .buttonStyle(.plain)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            Button {
                router.push(.downloads)
            } label: {
                settingsLinkRow(
                    title: "Downloads",
                    value: storage.downloadedTracks.isEmpty ? "" : "\(storage.downloadedTracks.count)"
                )
            }
            .buttonStyle(.plain)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            Button {
                router.push(.localFiles)
            } label: {
                settingsLinkRow(title: "Local Audio Files", value: "")
            }
            .buttonStyle(.plain)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            Toggle(
                "Show Local Files in Library",
                isOn: Binding(
                    get: { storage.settings.localFilesShown },
                    set: { storage.settings.localFilesShown = $0 }
                )
            )
            .tint(tokens.accent)
            .foregroundColor(tokens.primaryText)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            settingsInfoRow(
                title: "Playback Cache",
                value: DownloadFormattingLogic.formatByteCount(storage.cacheBytes)
            )

            if storage.cacheBytes > 0 {
                Button(role: .destructive) {
                    storage.clearPlaybackCache()
                } label: {
                    Label("Clear Playback Cache", systemImage: "trash")
                }
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                .listRowSeparatorTint(tokens.hairline)
            }
        } header: {
            Text("Library, Offline & Stats")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private func settingsLinkRow(title: String, value: String) -> some View {
        HStack {
            Text(title)
                .foregroundColor(tokens.primaryText)
            Spacer(minLength: tokens.spacingSmall)
            if !value.isEmpty {
                Text(value)
                    .font(.subheadline)
                    .foregroundColor(tokens.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var diagnosticsSection: some View {
        Section {
            SendLogsButton(source: "settings", style: .settingsRow)
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                .listRowSeparatorTint(tokens.hairline)
        } header: {
            Text("Diagnostics")
                .foregroundColor(tokens.secondaryText)
        } footer: {
            Text("Creates a redacted zip with recent app events, app and device info, current status, and any system crash diagnostics. Cookies, tokens, passwords, and e-mail addresses are never included.")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private var aboutSection: some View {
        let shortVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        let buildNumber = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        let versionLabel: String
        if let shortVersion, !shortVersion.isEmpty {
            if let buildNumber, !buildNumber.isEmpty {
                versionLabel = "Astral for iOS \(shortVersion) (\(buildNumber))"
            } else {
                versionLabel = "Astral for iOS \(shortVersion)"
            }
        } else {
            versionLabel = "Astral for iOS"
        }

        return Section {
            Button {
                router.push(.about)
            } label: {
                settingsLinkRow(title: "About Astral", value: versionLabel)
            }
            .buttonStyle(.plain)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            Button {
                router.push(.whatsNew)
            } label: {
                settingsLinkRow(title: "What's New", value: "")
            }
            .buttonStyle(.plain)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            Button {
                router.push(.licenses)
            } label: {
                settingsLinkRow(title: "Licences", value: "GPL-3.0")
            }
            .buttonStyle(.plain)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            Button {
                router.push(.logbook)
            } label: {
                settingsLinkRow(title: "Logbook", value: "")
            }
            .buttonStyle(.plain)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            Button {
                #if canImport(UIKit)
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
                #endif
            } label: {
                Label("Open iOS App Settings", systemImage: "gearshape.2")
                    .foregroundColor(tokens.accent)
            }
            .buttonStyle(.plain)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            .listRowSeparatorTint(tokens.hairline)

            Text(connectionStatusDescription)
                .font(.subheadline)
                .foregroundColor(tokens.secondaryText)
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                .listRowSeparatorTint(tokens.hairline)
        } header: {
            Text("About & System")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private var connectionStatusDescription: String {
        if session.core != nil {
            return "Connected through the provider web player. Playback may pause in the background."
        }
        #if DEBUG
        return "Sample data mode (debug preview, no provider connected)"
        #else
        return "Not connected to a music provider."
        #endif
    }

    private func settingsInfoRow(title: String, value: String) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .foregroundColor(tokens.primaryText)

                    Text(value)
                        .font(.subheadline)
                        .foregroundColor(tokens.secondaryText)
                        .multilineTextAlignment(.leading)
                }
            } else {
                HStack {
                    Text(title)
                        .foregroundColor(tokens.primaryText)

                    Spacer(minLength: tokens.spacingSmall)

                    Text(value)
                        .font(.subheadline)
                        .foregroundColor(tokens.secondaryText)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
        .listRowSeparatorTint(tokens.hairline)
    }

    private func lookAccessibilityLabel(for look: AstralLookID, isActive: Bool) -> String {
        if look.isImplemented {
            return isActive
                ? "\(look.displayName) Look, Active"
                : "\(look.displayName) Look, Available"
        } else {
            return "\(look.displayName) Look, Coming next"
        }
    }
}
