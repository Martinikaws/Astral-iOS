// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI

@main
@MainActor
struct AstralApp: App {
    @StateObject private var router: AppRouter
    @StateObject private var session: SessionStore
    @StateObject private var playback: PlaybackStore
    @StateObject private var catalog: CatalogStore
    @StateObject private var library: LibraryStore
    @StateObject private var libraryOrg: LibraryOrganizationStore
    @StateObject private var playlistEditor: PlaylistEditingStore
    @StateObject private var searchHistory: SearchHistoryStore
    @StateObject private var lookStore: LookStore
    @StateObject private var updateStore: AppUpdateStore
    @StateObject private var storage: AppStorageStore
    @StateObject private var localFiles: LocalFilesStore
    @StateObject private var sponsorToast: SponsorBlockToastStore
    @StateObject private var lyricTools: LyricToolsStore
    @StateObject private var jamStore: JamStore
    @StateObject private var connectStore: ConnectStore
    @StateObject private var socialStore: SocialStore
    @StateObject private var passStore: PassTransferStore
    @StateObject private var nearbyJamStore: NearbyJamStore
    @StateObject private var extensionsStore: ExtensionsAndThemesStore

    init() {
        // One registry shared by catalog, library, and playback: catalog & library register the core
        // models behind every UI model they hand out, and playback/browse need them back.
        let registry = CatalogRegistry()
        _router = StateObject(wrappedValue: AppRouter())
        _session = StateObject(wrappedValue: SessionStore())
        _playback = StateObject(wrappedValue: PlaybackStore(registry: registry))
        _catalog = StateObject(wrappedValue: CatalogStore(registry: registry))
        _library = StateObject(wrappedValue: LibraryStore(registry: registry))
        _libraryOrg = StateObject(wrappedValue: LibraryOrganizationStore())
        _playlistEditor = StateObject(wrappedValue: PlaylistEditingStore())
        _searchHistory = StateObject(wrappedValue: SearchHistoryStore())
        _lookStore = StateObject(wrappedValue: LookStore())
        _updateStore = StateObject(wrappedValue: AppUpdateStore())
        _storage = StateObject(wrappedValue: AppStorageStore())
        _localFiles = StateObject(wrappedValue: LocalFilesStore())
        _sponsorToast = StateObject(wrappedValue: SponsorBlockToastStore())
        _lyricTools = StateObject(wrappedValue: LyricToolsStore())
        _jamStore = StateObject(wrappedValue: JamStore())
        _connectStore = StateObject(wrappedValue: ConnectStore())
        _socialStore = StateObject(wrappedValue: SocialStore())
        _passStore = StateObject(wrappedValue: PassTransferStore())
        _nearbyJamStore = StateObject(wrappedValue: NearbyJamStore())
        _extensionsStore = StateObject(wrappedValue: ExtensionsAndThemesStore())
        if AstralDiagnosticsConfig.isEnabled {
            MetricKitDiagnosticsCollector.shared.start()
            DiagnosticArchiveBuilder.pruneStaleTemporaryArchives()
            let info = DeviceDiagnosticsInfo.current()
            AstralDiagnosticsLog.info(
                .app,
                "App launched v\(info.appVersion) (\(info.appBuild)) \(info.systemName) \(info.systemVersion) model=\(info.modelIdentifier)"
            )
        }
    }

    var body: some Scene {
        WindowGroup {
            RootFlowView()
                .environmentObject(router)
                .environmentObject(session)
                .environmentObject(playback)
                .environmentObject(catalog)
                .environmentObject(library)
                .environmentObject(libraryOrg)
                .environmentObject(playlistEditor)
                .environmentObject(searchHistory)
                .environmentObject(lookStore)
                .environmentObject(updateStore)
                .environmentObject(storage)
                .environmentObject(localFiles)
                .environmentObject(sponsorToast)
                .environmentObject(lyricTools)
                .environmentObject(jamStore)
                .environmentObject(connectStore)
                .environmentObject(socialStore)
                .environmentObject(passStore)
                .environmentObject(nearbyJamStore)
                .environmentObject(extensionsStore)
                .tint(lookStore.tokens.accent)
                .preferredColorScheme(.dark)
        }
    }
}

