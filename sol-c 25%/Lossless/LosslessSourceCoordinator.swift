// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Policy-aware Lossless FLAC resolution coordinator connecting `LosslessSourceResolver`
// with `AppSettings` (losslessEnabled, dataSaverEnabled, streamingQuality, downloadQuality)
// and `PlaybackAudioBackend`.

import Foundation
#if canImport(AstralStorage)
import AstralStorage
#endif

/// Reason a lossless FLAC lookup was intentionally skipped before issuing network requests.
public enum LosslessSkipReason: String, Equatable, Sendable {
    case disabledInSettings = "disabled_in_settings"
    case offlineMode = "offline_mode"
    case dataSaverEnabled = "data_saver_enabled"
    case qualityNotLossless = "quality_not_lossless"
    /// Provider audio is playing inside `WKWebView`, which cannot substitute external FLAC streams.
    case webViewPlaybackUnsupported = "webview_playback_unsupported"
    case missingTrackMetadata = "missing_track_metadata"
}

/// Outcome of a policy-checked lossless resolution request.
public enum LosslessCoordinatorOutcome: Equatable, Sendable {
    case resolved(file: LosslessFile, isrcMatched: Bool)
    case notFound
    case failed(String)
    case skipped(LosslessSkipReason)
}

/// Coordinates `LosslessSourceResolver` with user settings, network policy, and iOS backend capability.
public actor LosslessSourceCoordinator {
    private let resolver: LosslessSourceResolver
    private let isLosslessEnabled: @Sendable () -> Bool
    private let isDataSaverEnabled: @Sendable () -> Bool
    private let streamingQualityProvider: @Sendable (_ isCellular: Bool) -> StreamingQuality
    private let downloadQualityProvider: @Sendable () -> DownloadQuality
    private let isOfflineProvider: @Sendable () -> Bool

    public init(
        resolver: LosslessSourceResolver = LosslessSourceResolver(),
        isLosslessEnabled: @escaping @Sendable () -> Bool,
        isDataSaverEnabled: @escaping @Sendable () -> Bool,
        streamingQualityProvider: @escaping @Sendable (_ isCellular: Bool) -> StreamingQuality,
        downloadQualityProvider: @escaping @Sendable () -> DownloadQuality,
        isOfflineProvider: @escaping @Sendable () -> Bool = { false }
    ) {
        self.resolver = resolver
        self.isLosslessEnabled = isLosslessEnabled
        self.isDataSaverEnabled = isDataSaverEnabled
        self.streamingQualityProvider = streamingQualityProvider
        self.downloadQualityProvider = downloadQualityProvider
        self.isOfflineProvider = isOfflineProvider
    }

    /// Convenience initializer reading live settings from `AppSettings`.
    public init(
        resolver: LosslessSourceResolver = LosslessSourceResolver(),
        settings: AppSettings,
        isOfflineProvider: @escaping @Sendable () -> Bool = { false }
    ) {
        self.init(
            resolver: resolver,
            isLosslessEnabled: { settings.losslessEnabled },
            isDataSaverEnabled: { settings.dataSaverEnabled },
            streamingQualityProvider: { cellular in settings.streamingQuality(cellular: cellular) },
            downloadQualityProvider: { settings.downloadQuality },
            isOfflineProvider: isOfflineProvider
        )
    }

    /// Resolves a lossless FLAC stream for playback when the active backend supports native URLs
    /// and settings/network policy allow lossless streaming.
    ///
    /// Always returns `.skipped(.webViewPlaybackUnsupported)` when `backend == .webViewProvider`
    /// because `WKWebView` provider playback cannot substitute an external FLAC stream.
    public func resolveForPlayback(
        spotifyId: String,
        info: LosslessTrackInfo,
        backend: PlaybackAudioBackend,
        isCellular: Bool = false
    ) async -> LosslessCoordinatorOutcome {
        if backend == .webViewProvider {
            return .skipped(.webViewPlaybackUnsupported)
        }
        if isOfflineProvider() {
            return .skipped(.offlineMode)
        }
        if isDataSaverEnabled() {
            return .skipped(.dataSaverEnabled)
        }
        guard isLosslessEnabled() else {
            return .skipped(.disabledInSettings)
        }
        let quality = streamingQualityProvider(isCellular)
        if isCellular && (quality == .low || quality == .normal) {
            return .skipped(.qualityNotLossless)
        }
        guard !info.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .skipped(.missingTrackMetadata)
        }

        let result = await resolver.resolveCommunity(
            spotifyId: spotifyId,
            info: info,
            preferHiRes: false
        )
        switch result {
        case .success(let file, let isrcMatched):
            return .resolved(file: file, isrcMatched: isrcMatched)
        case .notFound:
            return .notFound
        case .error(let message):
            return .failed(message)
        }
    }

    /// Resolves a lossless FLAC stream for an offline download job, honoring `downloadQuality`,
    /// `dataSaverEnabled`, and `isOfflineProvider`.
    public func resolveForDownload(
        spotifyId: String,
        info: LosslessTrackInfo
    ) async -> LosslessCoordinatorOutcome {
        if isOfflineProvider() {
            return .skipped(.offlineMode)
        }
        if isDataSaverEnabled() {
            return .skipped(.dataSaverEnabled)
        }
        let quality = downloadQualityProvider()
        guard quality != .off else {
            return .skipped(.disabledInSettings)
        }
        guard quality == .cd || quality == .hiRes else {
            return .skipped(.qualityNotLossless)
        }
        guard !info.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .skipped(.missingTrackMetadata)
        }

        let result = await resolver.resolveCommunity(
            spotifyId: spotifyId,
            info: info,
            preferHiRes: quality == .hiRes
        )
        switch result {
        case .success(let file, let isrcMatched):
            return .resolved(file: file, isrcMatched: isrcMatched)
        case .notFound:
            return .notFound
        case .error(let message):
            return .failed(message)
        }
    }
}
