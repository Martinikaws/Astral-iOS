// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

@MainActor
struct WordSyncedLyricsView: View {
    private enum LyricsLoadState: Equatable {
        case idle
        case loading
        case loaded(LyricsDisplayTimeline)
        case unavailable
        case failed(String)
    }

    private struct LyricsLoadKey: Equatable {
        let trackID: String?
        let durationSeconds: Int
        let isLive: Bool
        let isAd: Bool
        let nonce: Int
    }

    let customProvider: (any LyricsTimelineProviding)?

    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @EnvironmentObject private var storage: AppStorageStore
    @EnvironmentObject private var lyricTools: LyricToolsStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var showTranslations: Bool = false
    @State private var isAutoScrollEnabled: Bool = true
    @State private var isToolsPresented: Bool = false
    @State private var loadState: LyricsLoadState = .idle
    @State private var loadedKey: LyricsLoadKey?
    @State private var reloadNonce: Int = 0

    init(provider: (any LyricsTimelineProviding)? = nil) {
        self.customProvider = provider
    }

    private var activeProvider: any LyricsTimelineProviding {
        if let customProvider {
            return customProvider
        }
        #if DEBUG
        return playback.isLive ? LiveLyricsTimelineProvider.shared : MockLyricsTimelineProvider()
        #else
        return LiveLyricsTimelineProvider.shared
        #endif
    }

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var currentTrack: TrackItem? { playback.currentTrack }

    private var lyricsLoadKey: LyricsLoadKey {
        let ad = playback.isAdPlaying
        let duration = currentTrack?.durationSeconds ?? 0
        let liveDuration = ad ? 0 : Int(exactly: playback.liveDurationSeconds.rounded()) ?? 0
        return LyricsLoadKey(trackID: currentTrack?.id, durationSeconds: duration > 0 ? duration : liveDuration,
                             isLive: playback.isLive, isAd: ad, nonce: reloadNonce)
    }

    private var timeline: LyricsDisplayTimeline? {
        guard !playback.isAdPlaying, let track = currentTrack else { return nil }
        if loadedKey == lyricsLoadKey, case .loaded(let loaded) = loadState {
            return loaded
        }
        return activeProvider.timeline(for: track)
    }

    private var currentPositionMs: Int64 {
        let seconds = playback.currentTimeSeconds
        guard seconds.isFinite, seconds > 0 else { return 0 }
        let baseMs = Int64((seconds * 1000.0).rounded())
        guard let trackID = currentTrack?.id else { return baseMs }
        let offset = lyricTools.offsetMs(for: trackID)
        return LyricToolsLogic.effectivePositionMs(playbackMs: baseMs, offsetMs: offset)
    }

    private func activeAccent(for track: TrackItem?) -> Color {
        guard let track else { return tokens.accent }
        return tokens.usesFloatingGlassChrome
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
        let key = lyricsLoadKey
        let resolvedTimeline = timeline
        let accent = activeAccent(for: track)

        VStack(spacing: 0) {
            if let track {
                headerStrip(track: track, timeline: resolvedTimeline, accent: accent)
            }

            contentArea(track: track, timeline: resolvedTimeline, accent: accent)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let track {
                bottomControlBar(track: track, timeline: resolvedTimeline, accent: accent)
            }
        }
        .task(id: key) {
            await loadLyricsForCurrentTrack(key: key)
        }
        .onChange(of: currentTrack?.id) { _ in
            isAutoScrollEnabled = true
        }
        .onAppear {
            #if canImport(UIKit)
            if storage.settings.lyricsKeepScreenOn {
                UIApplication.shared.isIdleTimerDisabled = true
            }
            #endif
        }
        .onDisappear {
            #if canImport(UIKit)
            UIApplication.shared.isIdleTimerDisabled = false
            #endif
        }
        .sheet(isPresented: $isToolsPresented) {
            if let track = currentTrack {
                LyricToolsSheetView(track: track, timeline: resolvedTimeline)
                    .environmentObject(storage)
                    .environmentObject(lyricTools)
                    .astralMediumLargeSheetPresentation()
            }
        }
    }

