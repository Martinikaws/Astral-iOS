// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Combine
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Persistent Tablet Lyrics Controller

enum TabletLyricsLoadState: Equatable, Sendable {
    case idle
    case loading
    case loaded(LyricsDisplayTimeline)
    case unavailable
    case failed(String)
}

struct TabletLyricsLoadKey: Equatable, Hashable, Sendable {
    let trackID: String?
    let durationSeconds: Int
    let isLive: Bool
    let isAd: Bool
    let nonce: Int
}

/// Persistent lyrics state owner shared across tablet placements so moving the lyrics
/// panel between panes (e.g., Starry 1/2/3-pane or Squared portrait/landscape) never
/// restarts lyrics loading or resets scroll-follow / translation preferences.
@MainActor
final class TabletLyricsController: ObservableObject {
    @Published private(set) var loadState: TabletLyricsLoadState = .idle
    @Published private(set) var loadedKey: TabletLyricsLoadKey?
    @Published var showTranslations: Bool = false
    @Published var isAutoScrollEnabled: Bool = true
    @Published private(set) var reloadNonce: Int = 0
    @Published private(set) var lastKnownTrackID: String?

    let customProvider: (any LyricsTimelineProviding)?

    private var activeLoadTask: Task<Void, Never>?
    private var activeLoadKey: TabletLyricsLoadKey?

    init(provider: (any LyricsTimelineProviding)? = nil) {
        self.customProvider = provider
    }

    func loadKey(for playback: PlaybackStore) -> TabletLyricsLoadKey {
        let ad = playback.isAdPlaying
        let duration = playback.currentTrack?.durationSeconds ?? 0
        let liveDuration = ad ? 0 : Int(exactly: playback.liveDurationSeconds.rounded()) ?? 0
        return TabletLyricsLoadKey(
            trackID: playback.currentTrack?.id,
            durationSeconds: duration > 0 ? duration : liveDuration,
            isLive: playback.isLive,
            isAd: ad,
            nonce: reloadNonce
        )
    }

    func activeProvider(for playback: PlaybackStore) -> any LyricsTimelineProviding {
        if let customProvider {
            return customProvider
        }
        #if DEBUG
        return playback.isLive ? LiveLyricsTimelineProvider.shared : MockLyricsTimelineProvider()
        #else
        return LiveLyricsTimelineProvider.shared
        #endif
    }

    func timeline(for playback: PlaybackStore) -> LyricsDisplayTimeline? {
        guard !playback.isAdPlaying, let track = playback.currentTrack else { return nil }
        let key = loadKey(for: playback)
        if loadedKey == key, case .loaded(let loaded) = loadState {
            return loaded
        }
        return activeProvider(for: playback).timeline(for: track)
    }

    func hasLoadedLyrics(for playback: PlaybackStore) -> Bool {
        guard !playback.isAdPlaying, !playback.isBuffering else { return false }
        guard let resolved = timeline(for: playback) else { return false }
        return !resolved.isEmpty || resolved.instrumental
    }

    func isLoading(for playback: PlaybackStore) -> Bool {
        guard !playback.isAdPlaying,
              let track = playback.currentTrack,
              !track.isPodcastEpisode else {
            return false
        }
        if let resolved = timeline(for: playback), !resolved.isEmpty || resolved.instrumental {
            return false
        }
        let key = loadKey(for: playback)
        return loadedKey != key || loadState == .loading
    }

    func syncIfNeeded(for playback: PlaybackStore) async {
        let currentTrackID = playback.currentTrack?.id
        if currentTrackID != lastKnownTrackID {
            lastKnownTrackID = currentTrackID
            isAutoScrollEnabled = true
        }

        let key = loadKey(for: playback)
        if loadedKey == key {
            switch loadState {
            case .loaded, .unavailable, .failed:
                return
            case .loading:
                if activeLoadKey == key, let existingTask = activeLoadTask {
                    await existingTask.value
                    return
                }
            case .idle:
                break
            }
        }

        activeLoadTask?.cancel()
        activeLoadTask = nil
        activeLoadKey = nil

        guard let track = playback.currentTrack, !key.isAd else {
            loadedKey = nil
            loadState = .idle
            return
        }

        if track.isPodcastEpisode {
            loadedKey = key
            loadState = .unavailable
            return
        }

        let provider = activeProvider(for: playback)
        if let immediate = provider.timeline(for: track) {
            loadedKey = key
            loadState = (!immediate.instrumental && immediate.isEmpty) ? .unavailable : .loaded(immediate)
            return
        }

        loadedKey = key
        loadState = .loading
        activeLoadKey = key

        let queryTrack: TrackItem
        if track.durationSeconds <= 0 && key.durationSeconds > 0 {
            queryTrack = TrackItem(
                id: track.id,
                title: track.title,
                artistName: track.artistName,
                albumTitle: track.albumTitle,
                durationSeconds: key.durationSeconds,
                isExplicit: track.isExplicit,
                accentHex: track.accentHex,
                artworkURL: track.artworkURL
            )
        } else {
            queryTrack = track
        }

        let task = Task { @MainActor [weak self, weak playback] in
            defer {
                if let self, self.activeLoadKey == key {
                    self.activeLoadTask = nil
                    self.activeLoadKey = nil
                }
            }
            do {
                let fetched = try await provider.loadTimeline(for: queryTrack)
                guard !Task.isCancelled,
                      let self,
                      let playback,
                      key == self.loadKey(for: playback) else {
                    return
                }
                if let fetched, fetched.instrumental || !fetched.isEmpty {
                    self.loadState = .loaded(fetched)
                } else {
                    self.loadState = .unavailable
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled,
                      let self,
                      let playback,
                      key == self.loadKey(for: playback) else {
                    return
                }
                self.loadState = .failed(Self.friendlyErrorMessage(for: error))
            }
        }
        activeLoadTask = task
        await task.value
    }

    func retry(for playback: PlaybackStore) {
        guard let trackID = playback.currentTrack?.id else { return }
        let key = loadKey(for: playback)
        let provider = activeProvider(for: playback)
        activeLoadTask?.cancel()
        activeLoadTask = nil
        activeLoadKey = nil
        loadedKey = nil
        loadState = .idle

        Task { @MainActor [weak self, weak playback] in
            await provider.invalidateCache(forTrackID: trackID)
            guard let self, let playback, key == self.loadKey(for: playback) else { return }
            self.reloadNonce += 1
        }
    }

    private static func friendlyErrorMessage(for error: Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet:
                return "You appear to be offline. Check your connection and try again."
            case .timedOut:
                return "The lyrics service timed out. Try again in a moment."
            default:
                break
            }
        }
        return "Could not reach the lyrics providers right now. Try again in a moment."
    }
}

