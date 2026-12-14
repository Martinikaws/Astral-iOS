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
    @StateObject private var lookStore: LookStore

    init() {
        // One registry shared by both stores: the catalog registers the core models behind every UI
        // model it hands out, and playback needs them back to start a track.
        let registry = CatalogRegistry()
        _router = StateObject(wrappedValue: AppRouter())
        _session = StateObject(wrappedValue: SessionStore())
        _playback = StateObject(wrappedValue: PlaybackStore(registry: registry))
        _catalog = StateObject(wrappedValue: CatalogStore(registry: registry))
        _lookStore = StateObject(wrappedValue: LookStore())
    }

    var body: some Scene {
        WindowGroup {
            RootFlowView()
                .environmentObject(router)
                .environmentObject(session)
                .environmentObject(playback)
                .environmentObject(catalog)
                .environmentObject(lookStore)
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
    @EnvironmentObject private var lookStore: LookStore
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
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: isSignedIn)
        .onAppear {
            bindCoreStores()
            session.restoreSessionIfPossible()
        }
        .onChange(of: session.authStage) { stage in
            if stage == .welcome { router.reset() }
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

    /// Keeps the playback and catalog stores pointed at the session's current core service
    /// (nil = previews, tests and the debug-only offline provider). The session calls this synchronously
    /// whenever it creates or drops the service.
    private func bindCoreStores() {
        let playback = playback
        let catalog = catalog
        session.coreDidChange = { core in
            playback.attach(core: core)
            catalog.attach(core: core)
        }
        playback.attach(core: session.core)
        catalog.attach(core: session.core)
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