    private func loadLyricsForCurrentTrack(key: LyricsLoadKey) async {
        guard !Task.isCancelled, key == lyricsLoadKey else { return }
        guard let track = currentTrack, !key.isAd else {
            loadedKey = nil
            loadState = .idle
            return
        }
        if track.isPodcastEpisode {
            loadedKey = key
            loadState = .unavailable
            return
        }
        let provider = activeProvider
        if let immediate = provider.timeline(for: track) {
            loadedKey = key
            loadState = (!immediate.instrumental && immediate.isEmpty) ? .unavailable : .loaded(immediate)
            return
        }

        loadedKey = key
        loadState = .loading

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

        do {
            let fetched = try await provider.loadTimeline(for: queryTrack)
            guard !Task.isCancelled, key == lyricsLoadKey else { return }
            if let fetched, fetched.instrumental || !fetched.isEmpty {
                loadState = .loaded(fetched)
            } else {
                loadState = .unavailable
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, key == lyricsLoadKey else { return }
            loadState = .failed(Self.friendlyErrorMessage(for: error))
        }
    }

    private func retryLoad() {
        guard let trackID = currentTrack?.id else { return }
        let key = lyricsLoadKey
        let provider = activeProvider
        Task { @MainActor in
            await provider.invalidateCache(forTrackID: trackID)
            guard key == lyricsLoadKey else { return }
            reloadNonce += 1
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

    // MARK: - Header Info Strip

    private func headerStrip(
        track: TrackItem,
        timeline: LyricsDisplayTimeline?,
        accent: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                HStack(alignment: .center, spacing: tokens.spacingSmall) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.headline)
                            .astralTitleStyle(tokens: tokens)
                            .foregroundColor(tokens.primaryText)
                            .lineLimit(2)

                        Text(track.artistName)
                            .font(.subheadline)
                            .foregroundColor(tokens.secondaryText)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)

                    Spacer(minLength: 0)

                    Button {
                        isToolsPresented = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.caption.weight(.semibold))
                                .accessibilityHidden(true)
                            let offset = lyricTools.offsetMs(for: track.id)
                            if offset != 0 {
                                Text(LyricToolsLogic.formatOffset(offset))
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                            }
                        }
                        .foregroundColor(tokens.primaryText)
                        .padding(.horizontal, 10)
                        .frame(minWidth: 44, minHeight: 36)
                        .background(
                            Capsule()
                                .fill(reduceTransparency ? tokens.resolvedElevatedSurface(reduceTransparency: true) : tokens.surface)
                        )
                        .overlay(
                            Capsule()
                                .stroke(tokens.hairline, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Lyric tools")
                    .accessibilityHint("Adjust lyric timing offset, display options, or share lyrics")
                }

            if let timeline {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                        syncMetadataLabels(timeline: timeline, accent: accent)

                        if timeline.hasTranslations {
                            translationsToggleButton(accent: accent)
                        }
                    }
                } else {
                    HStack(spacing: tokens.spacingSmall) {
                        syncMetadataLabels(timeline: timeline, accent: accent)

                        Spacer(minLength: 0)

                        if timeline.hasTranslations {
                            translationsToggleButton(accent: accent)
                        }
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
            alignment: .bottom
        )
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

        return Button {
            if reduceMotion {
                showTranslations.toggle()
            } else {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showTranslations.toggle()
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
            .foregroundColor(showTranslations ? tokens.onAccent : tokens.primaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, allowWrapping ? 8 : 0)
            .frame(minHeight: 44)
            .background(
                Capsule()
                    .fill(
                        showTranslations
                            ? accent
                            : (reduceTransparency ? tokens.resolvedElevatedSurface(reduceTransparency: true) : tokens.surface)
                    )
            )
            .overlay(
                Capsule()
                    .stroke(showTranslations ? Color.clear : tokens.hairline, lineWidth: 1)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Translations")
        .accessibilityValue(showTranslations ? "On" : "Off")
        .accessibilityHint("Toggles lyric translations")
        .accessibilityAddTraits(showTranslations ? .isSelected : [])
    }

    // MARK: - Main Content Area

    @ViewBuilder
    private func contentArea(
        track: TrackItem?,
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
                  loadedKey != lyricsLoadKey || loadState == .loading {
            loadingStateView(accent: accent)
        } else if loadedKey == lyricsLoadKey, case .failed(let message) = loadState {
            errorStateView(message: message, accent: accent)
        } else {
            emptyStateView(
                isPodcast: track?.isPodcastEpisode == true,
                canRetry: track != nil && track?.isPodcastEpisode != true && playback.isLive,
                accent: accent
            )
        }
    }

    private func loadingStateView(accent: Color) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: tokens.spacingMedium) {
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
            .padding(tokens.spacingLarge)
            .frame(maxWidth: .infinity)
            .astralCardChrome(
                tokens: tokens,
                fill: reduceTransparency ? tokens.resolvedElevatedSurface(reduceTransparency: true) : tokens.surface
            )
            .padding(tokens.spacingLarge)
        }
    }

    private func adStateView(accent: Color) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: tokens.spacingMedium) {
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
            .padding(tokens.spacingLarge)
            .frame(maxWidth: .infinity)
            .astralCardChrome(
                tokens: tokens,
                fill: reduceTransparency ? tokens.resolvedElevatedSurface(reduceTransparency: true) : tokens.surface
            )
            .padding(tokens.spacingLarge)
        }
    }