// MARK: - Presentation Style

enum TabletLyricsPresentationStyle: Equatable, Sendable {
    /// Astral Basic inline preview card below player controls:
    /// outer padding 16/8/16/40 pt, 12 pt corner radius, 16 pt inner padding,
    /// Copy/Share + Expand header, 296 pt timed preview height with 10 pt line spacing.
    case basicPreviewCard

    /// Astral Basic full-screen lyrics overlay: header with track title/artist + Close button,
    /// centered lyric column capped at 640 pt on large windows, full timed lines + word/letter sync,
    /// and bottom play/pause & auto-scroll bar.
    case basicFullScreen

    /// Starry Night embedded 1/2/3-pane panel: scrolls in own bounds, centered text column
    /// capped at 640 pt when large, compact capability-dependent header, no embedded navigator.
    case starryPanel

    /// Squared portrait middle / landscape right stage: scrolls in stage bounds, timed-line seeking,
    /// capability-dependent source/translation pills, reports user interactions for reading mode.
    case squaredStage
}

// MARK: - Reusable Tablet Lyrics View

@MainActor
struct TabletLyricsView: View {
    @ObservedObject var controller: TabletLyricsController
    let style: TabletLyricsPresentationStyle
    let sharedBackdrop: Bool
    let onExpand: (@MainActor () -> Void)?
    let onDismiss: (@MainActor () -> Void)?
    let onUserInteraction: (@MainActor () -> Void)?

    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @EnvironmentObject private var storage: AppStorageStore
    @EnvironmentObject private var lyricTools: LyricToolsStore
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var didCopyLyrics: Bool = false
    @State private var copyFeedbackTask: Task<Void, Never>?

    init(
        controller: TabletLyricsController,
        style: TabletLyricsPresentationStyle,
        sharedBackdrop: Bool = false,
        onExpand: (@MainActor () -> Void)? = nil,
        onDismiss: (@MainActor () -> Void)? = nil,
        onUserInteraction: (@MainActor () -> Void)? = nil
    ) {
        self.controller = controller
        self.style = style
        self.sharedBackdrop = sharedBackdrop
        self.onExpand = onExpand
        self.onDismiss = onDismiss
        self.onUserInteraction = onUserInteraction
    }

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var currentTrack: TrackItem? { playback.currentTrack }

    private var currentPositionMs: Int64 {
        let seconds = playback.currentTimeSeconds
        guard seconds.isFinite, seconds > 0 else { return 0 }
        let baseMs = Int64((seconds * 1000.0).rounded())
        guard let trackID = currentTrack?.id else { return baseMs }
        let offset = lyricTools.offsetMs(for: trackID)
        return LyricToolsLogic.effectivePositionMs(playbackMs: baseMs, offsetMs: offset)
    }

    private var capsLyricColumnWidth: Bool {
        switch style {
        case .basicFullScreen, .starryPanel:
            return tabletMetrics.isLarge
        case .basicPreviewCard, .squaredStage:
            return false
        }
    }

    private func activeAccent(for track: TrackItem?) -> Color {
        guard let track else { return tokens.accent }
        return (style == .squaredStage || tokens.usesFloatingGlassChrome)
            ? Color.liftedAccent(fromHex: track.accentHex)
            : tokens.accent
    }

    private func syncBadgeTitle(for timeline: LyricsDisplayTimeline) -> String {
        if timeline.instrumental {
            return "Instrumental"
        }
        switch timeline.syncType {
        case .syllable:
            return "Word-Synced"
        case .line:
            return "Line-Synced"
        case .static:
            return "Static"
        }
    }

    var body: some View {
        let track = currentTrack
        let key = controller.loadKey(for: playback)
        let resolvedTimeline = controller.timeline(for: playback)
        let accent = activeAccent(for: track)

        ZStack {
            Color.clear
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
                .task(id: key) {
                    await controller.syncIfNeeded(for: playback)
                }

            if style == .basicPreviewCard {
                if controller.hasLoadedLyrics(for: playback), let resolvedTimeline {
                    basicPreviewCard(track: track, timeline: resolvedTimeline, accent: accent)
                }
            } else {
                fullPresentationBody(
                    track: track,
                    key: key,
                    timeline: resolvedTimeline,
                    accent: accent
                )
            }
        }
        .onDisappear {
            copyFeedbackTask?.cancel()
            copyFeedbackTask = nil
        }
    }

    // MARK: - Astral Basic Inline Preview Card