@MainActor
struct RootFlowView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var catalog: CatalogStore
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var lookStore: LookStore
    @EnvironmentObject private var updateStore: AppUpdateStore
    @EnvironmentObject private var storage: AppStorageStore
    @EnvironmentObject private var sponsorToast: SponsorBlockToastStore
    @EnvironmentObject private var jamStore: JamStore
    @EnvironmentObject private var connectStore: ConnectStore
    @EnvironmentObject private var socialStore: SocialStore
    @EnvironmentObject private var passStore: PassTransferStore
    @EnvironmentObject private var nearbyJamStore: NearbyJamStore
    @EnvironmentObject private var extensionsStore: ExtensionsAndThemesStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isSignedIn: Bool {
        if case .signedIn = session.authStage {
            return true
        }
        return false
    }

    var body: some View {
        ZStack {
            AstralLookBackdrop()

            // Keep the provider WKWebView attached to the window hierarchy during session restore
            // and after sign-in so iOS WebKit does not suspend bridge timers or page audio playback.
            if let core = session.core, !session.isSignInSheetPresented {
                HostedWebView(webView: core.signInView)
                    .id(session.coreGeneration)
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }

            Group {
                switch session.authStage {
                case .welcome:
                    if session.isRestoring {
                        RestoringSessionView()
                    } else {
                        TabletWindowMetricsReader { _ in
                            OnboardingView()
                        }
                    }
                case .signedIn:
                    MainShellView()
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                UpdateNoticeBanner()
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: isSignedIn)
        .onAppear {
            bindCoreStores()
            lookStore.attach(settings: storage.settings)
            extensionsStore.attach(storage: storage)
            session.restoreSessionIfPossible()
            updateStore.checkOnLaunch()
        }
        .onChange(of: session.authStage) { stage in
            if stage == .welcome {
                router.reset()
                storage.signOutAccount()
                jamStore.clearSession()
                nearbyJamStore.syncJamSession(nil)
                connectStore.clearSession()
                socialStore.clearSession()
            } else if case .signedIn = stage {
                storage.activateAccount(
                    provider: session.selectedProvider,
                    accountId: session.core?.accountIdentifier,
                    outboxSender: session.core?.libraryOutboxSender
                )
                lookStore.attach(settings: storage.settings)
                extensionsStore.attach(storage: storage)
                playback.setAutoplay(storage.settings.autoplaySimilar)
            }
        }
        .onChange(of: jamStore.session) { updatedJam in
            nearbyJamStore.syncJamSession(updatedJam)
        }
        .onOpenURL { url in
            router.handleInboundURL(
                url,
                session: session,
                playback: playback,
                jam: jamStore,
                onPassInvite: { invite in
                    passStore.presentInboundInvite(invite)
                }
            )
        }
        .sheet(isPresented: $passStore.isSendSheetPresented) {
            PassSendSheetView()
                .environmentObject(passStore)
                .environmentObject(storage)
                .environmentObject(lookStore)
        }
        .task(id: playback.isPlaying) {
            guard playback.isPlaying else { return }
            while !Task.isCancelled && playback.isPlaying {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled else { break }
                playback.advancePlaybackClock(by: 0.1)
            }
        }
    }

    /// Keeps playback, catalog, and library stores pointed at the session's current core service
    /// (nil = previews, tests and the debug-only offline provider). The session calls this synchronously
    /// whenever it creates or drops the service.
    private func bindCoreStores() {
        let playback = playback
        let catalog = catalog
        let library = library
        let storage = storage
        let sponsorToast = sponsorToast
        library.onLikedTracksLoaded = { [weak playback] tracks in
            playback?.recordKnownLikedTracks(tracks)
        }
        library.onLikedTracksCompleteRefresh = { [weak playback] likedIDs in
            playback?.reconcileCompleteLikedTracks(likedIDs)
        }
        playback.onConfirmedTrackLikeChange = { [weak library] track, isLiked in
            library?.applyConfirmedTrackLikeChange(track: track, isLiked: isLiked)
        }
        session.coreDidChange = { [jamStore, connectStore, socialStore] core in
            storage.attach(core: core)
            sponsorToast.attach(core: core)
            playback.attachListenTracker(storage.isCoreOwnedCoordinator ? nil : storage.listenTracker)
            playback.attach(core: core)
            catalog.attach(core: core)
            library.attach(core: core)
            CoreRound4Services.attach(core, jam: jamStore, connect: connectStore, social: socialStore)
            if core != nil {
                playback.setAutoplay(storage.settings.autoplaySimilar)
            }
        }
        storage.attach(core: session.core)
        sponsorToast.attach(core: session.core)
        playback.attachListenTracker(storage.isCoreOwnedCoordinator ? nil : storage.listenTracker)
        playback.attach(core: session.core)
        catalog.attach(core: session.core)
        library.attach(core: session.core)
        CoreRound4Services.attach(session.core, jam: jamStore, connect: connectStore, social: socialStore)
    }
}

@MainActor
private struct RestoringSessionView: View {
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var lookStore: LookStore

    var body: some View {
        VStack(spacing: lookStore.tokens.spacingMedium) {
            ProgressView()
                .progressViewStyle(.circular)
                .tint(lookStore.tokens.accent)
                .accessibilityHidden(true)

            Text("Reconnecting to \(session.selectedProvider.displayName)…")
                .font(.headline)
                .foregroundColor(lookStore.tokens.primaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Reconnecting to \(session.selectedProvider.displayName)")

            Button {
                session.cancelRestore()
            } label: {
                Text("Sign In Manually")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(lookStore.tokens.accent)
                    .padding(.horizontal, 16)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Sign in manually")
            .accessibilityHint("Stops reconnecting and shows the sign-in options")
        }
        .padding(lookStore.tokens.spacingLarge)
    }
}