    private func errorStateView(message: String, accent: Color) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: tokens.spacingMedium) {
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
            .padding(tokens.spacingLarge)
            .frame(maxWidth: .infinity)
            .astralCardChrome(
                tokens: tokens,
                fill: reduceTransparency ? tokens.resolvedElevatedSurface(reduceTransparency: true) : tokens.surface
            )
            .padding(tokens.spacingLarge)
        }
    }

    private func emptyStateView(isPodcast: Bool, canRetry: Bool, accent: Color) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: tokens.spacingMedium) {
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
            .padding(tokens.spacingLarge)
            .frame(maxWidth: .infinity)
            .astralCardChrome(
                tokens: tokens,
                fill: reduceTransparency ? tokens.resolvedElevatedSurface(reduceTransparency: true) : tokens.surface
            )
            .padding(tokens.spacingLarge)
        }
    }

    private func retryLyricsButton(accent: Color) -> some View {
        Button {
            retryLoad()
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
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: tokens.spacingMedium) {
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
            .padding(tokens.spacingLarge)
            .frame(maxWidth: .infinity)
            .astralCardChrome(
                tokens: tokens,
                fill: reduceTransparency ? tokens.resolvedElevatedSurface(reduceTransparency: true) : tokens.surface
            )
            .padding(tokens.spacingLarge)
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
                .padding(.horizontal, tokens.spacingLarge)
                .padding(.top, tokens.spacingLarge)
                .padding(.bottom, 72)
            }
            .onAppear {
                if let activeLineID {
                    scrollToLine(id: activeLineID, proxy: proxy, animated: false)
                }
            }
            .onChange(of: activeLineID) { newLineID in
                guard isAutoScrollEnabled, let newLineID else {
                    return
                }
                scrollToLine(id: newLineID, proxy: proxy, animated: !reduceMotion)
            }
            .onChange(of: isAutoScrollEnabled) { enabled in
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

    // MARK: - Line Rendering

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
                playback.seek(to: Double(line.startMs) / 1000.0)
                isAutoScrollEnabled = true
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

            if showTranslations,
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

    /// Composes a lyric line via SwiftUI `Text` concatenation (`+`) so word/letter highlighting
    /// wraps naturally at all Dynamic Type sizes and in RTL scripts.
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
        if showTranslations,
           let translation = line.translation,
           !translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("Translation: \(translation)")
        }
        if isActive {
            parts.append("currently singing")
        }
        return parts.joined(separator: ", ")
    }

    // MARK: - Compact Bottom Playback & Auto-Scroll Bar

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
                        autoScrollToggleButton(accent: accent, allowWrapping: true)
                    }
                }
            } else {
                HStack(spacing: tokens.spacingMedium) {
                    playPauseButton(accent: accent)
                    timeIndicator(elapsed: elapsed, total: total, allowWrapping: false)

                    Spacer(minLength: 0)

                    if showAutoScrollToggle {
                        autoScrollToggleButton(accent: accent, allowWrapping: false)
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
        allowWrapping: Bool
    ) -> some View {
        Button {
            isAutoScrollEnabled.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)

                Text("Auto-Scroll")
                    .font(.caption.weight(.semibold))
                    .lineLimit(allowWrapping ? nil : 1)
                    .fixedSize(horizontal: false, vertical: allowWrapping)
            }
            .foregroundColor(isAutoScrollEnabled ? tokens.onAccent : tokens.primaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, allowWrapping ? 8 : 0)
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                    .fill(
                        isAutoScrollEnabled
                            ? accent
                            : (reduceTransparency ? tokens.resolvedElevatedSurface(reduceTransparency: true) : tokens.surface)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                    .stroke(isAutoScrollEnabled ? Color.clear : tokens.hairline, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Auto-Scroll")
        .accessibilityValue(isAutoScrollEnabled ? "On" : "Off")
        .accessibilityHint(
            isAutoScrollEnabled
                ? "Disables automatic scrolling so you can read ahead"
                : "Re-enables automatic scrolling to the active lyric line"
        )
        .accessibilityAddTraits(isAutoScrollEnabled ? .isSelected : [])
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
