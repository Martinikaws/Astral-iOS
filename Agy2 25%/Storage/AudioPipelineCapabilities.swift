// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Explicit runtime capability reporting for DSP (EQ / Audio Effects), AutoMix / Crossfade,
// and Lossless FLAC routing across iOS playback backends.

import Foundation

/// Active audio playback backend currently outputting sound.
public enum PlaybackAudioBackend: String, Equatable, Sendable {
    /// Spotify or YouTube Music playing inside `WKWebView` (out-of-process WebContent audio).
    case webViewProvider = "webview_provider"
    /// Local or authorized HTTPS audio playing via `SingleTrackPlayer` (`AVPlayer`).
    case nativeAVPlayer = "native_avplayer"
    /// Local or decrypted offline audio playing through an `AVAudioEngine` DSP graph.
    case nativeAudioEngine = "native_audio_engine"
}

/// Whether an audio processing feature can actually be applied by the current backend.
public enum AudioFeatureSupport: Equatable, Sendable {
    case active
    case unavailable(reason: String)

    public var isActive: Bool {
        if case .active = self { return true }
        return false
    }

    public var unavailableReason: String? {
        if case .unavailable(let reason) = self { return reason }
        return nil
    }
}

/// Plain-language runtime capability matrix for EQ, Audio Effects, Crossfade/AutoMix, and FLAC.
/// UI and Settings views can inspect this to explain honestly when a setting is saved for native
/// playback but cannot be applied to `WKWebView` provider audio on iOS.
public struct AudioPipelineCapabilities: Equatable, Sendable {
    public let backend: PlaybackAudioBackend
    public let equalizer: AudioFeatureSupport
    public let audioEffects: AudioFeatureSupport
    public let crossfadeAndAutoMix: AudioFeatureSupport
    public let losslessFLAC: AudioFeatureSupport

    public init(
        backend: PlaybackAudioBackend,
        equalizer: AudioFeatureSupport,
        audioEffects: AudioFeatureSupport,
        crossfadeAndAutoMix: AudioFeatureSupport,
        losslessFLAC: AudioFeatureSupport
    ) {
        self.backend = backend
        self.equalizer = equalizer
        self.audioEffects = audioEffects
        self.crossfadeAndAutoMix = crossfadeAndAutoMix
        self.losslessFLAC = losslessFLAC
    }

    public static func forBackend(_ backend: PlaybackAudioBackend) -> AudioPipelineCapabilities {
        switch backend {
        case .webViewProvider:
            let webViewDSPReason =
                "Provider audio plays inside WKWebView on iOS, which runs in a separate WebKit process. iOS does not allow apps to apply EQ, speed/pitch/reverb effects, or dual-deck AutoMix crossfades to WKWebView audio."
            let webViewFlacReason =
                "Spotify and YouTube Music tracks currently play inside their web players. External FLAC streams cannot be substituted into WKWebView playback; lossless applies only to native local or downloaded playback."
            return AudioPipelineCapabilities(
                backend: .webViewProvider,
                equalizer: .unavailable(reason: webViewDSPReason),
                audioEffects: .unavailable(reason: webViewDSPReason),
                crossfadeAndAutoMix: .unavailable(reason: webViewDSPReason),
                losslessFLAC: .unavailable(reason: webViewFlacReason)
            )

        case .nativeAVPlayer:
            return AudioPipelineCapabilities(
                backend: .nativeAVPlayer,
                equalizer: .unavailable(
                    reason: "SingleTrackPlayer (AVPlayer) does not attach an AVAudioUnitEQ graph; switch to AVAudioEngine native playback for live EQ."
                ),
                audioEffects: .unavailable(
                    reason: "SingleTrackPlayer (AVPlayer) supports basic playback rate only; pitch and reverb require AVAudioEngine."
                ),
                crossfadeAndAutoMix: .unavailable(
                    reason: "Dual-deck crossfade and AutoMix require a two-deck AVAudioEngine graph and are not active on SingleTrackPlayer."
                ),
                losslessFLAC: .active
            )

        case .nativeAudioEngine:
            return AudioPipelineCapabilities(
                backend: .nativeAudioEngine,
                equalizer: .active,
                audioEffects: .active,
                crossfadeAndAutoMix: .unavailable(
                    reason: "AutoMix planning and deck EQ nodes are ready, but live dual-deck time-stretched playback is not yet wired."
                ),
                losslessFLAC: .active
            )
        }
    }
}
