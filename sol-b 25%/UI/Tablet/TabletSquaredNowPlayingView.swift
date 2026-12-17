// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI

// MARK: - Squared Tablet Player Panel Selection

enum SquaredTabletPlayerPanel: String, CaseIterable, Equatable, Hashable, Sendable {
    case cover
    case lyrics
    case queue

    var systemImage: String {
        switch self {
        case .cover:
            return "photo"
        case .lyrics:
            return "quote.bubble"
        case .queue:
            return "list.bullet"
        }
    }

    var accessibilityTitle: String {
        switch self {
        case .cover:
            return "Cover"
        case .lyrics:
            return "Lyrics"
        case .queue:
            return "Queue"
        }
    }
}

// MARK: - Top-Rounded Corner Shape (22 pt -> 0 pt Square Transition, iOS 15 Safe)

private struct SquaredTabletTopRoundedShape: Shape {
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

// MARK: - Squared Tablet Now Playing View

@MainActor
struct TabletSquaredNowPlayingView: View {
    private struct ReadingTimerKey: Equatable {
        let eligible: Bool
        let touchNonce: Int
        let trackID: String?
    }

    let openProgress: CGFloat
    let onDismiss: @MainActor () -> Void
    let onDragChanged: @MainActor (CGFloat) -> Void
    let onDragEnded: @MainActor (CGFloat, CGFloat) -> Void
    let onOpenShow: (@MainActor (PodcastEpisodeDetails) -> Void)?
    let customLyricsProvider: (any LyricsTimelineProviding)?

    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @StateObject private var lyricsController: TabletLyricsController

    @State private var selectedPanel: SquaredTabletPlayerPanel = .cover
    @State private var didUserExplicitlyPickLyrics: Bool = false
    @State private var isLyricsReadingMode: Bool = false
    @State private var lastChromeTouchNonce: Int = 0
    @State private var isPodcastSpeedSheetPresented: Bool = false
    @State private var isPodcastSleepSheetPresented: Bool = false
    @State private var isPodcastNotesSheetPresented: Bool = false

    @Namespace private var panelSelectorNamespace

    init(
        openProgress: CGFloat = 1.0,
        onDismiss: @escaping @MainActor () -> Void,
        onDragChanged: @escaping @MainActor (CGFloat) -> Void = { _ in },
        onDragEnded: @escaping @MainActor (CGFloat, CGFloat) -> Void = { _, _ in },
        onOpenShow: (@MainActor (PodcastEpisodeDetails) -> Void)? = nil,
        customLyricsProvider: (any LyricsTimelineProviding)? = nil
    ) {
        self.openProgress = openProgress
        self.onDismiss = onDismiss
        self.onDragChanged = onDragChanged
        self.onDragEnded = onDragEnded
        self.onOpenShow = onOpenShow
        self.customLyricsProvider = customLyricsProvider
        self._lyricsController = StateObject(
            wrappedValue: TabletLyricsController(provider: customLyricsProvider)
        )
    }

    // MARK: - Derived Tokens & State

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var activeAccentHex: UInt32 {
        playback.currentTrack?.accentHex ?? 0x7C5CE6
    }

    private var liftedAccent: Color {
        Color.liftedAccent(fromHex: activeAccentHex)
    }

