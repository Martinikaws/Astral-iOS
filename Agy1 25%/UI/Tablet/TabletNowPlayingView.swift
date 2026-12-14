// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI
#if canImport(MediaPlayer) && canImport(UIKit)
import MediaPlayer
import UIKit
#endif

// MARK: - Top-Rounded Sheet Shape (iOS 15 Compatible)

private struct TabletBasicQueueSheetShape: Shape {
    var cornerRadius: CGFloat

    var animatableData: CGFloat {
        get { cornerRadius }
        set { cornerRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let radius = min(max(0, cornerRadius), min(rect.width, rect.height) * 0.5)
        if radius <= 0.001 {
            return Path(rect)
        }
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + radius, y: rect.minY),
            control: CGPoint(x: rect.minX, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + radius),
            control: CGPoint(x: rect.maxX, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Root Tablet Now Playing Dispatcher

@MainActor
struct TabletNowPlayingView: View {
    let onDismiss: @MainActor () -> Void
    let onOpenShow: (@MainActor (PodcastEpisodeDetails) -> Void)?
    let customLyricsProvider: (any LyricsTimelineProviding)?

    @EnvironmentObject private var lookStore: LookStore
    @StateObject private var lyricsController: TabletLyricsController

    init(
        onDismiss: @escaping @MainActor () -> Void,
        onOpenShow: (@MainActor (PodcastEpisodeDetails) -> Void)? = nil,
        customLyricsProvider: (any LyricsTimelineProviding)? = nil
    ) {
        self.onDismiss = onDismiss
        self.onOpenShow = onOpenShow
        self.customLyricsProvider = customLyricsProvider
        self._lyricsController = StateObject(
            wrappedValue: TabletLyricsController(provider: customLyricsProvider)
        )
    }

    var body: some View {
        switch lookStore.activeLook {
        case .starryNight:
            TabletStarryNowPlayingView(
                lyricsController: lyricsController,
                onDismiss: onDismiss,
                onOpenShow: onOpenShow
            )
        case .basic:
            TabletBasicNowPlayingView(
                lyricsController: lyricsController,
                onDismiss: onDismiss,
                onOpenShow: onOpenShow
            )
        case .squared:
            TabletSquaredNowPlayingView(
                openProgress: 1.0,
                onDismiss: onDismiss,
                onOpenShow: onOpenShow,
                customLyricsProvider: customLyricsProvider
            )
        }
    }
}

// MARK: - Astral Basic Tablet Now Playing

@MainActor
struct TabletBasicNowPlayingView: View {
    @ObservedObject var lyricsController: TabletLyricsController
    let onDismiss: @MainActor () -> Void
    let onOpenShow: (@MainActor (PodcastEpisodeDetails) -> Void)?

    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var isQueuePresented: Bool = false
    @State private var isFullScreenLyricsPresented: Bool = false
    @State private var isAudioOutputDialogPresented: Bool = false

    init(
        lyricsController: TabletLyricsController,
        onDismiss: @escaping @MainActor () -> Void,
        onOpenShow: (@MainActor (PodcastEpisodeDetails) -> Void)? = nil
    ) {
        self.lyricsController = lyricsController
        self.onDismiss = onDismiss
        self.onOpenShow = onOpenShow
    }

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var hasActiveOverlay: Bool {
        isQueuePresented || isFullScreenLyricsPresented
    }

    private var overlayAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.88)
    }

    private var scrubberBinding: Binding<Double> {
        Binding(
            get: { playback.currentTimeSeconds },
            set: { playback.seek(to: $0) }
        )
    }

    private var isRepeatActive: Bool {
        if case .off = playback.repeatMode {
            return false
        }
        return true
    }

    private func openQueue() {
        withAnimation(overlayAnimation) {
            isQueuePresented = true
        }
    }

    private func closeQueue() {
        withAnimation(overlayAnimation) {
            isQueuePresented = false
        }
    }

    private func openFullScreenLyrics() {
        withAnimation(overlayAnimation) {
            isFullScreenLyricsPresented = true
        }
    }

    private func closeFullScreenLyrics() {
        withAnimation(overlayAnimation) {
            isFullScreenLyricsPresented = false
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let boxWidth = max(geometry.size.width, 0)
            let boxHeight = max(geometry.size.height, 0)

            ZStack(alignment: .bottom) {
                AstralLookBackdrop()

                Color.clear
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
                    .task(id: lyricsController.loadKey(for: playback)) {
                        await lyricsController.syncIfNeeded(for: playback)
                    }

                playerBody(boxWidth: boxWidth, boxHeight: boxHeight)
                    .allowsHitTesting(!hasActiveOverlay)
                    .accessibilityHidden(hasActiveOverlay)

                if isQueuePresented {
                    basicQueueOverlay(boxWidth: boxWidth, boxHeight: boxHeight)
                        .zIndex(2)
                }

                if isFullScreenLyricsPresented {
                    basicFullScreenLyricsOverlay
                        .zIndex(3)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .confirmationDialog(
            "Audio Output",
            isPresented: $isAudioOutputDialogPresented,
            titleVisibility: .visible
        ) {
            Button("This iPad (Active)") {}
            Button("Close", role: .cancel) {}
        } message: {
            Text("Switch AirPlay or Bluetooth speakers from Control Center.")
        }
        .onChange(of: playback.currentTrack?.isPodcastEpisode ?? false) { isPodcast in
            if isPodcast && isFullScreenLyricsPresented {
                isFullScreenLyricsPresented = false
            }
        }
    }

    @ViewBuilder
    private func playerBody(boxWidth: CGFloat, boxHeight: CGFloat) -> some View {
        if let track = playback.currentTrack {
            if track.isPodcastEpisode {
                VStack(spacing: 0) {
                    basicHeader(
                        contextTitle: MockPodcastCatalog.episode(forTrackID: track.id)?.showName ?? "Podcast",
                        contentWidth: min(max(0, boxWidth - 48), TabletWindowMetrics.maxPageWidth)
                    )
                    .padding(.horizontal, 24)
                    .padding(.top, 8)

                    TabletPodcastPlayerView(
                        track: track,
                        isSideBySide: tabletMetrics.isPodcastPlayerSideBySide(
                            boxWidth: boxWidth,
                            boxHeight: boxHeight
                        ),
                        usesGlassPills: false,
                        onOpenQueue: { openQueue() },
                        onOpenShow: onOpenShow
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                basicMusicPlayer(track: track, boxWidth: boxWidth, boxHeight: boxHeight)
            }
        } else {
            VStack(spacing: 0) {
                basicHeader(
                    contextTitle: "Now Playing",
                    contentWidth: min(max(0, boxWidth - 48), TabletWindowMetrics.basicPlayerColumnMaxWidth)
                )
                .padding(.horizontal, 24)
                .padding(.top, 8)

                emptyPlaybackView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func basicMusicPlayer(
        track: TrackItem,
        boxWidth: CGFloat,
        boxHeight: CGFloat
    ) -> some View {
        let isTwoPane = tabletMetrics.isBasicPlayerTwoPane(boxWidth: boxWidth, boxHeight: boxHeight)
        let isShort = tabletMetrics.isBasicPlayerShort(height: boxHeight)
        let lyricsPeek = tabletMetrics.basicLyricsPeekHeight(playerHeight: boxHeight)
        let availableWidth = max(0, boxWidth - 48)
        let paneWidth = tabletMetrics.basicPlayerPaneWidth(playerWidth: availableWidth)
        let contentGroupWidth: CGFloat = isTwoPane
            ? min(availableWidth, paneWidth * 2 + TabletWindowMetrics.basicPlayerPaneGap)
            : min(availableWidth, TabletWindowMetrics.basicPlayerColumnMaxWidth)
        let viewportHeight = max(boxHeight - lyricsPeek, 360)
        let headerContext: String = {
            if playback.isAdPlaying { return "Advertisement" }
            let album = track.albumTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            return album.isEmpty ? "Now Playing" : album
        }()

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 0) {
                VStack(spacing: isShort ? 12 : 20) {
                    basicHeader(contextTitle: headerContext, contentWidth: contentGroupWidth)
                        .padding(.top, isShort ? 4 : 8)

                    if isTwoPane {
                        let artworkSide = min(paneWidth, max(boxHeight - 160, 200))

                        HStack(alignment: .center, spacing: TabletWindowMetrics.basicPlayerPaneGap) {
                            basicArtworkView(track: track, side: artworkSide)
                                .frame(width: paneWidth)

                            VStack(spacing: isShort ? 14 : 22) {
                                basicCreditsRow(track: track)
                                basicScrubberSection
                                basicTransportRow
                                basicActionRow
                            }
                            .frame(width: paneWidth)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    } else {
                        let singleArtMax = dynamicTypeSize.isAccessibilitySize
                            ? min(contentGroupWidth, 200)
                            : min(contentGroupWidth, max(viewportHeight * (isShort ? 0.38 : 0.44), 180))

                        VStack(spacing: isShort ? 12 : 20) {
                            Spacer(minLength: 0)

                            basicArtworkView(track: track, side: singleArtMax)

                            basicCreditsRow(track: track)

                            basicScrubberSection

                            basicTransportRow

                            basicActionRow

                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: TabletWindowMetrics.basicPlayerColumnMaxWidth)
                    }
                }
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity)
                .frame(minHeight: viewportHeight, alignment: .top)

                Group {
                    if lyricsController.hasLoadedLyrics(for: playback) {
                        TabletLyricsView(
                            controller: lyricsController,
                            style: .basicPreviewCard,
                            onExpand: { openFullScreenLyrics() }
                        )
                    } else {
                        Color.clear
                            .frame(height: lyricsPeek)
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: max(contentGroupWidth + 32, 0))
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func basicHeader(contextTitle: String, contentWidth: CGFloat) -> some View {
        HStack(spacing: tokens.spacingSmall) {
            Button {
                onDismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(tokens.primaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss Now Playing")
            .accessibilityHint("Closes the full-screen player")

            Spacer(minLength: 0)

            VStack(spacing: 1) {
                Text("Now Playing")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(tokens.secondaryText)
                    .accessibilityAddTraits(.isHeader)

                if contextTitle != "Now Playing" {
                    Text(contextTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(tokens.primaryText)
                        .lineLimit(1)
                }
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)

            Spacer(minLength: 0)

            Button {
                openQueue()
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(tokens.primaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open queue")
            .accessibilityHint("Shows the upcoming tracks")
        }
        .frame(maxWidth: max(contentWidth, 0))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 16)
                .onEnded { value in
                    let dx = value.translation.width
                    let dy = value.translation.height
                    if dy >= 60, abs(dy) > abs(dx) {
                        onDismiss()
                    }
                }
        )
    }

    private func basicArtworkView(track: TrackItem, side: CGFloat) -> some View {
        let resolvedSide = max(side, 140)
        return AstralArtworkView(
            url: track.artworkURL,
            accentHex: track.accentHex,
            fallbackSystemImage: "music.note",
            cornerRadius: tokens.cardCornerRadius,
            iconFontSize: 64,
            showsHairline: true
        )
        .aspectRatio(1, contentMode: .fit)
        .frame(width: resolvedSide, height: resolvedSide)
        .contentShape(RoundedRectangle(cornerRadius: tokens.cardCornerRadius, style: .continuous))
        .gesture(
            DragGesture(minimumDistance: 14)
                .onEnded { value in
                    let dx = value.translation.width
                    let dy = value.translation.height
                    if dy <= -40, abs(dy) > abs(dx) {
                        openFullScreenLyrics()
                    }
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Artwork for \(track.title)")
        .accessibilityHint("Swipe up to open full-screen lyrics")
        .accessibilityAction(named: Text("Open Full-Screen Lyrics")) {
            openFullScreenLyrics()
        }
    }

    private func basicCreditsRow(track: TrackItem) -> some View {
        HStack(alignment: .center, spacing: tokens.spacingMedium) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(track.title)
                        .font(.title2)
                        .astralTitleStyle(tokens: tokens)
                        .foregroundColor(tokens.primaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .fixedSize(horizontal: false, vertical: true)

                    if playback.isAdPlaying {
                        Text("Ad")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(tokens.onAccent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(tokens.accent))
                            .accessibilityHidden(true)
                    } else if track.isExplicit {
                        Text("E")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(tokens.onAccent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(tokens.secondaryText)
                            )
                            .accessibilityLabel("Explicit")
                    }
                }

                Text(playback.isAdPlaying ? "Advertisement" : track.artistName)
                    .font(.headline.weight(.regular))
                    .foregroundColor(tokens.secondaryText)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    .fixedSize(horizontal: false, vertical: true)

                if !playback.isAdPlaying && !track.albumTitle.isEmpty {
                    Text(track.albumTitle)
                        .font(.caption)
                        .foregroundColor(tokens.secondaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 0)

            if playback.canToggleTrackLikes {
                let inProgress = playback.isCurrentTrackLikeInProgress
                let unconfirmed = playback.isCurrentTrackLikeUnconfirmed

                Button {
                    playback.toggleLikeCurrentTrack()
                } label: {
                    Group {
                        if inProgress {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .controlSize(.small)
                                .tint(tokens.accent)
                        } else if unconfirmed {
                            Image(systemName: "arrow.clockwise.circle")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundColor(tokens.accent)
                        } else {
                            Image(systemName: playback.isCurrentTrackLiked ? "heart.fill" : "heart")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundColor(playback.isCurrentTrackLiked ? tokens.accent : tokens.secondaryText)
                        }
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .disabled(playback.isAdPlaying || inProgress)
                .opacity(playback.isAdPlaying ? 0.4 : 1)
                .accessibilityLabel(
                    inProgress
                        ? "Updating Liked Songs"
                        : (unconfirmed
                            ? "Refresh liked status for \(track.title)"
                            : (playback.isCurrentTrackLiked ? "Remove from Liked Songs" : "Add to Liked Songs"))
                )
                .accessibilityHint(
                    playback.isAdPlaying
                        ? "Disabled during an ad"
                        : (unconfirmed
                            ? "Checks your library to confirm whether \(track.title) is liked"
                            : "Toggles liked status for \(track.title)")
                )
            }
        }
    }

    private var basicScrubberSection: some View {
        VStack(spacing: tokens.spacingSmall) {
            Slider(value: scrubberBinding, in: 0...max(playback.durationSeconds, 1))
                .tint(tokens.accent)
                .disabled(playback.durationSeconds <= 0 || playback.isAdPlaying)
                .accessibilityLabel("Playback position")
                .accessibilityValue(
                    "\(MockCatalog.formatTime(playback.currentTimeSeconds)) of \(MockCatalog.formatTime(playback.durationSeconds))"
                )
                .accessibilityHint(playback.isAdPlaying ? "Disabled during an ad" : "Adjusts playback position")

            HStack {
                Text(MockCatalog.formatTime(playback.currentTimeSeconds))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(tokens.secondaryText)
                    .accessibilityHidden(true)

                Spacer()

                Text(MockCatalog.formatTime(playback.durationSeconds))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(tokens.secondaryText)
                    .accessibilityHidden(true)
            }
        }
    }

    private var basicTransportRow: some View {
        HStack(spacing: tokens.spacingMedium) {
            Button {
                playback.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(playback.isShuffled ? tokens.accent : tokens.secondaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .disabled(!playback.supportsShuffleRepeat || playback.isAdPlaying)
            .opacity((playback.supportsShuffleRepeat && !playback.isAdPlaying) ? 1 : 0.4)
            .accessibilityLabel(playback.isShuffled ? "Shuffle on" : "Shuffle off")
            .accessibilityHint(playback.supportsShuffleRepeat ? "Toggles shuffle playback" : "Not available during live playback")
            .accessibilityAddTraits(playback.isShuffled ? .isSelected : [])

            Spacer(minLength: 0)

            Button {
                playback.previousTrack()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(tokens.primaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .disabled(playback.isAdPlaying)
            .opacity(playback.isAdPlaying ? 0.4 : 1)
            .accessibilityLabel("Previous track")
            .accessibilityHint(playback.isAdPlaying ? "Disabled during an ad" : "Plays the previous track or restarts the current track")

            Spacer(minLength: 0)

            Button {
                playback.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(tokens.accent)
                        .frame(width: 64, height: 64)

                    if playback.isBuffering {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(tokens.onAccent)
                    } else {
                        Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundColor(tokens.onAccent)
                    }
                }
                .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .disabled(playback.isAdPlaying)
            .opacity(playback.isAdPlaying ? 0.4 : 1)
            .accessibilityLabel(playback.isBuffering ? "Buffering" : (playback.isPlaying ? "Pause" : "Play"))
            .accessibilityHint(playback.isAdPlaying ? "Disabled during an ad" : (playback.isPlaying ? "Pauses playback" : "Resumes playback"))

            Spacer(minLength: 0)

            Button {
                playback.nextTrack()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(tokens.primaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .disabled(playback.isAdPlaying)
            .opacity(playback.isAdPlaying ? 0.4 : 1)
            .accessibilityLabel("Next track")
            .accessibilityHint(playback.isAdPlaying ? "Disabled during an ad" : "Skips to the next track")

            Spacer(minLength: 0)

            Button {
                playback.cycleRepeatMode()
            } label: {
                Image(systemName: playback.repeatMode.systemImage)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(isRepeatActive ? tokens.accent : tokens.secondaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .disabled(!playback.supportsShuffleRepeat || playback.isAdPlaying)
            .opacity((playback.supportsShuffleRepeat && !playback.isAdPlaying) ? 1 : 0.4)
            .accessibilityLabel(playback.repeatMode.accessibilityLabel)
            .accessibilityHint(playback.supportsShuffleRepeat ? "Cycles repeat mode" : "Not available during live playback")
            .accessibilityAddTraits(isRepeatActive ? .isSelected : [])
        }
    }

    @ViewBuilder
    private var basicActionRow: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: tokens.spacingSmall) {
                basicActionButton(
                    title: "Output",
                    systemImage: "airplayaudio",
                    fullWidth: true,
                    accessibilityLabel: "Audio output",
                    accessibilityHint: "Shows active audio output information"
                ) {
                    isAudioOutputDialogPresented = true
                }

                basicActionButton(
                    title: "Lyrics",
                    systemImage: "quote.bubble",
                    fullWidth: true,
                    accessibilityLabel: "Lyrics",
                    accessibilityHint: "Opens full-screen lyrics"
                ) {
                    openFullScreenLyrics()
                }

                basicActionButton(
                    title: "Queue",
                    systemImage: "list.bullet",
                    fullWidth: true,
                    accessibilityLabel: "Queue",
                    accessibilityHint: "Opens the playback queue"
                ) {
                    openQueue()
                }
            }
        } else {
            HStack(spacing: tokens.spacingSmall) {
                basicActionButton(
                    title: "Output",
                    systemImage: "airplayaudio",
                    fullWidth: false,
                    accessibilityLabel: "Audio output",
                    accessibilityHint: "Shows active audio output information"
                ) {
                    isAudioOutputDialogPresented = true
                }

                Spacer(minLength: 0)

                basicActionButton(
                    title: "Lyrics",
                    systemImage: "quote.bubble",
                    fullWidth: false,
                    accessibilityLabel: "Lyrics",
                    accessibilityHint: "Opens full-screen lyrics"
                ) {
                    openFullScreenLyrics()
                }

                basicActionButton(
                    title: "Queue",
                    systemImage: "list.bullet",
                    fullWidth: false,
                    accessibilityLabel: "Queue",
                    accessibilityHint: "Opens the playback queue"
                ) {
                    openQueue()
                }
            }
        }
    }

    private func basicActionButton(
        title: String,
        systemImage: String,
        fullWidth: Bool,
        accessibilityLabel: String,
        accessibilityHint: String,
        action: @escaping @MainActor () -> Void
    ) -> some View {
        Button {
            action()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityHidden(true)

                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundColor(tokens.primaryText)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                    .fill(tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency))
            )
            .overlay(
                RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                    .stroke(tokens.hairline, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(accessibilityHint)
    }

    // MARK: - Basic 92% Queue Overlay

    private func basicQueueOverlay(boxWidth: CGFloat, boxHeight: CGFloat) -> some View {
        let sheetHeight = max(boxHeight * 0.92, min(boxHeight, 320))
        let sheetMaxWidth = min(boxWidth, 640)

        return ZStack(alignment: .bottom) {
            Color.black
                .opacity(reduceTransparency ? 0.65 : 0.48)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    closeQueue()
                }
                .accessibilityLabel("Dismiss queue")
                .accessibilityHint("Closes the queue overlay")
                .accessibilityAddTraits(.isButton)

            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    Capsule()
                        .fill(Color.white.opacity(0.32))
                        .frame(width: 40, height: 5)
                        .padding(.top, 10)
                        .padding(.bottom, 4)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 12)
                        .onEnded { value in
                            if value.translation.height >= 72,
                               abs(value.translation.height) > abs(value.translation.width) {
                                closeQueue()
                            }
                        }
                )

                TabletQueueView(
                    style: .basicSheet,
                    onDismiss: { closeQueue() }
                )
            }
            .frame(maxWidth: sheetMaxWidth)
            .frame(height: sheetHeight, alignment: .top)
            .background {
                TabletBasicQueueSheetShape(cornerRadius: 22)
                    .fill(tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency))
                    .padding(.bottom, -120)
                    .ignoresSafeArea(edges: .bottom)
            }
            .overlay {
                TabletBasicQueueSheetShape(cornerRadius: 22)
                    .stroke(tokens.hairline, lineWidth: 1)
                    .padding(.bottom, -120)
                    .ignoresSafeArea(edges: .bottom)
            }
            .shadow(color: Color.black.opacity(0.42), radius: 22, x: 0, y: -6)
            .transition(
                reduceMotion
                    ? .opacity
                    : .move(edge: .bottom).combined(with: .opacity)
            )
        }
    }

    // MARK: - Basic Full-Screen Lyrics Overlay

    private var basicFullScreenLyricsOverlay: some View {
        ZStack {
            AstralLookBackdrop()

            TabletLyricsView(
                controller: lyricsController,
                style: .basicFullScreen,
                onDismiss: { closeFullScreenLyrics() }
            )
        }
        .transition(
            reduceMotion
                ? .opacity
                : .move(edge: .bottom).combined(with: .opacity)
        )
    }

    private var emptyPlaybackView: some View {
        VStack(spacing: tokens.spacingMedium) {
            Image(systemName: "music.note.list")
                .font(.system(size: 44, weight: .medium))
                .foregroundColor(tokens.secondaryText)
                .accessibilityHidden(true)

            Text("Nothing Playing")
                .font(.title3)
                .astralTitleStyle(tokens: tokens)
                .foregroundColor(tokens.primaryText)
                .accessibilityAddTraits(.isHeader)

            Text("Pick any track from Home, Search, or Library to start listening.")
                .font(.subheadline)
                .foregroundColor(tokens.secondaryText)
                .multilineTextAlignment(.center)
        }
        .padding(tokens.spacingLarge)
    }
}

// MARK: - Starry Night Tablet Now Playing

@MainActor
struct TabletStarryNowPlayingView: View {
    private enum StarryPanel: Equatable {
        case none
        case lyrics
        case queue
    }

    @ObservedObject var lyricsController: TabletLyricsController
    let onDismiss: @MainActor () -> Void
    let onOpenShow: (@MainActor (PodcastEpisodeDetails) -> Void)?

    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var activePanel: StarryPanel = .none
    @State private var isAudioOutputDialogPresented: Bool = false

    init(
        lyricsController: TabletLyricsController,
        onDismiss: @escaping @MainActor () -> Void,
        onOpenShow: (@MainActor (PodcastEpisodeDetails) -> Void)? = nil
    ) {
        self.lyricsController = lyricsController
        self.onDismiss = onDismiss
        self.onOpenShow = onOpenShow
    }

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var panelAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.88)
    }

    private var scrubberBinding: Binding<Double> {
        Binding(
            get: { playback.currentTimeSeconds },
            set: { playback.seek(to: $0) }
        )
    }

    private var isRepeatActive: Bool {
        if case .off = playback.repeatMode {
            return false
        }
        return true
    }

    private func togglePanel(_ target: StarryPanel) {
        let next: StarryPanel = (activePanel == target) ? .none : target
        withAnimation(panelAnimation) {
            activePanel = next
        }
    }

    var body: some View {
        ZStack {
            AstralLookBackdrop()

            Color.clear
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
                .task(id: lyricsController.loadKey(for: playback)) {
                    await lyricsController.syncIfNeeded(for: playback)
                }

            VStack(spacing: 0) {
                dismissStrip

                GeometryReader { geometry in
                    let boxWidth = max(geometry.size.width, 0)
                    let boxHeight = max(geometry.size.height, 0)

                    starryContent(boxWidth: boxWidth, boxHeight: boxHeight)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .confirmationDialog(
            "Audio Output",
            isPresented: $isAudioOutputDialogPresented,
            titleVisibility: .visible
        ) {
            Button("This iPad (Active)") {}
            Button("Close", role: .cancel) {}
        } message: {
            Text("Switch AirPlay or Bluetooth speakers from Control Center.")
        }
        .onChange(of: playback.currentTrack?.isPodcastEpisode ?? false) { isPodcast in
            if isPodcast && activePanel == .lyrics {
                activePanel = .none
            }
        }
    }

    // MARK: - Top 32 pt Dismiss Strip

    private var dismissStrip: some View {
        Button {
            onDismiss()
        } label: {
            ZStack {
                Color.clear

                Capsule()
                    .fill(Color.white.opacity(0.38))
                    .frame(width: 44, height: 5)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .onEnded { value in
                    let dx = value.translation.width
                    let dy = value.translation.height
                    if dy >= 60, abs(dy) > abs(dx) {
                        onDismiss()
                    }
                }
        )
        .accessibilityLabel("Dismiss Now Playing")
        .accessibilityHint("Closes the full-screen player. You can also swipe down.")
    }

    // MARK: - Content Dispatch

    @ViewBuilder
    private func starryContent(boxWidth: CGFloat, boxHeight: CGFloat) -> some View {
        if let track = playback.currentTrack {
            if track.isPodcastEpisode {
                starryPodcastLayout(track: track, boxWidth: boxWidth, boxHeight: boxHeight)
            } else {
                let isTwoPane = tabletMetrics.isStarryPlayerTwoPane(
                    boxWidth: boxWidth,
                    boxHeight: boxHeight
                )
                let isThreePane = tabletMetrics.isStarryPlayerThreePane(boxWidth: boxWidth)

                if isThreePane && activePanel != .none {
                    starryThreePaneLayout(track: track, boxWidth: boxWidth, boxHeight: boxHeight)
                } else if isTwoPane {
                    starryTwoPaneLayout(track: track, boxWidth: boxWidth, boxHeight: boxHeight)
                } else {
                    starryOnePaneLayout(track: track, boxWidth: boxWidth, boxHeight: boxHeight)
                }
            }
        } else {
            emptyPlaybackView
        }
    }

    // MARK: - Starry Podcast Branch

    @ViewBuilder
    private func starryPodcastLayout(
        track: TrackItem,
        boxWidth: CGFloat,
        boxHeight: CGFloat
    ) -> some View {
        let isSideBySide = tabletMetrics.isPodcastPlayerSideBySide(
            boxWidth: boxWidth,
            boxHeight: boxHeight
        )
        let isThreePane = tabletMetrics.isStarryPlayerThreePane(boxWidth: boxWidth)
        let contentHeight = max(0, boxHeight - 8)

        if activePanel == .queue {
            if isThreePane || isSideBySide {
                let paneGap: CGFloat = 30
                let usableWidth = max(0, boxWidth - 60 - paneGap)
                let leftWidth = usableWidth * 0.56
                let rightWidth = usableWidth * 0.44

                HStack(alignment: .center, spacing: paneGap) {
                    TabletPodcastPlayerView(
                        track: track,
                        isSideBySide: false,
                        usesGlassPills: false,
                        onOpenQueue: { togglePanel(.queue) },
                        onOpenShow: onOpenShow
                    )
                    .frame(width: leftWidth, height: contentHeight)

                    starryPanelContainer(panel: .queue, onDismiss: { togglePanel(.queue) })
                        .frame(width: rightWidth, height: contentHeight)
                }
                .padding(.horizontal, 30)
                .padding(.bottom, 8)
            } else {
                VStack(spacing: 12) {
                    starryCompactPanelHeader(track: track)

                    starryPanelContainer(panel: .queue, onDismiss: { togglePanel(.queue) })
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: TabletWindowMetrics.starryPlayerColumnMaxWidth)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 30)
                .padding(.bottom, 8)
            }
        } else {
            TabletPodcastPlayerView(
                track: track,
                isSideBySide: isSideBySide,
                usesGlassPills: false,
                onOpenQueue: { togglePanel(.queue) },
                onOpenShow: onOpenShow
            )
            .padding(.bottom, 8)
        }
    }

    // MARK: - Starry One-Pane Layout (e.g. Medium Portrait 800 x 1280)

    private func starryOnePaneLayout(
        track: TrackItem,
        boxWidth: CGFloat,
        boxHeight: CGFloat
    ) -> some View {
        VStack(spacing: 16) {
            Group {
                if activePanel == .none {
                    GeometryReader { upperGeometry in
                        let upperWidth = max(0, upperGeometry.size.width)
                        let upperHeight = max(0, upperGeometry.size.height)
                        let coverSide = max(
                            120,
                            min(
                                upperWidth,
                                max(upperHeight - 76, 120),
                                dynamicTypeSize.isAccessibilitySize ? 220 : TabletWindowMetrics.starryPlayerColumnMaxWidth
                            )
                        )

                        VStack(spacing: 16) {
                            Spacer(minLength: 0)

                            starryCoverArtwork(track: track, side: coverSide)

                            starryCreditsHeader(track: track)
                        }
                        .frame(width: upperWidth, height: upperHeight, alignment: .bottom)
                    }
                } else {
                    VStack(spacing: 12) {
                        starryCompactPanelHeader(track: track)

                        starryPanelContainer(panel: activePanel)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            starryFixedBottomControls(showVolume: true)
        }
        .frame(maxWidth: TabletWindowMetrics.starryPlayerColumnMaxWidth)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 30)
        .padding(.bottom, 8)
    }

    // MARK: - Starry Two-Pane Layout (1 : 1)

    private func starryTwoPaneLayout(
        track: TrackItem,
        boxWidth: CGFloat,
        boxHeight: CGFloat
    ) -> some View {
        let paneWidth = max(0, (boxWidth - 90) / 2)
        let contentHeight = max(0, boxHeight - 8)
        let showVolume = tabletMetrics.starryShowsVolumeInTwoPane(rightColumnHeight: contentHeight)

        return HStack(alignment: .center, spacing: 30) {
            Group {
                if activePanel == .none {
                    let coverSide = max(120, min(paneWidth, contentHeight))
                    starryCoverArtwork(track: track, side: coverSide)
                } else {
                    starryPanelContainer(
                        panel: activePanel,
                        sharedBackdrop: activePanel == .lyrics
                    )
                }
            }
            .frame(width: paneWidth, height: contentHeight, alignment: .center)

            starryRightControlsColumn(
                track: track,
                columnWidth: paneWidth,
                columnHeight: contentHeight,
                showVolume: showVolume
            )
        }
        .padding(.horizontal, 30)
        .padding(.bottom, 8)
    }

    // MARK: - Starry Three-Pane Layout (1 : 1 : 1.1 at >= 1100 pt)

    private func starryThreePaneLayout(
        track: TrackItem,
        boxWidth: CGFloat,
        boxHeight: CGFloat
    ) -> some View {
        let unit = max(0, boxWidth - 120) / 3.1
        let leftWidth = unit * 1.0
        let middleWidth = unit * 1.0
        let rightWidth = unit * 1.1
        let contentHeight = max(0, boxHeight - 8)
        let showVolume = tabletMetrics.starryShowsVolumeInTwoPane(rightColumnHeight: contentHeight)
        let coverSide = max(120, min(leftWidth, contentHeight))

        return HStack(alignment: .center, spacing: 30) {
            starryCoverArtwork(track: track, side: coverSide)
                .frame(width: leftWidth, height: contentHeight, alignment: .center)

            starryRightControlsColumn(
                track: track,
                columnWidth: middleWidth,
                columnHeight: contentHeight,
                showVolume: showVolume
            )

            starryPanelContainer(
                panel: activePanel,
                sharedBackdrop: activePanel == .lyrics
            )
                .frame(width: rightWidth, height: contentHeight)
        }
        .padding(.horizontal, 30)
        .padding(.bottom, 8)
    }

    // MARK: - Starry Shared Subviews

    private func starryCoverArtwork(track: TrackItem, side: CGFloat) -> some View {
        AstralArtworkView(
            url: track.artworkURL,
            accentHex: track.accentHex,
            fallbackSystemImage: "music.note",
            cornerRadius: 8,
            iconFontSize: 60,
            showsHairline: true
        )
        .aspectRatio(1, contentMode: .fit)
        .frame(width: side, height: side)
        .shadow(color: Color.black.opacity(0.36), radius: 20, x: 0, y: 10)
    }

    private func starryCreditsHeader(track: TrackItem) -> some View {
        HStack(alignment: .center, spacing: tokens.spacingMedium) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(track.title)
                        .font(.title2)
                        .astralTitleStyle(tokens: tokens)
                        .foregroundColor(tokens.primaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .fixedSize(horizontal: false, vertical: true)

                    if playback.isAdPlaying {
                        Text("Ad")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(tokens.onAccent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(tokens.accent))
                            .accessibilityHidden(true)
                    } else if track.isExplicit {
                        Text("E")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(tokens.onAccent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(tokens.secondaryText)
                            )
                            .accessibilityLabel("Explicit")
                    }
                }

                Text(playback.isAdPlaying ? "Advertisement" : track.artistName)
                    .font(.subheadline)
                    .foregroundColor(tokens.secondaryText)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 0)

            if playback.canToggleTrackLikes {
                let inProgress = playback.isCurrentTrackLikeInProgress
                let unconfirmed = playback.isCurrentTrackLikeUnconfirmed

                Button {
                    playback.toggleLikeCurrentTrack()
                } label: {
                    Group {
                        if inProgress {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .controlSize(.small)
                                .tint(tokens.accent)
                        } else if unconfirmed {
                            Image(systemName: "arrow.clockwise.circle")
                                .font(.system(size: 21, weight: .semibold))
                                .foregroundColor(tokens.accent)
                        } else {
                            Image(systemName: playback.isCurrentTrackLiked ? "heart.fill" : "heart")
                                .font(.system(size: 21, weight: .semibold))
                                .foregroundColor(playback.isCurrentTrackLiked ? tokens.accent : tokens.secondaryText)
                        }
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .disabled(playback.isAdPlaying || inProgress)
                .opacity(playback.isAdPlaying ? 0.4 : 1)
                .accessibilityLabel(
                    inProgress
                        ? "Updating Liked Songs"
                        : (unconfirmed
                            ? "Refresh liked status for \(track.title)"
                            : (playback.isCurrentTrackLiked ? "Remove from Liked Songs" : "Add to Liked Songs"))
                )
                .accessibilityHint(
                    playback.isAdPlaying
                        ? "Disabled during an ad"
                        : (unconfirmed
                            ? "Checks your library to confirm whether \(track.title) is liked"
                            : "Toggles liked status for \(track.title)")
                )
            }
        }
        .frame(minHeight: 60)
    }

    private func starryCompactPanelHeader(track: TrackItem) -> some View {
        HStack(spacing: 12) {
            Button {
                withAnimation(panelAnimation) {
                    activePanel = .none
                }
            } label: {
                AstralArtworkView(
                    url: track.artworkURL,
                    accentHex: track.accentHex,
                    fallbackSystemImage: track.isPodcastEpisode ? "mic.fill" : "music.note",
                    cornerRadius: 8,
                    iconFontSize: 18,
                    showsHairline: true
                )
                .frame(width: 52, height: 52)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Return to artwork view")
            .accessibilityHint("Closes the current panel and restores full artwork")

            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.headline)
                    .astralTitleStyle(tokens: tokens)
                    .foregroundColor(tokens.primaryText)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)

                Text(playback.isAdPlaying ? "Advertisement" : track.artistName)
                    .font(.caption)
                    .foregroundColor(tokens.secondaryText)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 0)

            if track.isPodcastEpisode || playback.canToggleTrackLikes {
                let inProgress = !track.isPodcastEpisode && playback.isCurrentTrackLikeInProgress
                let unconfirmed = !track.isPodcastEpisode && playback.isCurrentTrackLikeUnconfirmed

                Button {
                    if track.isPodcastEpisode {
                        playback.toggleSaveEpisode(track)
                    } else {
                        playback.toggleLikeCurrentTrack()
                    }
                } label: {
                    let isActive = track.isPodcastEpisode
                        ? playback.isEpisodeSaved(track)
                        : playback.isCurrentTrackLiked
                    let iconName: String = track.isPodcastEpisode
                        ? (isActive ? "star.fill" : "star")
                        : (unconfirmed ? "arrow.clockwise.circle" : (isActive ? "heart.fill" : "heart"))

                    Group {
                        if inProgress {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .controlSize(.small)
                                .tint(tokens.accent)
                        } else {
                            Image(systemName: iconName)
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundColor((isActive || unconfirmed) ? tokens.accent : tokens.secondaryText)
                        }
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .disabled(playback.isAdPlaying || inProgress)
                .opacity(playback.isAdPlaying ? 0.4 : 1)
                .accessibilityLabel(
                    track.isPodcastEpisode
                        ? (playback.isEpisodeSaved(track) ? "Remove saved episode" : "Save episode")
                        : (inProgress
                            ? "Updating Liked Songs"
                            : (unconfirmed
                                ? "Refresh liked status for \(track.title)"
                                : (playback.isCurrentTrackLiked ? "Remove from Liked Songs" : "Add to Liked Songs")))
                )
            }
        }
    }

    private func starryRightControlsColumn(
        track: TrackItem,
        columnWidth: CGFloat,
        columnHeight: CGFloat,
        showVolume: Bool
    ) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 16) {
                Spacer(minLength: 0)

                starryCreditsHeader(track: track)

                starryFixedBottomControls(showVolume: showVolume)

                Spacer(minLength: 0)
            }
            .frame(maxWidth: TabletWindowMetrics.starryPlayerColumnMaxWidth)
            .frame(minHeight: columnHeight)
            .frame(maxWidth: .infinity)
        }
        .frame(width: columnWidth, height: columnHeight)
    }

    private func starryFixedBottomControls(showVolume: Bool) -> some View {
        VStack(spacing: 0) {
            starryScrubberSection

            Spacer()
                .frame(height: 8)

            starryTransportRow

            if showVolume {
                TabletSystemVolumeSlider(tintColor: tokens.accent)
                    .padding(.top, 14)
            }

            starryBottomActionRow
                .padding(.top, 16)
        }
    }

    private var starryScrubberSection: some View {
        VStack(spacing: 4) {
            Slider(value: scrubberBinding, in: 0...max(playback.durationSeconds, 1))
                .tint(tokens.accent)
                .disabled(playback.durationSeconds <= 0 || playback.isAdPlaying)
                .accessibilityLabel("Playback position")
                .accessibilityValue(
                    "\(MockCatalog.formatTime(playback.currentTimeSeconds)) of \(MockCatalog.formatTime(playback.durationSeconds))"
                )
                .accessibilityHint(playback.isAdPlaying ? "Disabled during an ad" : "Adjusts playback position")

            HStack {
                Text(MockCatalog.formatTime(playback.currentTimeSeconds))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(tokens.secondaryText)
                    .accessibilityHidden(true)

                Spacer()

                Text(MockCatalog.formatTime(playback.durationSeconds))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(tokens.secondaryText)
                    .accessibilityHidden(true)
            }
        }
    }

    private var starryTransportRow: some View {
        HStack(spacing: 28) {
            Spacer(minLength: 0)

            Button {
                playback.previousTrack()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundColor(tokens.primaryText)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .disabled(playback.isAdPlaying)
            .opacity(playback.isAdPlaying ? 0.4 : 1)
            .accessibilityLabel("Previous track")
            .accessibilityHint(playback.isAdPlaying ? "Disabled during an ad" : "Plays the previous track or restarts the current track")

            Button {
                playback.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(tokens.accent)
                        .frame(width: 62, height: 62)

                    if playback.isBuffering {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(tokens.onAccent)
                    } else {
                        Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundColor(tokens.onAccent)
                    }
                }
                .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .disabled(playback.isAdPlaying)
            .opacity(playback.isAdPlaying ? 0.4 : 1)
            .accessibilityLabel(playback.isBuffering ? "Buffering" : (playback.isPlaying ? "Pause" : "Play"))
            .accessibilityHint(playback.isAdPlaying ? "Disabled during an ad" : (playback.isPlaying ? "Pauses playback" : "Resumes playback"))

            Button {
                playback.nextTrack()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundColor(tokens.primaryText)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .disabled(playback.isAdPlaying)
            .opacity(playback.isAdPlaying ? 0.4 : 1)
            .accessibilityLabel("Next track")
            .accessibilityHint(playback.isAdPlaying ? "Disabled during an ad" : "Skips to the next track")

            Spacer(minLength: 0)
        }
    }

    // MARK: - Starry Bottom Action Row (Exact Queue-Mode Capsule Swap)

    private var starryBottomActionRow: some View {
        HStack(spacing: tokens.spacingSmall) {
            if activePanel == .queue {
                // Queue mode hides Lyrics glyph and moves the optional capsule into its leading slot
                starryActionCapsule
                Spacer(minLength: 0)
                starryQueueToggleButton
            } else {
                starryLyricsToggleButton
                Spacer(minLength: 0)
                starryActionCapsule
                Spacer(minLength: 0)
                starryQueueToggleButton
            }
        }
    }

    private var starryLyricsToggleButton: some View {
        let isSelected = (activePanel == .lyrics)
        return Button {
            togglePanel(.lyrics)
        } label: {
            Image(systemName: "quote.bubble")
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(isSelected ? tokens.onAccent : tokens.primaryText)
                .frame(width: 44, height: 44)
                .background(
                    Circle()
                        .fill(
                            isSelected
                                ? tokens.accent
                                : tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency).opacity(0.65)
                        )
                )
                .overlay(
                    Circle()
                        .stroke(isSelected ? Color.clear : tokens.hairline, lineWidth: 1)
                )
                .contentShape(Circle())
                .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isSelected ? "Close lyrics" : "Open lyrics")
        .accessibilityHint("Toggles the lyrics panel")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var starryQueueToggleButton: some View {
        let isSelected = (activePanel == .queue)
        return Button {
            togglePanel(.queue)
        } label: {
            Image(systemName: "list.bullet")
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(isSelected ? tokens.onAccent : tokens.primaryText)
                .frame(width: 44, height: 44)
                .background(
                    Circle()
                        .fill(
                            isSelected
                                ? tokens.accent
                                : tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency).opacity(0.65)
                        )
                )
                .overlay(
                    Circle()
                        .stroke(isSelected ? Color.clear : tokens.hairline, lineWidth: 1)
                )
                .contentShape(Circle())
                .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isSelected ? "Close queue" : "Open queue")
        .accessibilityHint("Toggles the playback queue panel")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var starryActionCapsule: some View {
        HStack(spacing: 4) {
            if playback.supportsShuffleRepeat {
                Button {
                    playback.toggleShuffle()
                } label: {
                    Image(systemName: "shuffle")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(playback.isShuffled ? tokens.accent : tokens.primaryText)
                        .frame(width: 40, height: 36)
                        .contentShape(Rectangle())
                        .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .disabled(playback.isAdPlaying)
                .opacity(playback.isAdPlaying ? 0.4 : 1)
                .accessibilityLabel(playback.isShuffled ? "Shuffle on" : "Shuffle off")
                .accessibilityHint("Toggles shuffle playback")
                .accessibilityAddTraits(playback.isShuffled ? .isSelected : [])

                Rectangle()
                    .fill(tokens.hairline)
                    .frame(width: 1, height: 18)
                    .accessibilityHidden(true)

                Button {
                    playback.cycleRepeatMode()
                } label: {
                    Image(systemName: playback.repeatMode.systemImage)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(isRepeatActive ? tokens.accent : tokens.primaryText)
                        .frame(width: 40, height: 36)
                        .contentShape(Rectangle())
                        .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .disabled(playback.isAdPlaying)
                .opacity(playback.isAdPlaying ? 0.4 : 1)
                .accessibilityLabel(playback.repeatMode.accessibilityLabel)
                .accessibilityHint("Cycles repeat mode")
                .accessibilityAddTraits(isRepeatActive ? .isSelected : [])

                Rectangle()
                    .fill(tokens.hairline)
                    .frame(width: 1, height: 18)
                    .accessibilityHidden(true)
            }

            Button {
                isAudioOutputDialogPresented = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "airplayaudio")
                        .font(.system(size: 15, weight: .semibold))
                        .accessibilityHidden(true)

                    if !playback.supportsShuffleRepeat && !dynamicTypeSize.isAccessibilitySize {
                        Text("iPad")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                }
                .foregroundColor(tokens.primaryText)
                .padding(.horizontal, playback.supportsShuffleRepeat ? 10 : 14)
                .frame(minWidth: 40, minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Audio output: This iPad")
            .accessibilityHint("Shows active audio output information")
        }
        .padding(.horizontal, 6)
        .frame(minHeight: 44)
        .background {
            if reduceTransparency {
                Capsule()
                    .fill(tokens.resolvedChromeSurface(reduceTransparency: true))
            } else {
                ZStack {
                    Capsule()
                        .fill(.ultraThinMaterial)

                    Capsule()
                        .fill(Color(hex: 0x152238, alpha: 0.56))
                }
            }
        }
        .overlay(
            Capsule()
                .stroke(tokens.hairline, lineWidth: 1)
        )
    }

    /// Android v1.1.13 `ImmersivePlayer.kt:931,983` & `ImmersiveLyricsPanel.kt:195-196,329`:
    /// in the wide two- and three-pane Starry layouts, lyrics share the player's backdrop directly
    /// with no separate rounded panel fill or border.
    @ViewBuilder
    private func starryPanelContainer(
        panel: StarryPanel,
        sharedBackdrop: Bool = false,
        onDismiss: (@MainActor () -> Void)? = nil
    ) -> some View {
        let content = Group {
            switch panel {
            case .lyrics:
                TabletLyricsView(
                    controller: lyricsController,
                    style: .starryPanel,
                    sharedBackdrop: sharedBackdrop,
                    onDismiss: onDismiss
                )
            case .queue:
                TabletQueueView(
                    style: .starryPanel,
                    onDismiss: onDismiss
                )
            case .none:
                EmptyView()
            }
        }

        if panel == .lyrics && sharedBackdrop {
            content
        } else {
            content
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(tokens.resolvedSurface(reduceTransparency: reduceTransparency).opacity(reduceTransparency ? 1 : 0.52))
                )
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(tokens.hairline, lineWidth: 1)
                )
        }
    }

    private var emptyPlaybackView: some View {
        VStack(spacing: tokens.spacingMedium) {
            Image(systemName: "music.note.list")
                .font(.system(size: 44, weight: .medium))
                .foregroundColor(tokens.secondaryText)
                .accessibilityHidden(true)

            Text("Nothing Playing")
                .font(.title3)
                .astralTitleStyle(tokens: tokens)
                .foregroundColor(tokens.primaryText)
                .accessibilityAddTraits(.isHeader)

            Text("Pick any track from Home, Search, or Library to start listening.")
                .font(.subheadline)
                .foregroundColor(tokens.secondaryText)
                .multilineTextAlignment(.center)
        }
        .padding(tokens.spacingLarge)
    }
}

// MARK: - System Volume Slider (MPVolumeView)

#if canImport(MediaPlayer) && canImport(UIKit)
// Verify MPVolumeView appearance on physical iPadOS device per current Apple docs
private struct TabletMPVolumeSliderRepresentable: UIViewRepresentable {
    let tintColor: Color

    func makeUIView(context: Context) -> MPVolumeView {
        let volumeView = MPVolumeView(frame: .zero)
        volumeView.backgroundColor = .clear
        volumeView.tintColor = UIColor(tintColor)
        return volumeView
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        uiView.backgroundColor = .clear
        uiView.tintColor = UIColor(tintColor)
    }
}
#endif

@MainActor
struct TabletSystemVolumeSlider: View {
    let tintColor: Color

    @EnvironmentObject private var lookStore: LookStore

    init(tintColor: Color? = nil) {
        self.tintColor = tintColor ?? AstralLookTokens.starryNight.accent
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(lookStore.tokens.secondaryText)
                .accessibilityHidden(true)

            #if canImport(MediaPlayer) && canImport(UIKit)
            TabletMPVolumeSliderRepresentable(tintColor: tintColor)
                .frame(maxWidth: .infinity)
                .frame(height: 28)
            #else
            Capsule()
                .fill(lookStore.tokens.hairline)
                .frame(maxWidth: .infinity)
                .frame(height: 4)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(tintColor)
                        .frame(width: 84, height: 4)
                }
            #endif

            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(lookStore.tokens.secondaryText)
                .accessibilityHidden(true)
        }
        .frame(height: 32)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("System volume")
    }
}

// MARK: - Shared Tablet Podcast Player (Basic & Starry)

@MainActor
struct TabletPodcastPlayerView: View {
    let track: TrackItem
    let isSideBySide: Bool
    let usesGlassPills: Bool
    let onOpenQueue: @MainActor () -> Void
    let onOpenShow: (@MainActor (PodcastEpisodeDetails) -> Void)?

    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var isSpeedSheetPresented: Bool = false
    @State private var isSleepTimerSheetPresented: Bool = false
    @State private var isEpisodeNotesSheetPresented: Bool = false

    init(
        track: TrackItem,
        isSideBySide: Bool,
        usesGlassPills: Bool = false,
        onOpenQueue: @escaping @MainActor () -> Void,
        onOpenShow: (@MainActor (PodcastEpisodeDetails) -> Void)? = nil
    ) {
        self.track = track
        self.isSideBySide = isSideBySide
        self.usesGlassPills = usesGlassPills
        self.onOpenQueue = onOpenQueue
        self.onOpenShow = onOpenShow
    }

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var activeAccent: Color {
        usesGlassPills ? Color.liftedAccent(fromHex: track.accentHex) : tokens.accent
    }

    private var episodeDetails: PodcastEpisodeDetails? {
        MockPodcastCatalog.episode(forTrackID: track.id)
    }

    private var showName: String {
        episodeDetails?.showName ?? track.artistName
    }

    private var isSaved: Bool {
        playback.isEpisodeSaved(track)
    }

    private var scrubberBinding: Binding<Double> {
        Binding(
            get: { playback.currentTimeSeconds },
            set: { playback.seek(to: $0) }
        )
    }

    private var elapsedLabel: String {
        MockPodcastCatalog.formatElapsedTime(playback.currentTimeSeconds)
    }

    private var remainingLabel: String {
        MockPodcastCatalog.formatRemainingTime(
            current: playback.currentTimeSeconds,
            duration: playback.durationSeconds
        )
    }

    private var remainingAccessibleLabel: String {
        let remainingSeconds = max(0, playback.durationSeconds - playback.currentTimeSeconds)
        return MockPodcastCatalog.formatElapsedTime(remainingSeconds)
    }

    private var metadataCaption: String {
        if let publishDate = episodeDetails?.publishDateLabel, !publishDate.isEmpty {
            return "\(showName) • \(publishDate)"
        }
        return showName
    }

    var body: some View {
        Group {
            if isSideBySide && !dynamicTypeSize.isAccessibilitySize {
                sideBySideLayout
            } else {
                PodcastPlayerContentView(
                    track: track,
                    usesGlassPills: usesGlassPills,
                    maxArtworkSide: 320,
                    onOpenQueue: onOpenQueue,
                    onOpenShow: onOpenShow
                )
                .frame(maxWidth: TabletWindowMetrics.basicPlayerColumnMaxWidth)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sheet(isPresented: $isSpeedSheetPresented) {
            PodcastSpeedSheet()
                .environmentObject(playback)
                .environmentObject(lookStore)
                .astralMediumLargeSheetPresentation()
        }
        .sheet(isPresented: $isSleepTimerSheetPresented) {
            PodcastSleepTimerSheet()
                .environmentObject(playback)
                .environmentObject(lookStore)
                .astralMediumLargeSheetPresentation()
        }
        .sheet(isPresented: $isEpisodeNotesSheetPresented) {
            PodcastEpisodeNotesSheet(track: track, details: episodeDetails)
                .environmentObject(playback)
                .environmentObject(lookStore)
                .astralMediumLargeSheetPresentation()
        }
    }

    private var sideBySideLayout: some View {
        GeometryReader { geometry in
            let availableWidth = max(0, geometry.size.width - 60)
            let availableHeight = max(0, geometry.size.height - 24)
            let gap: CGFloat = 40
            let paneWidth = min(max((availableWidth - gap) / 2, 0), 520)
            let artworkSide = max(160, min(paneWidth, availableHeight - 24, 420))

            HStack(alignment: .center, spacing: gap) {
                AstralArtworkView(
                    url: track.artworkURL,
                    accentHex: track.accentHex,
                    fallbackSystemImage: "mic.fill",
                    cornerRadius: usesGlassPills ? 20 : tokens.cardCornerRadius,
                    iconFontSize: 64,
                    showsHairline: true
                )
                .aspectRatio(1, contentMode: .fit)
                .frame(width: artworkSide, height: artworkSide)
                .frame(width: paneWidth, alignment: .center)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: tokens.spacingMedium) {
                        Spacer(minLength: 0)

                        podcastShowHeader

                        podcastMetadataRow

                        podcastScrubber

                        podcastTransportRow

                        podcastUtilityRow

                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: availableHeight)
                }
                .frame(width: paneWidth)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .padding(.horizontal, 30)
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private var podcastShowHeader: some View {
        if let details = episodeDetails, let onOpenShow {
            Button {
                onOpenShow(details)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("PLAYING FROM SHOW")
                        .tracking(0.8)
                        .font(.caption2.weight(.bold))
                        .foregroundColor(tokens.secondaryText)

                    HStack(spacing: 4) {
                        Text(details.showName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(tokens.primaryText)
                            .lineLimit(1)

                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(tokens.secondaryText)
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Playing from show \(details.showName)")
            .accessibilityHint("Opens \(details.showName)")
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("PLAYING FROM SHOW")
                    .tracking(0.8)
                    .font(.caption2.weight(.bold))
                    .foregroundColor(tokens.secondaryText)

                Text(showName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(tokens.primaryText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Playing from show \(showName)")
        }
    }

    private var podcastMetadataRow: some View {
        HStack(alignment: .center, spacing: tokens.spacingMedium) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(track.title)
                        .font(.title3)
                        .astralTitleStyle(tokens: tokens)
                        .foregroundColor(tokens.primaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    if track.isExplicit {
                        Text("E")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(tokens.onAccent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(tokens.secondaryText)
                            )
                            .accessibilityLabel("Explicit")
                    }
                }

                Text(metadataCaption)
                    .font(.caption)
                    .foregroundColor(tokens.secondaryText)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 0)

            Button {
                playback.toggleSaveEpisode(track)
            } label: {
                Image(systemName: isSaved ? "star.fill" : "star")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(isSaved ? activeAccent : tokens.secondaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isSaved ? "Remove from Saved Episodes" : "Save Episode")
            .accessibilityHint("Toggles saved status for \(track.title)")
        }
    }

    private var podcastScrubber: some View {
        VStack(spacing: tokens.spacingSmall) {
            Slider(value: scrubberBinding, in: 0...max(playback.durationSeconds, 1))
                .tint(activeAccent)
                .disabled(playback.durationSeconds <= 0 || playback.isAdPlaying)
                .accessibilityLabel("Episode playback position")
                .accessibilityValue("\(elapsedLabel) elapsed, \(remainingAccessibleLabel) remaining")
                .accessibilityHint(playback.isAdPlaying ? "Disabled during an ad" : "Adjusts episode playback position")

            HStack {
                Text(elapsedLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundColor(tokens.secondaryText)
                    .accessibilityHidden(true)

                Spacer()

                Text(remainingLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundColor(tokens.secondaryText)
                    .accessibilityHidden(true)
            }
        }
    }

    private var podcastTransportRow: some View {
        HStack(spacing: tokens.spacingLarge) {
            Spacer(minLength: 0)

            Button {
                playback.skipBackward(seconds: 15)
            } label: {
                Image(systemName: "gobackward.15")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundColor(tokens.primaryText)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .disabled(playback.isAdPlaying)
            .opacity(playback.isAdPlaying ? 0.4 : 1)
            .accessibilityLabel("Skip backward 15 seconds")
            .accessibilityHint(playback.isAdPlaying ? "Disabled during an ad" : "Rewinds the episode by 15 seconds")

            Spacer(minLength: 0)

            Button {
                playback.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(activeAccent)
                        .frame(width: 64, height: 64)

                    if playback.isBuffering {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(tokens.onAccent)
                    } else {
                        Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundColor(tokens.onAccent)
                    }
                }
                .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .disabled(playback.isAdPlaying)
            .opacity(playback.isAdPlaying ? 0.4 : 1)
            .accessibilityLabel(playback.isBuffering ? "Buffering" : (playback.isPlaying ? "Pause" : "Play"))
            .accessibilityHint(playback.isAdPlaying ? "Disabled during an ad" : (playback.isPlaying ? "Pauses episode playback" : "Resumes episode playback"))

            Spacer(minLength: 0)

            Button {
                playback.skipForward(seconds: 15)
            } label: {
                Image(systemName: "goforward.15")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundColor(tokens.primaryText)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .disabled(playback.isAdPlaying)
            .opacity(playback.isAdPlaying ? 0.4 : 1)
            .accessibilityLabel("Skip forward 15 seconds")
            .accessibilityHint(playback.isAdPlaying ? "Disabled during an ad" : "Advances the episode by 15 seconds")

            Spacer(minLength: 0)
        }
    }

    private var podcastUtilityRow: some View {
        HStack(spacing: tokens.spacingSmall) {
            podcastUtilityButton(
                isHighlighted: playback.playbackSpeed != .x1_0,
                accessibilityLabel: "Playback speed, \(playback.playbackSpeed.accessibilityLabel)",
                accessibilityHint: "Opens playback speed options"
            ) {
                isSpeedSheetPresented = true
            } label: {
                Text(playback.playbackSpeed.shortLabel)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }

            podcastUtilityButton(
                isHighlighted: playback.sleepTimer.isActive,
                accessibilityLabel: playback.sleepTimer.isActive
                    ? "Sleep timer, \(playback.sleepTimer.title)"
                    : "Sleep timer, off",
                accessibilityHint: "Opens sleep timer options"
            ) {
                isSleepTimerSheetPresented = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "timer")
                        .font(.system(size: 16, weight: .semibold))
                        .accessibilityHidden(true)

                    if let badge = playback.sleepTimer.shortBadge {
                        Text(badge)
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                }
            }

            podcastUtilityButton(
                isHighlighted: false,
                accessibilityLabel: "Episode notes",
                accessibilityHint: "Opens episode notes and details"
            ) {
                isEpisodeNotesSheetPresented = true
            } label: {
                Image(systemName: "doc.text")
                    .font(.system(size: 16, weight: .semibold))
                    .accessibilityHidden(true)
            }

            podcastUtilityButton(
                isHighlighted: false,
                accessibilityLabel: "Queue",
                accessibilityHint: "Opens the playback queue"
            ) {
                onOpenQueue()
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 16, weight: .semibold))
                    .accessibilityHidden(true)
            }
        }
    }

    private func podcastUtilityButton<Label: View>(
        isHighlighted: Bool,
        accessibilityLabel: String,
        accessibilityHint: String,
        action: @escaping @MainActor () -> Void,
        @ViewBuilder label: () -> Label
    ) -> some View {
        Button {
            action()
        } label: {
            label()
                .foregroundColor(isHighlighted ? activeAccent : tokens.primaryText)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(
                    RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                        .fill(tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                        .stroke(isHighlighted ? activeAccent.opacity(0.65) : tokens.hairline, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(accessibilityHint)
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
    }
}