    private func basicPreviewCard(
        track: TrackItem?,
        timeline: LyricsDisplayTimeline,
        accent: Color
    ) -> some View {
        let positionMs = currentPositionMs
        let activeLineIndex = timeline.activeLineIndex(atMs: positionMs)
        let activeLineID: String? = activeLineIndex.flatMap {
            timeline.lines.indices.contains($0) ? timeline.lines[$0].id : nil
        }

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: tokens.spacingSmall) {
                Text("Lyrics")
                    .font(.headline)
                    .astralTitleStyle(tokens: tokens)
                    .foregroundColor(tokens.primaryText)
                    .accessibilityAddTraits(.isHeader)

                Spacer(minLength: 0)

                if !timeline.instrumental && !timeline.isEmpty {
                    copyLyricsButton(timeline: timeline, accent: accent)
                }

                if let onExpand {
                    Button {
                        onUserInteraction?()
                        onExpand()
                    } label: {
                        HStack(spacing: 4) {
                            Text("Expand")
                                .font(.caption.weight(.semibold))
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.caption.weight(.semibold))
                                .accessibilityHidden(true)
                        }
                        .foregroundColor(tokens.primaryText)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 34)
                        .background(
                            Capsule()
                                .fill(tokens.resolvedElevatedSurface(reduceTransparency: reduceTransparency))
                        )
                        .overlay(
                            Capsule()
                                .stroke(tokens.hairline, lineWidth: 1)
                        )
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Expand lyrics")
                    .accessibilityHint("Opens full-screen lyrics")
                }
            }

            Button {
                onUserInteraction?()
                onExpand?()
            } label: {
                Group {
                    if timeline.instrumental {
                        VStack(spacing: tokens.spacingSmall) {
                            Spacer(minLength: 0)
                            Image(systemName: "waveform")
                                .font(.system(size: 30, weight: .semibold))
                                .foregroundColor(accent)
                                .accessibilityHidden(true)
                            Text("Instrumental Track")
                                .font(.headline)
                                .foregroundColor(tokens.primaryText)
                            Text("This track has no vocals.")
                                .font(.subheadline)
                                .foregroundColor(tokens.secondaryText)
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        ScrollViewReader { proxy in
                            ScrollView(.vertical, showsIndicators: false) {
                                VStack(alignment: .leading, spacing: 10) {
                                    ForEach(Array(timeline.lines.enumerated()), id: \.element.id) { index, line in
                                        previewLyricLine(
                                            line: line,
                                            lineIndex: index,
                                            timeline: timeline,
                                            positionMs: positionMs,
                                            activeLineIndex: activeLineIndex,
                                            accent: accent
                                        )
                                        .id(line.id)
                                    }
                                }
                                .padding(.vertical, 8)
                            }
                            .allowsHitTesting(false)
                            .onAppear {
                                if let activeLineID {
                                    scrollToLine(id: activeLineID, proxy: proxy, animated: false)
                                }
                            }
                            .onChange(of: activeLineID) { newLineID in
                                guard let newLineID else { return }
                                scrollToLine(id: newLineID, proxy: proxy, animated: !reduceMotion)
                            }
                        }
                    }
                }
                .frame(
                    minHeight: 296,
                    maxHeight: dynamicTypeSize.isAccessibilitySize ? nil : 296,
                    alignment: .topLeading
                )
                .clipped()
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                track.map { "Lyrics preview for \($0.title)" } ?? "Lyrics preview"
            )
            .accessibilityHint("Opens full-screen lyrics")
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(tokens.hairline, lineWidth: 1)
        )
        .padding(EdgeInsets(top: 8, leading: 16, bottom: 40, trailing: 16))
    }

    @ViewBuilder
    private func previewLyricLine(
        line: LyricsDisplayLine,
        lineIndex: Int,
        timeline: LyricsDisplayTimeline,
        positionMs: Int64,
        activeLineIndex: Int?,
        accent: Color
    ) -> some View {
        let isActive = (activeLineIndex == lineIndex)

        if line.isInterlude {
            interludeRow(
                line: line,
                positionMs: positionMs,
                isActive: isActive && positionMs >= line.startMs && positionMs < line.endMs,
                accent: accent
            )
        } else {
            let textAlignment: TextAlignment = line.oppositeAligned ? .trailing : .leading
            let frameAlignment: Alignment = line.oppositeAligned ? .trailing : .leading
            let font: Font = line.isBackground
                ? (isActive ? .subheadline.weight(.semibold) : .subheadline.weight(.medium))
                : (isActive ? .title3.weight(.bold) : .title3.weight(.semibold))

            builtLineText(
                line: line,
                lineIndex: lineIndex,
                timeline: timeline,
                positionMs: positionMs,
                isActiveLine: isActive,
                accent: accent
            )
            .font(font)
            .multilineTextAlignment(textAlignment)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: frameAlignment)
            .opacity(line.isBackground ? 0.85 : 1.0)
        }
    }

    private func copyLyricsButton(timeline: LyricsDisplayTimeline, accent: Color) -> some View {
        Button {
            onUserInteraction?()
            copyPlainLyrics(from: timeline)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: didCopyLyrics ? "checkmark" : "doc.on.doc")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
                Text(didCopyLyrics ? "Copied" : "Copy")
                    .font(.caption.weight(.semibold))
            }
            .foregroundColor(didCopyLyrics ? tokens.onAccent : tokens.primaryText)
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .background(
                Capsule()
                    .fill(
                        didCopyLyrics
                            ? accent
                            : tokens.resolvedElevatedSurface(reduceTransparency: reduceTransparency)
                    )
            )
            .overlay(
                Capsule()
                    .stroke(didCopyLyrics ? Color.clear : tokens.hairline, lineWidth: 1)
            )
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(didCopyLyrics ? "Lyrics copied" : "Copy lyrics")
        .accessibilityHint("Copies the lyrics text to the clipboard")
    }

    private func copyPlainLyrics(from timeline: LyricsDisplayTimeline) {
        let plainText = timeline.lines
            .filter { !$0.isInterlude }
            .map(\.fullText)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n")
        guard !plainText.isEmpty else { return }

        #if canImport(UIKit)
        UIPasteboard.general.string = plainText
        #endif

        didCopyLyrics = true
        copyFeedbackTask?.cancel()
        copyFeedbackTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 2_000_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            didCopyLyrics = false
        }
    }

    // MARK: - Full Presentation Body (Basic Full-Screen / Starry Panel / Squared Stage)

    private func fullPresentationBody(
        track: TrackItem?,
        key: TabletLyricsLoadKey,
        timeline: LyricsDisplayTimeline?,
        accent: Color
    ) -> some View {
        VStack(spacing: 0) {
            panelHeader(track: track, timeline: timeline, accent: accent)

            contentArea(track: track, key: key, timeline: timeline, accent: accent)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if style == .basicFullScreen, let track {
                bottomControlBar(track: track, timeline: timeline, accent: accent)
            }
        }
    }

    // MARK: - Headers

    @ViewBuilder
    private func panelHeader(
        track: TrackItem?,
        timeline: LyricsDisplayTimeline?,
        accent: Color
    ) -> some View {
        switch style {
        case .basicPreviewCard:
            EmptyView()
        case .basicFullScreen:
            basicFullScreenHeader(track: track, timeline: timeline, accent: accent)
        case .starryPanel:
            starryPanelHeader(timeline: timeline, accent: accent)
        case .squaredStage:
            squaredStageHeader(timeline: timeline, accent: accent)
        }
    }

    private func basicFullScreenHeader(
        track: TrackItem?,
        timeline: LyricsDisplayTimeline?,
        accent: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: tokens.spacingSmall) {
            HStack(alignment: .center, spacing: tokens.spacingSmall) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(track?.title ?? "Lyrics")
                        .font(.headline)
                        .astralTitleStyle(tokens: tokens)
                        .foregroundColor(tokens.primaryText)
                        .lineLimit(2)

                    if let track {
                        Text(playback.isAdPlaying ? "Advertisement" : track.artistName)
                            .font(.subheadline)
                            .foregroundColor(tokens.secondaryText)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)

                Spacer(minLength: 0)

                if let onDismiss {
                    dismissButton(action: onDismiss)
                }
            }

            if let timeline {
                capabilityOptionsBar(
                    timeline: timeline,
                    accent: accent,
                    includeAutoScroll: false
                )
            }
        }
        .padding(.horizontal, tokens.spacingMedium)
        .padding(.vertical, tokens.spacingSmall)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            barSurfaceBackground
        }
        .overlay(
            Rectangle()
                .fill(tokens.hairline)
                .frame(height: 1)
                .accessibilityHidden(true),
            alignment: .bottom
        )
    }

    @ViewBuilder
    private func starryPanelHeader(
        timeline: LyricsDisplayTimeline?,
        accent: Color
    ) -> some View {
        let hasControls = timeline != nil || onDismiss != nil
        if hasControls {
            VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                HStack(alignment: .center, spacing: tokens.spacingSmall) {
                    if let timeline {
                        syncMetadataLabels(timeline: timeline, accent: accent)
                    } else {
                        Text("Lyrics")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(tokens.secondaryText)
                            .accessibilityAddTraits(.isHeader)
                    }

                    Spacer(minLength: 0)

                    if !dynamicTypeSize.isAccessibilitySize, let timeline {
                        if timeline.hasTranslations {
                            translationsToggleButton(accent: accent)
                        }
                        if timeline.isSynced && !timeline.instrumental {
                            autoScrollToggleButton(accent: accent, allowWrapping: false, compact: true)
                        }
                    }

                    if let onDismiss {
                        dismissButton(action: onDismiss)
                    }
                }

                if dynamicTypeSize.isAccessibilitySize, let timeline {
                    if timeline.hasTranslations {
                        translationsToggleButton(accent: accent)
                    }
                    if timeline.isSynced && !timeline.instrumental {
                        autoScrollToggleButton(accent: accent, allowWrapping: true, compact: true)
                    }
                }
            }
            .padding(.horizontal, tokens.spacingMedium)
            .padding(.vertical, tokens.spacingSmall)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(
                Group {
                    if !sharedBackdrop {
                        Rectangle()
                            .fill(tokens.hairline)
                            .frame(height: 1)
                            .accessibilityHidden(true)
                    }
                },
                alignment: .bottom
            )
        }
    }

    @ViewBuilder
    private func squaredStageHeader(
        timeline: LyricsDisplayTimeline?,
        accent: Color
    ) -> some View {
        if let timeline {
            capabilityOptionsBar(
                timeline: timeline,
                accent: accent,
                includeAutoScroll: true
            )
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func capabilityOptionsBar(
        timeline: LyricsDisplayTimeline,
        accent: Color,
        includeAutoScroll: Bool
    ) -> some View {
        let showAutoScroll = includeAutoScroll && timeline.isSynced && !timeline.instrumental

        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                syncMetadataLabels(timeline: timeline, accent: accent)

                if timeline.hasTranslations {
                    translationsToggleButton(accent: accent)
                }

                if showAutoScroll {
                    autoScrollToggleButton(accent: accent, allowWrapping: true, compact: true)
                }
            }
        } else {
            HStack(spacing: tokens.spacingSmall) {
                syncMetadataLabels(timeline: timeline, accent: accent)

                Spacer(minLength: 0)

                if timeline.hasTranslations {
                    translationsToggleButton(accent: accent)
                }

                if showAutoScroll {
                    autoScrollToggleButton(accent: accent, allowWrapping: false, compact: true)
                }
            }
        }
    }

    @ViewBuilder
    private func syncMetadataLabels(timeline: LyricsDisplayTimeline, accent: Color) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                syncBadgeLabel(timeline: timeline, accent: accent, allowWrapping: true)
                providerNameLabel(timeline: timeline, allowWrapping: true)
            }
        } else {
            HStack(spacing: tokens.spacingSmall) {
                syncBadgeLabel(timeline: timeline, accent: accent, allowWrapping: false)
                providerNameLabel(timeline: timeline, allowWrapping: false)
            }
        }
    }

    private func syncBadgeLabel(
        timeline: LyricsDisplayTimeline,
        accent: Color,
        allowWrapping: Bool
    ) -> some View {
        Text(syncBadgeTitle(for: timeline))
            .font(.caption.weight(.semibold))
            .foregroundColor(tokens.onAccent)
            .lineLimit(allowWrapping ? nil : 1)
            .fixedSize(horizontal: false, vertical: allowWrapping)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(accent)
            )
            .accessibilityLabel("Lyrics mode: \(syncBadgeTitle(for: timeline))")
    }

    @ViewBuilder
    private func providerNameLabel(
        timeline: LyricsDisplayTimeline,
        allowWrapping: Bool
    ) -> some View {
        if let providerName = timeline.provider, !providerName.isEmpty {
            Text(providerName)
                .font(.caption)
                .foregroundColor(tokens.secondaryText)
                .lineLimit(allowWrapping ? nil : 1)
                .minimumScaleFactor(allowWrapping ? 1.0 : 0.85)
                .fixedSize(horizontal: false, vertical: allowWrapping)
                .accessibilityLabel("Lyrics provider: \(providerName)")
        }
    }

    private func translationsToggleButton(accent: Color) -> some View {
        let allowWrapping = dynamicTypeSize.isAccessibilitySize
        let isOn = controller.showTranslations

        return Button {
            onUserInteraction?()
            if reduceMotion {
                controller.showTranslations.toggle()
            } else {
                withAnimation(.easeInOut(duration: 0.2)) {
                    controller.showTranslations.toggle()
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "globe")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)

                Text("Translations")
                    .font(.caption.weight(.semibold))
                    .lineLimit(allowWrapping ? nil : 1)
                    .fixedSize(horizontal: false, vertical: allowWrapping)
            }
            .foregroundColor(isOn ? tokens.onAccent : tokens.primaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, allowWrapping ? 8 : 0)
            .frame(minHeight: 44)
            .background(
                Capsule()
                    .fill(
                        isOn
                            ? accent
                            : (reduceTransparency ? tokens.resolvedElevatedSurface(reduceTransparency: true) : tokens.surface)
                    )
            )
            .overlay(
                Capsule()
                    .stroke(isOn ? Color.clear : tokens.hairline, lineWidth: 1)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Translations")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityHint("Toggles lyric translations")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func dismissButton(action: @escaping @MainActor () -> Void) -> some View {
        Button {
            onUserInteraction?()
            action()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(tokens.primaryText)
                .frame(width: 34, height: 34)
                .background(
                    Circle()
                        .fill(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                )
                .overlay(
                    Circle()
                        .stroke(tokens.hairline, lineWidth: 1)
                )
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close lyrics")
        .accessibilityHint("Dismisses the lyrics view")
    }

    // MARK: - Main Content Area

    @ViewBuilder
    private func contentArea(
        track: TrackItem?,
        key: TabletLyricsLoadKey,
        timeline: LyricsDisplayTimeline?,
        accent: Color
    ) -> some View {
        if playback.isAdPlaying {
            adStateView(accent: accent)
        } else if let timeline, timeline.instrumental {
            instrumentalStateView(accent: accent)
        } else if let timeline, !timeline.isEmpty {
            lyricsScrollView(timeline: timeline, accent: accent)
        } else if let track, !track.isPodcastEpisode,
                  controller.loadedKey != key || controller.loadState == .loading {
            loadingStateView(accent: accent)
        } else if controller.loadedKey == key, case .failed(let message) = controller.loadState {
            errorStateView(message: message, accent: accent)
        } else {
            emptyStateView(
                isPodcast: track?.isPodcastEpisode == true,
                canRetry: track != nil && track?.isPodcastEpisode != true && playback.isLive,
                accent: accent
            )
        }
    }

    private func stateCardContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: tokens.spacingMedium) {
                content()
            }
            .padding(tokens.spacingLarge)
            .frame(maxWidth: .infinity)
            .astralCardChrome(
                tokens: tokens,
                fill: reduceTransparency ? tokens.resolvedElevatedSurface(reduceTransparency: true) : tokens.surface
            )
            .padding(tokens.spacingLarge)
            .tabletCappedWidth(TabletWindowMetrics.maxLyricsWidth, enabled: capsLyricColumnWidth)
        }
    }

    private func loadingStateView(accent: Color) -> some View {
        stateCardContainer {
            ProgressView()
                .progressViewStyle(.circular)
                .tint(accent)
                .scaleEffect(1.15)
                .accessibilityHidden(true)

            Text("Searching for Lyrics…")
                .font(.title3)
                .astralTitleStyle(tokens: tokens)
                .foregroundColor(tokens.primaryText)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)

            Text("Checking synced and plain lyrics providers for this track.")
                .font(.body)
                .foregroundColor(tokens.secondaryText)
                .multilineTextAlignment(.center)
        }
    }

    private func adStateView(accent: Color) -> some View {
        stateCardContainer {
            Image(systemName: "megaphone")
                .font(.system(size: 40, weight: .semibold))
                .foregroundColor(accent)
                .accessibilityHidden(true)

            Text("Lyrics Unavailable During Ads")
                .font(.title3)
                .astralTitleStyle(tokens: tokens)
                .foregroundColor(tokens.primaryText)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)

            Text("Lyrics will return automatically once your track resumes.")
                .font(.body)
                .foregroundColor(tokens.secondaryText)
                .multilineTextAlignment(.center)
        }
    }

    private func errorStateView(message: String, accent: Color) -> some View {
        stateCardContainer {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 40, weight: .semibold))
                .foregroundColor(accent)
                .accessibilityHidden(true)

            Text("Could Not Load Lyrics")
                .font(.title3)
                .astralTitleStyle(tokens: tokens)
                .foregroundColor(tokens.primaryText)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)

            Text(message)
                .font(.body)
                .foregroundColor(tokens.secondaryText)
                .multilineTextAlignment(.center)

            retryLyricsButton(accent: accent)
        }
    }

    private func emptyStateView(isPodcast: Bool, canRetry: Bool, accent: Color) -> some View {
        stateCardContainer {
            Image(systemName: "quote.bubble")
                .font(.system(size: 40, weight: .semibold))
                .foregroundColor(accent)
                .accessibilityHidden(true)

            Text("No Lyrics Available")
                .font(.title3)
                .astralTitleStyle(tokens: tokens)
                .foregroundColor(tokens.primaryText)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)

            Text(
                isPodcast
                    ? "Timed lyrics are not available for podcast episodes."
                    : "We could not find synced or plain lyrics for this track."
            )
            .font(.body)
            .foregroundColor(tokens.secondaryText)
            .multilineTextAlignment(.center)

            if canRetry {
                retryLyricsButton(accent: accent)
            }
        }
    }

    private func retryLyricsButton(accent: Color) -> some View {
        Button {
            onUserInteraction?()
            controller.retry(for: playback)
        } label: {
            Text("Try Again")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(tokens.onAccent)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .frame(minWidth: 44, minHeight: 44)
                .background(
                    Capsule()
                        .fill(accent)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Try again")
        .accessibilityHint("Searches lyrics providers again for the current track")
    }

    private func instrumentalStateView(accent: Color) -> some View {
        stateCardContainer {
            Image(systemName: "waveform")
                .font(.system(size: 40, weight: .semibold))
                .foregroundColor(accent)
                .accessibilityHidden(true)

            Text("Instrumental Track")
                .font(.title3)
                .astralTitleStyle(tokens: tokens)
                .foregroundColor(tokens.primaryText)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)

            Text("This track has no vocals. Sit back and enjoy the music.")
                .font(.body)
                .foregroundColor(tokens.secondaryText)
                .multilineTextAlignment(.center)
        }
    }

    // MARK: - Synced / Static Lyrics Scroll View

    private func lyricsScrollView(
        timeline: LyricsDisplayTimeline,
        accent: Color
    ) -> some View {
        let positionMs = currentPositionMs
        let activeLineIndex = timeline.activeLineIndex(atMs: positionMs)
        let activeLineID: String? = activeLineIndex.flatMap {
            timeline.lines.indices.contains($0) ? timeline.lines[$0].id : nil
        }

        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: tokens.spacingMedium) {
                    ForEach(Array(timeline.lines.enumerated()), id: \.element.id) { index, line in
                        lyricLineView(
                            line: line,
                            lineIndex: index,
                            timeline: timeline,
                            positionMs: positionMs,
                            activeLineIndex: activeLineIndex,
                            accent: accent
                        )
                        .id(line.id)
                    }
                }
                .padding(.horizontal, style == .squaredStage ? 16 : tokens.spacingLarge)
                .padding(.top, tokens.spacingMedium)
                .padding(.bottom, 72)
                .tabletCappedWidth(TabletWindowMetrics.maxLyricsWidth, enabled: capsLyricColumnWidth)
            }
            .onAppear {
                if controller.isAutoScrollEnabled, let activeLineID {
                    scrollToLine(id: activeLineID, proxy: proxy, animated: false)
                }
            }
            .onChange(of: activeLineID) { newLineID in
                guard controller.isAutoScrollEnabled, let newLineID else {
                    return
                }
                scrollToLine(id: newLineID, proxy: proxy, animated: !reduceMotion)
            }
            .onChange(of: controller.isAutoScrollEnabled) { enabled in
                guard enabled, let activeLineID else {
                    return
                }
                scrollToLine(id: activeLineID, proxy: proxy, animated: !reduceMotion)
            }
        }
    }

    private func scrollToLine(id: String, proxy: ScrollViewProxy, animated: Bool) {
        if animated {
            withAnimation(.easeInOut(duration: 0.35)) {
                proxy.scrollTo(id, anchor: .center)
            }
        } else {
            proxy.scrollTo(id, anchor: .center)
        }
    }

    // MARK: - Line Rendering (1:1 Parity with WordSyncedLyricsView)

    @ViewBuilder
    private func lyricLineView(
        line: LyricsDisplayLine,
        lineIndex: Int,
        timeline: LyricsDisplayTimeline,
        positionMs: Int64,
        activeLineIndex: Int?,
        accent: Color
    ) -> some View {
        let isActive = (activeLineIndex == lineIndex)

        if line.isInterlude {
            interludeRow(
                line: line,
                positionMs: positionMs,
                isActive: isActive && positionMs >= line.startMs && positionMs < line.endMs,
                accent: accent
            )
        } else if timeline.isSynced && !line.untimed {
            Button {
                onUserInteraction?()
                guard !playback.isAdPlaying else { return }
                playback.seek(to: Double(line.startMs) / 1000.0)
                controller.isAutoScrollEnabled = true
            } label: {
                lyricTextBlock(
                    line: line,
                    lineIndex: lineIndex,
                    timeline: timeline,
                    positionMs: positionMs,
                    isActive: isActive,
                    accent: accent
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(lineAccessibilityLabel(line: line, isActive: isActive))
            .accessibilityHint("Seeks to this lyric line")
            .accessibilityAddTraits(isActive ? .isSelected : [])
        } else {
            lyricTextBlock(
                line: line,
                lineIndex: lineIndex,
                timeline: timeline,
                positionMs: positionMs,
                isActive: false,
                accent: accent
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(lineAccessibilityLabel(line: line, isActive: false))
        }
    }

    private func interludeRow(
        line: LyricsDisplayLine,
        positionMs: Int64,
        isActive: Bool,
        accent: Color
    ) -> some View {
        let dotWindows = LyricsDisplayInterludeTiming.interludeDotTimes(
            startMs: line.startMs,
            endMs: line.endMs
        )
        let horizontalAlignment: Alignment = line.oppositeAligned ? .trailing : .leading

        return HStack(spacing: 10) {
            ForEach(Array(dotWindows.enumerated()), id: \.offset) { _, window in
                let fill = LyricsDisplayInterludeTiming.dotFillFraction(
                    atMs: positionMs,
                    dotStartMs: window.startMs,
                    dotEndMs: window.endMs
                )
                let dotOpacity: Double = {
                    guard isActive else { return 0.16 }
                    if reduceMotion { return 0.55 }
                    return 0.28 + (0.72 * fill)
                }()
                let dotScale: CGFloat = {
                    guard isActive, !reduceMotion else { return 1.0 }
                    return 0.85 + CGFloat(0.30 * fill)
                }()

                Circle()
                    .fill(isActive ? accent : tokens.primaryText)
                    .opacity(dotOpacity)
                    .frame(width: 10, height: 10)
                    .scaleEffect(dotScale)
            }
        }
        .padding(.vertical, isActive ? 10 : 4)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, alignment: horizontalAlignment)
        .opacity(isActive ? 1.0 : 0.45)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isActive ? "Instrumental interlude, playing" : "Instrumental interlude")
    }

    private func lyricTextBlock(
        line: LyricsDisplayLine,
        lineIndex: Int,
        timeline: LyricsDisplayTimeline,
        positionMs: Int64,
        isActive: Bool,
        accent: Color
    ) -> some View {
        let alignment: HorizontalAlignment = line.oppositeAligned ? .trailing : .leading
        let frameAlignment: Alignment = line.oppositeAligned ? .trailing : .leading
        let textAlignment: TextAlignment = line.oppositeAligned ? .trailing : .leading
        let baseFont: Font = line.isBackground
            ? (isActive ? .callout.weight(.semibold) : .callout.weight(.medium))
            : (isActive ? .title2.weight(.bold) : .title2.weight(.semibold))

        return VStack(alignment: alignment, spacing: 4) {
            builtLineText(
                line: line,
                lineIndex: lineIndex,
                timeline: timeline,
                positionMs: positionMs,
                isActiveLine: isActive,
                accent: accent
            )
            .font(baseFont)
            .multilineTextAlignment(textAlignment)
            .fixedSize(horizontal: false, vertical: true)

            if controller.showTranslations,
               let translation = line.translation,
               !translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(translation)
                    .font(line.isBackground ? .caption : .subheadline)
                    .foregroundColor(
                        isActive ? tokens.secondaryText : tokens.secondaryText.opacity(0.75)
                    )
                    .multilineTextAlignment(textAlignment)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, line.isBackground && !line.oppositeAligned ? 16 : 0)
        .padding(.trailing, line.isBackground && line.oppositeAligned ? 16 : 0)
        .padding(.horizontal, isActive ? 12 : 4)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: frameAlignment)
        .background {
            if isActive {
                RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                    .fill(
                        reduceTransparency
                            ? tokens.resolvedElevatedSurface(reduceTransparency: true)
                            : tokens.elevatedSurface.opacity(0.45)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                            .stroke(accent.opacity(reduceTransparency ? 0.55 : 0.25), lineWidth: 1)
                    )
            }
        }
        .opacity(line.isBackground ? 0.88 : 1.0)
        .contentShape(Rectangle())
    }

    /// Composes a lyric line via SwiftUI `Text` concatenation (`+`) so word/syllable/letter
    /// highlighting wraps naturally at all Dynamic Type sizes and in RTL scripts.
    private func builtLineText(
        line: LyricsDisplayLine,
        lineIndex: Int,
        timeline: LyricsDisplayTimeline,
        positionMs: Int64,
        isActiveLine: Bool,
        accent: Color
    ) -> Text {
        guard !line.words.isEmpty else {
            return Text("")
        }

        if !timeline.isSynced || line.untimed {
            return Text(line.fullText)
                .foregroundColor(tokens.primaryText.opacity(0.9))
        }

        if !timeline.isWordSynced || line.lineTimed {
            let lineColor: Color
            if isActiveLine {
                lineColor = accent
            } else if positionMs >= line.endMs {
                lineColor = tokens.primaryText.opacity(reduceTransparency ? 0.86 : 0.76)
            } else {
                lineColor = tokens.primaryText.opacity(reduceTransparency ? 0.62 : 0.42)
            }
            return Text(line.fullText)
                .foregroundColor(lineColor)
        }

        let isWithinLineWindow = isActiveLine && positionMs >= line.startMs && positionMs < line.endMs
        let activeWordIndex = isWithinLineWindow
            ? timeline.activeWordIndex(inLine: lineIndex, atMs: positionMs)
            : nil
        let isPastLine = !isActiveLine && positionMs >= line.endMs
        let pastColor = isPastLine ? tokens.primaryText.opacity(reduceTransparency ? 0.86 : 0.76) : tokens.primaryText
        let upcomingColor = tokens.primaryText.opacity(reduceTransparency ? 0.62 : 0.42)

        var combined = Text("")
        var previousEndedWithSpace = false

        for (wordIndex, word) in line.words.enumerated() {
            let needsSpace = wordIndex > 0
                && !word.isPartOfWord
                && !previousEndedWithSpace
                && !word.text.hasPrefix(" ")

            if needsSpace {
                let spaceColor: Color
                if isPastLine || positionMs >= word.startMs {
                    spaceColor = pastColor
                } else {
                    spaceColor = upcomingColor
                }
                combined = combined + Text(" ").foregroundColor(spaceColor)
            }

            if isWithinLineWindow,
               word.isLetterGroup,
               !word.letters.isEmpty,
               positionMs >= word.startMs,
               positionMs < word.endMs {
                for letter in word.letters {
                    let letterColor = positionMs >= letter.startMs ? accent : upcomingColor
                    combined = combined + Text(letter.char).foregroundColor(letterColor)
                }
            } else {
                let wordColor: Color
                if isWithinLineWindow, activeWordIndex == wordIndex {
                    wordColor = accent
                } else if isPastLine || positionMs >= word.endMs {
                    wordColor = pastColor
                } else if let activeWordIndex, wordIndex < activeWordIndex {
                    wordColor = pastColor
                } else {
                    wordColor = upcomingColor
                }
                combined = combined + Text(word.text).foregroundColor(wordColor)
            }

            previousEndedWithSpace = word.text.hasSuffix(" ")
        }

        return combined
    }

    private func lineAccessibilityLabel(line: LyricsDisplayLine, isActive: Bool) -> String {
        var parts: [String] = []
        if line.isBackground {
            parts.append("Background vocal:")
        }
        parts.append(line.fullText)
        if controller.showTranslations,
           let translation = line.translation,
           !translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("Translation: \(translation)")
        }
        if isActive {
            parts.append("currently singing")
        }
        return parts.joined(separator: ", ")
    }

    // MARK: - Basic Full-Screen Bottom Playback & Auto-Scroll Bar

    private func bottomControlBar(
        track: TrackItem,
        timeline: LyricsDisplayTimeline?,
        accent: Color
    ) -> some View {
        let elapsed = MockCatalog.formatTime(playback.currentTimeSeconds)
        let total = MockCatalog.formatTime(playback.durationSeconds)
        let showAutoScrollToggle = (timeline?.isSynced == true) && (timeline?.instrumental == false)

        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                    HStack(spacing: tokens.spacingMedium) {
                        playPauseButton(accent: accent)
                        timeIndicator(elapsed: elapsed, total: total, allowWrapping: true)
                    }

                    if showAutoScrollToggle {
                        autoScrollToggleButton(accent: accent, allowWrapping: true, compact: false)
                    }
                }
            } else {
                HStack(spacing: tokens.spacingMedium) {
                    playPauseButton(accent: accent)
                    timeIndicator(elapsed: elapsed, total: total, allowWrapping: false)

                    Spacer(minLength: 0)

                    if showAutoScrollToggle {
                        autoScrollToggleButton(accent: accent, allowWrapping: false, compact: false)
                    }
                }
            }
        }
        .padding(.horizontal, tokens.spacingMedium)
        .padding(.vertical, tokens.spacingSmall)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            barSurfaceBackground
        }
        .overlay(
            Rectangle()
                .fill(tokens.hairline)
                .frame(height: 1)
                .accessibilityHidden(true),
            alignment: .top
        )
    }

    private func playPauseButton(accent: Color) -> some View {
        Button {
            onUserInteraction?()
            playback.togglePlayPause()
        } label: {
            ZStack {
                Circle()
                    .fill(accent)
                    .frame(width: 44, height: 44)

                if playback.isBuffering {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(tokens.onAccent)
                } else {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(tokens.onAccent)
                }
            }
            .contentShape(Circle())
            .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .disabled(playback.isAdPlaying)
        .opacity(playback.isAdPlaying ? 0.45 : 1.0)
        .accessibilityLabel(playback.isBuffering ? "Buffering" : (playback.isPlaying ? "Pause" : "Play"))
        .accessibilityHint(playback.isAdPlaying ? "Disabled during an ad" : (playback.isPlaying ? "Pauses playback" : "Resumes playback"))
    }

    private func timeIndicator(
        elapsed: String,
        total: String,
        allowWrapping: Bool
    ) -> some View {
        Text("\(elapsed) / \(total)")
            .font(.caption.monospacedDigit())
            .foregroundColor(tokens.secondaryText)
            .lineLimit(allowWrapping ? nil : 1)
            .minimumScaleFactor(allowWrapping ? 1.0 : 0.85)
            .fixedSize(horizontal: false, vertical: allowWrapping)
            .accessibilityLabel("Playback position \(elapsed) of \(total)")
    }

    private func autoScrollToggleButton(
        accent: Color,
        allowWrapping: Bool,
        compact: Bool
    ) -> some View {
        let isOn = controller.isAutoScrollEnabled
        return Button {
            onUserInteraction?()
            controller.isAutoScrollEnabled.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)

                Text(compact ? "Follow" : "Auto-Scroll")
                    .font(.caption.weight(.semibold))
                    .lineLimit(allowWrapping ? nil : 1)
                    .fixedSize(horizontal: false, vertical: allowWrapping)
            }
            .foregroundColor(isOn ? tokens.onAccent : tokens.primaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, allowWrapping ? 8 : 0)
            .frame(minHeight: 44)
            .background {
                if compact {
                    Capsule()
                        .fill(
                            isOn
                                ? accent
                                : (reduceTransparency ? tokens.resolvedElevatedSurface(reduceTransparency: true) : tokens.surface)
                        )
                } else {
                    RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                        .fill(
                            isOn
                                ? accent
                                : (reduceTransparency ? tokens.resolvedElevatedSurface(reduceTransparency: true) : tokens.surface)
                        )
                }
            }
            .overlay {
                if compact {
                    Capsule()
                        .stroke(isOn ? Color.clear : tokens.hairline, lineWidth: 1)
                } else {
                    RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                        .stroke(isOn ? Color.clear : tokens.hairline, lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Auto-Scroll")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityHint(
            isOn
                ? "Disables automatic scrolling so you can read ahead"
                : "Re-enables automatic scrolling to the active lyric line"
        )
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    @ViewBuilder
    private var barSurfaceBackground: some View {
        if reduceTransparency {
            tokens.resolvedChromeSurface(reduceTransparency: true)
        } else if tokens.usesFloatingGlassChrome {
            ZStack {
                Rectangle()
                    .fill(.ultraThinMaterial)
                Color(hex: 0x14161D, alpha: 0.52)
            }
        } else {
            tokens.chromeSurface
        }
    }
}