    private var panelAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)
    }

    private var readingModeAnimation: Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.32)
    }

    private var clampedOpenProgress: CGFloat {
        min(max(openProgress, 0), 1)
    }

    private var transitionScale: CGFloat {
        reduceMotion ? 1.0 : (0.92 + (0.08 * clampedOpenProgress))
    }

    private var transitionTopCornerRadius: CGFloat {
        22.0 * (1.0 - clampedOpenProgress)
    }

    private var effectiveLandscapePanel: SquaredTabletPlayerPanel {
        if selectedPanel == .queue {
            return .queue
        }
        if selectedPanel == .lyrics && didUserExplicitlyPickLyrics {
            return .lyrics
        }
        if !didUserExplicitlyPickLyrics
            && !lyricsController.hasLoadedLyrics(for: playback)
            && !lyricsController.isLoading(for: playback) {
            return .queue
        }
        return .lyrics
    }

    private var effectiveDisplayedPanel: SquaredTabletPlayerPanel {
        tabletMetrics.isSquaredLandscape ? effectiveLandscapePanel : selectedPanel
    }

    private var isLyricsReadingEligible: Bool {
        clampedOpenProgress >= 0.99
            && effectiveDisplayedPanel == .lyrics
            && lyricsController.hasLoadedLyrics(for: playback)
            && playback.isPlaying
            && !playback.isAdPlaying
    }

    private var scrubberBinding: Binding<Double> {
        Binding(
            get: { playback.currentTimeSeconds },
            set: { newValue in
                registerOutsideInteraction()
                playback.seek(to: newValue)
            }
        )
    }

    private func registerOutsideInteraction() {
        if isLyricsReadingMode {
            setLyricsReadingMode(false)
        }
        lastChromeTouchNonce &+= 1
    }

    private func setLyricsReadingMode(_ enabled: Bool) {
        guard isLyricsReadingMode != enabled else { return }
        if let animation = readingModeAnimation {
            withAnimation(animation) {
                isLyricsReadingMode = enabled
            }
        } else {
            isLyricsReadingMode = enabled
        }
    }

    private func selectPanel(_ panel: SquaredTabletPlayerPanel) {
        registerOutsideInteraction()
        if panel == .lyrics {
            didUserExplicitlyPickLyrics = true
        } else if panel == .cover {
            didUserExplicitlyPickLyrics = false
        }
        if let animation = panelAnimation {
            withAnimation(animation) {
                selectedPanel = panel
            }
        } else {
            selectedPanel = panel
        }
    }

    private func promoteInitialCoverIfLandscape() {
        if tabletMetrics.isSquaredLandscape && selectedPanel == .cover {
            selectedPanel = .lyrics
        }
    }

    private func verticalDismissDragGesture() -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { value in
                guard abs(value.translation.height) > abs(value.translation.width) else { return }
                registerOutsideInteraction()
                onDragChanged(max(0, value.translation.height))
            }
            .onEnded { value in
                guard abs(value.translation.height) > abs(value.translation.width) else {
                    onDragEnded(0, 0)
                    return
                }
                onDragEnded(
                    max(0, value.translation.height),
                    max(0, value.predictedEndTranslation.height)
                )
            }
    }

    private func elapsedLabel(for track: TrackItem) -> String {
        track.isPodcastEpisode
            ? MockPodcastCatalog.formatElapsedTime(playback.currentTimeSeconds)
            : MockCatalog.formatTime(playback.currentTimeSeconds)
    }

    private func trailingTimeLabel(for track: TrackItem) -> String {
        track.isPodcastEpisode
            ? MockPodcastCatalog.formatRemainingTime(
                current: playback.currentTimeSeconds,
                duration: playback.durationSeconds
            )
            : MockCatalog.formatTime(playback.durationSeconds)
    }

    private func playbackSourceLabel(for track: TrackItem) -> String {
        if playback.isAdPlaying {
            return "Advertisement"
        }
        if track.isPodcastEpisode {
            return MockPodcastCatalog.episode(forTrackID: track.id)?.showName ?? track.artistName
        }
        let album = track.albumTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return album.isEmpty ? "Now Playing" : album
    }

    // MARK: - Body

    var body: some View {
        GeometryReader { geometry in
            let boxWidth = max(geometry.size.width, 0)
            let boxHeight = max(geometry.size.height, 0)
            let riseOffset: CGFloat = reduceMotion ? 0 : (boxHeight * 0.06 * (1.0 - clampedOpenProgress))

            ZStack {
                SquaredAmbientBackdropView(
                    artworkURL: playback.currentTrack?.artworkURL,
                    accentHex: activeAccentHex,
                    intensity: 1.0,
                    enableDrift: true
                )
                .ignoresSafeArea()

                Color.clear
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
                    .task(id: lyricsController.loadKey(for: playback)) {
                        await lyricsController.syncIfNeeded(for: playback)
                    }

                Color.clear
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
                    .task(
                        id: ReadingTimerKey(
                            eligible: isLyricsReadingEligible,
                            touchNonce: lastChromeTouchNonce,
                            trackID: playback.currentTrack?.id
                        )
                    ) {
                        if isLyricsReadingMode {
                            setLyricsReadingMode(false)
                        }
                        guard isLyricsReadingEligible else { return }
                        do {
                            try await Task.sleep(nanoseconds: 4_000_000_000)
                        } catch {
                            return
                        }
                        guard !Task.isCancelled, isLyricsReadingEligible else { return }
                        setLyricsReadingMode(true)
                    }

                if let track = playback.currentTrack {
                    if tabletMetrics.isSquaredLandscape {
                        landscapeLayout(track: track, boxWidth: boxWidth, boxHeight: boxHeight)
                    } else {
                        portraitLayout(track: track, boxWidth: boxWidth, boxHeight: boxHeight)
                    }
                } else {
                    emptyPlaybackLayout
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(SquaredTabletTopRoundedShape(cornerRadius: transitionTopCornerRadius))
            .scaleEffect(transitionScale, anchor: .bottom)
            .offset(y: riseOffset)
        }
        .onAppear {
            promoteInitialCoverIfLandscape()
        }
        .onChange(of: tabletMetrics.isSquaredLandscape) { isLandscape in
            if isLandscape && selectedPanel == .cover {
                selectedPanel = .lyrics
            }
            registerOutsideInteraction()
        }
        .sheet(isPresented: $isPodcastSpeedSheetPresented) {
            PodcastSpeedSheet()
                .environmentObject(playback)
                .environmentObject(lookStore)
                .astralMediumLargeSheetPresentation()
        }
        .sheet(isPresented: $isPodcastSleepSheetPresented) {
            PodcastSleepTimerSheet()
                .environmentObject(playback)
                .environmentObject(lookStore)
                .astralMediumLargeSheetPresentation()
        }
        .sheet(isPresented: $isPodcastNotesSheetPresented) {
            if let track = playback.currentTrack {
                PodcastEpisodeNotesSheet(
                    track: track,
                    details: MockPodcastCatalog.episode(forTrackID: track.id)
                )
                .environmentObject(playback)
                .environmentObject(lookStore)
                .astralMediumLargeSheetPresentation()
            }
        }
    }

    // MARK: - Portrait Layout

    private func portraitLayout(
        track: TrackItem,
        boxWidth: CGFloat,
        boxHeight: CGFloat
    ) -> some View {
        let availableWidth = max(0, boxWidth - 40)
        let stageSpacing: CGFloat = selectedPanel == .cover ? 20 : 12

        return VStack(spacing: 0) {
            squaredTopBar(track: track)
                .padding(.top, 4)

            portraitStage(track: track)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, 8)

            Spacer()
                .frame(height: stageSpacing)

            if isLyricsReadingMode {
                portraitReadingModeFooter(track: track)
                    .padding(.bottom, 12)
                    .transition(.opacity)
            } else {
                portraitFullLowerGroup(track: track, availableWidth: availableWidth)
                    .padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func portraitStage(track: TrackItem) -> some View {
        switch selectedPanel {
        case .cover:
            GeometryReader { stageGeometry in
                let maxSide = max(
                    140,
                    min(
                        stageGeometry.size.width,
                        stageGeometry.size.height,
                        dynamicTypeSize.isAccessibilitySize ? 220 : 520
                    )
                )

                AstralArtworkView(
                    url: track.artworkURL,
                    accentHex: track.accentHex,
                    fallbackSystemImage: track.isPodcastEpisode ? "mic.fill" : "music.note",
                    cornerRadius: 20,
                    iconFontSize: 64,
                    showsHairline: true
                )
                .aspectRatio(1, contentMode: .fit)
                .frame(width: maxSide, height: maxSide)
                .shadow(color: Color.black.opacity(0.45), radius: 24, x: 0, y: 12)
                .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .onTapGesture {
                    registerOutsideInteraction()
                }
                .gesture(verticalDismissDragGesture())
                .frame(
                    width: stageGeometry.size.width,
                    height: stageGeometry.size.height,
                    alignment: .center
                )
            }

        case .lyrics:
            // Touching lyrics intentionally does NOT exit reading mode.
            TabletLyricsView(
                controller: lyricsController,
                style: .squaredStage,
                onUserInteraction: nil
            )

        case .queue:
            TabletQueueView(
                style: .squaredStage,
                onUserInteraction: { registerOutsideInteraction() }
            )
        }
    }

    private func portraitFullLowerGroup(
        track: TrackItem,
        availableWidth: CGFloat
    ) -> some View {
        let isPodcast = track.isPodcastEpisode

        return VStack(spacing: 12) {
            if selectedPanel == .cover {
                Group {
                    if isPodcast {
                        podcastUprightPillsRow
                    } else {
                        Color.clear
                            .accessibilityHidden(true)
                    }
                }
                .frame(height: 54)
            }

            portraitMetadataRow(track: track)

            scrubberSection(track: track)

            portraitTransportRow(isPodcast: isPodcast)

            panelSelectorCapsule(
                panels: [.cover, .lyrics, .queue],
                activePanel: selectedPanel
            )
            .frame(width: max(0, availableWidth * 0.84), height: 42)
            .padding(.top, 14)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(
            TapGesture().onEnded {
                registerOutsideInteraction()
            }
        )
    }

    private func portraitReadingModeFooter(track: TrackItem) -> some View {
        let isPodcast = track.isPodcastEpisode

        return VStack(spacing: 10) {
            Button {
                registerOutsideInteraction()
            } label: {
                VStack(spacing: 2) {
                    Text(track.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(tokens.primaryText)
                        .lineLimit(1)

                    Text(playback.isAdPlaying ? "Advertisement" : track.artistName)
                        .font(.caption)
                        .foregroundColor(tokens.secondaryText)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                playback.isAdPlaying
                    ? "\(track.title), Advertisement"
                    : "\(track.title) by \(track.artistName)"
            )
            .accessibilityHint("Restores full player controls")

            HStack(spacing: 28) {
                Spacer(minLength: 0)

                compactTransportPreviousButton(isPodcast: isPodcast, size: 40)

                compactTransportPlayPauseButton(size: 50)

                compactTransportNextButton(isPodcast: isPodcast, size: 40)

                Spacer(minLength: 0)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .background {
            glassCapsuleFill(cornerRadius: 22)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(tokens.hairline, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .simultaneousGesture(
            TapGesture().onEnded {
                registerOutsideInteraction()
            }
        )
        .accessibilityHint("Tap to restore full player controls")
    }

    private func portraitMetadataRow(track: TrackItem) -> some View {
        let isPodcast = track.isPodcastEpisode
        let isSavedOrLiked = isPodcast ? playback.isEpisodeSaved(track) : playback.isCurrentTrackLiked

        return HStack(alignment: .center, spacing: tokens.spacingMedium) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(track.title)
                        .font(.title3)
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
                            .background(Capsule().fill(liftedAccent))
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

            if isPodcast || playback.canToggleTrackLikes {
                let inProgress = !isPodcast && playback.isCurrentTrackLikeInProgress
                let unconfirmed = !isPodcast && playback.isCurrentTrackLikeUnconfirmed

                Button {
                    registerOutsideInteraction()
                    if isPodcast {
                        playback.toggleSaveEpisode(track)
                    } else {
                        playback.toggleLikeCurrentTrack()
                    }
                } label: {
                    Group {
                        if inProgress {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .controlSize(.small)
                                .tint(liftedAccent)
                        } else {
                            Image(
                                systemName: isPodcast
                                    ? (isSavedOrLiked ? "star.fill" : "star")
                                    : (unconfirmed ? "arrow.clockwise.circle" : (isSavedOrLiked ? "heart.fill" : "heart"))
                            )
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundColor((isSavedOrLiked || unconfirmed) ? liftedAccent : tokens.secondaryText)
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
                    isPodcast
                        ? (isSavedOrLiked ? "Remove from Saved Episodes" : "Save Episode")
                        : (inProgress
                            ? "Updating Liked Songs"
                            : (unconfirmed
                                ? "Refresh liked status for \(track.title)"
                                : (isSavedOrLiked ? "Remove from Liked Songs" : "Add to Liked Songs")))
                )
            }
        }
    }

    private func portraitTransportRow(isPodcast: Bool) -> some View {
        HStack(spacing: 24) {
            Spacer(minLength: 0)

            Button {
                registerOutsideInteraction()
                if isPodcast {
                    playback.skipBackward(seconds: 15)
                } else {
                    playback.previousTrack()
                }
            } label: {
                Image(systemName: isPodcast ? "gobackward.15" : "backward.fill")
                    .font(.system(size: isPodcast ? 28 : 26, weight: .semibold))
                    .foregroundColor(tokens.primaryText)
                    .frame(width: 62, height: 62)
                    .contentShape(Circle())
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .disabled(playback.isAdPlaying)
            .opacity(playback.isAdPlaying ? 0.4 : 1)
            .accessibilityLabel(isPodcast ? "Skip backward 15 seconds" : "Previous track")
            .accessibilityHint(playback.isAdPlaying ? "Disabled during an ad" : (isPodcast ? "Rewinds by 15 seconds" : "Plays the previous track or restarts the current track"))

            Button {
                registerOutsideInteraction()
                playback.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(liftedAccent)
                        .frame(width: 76, height: 76)

                    if playback.isBuffering {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(tokens.onAccent)
                    } else {
                        Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundColor(tokens.onAccent)
                    }
                }
                .shadow(color: liftedAccent.opacity(0.36), radius: 16, x: 0, y: 8)
                .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .disabled(playback.isAdPlaying)
            .opacity(playback.isAdPlaying ? 0.4 : 1)
            .accessibilityLabel(playback.isBuffering ? "Buffering" : (playback.isPlaying ? "Pause" : "Play"))
            .accessibilityHint(playback.isAdPlaying ? "Disabled during an ad" : (playback.isPlaying ? "Pauses playback" : "Resumes playback"))

            Button {
                registerOutsideInteraction()
                if isPodcast {
                    playback.skipForward(seconds: 15)
                } else {
                    playback.nextTrack()
                }
            } label: {
                Image(systemName: isPodcast ? "goforward.15" : "forward.fill")
                    .font(.system(size: isPodcast ? 28 : 26, weight: .semibold))
                    .foregroundColor(tokens.primaryText)
                    .frame(width: 62, height: 62)
                    .contentShape(Circle())
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .disabled(playback.isAdPlaying)
            .opacity(playback.isAdPlaying ? 0.4 : 1)
            .accessibilityLabel(isPodcast ? "Skip forward 15 seconds" : "Next track")
            .accessibilityHint(playback.isAdPlaying ? "Disabled during an ad" : (isPodcast ? "Advances by 15 seconds" : "Skips to the next track"))

            Spacer(minLength: 0)
        }
    }

    // MARK: - Landscape Layout (0.85 : 1.4 Song Card + Right Stage)

    private func landscapeLayout(
        track: TrackItem,
        boxWidth: CGFloat,
        boxHeight: CGFloat
    ) -> some View {
        let usable = max(0, boxWidth - 40 - TabletWindowMetrics.squaredLandscapePaneGap)
        let totalWeight = TabletWindowMetrics.squaredLandscapeLeftWeight + TabletWindowMetrics.squaredLandscapeRightWeight
        let leftWidth = usable * (TabletWindowMetrics.squaredLandscapeLeftWeight / totalWeight)
        let rightWidth = usable * (TabletWindowMetrics.squaredLandscapeRightWeight / totalWeight)
        let resolvedPanel = effectiveLandscapePanel

        return HStack(alignment: .top, spacing: TabletWindowMetrics.squaredLandscapePaneGap) {
            landscapeLeftColumn(
                track: track,
                columnWidth: leftWidth,
                boxHeight: boxHeight
            )

            landscapeRightColumn(
                resolvedPanel: resolvedPanel,
                columnWidth: rightWidth
            )
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func landscapeLeftColumn(
        track: TrackItem,
        columnWidth: CGFloat,
        boxHeight: CGFloat
    ) -> some View {
        let isPodcast = track.isPodcastEpisode
        let isSavedOrLiked = isPodcast ? playback.isEpisodeSaved(track) : playback.isCurrentTrackLiked
        let sleeveSide = max(
            140,
            min(
                columnWidth,
                max(boxHeight - (isPodcast ? 280 : 240), 160),
                420
            )
        )
        let isCompactSleeve = sleeveSide < TabletWindowMetrics.squaredSleeveCompactThreshold

        return VStack(spacing: 0) {
            squaredTopBar(track: track)
                .padding(.top, 4)

            Spacer(minLength: 8)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 12) {
                    // Song Card Sleeve (18 pt corners + 42% bottom dark gradient + overlaid transport).
                    // Android v1.1.13 `SquaredPlayerScreen.kt:2963-3045`: shuffle and repeat flank
                    // the transport over the sleeve when width >= 276 pt, and move below it when narrower.
                    ZStack(alignment: .bottom) {
                        if isPodcast {
                            AstralArtworkView(
                                url: track.artworkURL,
                                accentHex: track.accentHex,
                                fallbackSystemImage: "mic.fill",
                                cornerRadius: 18,
                                iconFontSize: 56,
                                showsHairline: false
                            )
                            .frame(width: sleeveSide, height: sleeveSide)
                        } else {
                            Button {
                                selectPanel(.lyrics)
                            } label: {
                                AstralArtworkView(
                                    url: track.artworkURL,
                                    accentHex: track.accentHex,
                                    fallbackSystemImage: "music.note",
                                    cornerRadius: 18,
                                    iconFontSize: 56,
                                    showsHairline: false
                                )
                                .frame(width: sleeveSide, height: sleeveSide)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Show lyrics for \(track.title)")
                            .accessibilityHint("Switches the right panel to lyrics")
                        }

                        LinearGradient(
                            colors: [
                                Color.clear,
                                Color.black.opacity(0.60)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: sleeveSide * 0.42)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)

                        if !isPodcast && !isCompactSleeve {
                            HStack(spacing: 8) {
                                squaredSleeveShuffleButton

                                compactTransportPreviousButton(isPodcast: false, size: 40)

                                compactTransportPlayPauseButton(size: 52)

                                compactTransportNextButton(isPodcast: false, size: 40)

                                squaredSleeveRepeatButton
                            }
                            .padding(.bottom, 12)
                        } else {
                            HStack(spacing: sleeveSide < 180 ? 8 : 16) {
                                compactTransportPreviousButton(isPodcast: isPodcast, size: 40)

                                compactTransportPlayPauseButton(size: 52)

                                compactTransportNextButton(isPodcast: isPodcast, size: 40)
                            }
                            .padding(.bottom, 12)
                        }
                    }
                    .frame(width: sleeveSide, height: sleeveSide)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(tokens.hairline, lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.42), radius: 18, x: 0, y: 10)

                    if !isPodcast && isCompactSleeve {
                        HStack(spacing: 24) {
                            squaredSleeveShuffleButton
                            squaredSleeveRepeatButton
                        }
                    }

                    // Scrubber + Times capped at 420 pt
                    scrubberSection(track: track)
                        .frame(maxWidth: TabletWindowMetrics.squaredLandscapeScrubberMaxWidth)

                    // Centered Track Title & Artist + Like/Save
                    VStack(spacing: 4) {
                        HStack(spacing: 6) {
                            Text(track.title)
                                .font(.headline)
                                .astralTitleStyle(tokens: tokens)
                                .foregroundColor(tokens.primaryText)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                .multilineTextAlignment(.center)

                            if isPodcast || playback.canToggleTrackLikes {
                                let inProgress = !isPodcast && playback.isCurrentTrackLikeInProgress
                                let unconfirmed = !isPodcast && playback.isCurrentTrackLikeUnconfirmed

                                Button {
                                    registerOutsideInteraction()
                                    if isPodcast {
                                        playback.toggleSaveEpisode(track)
                                    } else {
                                        playback.toggleLikeCurrentTrack()
                                    }
                                } label: {
                                    Group {
                                        if inProgress {
                                            ProgressView()
                                                .progressViewStyle(.circular)
                                                .controlSize(.small)
                                                .tint(liftedAccent)
                                        } else {
                                            Image(
                                                systemName: isPodcast
                                                    ? (isSavedOrLiked ? "star.fill" : "star")
                                                    : (unconfirmed ? "arrow.clockwise.circle" : (isSavedOrLiked ? "heart.fill" : "heart"))
                                            )
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundColor((isSavedOrLiked || unconfirmed) ? liftedAccent : tokens.secondaryText)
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
                                    isPodcast
                                        ? (isSavedOrLiked ? "Remove from Saved Episodes" : "Save Episode")
                                        : (inProgress
                                            ? "Updating Liked Songs"
                                            : (unconfirmed
                                                ? "Refresh liked status for \(track.title)"
                                                : (isSavedOrLiked ? "Remove from Liked Songs" : "Add to Liked Songs")))
                                )
                            }
                        }

                        Text(playback.isAdPlaying ? "Advertisement" : track.artistName)
                            .font(.subheadline)
                            .foregroundColor(tokens.secondaryText)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: TabletWindowMetrics.squaredLandscapeScrubberMaxWidth)

                    if isPodcast {
                        podcastUprightPillsRow
                            .frame(maxWidth: TabletWindowMetrics.squaredLandscapeScrubberMaxWidth)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }

            Spacer(minLength: 12)
        }
        .frame(width: columnWidth)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .simultaneousGesture(
            TapGesture().onEnded {
                registerOutsideInteraction()
            }
        )
    }

    private func landscapeRightColumn(
        resolvedPanel: SquaredTabletPlayerPanel,
        columnWidth: CGFloat
    ) -> some View {
        let selectorWidth = min(columnWidth, min(max(columnWidth * 0.68, 160), 280))

        return VStack(spacing: 0) {
            Group {
                switch resolvedPanel {
                case .queue:
                    TabletQueueView(
                        style: .squaredStage,
                        onUserInteraction: { registerOutsideInteraction() }
                    )
                case .lyrics, .cover:
                    // Touching lyrics intentionally does NOT exit reading mode.
                    TabletLyricsView(
                        controller: lyricsController,
                        style: .squaredStage,
                        onUserInteraction: nil
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, 8)

            if !isLyricsReadingMode {
                Spacer()
                    .frame(height: 8)

                // Landscape selector omits Cover (Lyrics, Queue only)
                panelSelectorCapsule(
                    panels: [.lyrics, .queue],
                    activePanel: resolvedPanel
                )
                .frame(width: selectorWidth, height: 42)
                .padding(.bottom, 12)
                .transition(.opacity)
            } else {
                Spacer()
                    .frame(height: 12)
            }
        }
        .frame(width: columnWidth)
        .frame(maxHeight: .infinity)
    }

    // MARK: - Top Bar

    private func squaredTopBar(track: TrackItem) -> some View {
        let isPodcast = track.isPodcastEpisode
        let episodeDetails = isPodcast ? MockPodcastCatalog.episode(forTrackID: track.id) : nil

        return HStack(spacing: tokens.spacingSmall) {
            Button {
                registerOutsideInteraction()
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

            if let details = episodeDetails, let onOpenShow {
                Button {
                    registerOutsideInteraction()
                    onOpenShow(details)
                } label: {
                    HStack(spacing: 4) {
                        Text(details.showName)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(tokens.primaryText)
                            .lineLimit(1)

                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(tokens.secondaryText)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Playing from show \(details.showName)")
                .accessibilityHint("Opens \(details.showName)")
            } else {
                Text(playbackSourceLabel(for: track))
                    .font(.caption.weight(.semibold))
                    .foregroundColor(tokens.secondaryText)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
            }

            Spacer(minLength: 0)

            if isPodcast {
                Button {
                    registerOutsideInteraction()
                    isPodcastNotesSheetPresented = true
                } label: {
                    Image(systemName: "doc.text")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(tokens.primaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Episode notes")
                .accessibilityHint("Opens episode notes and details")
            } else {
                Color.clear
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(verticalDismissDragGesture())
    }

    // MARK: - Scrubber & Compact Transport Controls

    private func scrubberSection(track: TrackItem) -> some View {
        VStack(spacing: 4) {
            Slider(value: scrubberBinding, in: 0...max(playback.durationSeconds, 1))
                .tint(liftedAccent)
                .disabled(playback.durationSeconds <= 0 || playback.isAdPlaying)
                .accessibilityLabel(track.isPodcastEpisode ? "Episode playback position" : "Playback position")
                .accessibilityValue(
                    "\(elapsedLabel(for: track)) of \(MockCatalog.formatTime(playback.durationSeconds))"
                )
                .accessibilityHint(playback.isAdPlaying ? "Disabled during an ad" : "Adjusts playback position")

            HStack {
                Text(elapsedLabel(for: track))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(tokens.secondaryText)
                    .accessibilityHidden(true)

                Spacer()

                Text(trailingTimeLabel(for: track))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(tokens.secondaryText)
                    .accessibilityHidden(true)
            }
        }
    }

    private func compactTransportPreviousButton(isPodcast: Bool, size: CGFloat) -> some View {
        Button {
            registerOutsideInteraction()
            if isPodcast {
                playback.skipBackward(seconds: 15)
            } else {
                playback.previousTrack()
            }
        } label: {
            Image(systemName: isPodcast ? "gobackward.15" : "backward.fill")
                .font(.system(size: isPodcast ? 20 : 18, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: size, height: size)
                .background(
                    Circle()
                        .fill(Color.black.opacity(reduceTransparency ? 0.65 : 0.34))
                )
                .contentShape(Circle())
                .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .disabled(playback.isAdPlaying)
        .opacity(playback.isAdPlaying ? 0.4 : 1)
        .accessibilityLabel(isPodcast ? "Skip backward 15 seconds" : "Previous track")
    }

    private func compactTransportPlayPauseButton(size: CGFloat) -> some View {
        Button {
            registerOutsideInteraction()
            playback.togglePlayPause()
        } label: {
            ZStack {
                Circle()
                    .fill(liftedAccent)
                    .frame(width: size, height: size)

                if playback.isBuffering {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(tokens.onAccent)
                } else {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: size * 0.42, weight: .bold))
                        .foregroundColor(tokens.onAccent)
                }
            }
            .shadow(color: Color.black.opacity(0.32), radius: 10, x: 0, y: 4)
            .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .disabled(playback.isAdPlaying)
        .opacity(playback.isAdPlaying ? 0.4 : 1)
        .accessibilityLabel(playback.isBuffering ? "Buffering" : (playback.isPlaying ? "Pause" : "Play"))
    }

    private func compactTransportNextButton(isPodcast: Bool, size: CGFloat) -> some View {
        Button {
            registerOutsideInteraction()
            if isPodcast {
                playback.skipForward(seconds: 15)
            } else {
                playback.nextTrack()
            }
        } label: {
            Image(systemName: isPodcast ? "goforward.15" : "forward.fill")
                .font(.system(size: isPodcast ? 20 : 18, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: size, height: size)
                .background(
                    Circle()
                        .fill(Color.black.opacity(reduceTransparency ? 0.65 : 0.34))
                )
                .contentShape(Circle())
                .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .disabled(playback.isAdPlaying)
        .opacity(playback.isAdPlaying ? 0.4 : 1)
        .accessibilityLabel(isPodcast ? "Skip forward 15 seconds" : "Next track")
    }

    /// Shuffle disc matching Android `CardToggle` (`SquaredPlayerScreen.kt:3103-3148`).
    /// Note: Spotify playlist/Liked Songs Smart Shuffle long-press will attach here once Core
    /// exposes live queue shuffle and Smart Shuffle APIs.
    private var squaredSleeveShuffleButton: some View {
        let isDisabled = !playback.supportsShuffleRepeat || playback.isAdPlaying
        let hint: String = {
            if playback.isAdPlaying {
                return "Disabled during an ad"
            }
            return playback.supportsShuffleRepeat
                ? "Toggles shuffle playback"
                : "Not available during live playback"
        }()

        return squaredSleeveToggleButton(
            systemImage: "shuffle",
            isActive: playback.isShuffled,
            isDisabled: isDisabled,
            accessibilityLabel: playback.isShuffled ? "Shuffle on" : "Shuffle off",
            accessibilityValue: playback.isShuffled ? "On" : "Off",
            accessibilityHint: playback.supportsSmartShuffle
                ? "Toggles shuffle playback. Long press for Smart Shuffle."
                : hint
        ) {
            registerOutsideInteraction()
            playback.toggleShuffle()
        }
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.5)
                .onEnded { _ in
                    guard playback.supportsSmartShuffle, !isDisabled else { return }
                    registerOutsideInteraction()
                    playback.toggleSmartShuffle()
                }
        )
    }

    /// Repeat disc matching Android `CardToggle` (`SquaredPlayerScreen.kt:3018-3023,3103-3148`).
    private var squaredSleeveRepeatButton: some View {
        let isRepeatActive = playback.repeatMode != .off
        let isDisabled = !playback.supportsShuffleRepeat || playback.isAdPlaying
        let hint: String = {
            if playback.isAdPlaying {
                return "Disabled during an ad"
            }
            return playback.supportsShuffleRepeat
                ? "Cycles repeat mode"
                : "Not available during live playback"
        }()

        return squaredSleeveToggleButton(
            systemImage: playback.repeatMode.systemImage,
            isActive: isRepeatActive,
            isDisabled: isDisabled,
            accessibilityLabel: playback.repeatMode.accessibilityLabel,
            accessibilityValue: isRepeatActive ? "On" : "Off",
            accessibilityHint: hint
        ) {
            registerOutsideInteraction()
            playback.cycleRepeatMode()
        }
    }

    private func squaredSleeveToggleButton(
        systemImage: String,
        isActive: Bool,
        isDisabled: Bool,
        accessibilityLabel: String,
        accessibilityValue: String,
        accessibilityHint: String,
        action: @escaping @MainActor () -> Void
    ) -> some View {
        Button {
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(isActive ? .black : .white)
                .frame(width: 48, height: 48)
                .background(
                    Circle()
                        .fill(
                            isActive
                                ? Color.white.opacity(0.92)
                                : Color.black.opacity(reduceTransparency ? 0.65 : 0.35)
                        )
                )
                .contentShape(Circle())
                .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.4 : 1)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(accessibilityValue)
        .accessibilityHint(accessibilityHint)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    // MARK: - Podcast Upright Controls

    private var podcastUprightPillsRow: some View {
        HStack(spacing: tokens.spacingSmall) {
            squaredGlassPillButton(
                isHighlighted: playback.playbackSpeed != .x1_0,
                accessibilityLabel: "Playback speed, \(playback.playbackSpeed.accessibilityLabel)",
                accessibilityHint: "Opens playback speed options"
            ) {
                registerOutsideInteraction()
                isPodcastSpeedSheetPresented = true
            } label: {
                Text(playback.playbackSpeed.shortLabel)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
            }

            squaredGlassPillButton(
                isHighlighted: playback.sleepTimer.isActive,
                accessibilityLabel: playback.sleepTimer.isActive
                    ? "Sleep timer, \(playback.sleepTimer.title)"
                    : "Sleep timer, off",
                accessibilityHint: "Opens sleep timer options"
            ) {
                registerOutsideInteraction()
                isPodcastSleepSheetPresented = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "timer")
                        .font(.system(size: 14, weight: .semibold))
                        .accessibilityHidden(true)

                    if let badge = playback.sleepTimer.shortBadge {
                        Text(badge)
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .lineLimit(1)
                    }
                }
            }

            squaredGlassPillButton(
                isHighlighted: false,
                accessibilityLabel: "Episode notes",
                accessibilityHint: "Opens episode notes and details"
            ) {
                registerOutsideInteraction()
                isPodcastNotesSheetPresented = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 14, weight: .semibold))
                        .accessibilityHidden(true)

                    if !dynamicTypeSize.isAccessibilitySize {
                        Text("Notes")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                }
            }
        }
    }

    private func squaredGlassPillButton<Label: View>(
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
                .foregroundColor(isHighlighted ? liftedAccent : tokens.primaryText)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background {
                    glassCapsuleFill(cornerRadius: 22)
                }
                .overlay(
                    Capsule()
                        .stroke(isHighlighted ? liftedAccent.opacity(0.65) : tokens.hairline, lineWidth: 1)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(accessibilityHint)
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
    }

    // MARK: - 42 pt Icon-Only Glass Panel Selector Capsule

    private func panelSelectorCapsule(
        panels: [SquaredTabletPlayerPanel],
        activePanel: SquaredTabletPlayerPanel
    ) -> some View {
        HStack(spacing: 4) {
            ForEach(panels, id: \.self) { panel in
                let isSelected = (activePanel == panel)

                Button {
                    selectPanel(panel)
                } label: {
                    Image(systemName: panel.systemImage)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(isSelected ? tokens.primaryText : tokens.secondaryText)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            if isSelected {
                                activePanelPuck
                            }
                        }
                        .contentShape(Capsule())
                        .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(panel.accessibilityTitle)
                .accessibilityHint("Shows the \(panel.accessibilityTitle.lowercased()) panel")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background {
            glassCapsuleFill(cornerRadius: 21)
        }
        .overlay(
            Capsule()
                .stroke(tokens.hairline, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.28), radius: 12, x: 0, y: 6)
    }

    @ViewBuilder
    private var activePanelPuck: some View {
        let puck = Capsule()
            .fill(
                reduceTransparency
                    ? tokens.resolvedElevatedSurface(reduceTransparency: true)
                    : Color.white.opacity(0.18)
            )
            .overlay(
                Capsule()
                    .stroke(Color.white.opacity(0.22), lineWidth: 1)
            )

        if reduceMotion {
            puck
        } else {
            puck.matchedGeometryEffect(id: "squaredTabletPanelSelectorPuck", in: panelSelectorNamespace)
        }
    }

    @ViewBuilder
    private func glassCapsuleFill(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if reduceTransparency {
            shape
                .fill(tokens.resolvedChromeSurface(reduceTransparency: true))
        } else {
            ZStack {
                shape
                    .fill(.ultraThinMaterial)

                shape
                    .fill(Color(hex: 0x161822, alpha: 0.48))
            }
        }
    }

    // MARK: - Empty Playback Layout

    private var emptyPlaybackLayout: some View {
        VStack(spacing: tokens.spacingMedium) {
            HStack {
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

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)

            Spacer(minLength: 0)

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
                .padding(.horizontal, 32)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
