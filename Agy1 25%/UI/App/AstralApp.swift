// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import SwiftUI

@main
@MainActor
struct AstralApp: App {
    @StateObject private var router: AppRouter
    @StateObject private var session: SessionStore
    @StateObject private var playback: PlaybackStore
    @StateObject private var lookStore: LookStore

    init() {
        _router = StateObject(wrappedValue: AppRouter())
        _session = StateObject(wrappedValue: SessionStore())
        _playback = StateObject(wrappedValue: PlaybackStore())
        _lookStore = StateObject(wrappedValue: LookStore())
    }

    var body: some Scene {
        WindowGroup {
            RootFlowView()
                .environmentObject(router)
                .environmentObject(session)
                .environmentObject(playback)
                .environmentObject(lookStore)
                .tint(lookStore.tokens.accent)
                .preferredColorScheme(.dark)
        }
    }
}

@MainActor
struct RootFlowView: View {
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var playback: PlaybackStore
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

            switch session.authStage {
            case .welcome:
                OnboardingView()
            case .signedIn:
                MainShellView()
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: isSignedIn)
        .task(id: playback.isPlaying) {
            guard playback.isPlaying else { return }
            while !Task.isCancelled && playback.isPlaying {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled else { break }
                playback.advancePlaybackClock(by: 0.1)
            }
        }
    }
}
