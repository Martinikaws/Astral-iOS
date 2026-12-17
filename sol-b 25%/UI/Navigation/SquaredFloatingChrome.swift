// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI

enum SquaredPlayerStage: Int, Equatable, Hashable {
    case collapsed = 0
    case peek = 1
    case expanded = 2
}

private struct TopRoundedSheetShape: Shape {
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let radius = min(cornerRadius, min(rect.width, rect.height) * 0.5)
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

@MainActor
struct SquaredFloatingTabBar: View {
    let selectedTab: AppTab
    let onSelectTab: @MainActor (AppTab) -> Void

    @EnvironmentObject private var lookStore: LookStore
    @EnvironmentObject private var storage: AppStorageStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @Namespace private var tabNamespace

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(AppTab.visibleTabs(modulesEnabled: storage.settings.modulesTabEnabled), id: \.self) { tab in
                tabButton(for: tab)
            }
        }
        .padding(5)
        .background {
            ZStack {
                if reduceTransparency {
                    Capsule()
                        .fill(tokens.resolvedChromeSurface(reduceTransparency: true))
                } else {
                    Capsule()
                        .fill(.ultraThinMaterial)

                    Capsule()
                        .fill(Color(hex: 0x161822, alpha: 0.48))
                }
            }
        }
        .overlay(
            Capsule()
                .stroke(tokens.hairline, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.36), radius: 16, x: 0, y: 8)
    }

    private func tabButton(for tab: AppTab) -> some View {
        let isSelected = selectedTab == tab

        return Button {
            onSelectTab(tab)
        } label: {
            VStack(spacing: 3) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 17, weight: .semibold))
                    .accessibilityHidden(true)

                Text(tab.title)
                    .font(.caption2.weight(isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .foregroundColor(isSelected ? tokens.primaryText : tokens.secondaryText)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 48)
            .background {
                if isSelected {
                    activePuck
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityHint(isSelected ? "Current tab. Tap to return to top." : "Switches to the \(tab.title) tab")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var activePuck: some View {
        let puck = Capsule()
            .fill(reduceTransparency ? tokens.resolvedElevatedSurface(reduceTransparency: true) : Color.white.opacity(0.16))
            .overlay(
                Capsule()
                    .stroke(Color.white.opacity(0.22), lineWidth: 1)
            )

        if reduceMotion {
            puck
        } else {
            puck.matchedGeometryEffect(id: "squaredActiveTabPuck", in: tabNamespace)
        }
    }
}

@MainActor
struct SquaredFloatingMiniPlayer: View {
    let track: TrackItem
    let onTapExpand: @MainActor () -> Void
    let onTapQueue: (@MainActor () -> Void)?
    let onDragChanged: @MainActor (CGFloat) -> Void
    let onDragEnded: @MainActor (CGFloat, CGFloat) -> Void

    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(
        track: TrackItem,
        onTapExpand: @escaping @MainActor () -> Void,
        onTapQueue: (@MainActor () -> Void)? = nil,
        onDragChanged: @escaping @MainActor (CGFloat) -> Void = { _ in },
        onDragEnded: @escaping @MainActor (CGFloat, CGFloat) -> Void = { _, _ in }
    ) {
        self.track = track
        self.onTapExpand = onTapExpand
        self.onTapQueue = onTapQueue
        self.onDragChanged = onDragChanged
        self.onDragEnded = onDragEnded
    }

    private var isIdleQueue: Bool { playback.currentTrack == nil }

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var liftedAccent: Color {
        Color.liftedAccent(fromHex: track.accentHex)
    }

    private var progressFraction: Double {
        guard !isIdleQueue else { return 0 }
        let total = max(playback.durationSeconds, 1)
        return min(max(playback.currentTimeSeconds / total, 0), 1)
    }

    var body: some View {
        VStack(spacing: 0) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                    trackInfoButton

                    HStack(spacing: tokens.spacingSmall) {
                        Spacer(minLength: 0)
                        transportControls
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            } else {
                HStack(spacing: tokens.spacingSmall) {
                    trackInfoButton
                    transportControls
                }
                .padding(.leading, 10)
                .padding(.trailing, 4)
                .padding(.vertical, 7)
            }

            progressBar
        }
        .background {
            ZStack {
                if reduceTransparency {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(tokens.resolvedChromeSurface(reduceTransparency: true))
                } else {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(.ultraThinMaterial)

                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(Color(hex: 0x161822, alpha: 0.45))

                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(liftedAccent.opacity(0.08))
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(tokens.hairline, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.32), radius: 14, x: 0, y: 6)
        .simultaneousGesture(
            DragGesture(minimumDistance: 14, coordinateSpace: .global)
                .onChanged { value in
                    guard abs(value.translation.height) > abs(value.translation.width) else { return }
                    onDragChanged(value.translation.height)
                }
                .onEnded { value in
                    guard abs(value.translation.height) > abs(value.translation.width) else {
                        onDragEnded(0, 0)
                        return
                    }
                    onDragEnded(value.translation.height, value.predictedEndTranslation.height)
                }
        )
    }

    private var trackInfoButton: some View {
        Button {
            onTapExpand()
        } label: {
            HStack(spacing: tokens.spacingSmall) {
                AstralArtworkView(
                    url: track.artworkURL,
                    accentHex: track.accentHex,
                    fallbackSystemImage: track.isPodcastEpisode ? "mic.fill" : "music.note",
                    cornerRadius: tokens.controlCornerRadius,
                    iconFontSize: 16,
                    showsHairline: true
                )
                .frame(width: 42, height: 42)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(track.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(tokens.primaryText)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)

                        if playback.isAdPlaying {
                            Text("Ad")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(tokens.onAccent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule()
                                        .fill(liftedAccent)
                                )
                        }
                    }

                    Text(
                        isIdleQueue
                            ? (playback.queue.count == 1 ? "1 song in queue" : "\(playback.queue.count) songs in queue")
                            : (playback.isAdPlaying ? "Advertisement" : track.artistName)
                    )
                    .font(.caption)
                    .foregroundColor(tokens.secondaryText)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            isIdleQueue
                ? "Queued: \(track.title), \(playback.queue.count) \(playback.queue.count == 1 ? "song" : "songs") in queue"
                : (playback.isAdPlaying
                    ? "Advertisement playing"
                    : "Now playing: \(track.title) by \(track.artistName)\(playback.isBuffering ? ", buffering" : "")")
        )
        .accessibilityHint(isIdleQueue ? "Opens the playback queue" : "Opens the compact player sheet. Drag up to expand.")
    }

    @ViewBuilder
    private var transportControls: some View {
        Button {
            playback.togglePlayPause()
        } label: {
            Group {
                if playback.isBuffering {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(tokens.primaryText)
                } else {
                    Image(systemName: (!isIdleQueue && playback.isPlaying) ? "pause.fill" : "play.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(tokens.primaryText)
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .disabled(playback.isAdPlaying)
        .opacity(playback.isAdPlaying ? 0.4 : 1)
        .accessibilityLabel(
            playback.isBuffering
                ? "Buffering"
                : ((!isIdleQueue && playback.isPlaying) ? "Pause" : (isIdleQueue ? "Play queue" : "Play"))
        )
        .accessibilityHint(
            playback.isAdPlaying
                ? "Playback controls are disabled during an ad"
                : ((!isIdleQueue && playback.isPlaying) ? "Pauses playback" : (isIdleQueue ? "Starts playing the queue" : "Resumes playback"))
        )

        if isIdleQueue {
            Button {
                (onTapQueue ?? onTapExpand)()
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(tokens.primaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Queue")
            .accessibilityHint("Opens the playback queue")
        } else if track.isPodcastEpisode {
            Button {
                playback.skipForward(seconds: 15)
            } label: {
                Image(systemName: "goforward.15")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(tokens.primaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .disabled(playback.isAdPlaying)
            .opacity(playback.isAdPlaying ? 0.4 : 1)
            .accessibilityLabel("Skip forward 15 seconds")
            .accessibilityHint(
                playback.isAdPlaying
                    ? "Disabled during an ad"
                    : "Advances the episode by 15 seconds"
            )
        } else {
            Button {
                playback.nextTrack()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(tokens.primaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .disabled(playback.isAdPlaying)
            .opacity(playback.isAdPlaying ? 0.4 : 1)
            .accessibilityLabel("Next track")
            .accessibilityHint(
                playback.isAdPlaying
                    ? "Disabled during an ad"
                    : "Skips to the next track in the queue"
            )
        }
    }

    private var progressBar: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Color.white.opacity(0.10))

                Rectangle()
                    .fill(liftedAccent)
                    .frame(width: max(0, geometry.size.width * CGFloat(progressFraction)))
            }
        }
        .frame(height: 2.5)
        .accessibilityHidden(true)
    }
}

@MainActor
struct SquaredPlayerOverlayView: View {
    @Binding var stage: SquaredPlayerStage

    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @EnvironmentObject private var storage: AppStorageStore
    @EnvironmentObject private var lyricTools: LyricToolsStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var dragTranslationY: CGFloat = 0
    @State private var isQueuePresented: Bool = false
    @State private var isLyricsPresented: Bool = false

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var stageAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86)
    }

    private var activeAccentHex: UInt32 {
        playback.currentTrack?.accentHex ?? 0x7C5CE6
    }

    private var liftedAccent: Color {
        Color.liftedAccent(fromHex: activeAccentHex)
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

    var body: some View {
        GeometryReader { geometry in
            let containerHeight = max(geometry.size.height, 1)
            let peekHeight = min(max(containerHeight * 0.56, 360), containerHeight * 0.72)
            let peekMaxHeight = dynamicTypeSize.isAccessibilitySize
                ? max(peekHeight, containerHeight * 0.88)
                : peekHeight

            ZStack(alignment: .bottom) {
                // Interactive scrim during collapsed upward drag or active peek stage
                if stage == .peek {
                    peekScrim(opacity: peekScrimOpacity)
                } else if stage == .collapsed && dragTranslationY < -8 {
                    let dragFraction = min(1.0, max(0.0, Double(-dragTranslationY) / 220.0))
                    Color.black
                        .opacity(dragFraction * (reduceTransparency ? 0.45 : 0.32))
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }

                // Floating glass chrome (mini-player pill + floating capsule tab bar)
                floatingChromeLayer
                    .opacity(floatingChromeOpacity)
                    .offset(y: floatingChromeOffset)
                    .allowsHitTesting(stage == .collapsed)
                    .accessibilityHidden(stage != .collapsed)

                // Mid-stage compact glass sheet (.peek)
                if stage == .peek {
                    peekSheetView(sheetHeight: peekHeight, maxHeight: peekMaxHeight)
                        .offset(y: peekSheetDragOffset)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .move(edge: .bottom).combined(with: .opacity)
                        )
                        .zIndex(2)
                }

                // Full-screen ambient artwork player (.expanded)
                if stage == .expanded {
                    expandedPlayerView(containerSize: geometry.size)
                        .offset(y: max(0, dragTranslationY))
                        .scaleEffect(expandedDragScale, anchor: .bottom)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .move(edge: .bottom).combined(with: .opacity)
                        )
                        .zIndex(3)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .onAppear {
            if router.isNowPlayingPresented && stage == .collapsed {
                stage = .expanded
            }
        }
        .onChange(of: router.isNowPlayingPresented) { isPresented in
            if isPresented && stage == .collapsed {
                setStage(.expanded)
            } else if !isPresented && stage != .collapsed {
                setStage(.collapsed)
            }
        }
        .onChange(of: stage) { newStage in
            let shouldBePresented = (newStage != .collapsed)
            if router.isNowPlayingPresented != shouldBePresented {
                router.isNowPlayingPresented = shouldBePresented
            }
        }
        .sheet(isPresented: $isQueuePresented) {
            NowPlayingQueueSheet()
                .environmentObject(playback)
                .environmentObject(lookStore)
                .astralMediumLargeSheetPresentation()
        }
        .sheet(isPresented: $isLyricsPresented) {
            NowPlayingLyricsSheet()
                .environmentObject(playback)
                .environmentObject(lookStore)
                .environmentObject(storage)
                .environmentObject(lyricTools)
                .astralMediumLargeSheetPresentation()
        }
    }

    // MARK: - Stage Transitions & Drag Math

    private var floatingChromeOpacity: Double {
        guard stage == .collapsed else { return 0 }
        if dragTranslationY < 0 {
            let fade = min(1.0, max(0.0, Double(-dragTranslationY) / 180.0))
            return max(0.15, 1.0 - fade * 0.85)
        }
        return 1.0
    }

    private var floatingChromeOffset: CGFloat {
        guard !reduceMotion else { return 0 }
        guard stage == .collapsed else { return 24 }
        if dragTranslationY < 0 {
            return max(-28, dragTranslationY * 0.22)
        }
        return 0
    }

    private var peekScrimOpacity: Double {
        let base: Double = reduceTransparency ? 0.65 : 0.48
        if dragTranslationY > 0 {
            let release = min(1.0, Double(dragTranslationY) / 260.0)
            return max(0.08, base * (1.0 - release))
        }
        return base
    }

    private var peekSheetDragOffset: CGFloat {
        if dragTranslationY < 0 {
            return max(-110, dragTranslationY * 0.55)
        }
        return max(0, dragTranslationY)
    }

    private var expandedDragScale: CGFloat {
        guard !reduceMotion, dragTranslationY > 0 else { return 1.0 }
        let shrink = min(0.04, (dragTranslationY / 600.0) * 0.04)
        return 1.0 - shrink
    }

    private func setStage(_ target: SquaredPlayerStage) {
        withAnimation(stageAnimation) {
            dragTranslationY = 0
            stage = target
        }
    }

    private func handleCollapsedDragChanged(_ translationY: CGFloat) {
        guard stage == .collapsed else { return }
        dragTranslationY = min(0, translationY)
    }

    private func handleCollapsedDragEnded(_ translationY: CGFloat, predictedEndY: CGFloat) {
        guard stage == .collapsed else { return }
        if translationY < -190 || predictedEndY < -250 {
            setStage(.expanded)
        } else if translationY < -44 || predictedEndY < -90 {
            setStage(.peek)
        } else {
            withAnimation(stageAnimation) {
                dragTranslationY = 0
            }
        }
    }

    private func handlePeekDragEnded(_ translationY: CGFloat, predictedEndY: CGFloat) {
        guard stage == .peek else { return }
        if translationY < -70 || predictedEndY < -140 {
            setStage(.expanded)
        } else if translationY > 80 || predictedEndY > 150 {
            setStage(.collapsed)
        } else {
            withAnimation(stageAnimation) {
                dragTranslationY = 0
            }
        }
    }

    private func handleExpandedDragEnded(_ translationY: CGFloat, predictedEndY: CGFloat) {
        guard stage == .expanded else { return }
        if translationY > 210 || predictedEndY > 290 {
            setStage(.collapsed)
        } else if translationY > 70 || predictedEndY > 130 {
            setStage(.peek)
        } else {
            withAnimation(stageAnimation) {
                dragTranslationY = 0
            }
        }
    }

    // MARK: - Floating Chrome Layer (.collapsed)

    private var floatingChromeLayer: some View {
        VStack(spacing: 10) {
            if let track = playback.currentTrack ?? playback.queue.first {
                let isIdleQueue = (playback.currentTrack == nil)
                SquaredFloatingMiniPlayer(
                    track: track,
                    onTapExpand: {
                        if isIdleQueue {
                            isQueuePresented = true
                        } else {
                            setStage(.peek)
                        }
                    },
                    onTapQueue: {
                        isQueuePresented = true
                    },
                    onDragChanged: { translationY in
                        if !isIdleQueue {
                            handleCollapsedDragChanged(translationY)
                        }
                    },
                    onDragEnded: { translationY, predictedEndY in
                        if !isIdleQueue {
                            handleCollapsedDragEnded(translationY, predictedEndY: predictedEndY)
                        }
                    }
                )
            }

            SquaredFloatingTabBar(
                selectedTab: router.selectedTab,
                onSelectTab: { tab in
                    if router.selectedTab == tab {
                        router.selectTab(tab)
                    } else {
                        withAnimation(stageAnimation) {
                            router.selectTab(tab)
                        }
                    }
                }
            )
        }
        .padding(.horizontal, tokens.spacingMedium)
        .padding(.bottom, tokens.spacingSmall)
    }

    // MARK: - Peek Scrim & Mid-Stage Sheet (.peek)

    private func peekScrim(opacity: Double) -> some View {
        Color.black
            .opacity(opacity)
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture {
                setStage(.collapsed)
            }
            .accessibilityLabel("Dismiss compact player")
            .accessibilityHint("Collapses back to the mini player")
            .accessibilityAddTraits(.isButton)
    }

    private func peekSheetView(sheetHeight: CGFloat, maxHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            peekDragRegion

            ScrollView(.vertical, showsIndicators: false) {
                if let track = playback.currentTrack {
                    VStack(spacing: tokens.spacingMedium) {
                        peekTrackRow(track: track)

                        scrubberSection(accent: liftedAccent, isPodcast: track.isPodcastEpisode)

                        peekTransportRow(isPodcast: track.isPodcastEpisode)

                        utilityPillsRow(isPodcast: track.isPodcastEpisode)
                    }
                    .padding(.horizontal, tokens.spacingLarge)
                    .padding(.top, 4)
                    .padding(.bottom, tokens.spacingMedium)
                } else {
                    emptyPlaybackSection
                        .padding(.horizontal, tokens.spacingLarge)
                        .padding(.bottom, tokens.spacingLarge)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: sheetHeight, maxHeight: maxHeight, alignment: .top)
        .background {
            ZStack {
                if reduceTransparency {
                    TopRoundedSheetShape(cornerRadius: 28)
                        .fill(tokens.resolvedChromeSurface(reduceTransparency: true))
                } else {
                    TopRoundedSheetShape(cornerRadius: 28)
                        .fill(.ultraThinMaterial)

                    TopRoundedSheetShape(cornerRadius: 28)
                        .fill(Color(hex: 0x14161D, alpha: 0.62))

                    TopRoundedSheetShape(cornerRadius: 28)
                        .fill(
                            LinearGradient(
                                colors: [
                                    liftedAccent.opacity(0.16),
                                    Color.clear
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                }
            }
            .padding(.bottom, -120)
            .ignoresSafeArea(edges: .bottom)
        }
        .overlay {
            TopRoundedSheetShape(cornerRadius: 28)
                .stroke(tokens.hairline, lineWidth: 1)
                .padding(.bottom, -120)
                .ignoresSafeArea(edges: .bottom)
        }
        .shadow(color: Color.black.opacity(0.45), radius: 24, x: 0, y: -6)
    }

    private var peekDragRegion: some View {
        VStack(spacing: 6) {
            Capsule()
                .fill(Color.white.opacity(0.32))
                .frame(width: 40, height: 5)
                .padding(.top, 10)
                .accessibilityHidden(true)

            HStack {
                Button {
                    setStage(.collapsed)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(tokens.primaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Collapse player")
                .accessibilityHint("Returns to the floating mini player")

                Spacer(minLength: 0)

                Text("Now Playing")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(tokens.secondaryText)
                    .accessibilityAddTraits(.isHeader)

                Spacer(minLength: 0)

                Button {
                    setStage(.expanded)
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(tokens.primaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Expand to full player")
                .accessibilityHint("Opens the full-screen ambient player")
            }
            .padding(.horizontal, tokens.spacingMedium)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(peekVerticalDragGesture)
    }

    private func peekTrackRow(track: TrackItem) -> some View {
        let isPodcast = track.isPodcastEpisode
        let isSaved = playback.isEpisodeSaved(track)
        let secondaryCaption: String = {
            if isPodcast, let details = MockPodcastCatalog.episode(forTrackID: track.id) {
                return details.publishDateLabel
            }
            return track.albumTitle
        }()

        return HStack(spacing: tokens.spacingMedium) {
            AstralArtworkView(
                url: track.artworkURL,
                accentHex: track.accentHex,
                fallbackSystemImage: isPodcast ? "mic.fill" : "music.note",
                cornerRadius: 14,
                iconFontSize: 28,
                showsHairline: true
            )
            .frame(width: 72, height: 72)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(track.title)
                        .font(.headline)
                        .astralTitleStyle(tokens: tokens)
                        .foregroundColor(tokens.primaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .fixedSize(horizontal: false, vertical: true)

                    if playback.isAdPlaying {
                        Text("Ad")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(tokens.onAccent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(
                                Capsule()
                                    .fill(liftedAccent)
                            )
                            .accessibilityHidden(true)
                    }
                }

                Text(playback.isAdPlaying ? "Advertisement" : track.artistName)
                    .font(.subheadline)
                    .foregroundColor(tokens.secondaryText)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    .fixedSize(horizontal: false, vertical: true)

                if !playback.isAdPlaying && !secondaryCaption.isEmpty {
                    Text(secondaryCaption)
                        .font(.caption)
                        .foregroundColor(tokens.secondaryText.opacity(0.85))
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 0)

            if isPodcast {
                Button {
                    playback.toggleSaveEpisode(track)
                } label: {
                    Image(systemName: isSaved ? "star.fill" : "star")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(isSaved ? liftedAccent : tokens.secondaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isSaved ? "Remove from Saved Episodes" : "Save Episode")
                .accessibilityHint("Toggles saved status for \(track.title)")
            } else if playback.canToggleTrackLikes {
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
                                .tint(liftedAccent)
                        } else if unconfirmed {
                            Image(systemName: "arrow.clockwise.circle")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundColor(liftedAccent)
                        } else {
                            Image(systemName: playback.isCurrentTrackLiked ? "heart.fill" : "heart")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundColor(playback.isCurrentTrackLiked ? liftedAccent : tokens.secondaryText)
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
        .contentShape(Rectangle())
        .simultaneousGesture(peekVerticalDragGesture)
    }

    private func peekTransportRow(isPodcast: Bool) -> some View {
        HStack(spacing: tokens.spacingLarge) {
            Spacer(minLength: 0)

            if isPodcast {
                Button {
                    playback.skipBackward(seconds: 15)
                } label: {
                    Image(systemName: "gobackward.15")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundColor(tokens.primaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .disabled(playback.isAdPlaying)
                .opacity(playback.isAdPlaying ? 0.4 : 1)
                .accessibilityLabel("Skip backward 15 seconds")
                .accessibilityHint(playback.isAdPlaying ? "Disabled during an ad" : "Rewinds the episode by 15 seconds")
            } else {
                Button {
                    playback.previousTrack()
                } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 22, weight: .semibold))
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
            }

            Button {
                playback.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(liftedAccent)
                        .frame(width: 56, height: 56)

                    if playback.isBuffering {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(tokens.onAccent)
                    } else {
                        Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 22, weight: .bold))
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

            if isPodcast {
                Button {
                    playback.skipForward(seconds: 15)
                } label: {
                    Image(systemName: "goforward.15")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundColor(tokens.primaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .disabled(playback.isAdPlaying)
                .opacity(playback.isAdPlaying ? 0.4 : 1)
                .accessibilityLabel("Skip forward 15 seconds")
                .accessibilityHint(playback.isAdPlaying ? "Disabled during an ad" : "Advances the episode by 15 seconds")
            } else {
                Button {
                    playback.nextTrack()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 22, weight: .semibold))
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
            }

            Spacer(minLength: 0)
        }
    }

    private var peekVerticalDragGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { value in
                guard abs(value.translation.height) > abs(value.translation.width) else { return }
                dragTranslationY = value.translation.height
            }
            .onEnded { value in
                guard abs(value.translation.height) > abs(value.translation.width) else {
                    withAnimation(stageAnimation) {
                        dragTranslationY = 0
                    }
                    return
                }
                handlePeekDragEnded(value.translation.height, predictedEndY: value.predictedEndTranslation.height)
            }
    }

    // MARK: - Full-Screen Ambient Player (.expanded)

    private func expandedPlayerView(containerSize: CGSize) -> some View {
        let baseArtworkSide = min(
            max(containerSize.width - 64, 180),
            max(containerSize.height * 0.38, 180),
            320
        )
        let maxArtworkSide = dynamicTypeSize.isAccessibilitySize
            ? min(baseArtworkSide, 180)
            : baseArtworkSide

        return ZStack {
            SquaredAmbientBackdropView(
                artworkURL: playback.currentTrack?.artworkURL,
                accentHex: activeAccentHex,
                intensity: 1.0,
                enableDrift: true
            )
            .ignoresSafeArea()

            VStack(spacing: tokens.spacingMedium) {
                expandedTopDragArea

                expandedPlayerBody(maxArtworkSide: maxArtworkSide)
            }
            .padding(.horizontal, tokens.spacingLarge)
            .padding(.top, tokens.spacingSmall)
            .padding(.bottom, tokens.spacingMedium)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func expandedPlayerBody(maxArtworkSide: CGFloat) -> some View {
        if let track = playback.currentTrack {
            if track.isPodcastEpisode {
                PodcastPlayerContentView(
                    track: track,
                    usesGlassPills: true,
                    maxArtworkSide: maxArtworkSide,
                    onOpenQueue: { isQueuePresented = true },
                    onOpenShow: { details in
                        collapseToCollapsedAndPushShow(details)
                    },
                    onArtworkDragChanged: { translationY in
                        dragTranslationY = max(0, translationY)
                    },
                    onArtworkDragEnded: { translationY, predictedEndY in
                        handleExpandedDragEnded(translationY, predictedEndY: predictedEndY)
                    },
                    onArtworkDragCancelled: {
                        withAnimation(stageAnimation) {
                            dragTranslationY = 0
                        }
                    }
                )
            } else {
                if dynamicTypeSize.isAccessibilitySize {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: tokens.spacingMedium) {
                            expandedMusicContent(track: track, maxArtworkSide: maxArtworkSide)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, tokens.spacingMedium)
                    }
                } else {
                    expandedMusicContent(track: track, maxArtworkSide: maxArtworkSide)
                }
            }
        } else {
            if dynamicTypeSize.isAccessibilitySize {
                ScrollView(.vertical, showsIndicators: false) {
                    emptyPlaybackSection
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, tokens.spacingMedium)
                }
            } else {
                emptyPlaybackSection
            }
        }
    }

    @ViewBuilder
    private func expandedMusicContent(track: TrackItem, maxArtworkSide: CGFloat) -> some View {
        if !dynamicTypeSize.isAccessibilitySize {
            Spacer(minLength: 0)
        }

        AstralArtworkView(
            url: track.artworkURL,
            accentHex: track.accentHex,
            fallbackSystemImage: "music.note",
            cornerRadius: 20,
            iconFontSize: 64,
            showsHairline: true
        )
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: maxArtworkSide, maxHeight: maxArtworkSide)
        .shadow(color: Color.black.opacity(0.45), radius: 24, x: 0, y: 12)
        .gesture(expandedDownDragGesture)

        if !dynamicTypeSize.isAccessibilitySize {
            Spacer(minLength: 0)
        }

        expandedMetadataRow(track: track)

        scrubberSection(accent: liftedAccent, isPodcast: false)

        expandedTransportRow

        if !dynamicTypeSize.isAccessibilitySize {
            Spacer(minLength: 0)
        }

        utilityPillsRow(isPodcast: false)
    }

    private var expandedTopDragArea: some View {
        VStack(spacing: 6) {
            Capsule()
                .fill(Color.white.opacity(0.32))
                .frame(width: 40, height: 5)
                .accessibilityHidden(true)

            HStack {
                Button {
                    setStage(.collapsed)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(tokens.primaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Collapse player")
                .accessibilityHint("Dismisses the full-screen player back to the mini player")

                Spacer(minLength: 0)

                Button {
                    setStage(.peek)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "rectangle.bottomhalf.inset.filled")
                            .font(.system(size: 13, weight: .semibold))
                            .accessibilityHidden(true)

                        Text("Compact")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                    }
                    .foregroundColor(tokens.primaryText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .frame(minHeight: 34)
                    .background {
                        if reduceTransparency {
                            Capsule()
                                .fill(tokens.resolvedChromeSurface(reduceTransparency: true))
                        } else {
                            Capsule()
                                .fill(.ultraThinMaterial)
                        }
                    }
                    .overlay(
                        Capsule()
                            .stroke(tokens.hairline, lineWidth: 1)
                    )
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Compact player")
                .accessibilityHint("Switches to the compact glass sheet")

                Spacer(minLength: 0)

                Button {
                    isQueuePresented = true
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
        }
        .contentShape(Rectangle())
        .simultaneousGesture(expandedDownDragGesture)
    }

    private func expandedMetadataRow(track: TrackItem) -> some View {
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
                            .background(
                                Capsule()
                                    .fill(liftedAccent)
                            )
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
                        .foregroundColor(tokens.secondaryText.opacity(0.85))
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
                                .tint(liftedAccent)
                        } else if unconfirmed {
                            Image(systemName: "arrow.clockwise.circle")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundColor(liftedAccent)
                        } else {
                            Image(systemName: playback.isCurrentTrackLiked ? "heart.fill" : "heart")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundColor(playback.isCurrentTrackLiked ? liftedAccent : tokens.secondaryText)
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

    private var expandedTransportRow: some View {
        HStack(spacing: tokens.spacingMedium) {
            Button {
                playback.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(playback.isShuffled ? liftedAccent : tokens.secondaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .disabled(!playback.supportsShuffleRepeat)
            .opacity(playback.supportsShuffleRepeat ? 1 : 0.4)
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
                        .fill(liftedAccent)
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
                .shadow(color: liftedAccent.opacity(0.35), radius: 14, x: 0, y: 6)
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
                    .foregroundColor(isRepeatActive ? liftedAccent : tokens.secondaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .disabled(!playback.supportsShuffleRepeat)
            .opacity(playback.supportsShuffleRepeat ? 1 : 0.4)
            .accessibilityLabel(playback.repeatMode.accessibilityLabel)
            .accessibilityHint(playback.supportsShuffleRepeat ? "Cycles repeat mode" : "Not available during live playback")
            .accessibilityAddTraits(isRepeatActive ? .isSelected : [])
        }
    }

    private var expandedDownDragGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { value in
                guard abs(value.translation.height) > abs(value.translation.width) else { return }
                dragTranslationY = max(0, value.translation.height)
            }
            .onEnded { value in
                guard abs(value.translation.height) > abs(value.translation.width) else {
                    withAnimation(stageAnimation) {
                        dragTranslationY = 0
                    }
                    return
                }
                handleExpandedDragEnded(value.translation.height, predictedEndY: value.predictedEndTranslation.height)
            }
    }

    private func collapseToCollapsedAndPushShow(_ details: PodcastEpisodeDetails) {
        setStage(.collapsed)
        router.push(
            .collection(
                id: details.showID,
                title: details.showName,
                subtitle: "Podcast Show",
                kind: .playlist,
                accentHex: details.track.accentHex,
                artworkURL: details.track.artworkURL
            )
        )
    }

    // MARK: - Shared Controls

    private func scrubberSection(accent: Color, isPodcast: Bool = false) -> some View {
        let elapsedText = isPodcast
            ? MockPodcastCatalog.formatElapsedTime(playback.currentTimeSeconds)
            : MockCatalog.formatTime(playback.currentTimeSeconds)
        let trailingText = isPodcast
            ? MockPodcastCatalog.formatRemainingTime(
                current: playback.currentTimeSeconds,
                duration: playback.durationSeconds
            )
            : MockCatalog.formatTime(playback.durationSeconds)
        let remainingAccessibleText = MockPodcastCatalog.formatElapsedTime(
            max(0, playback.durationSeconds - playback.currentTimeSeconds)
        )

        return VStack(spacing: tokens.spacingSmall) {
            Slider(value: scrubberBinding, in: 0...max(playback.durationSeconds, 1))
                .tint(accent)
                .disabled(playback.durationSeconds <= 0 || playback.isAdPlaying)
                .accessibilityLabel(isPodcast ? "Episode playback position" : "Playback position")
                .accessibilityValue(
                    isPodcast
                        ? "\(elapsedText) elapsed, \(remainingAccessibleText) remaining"
                        : "\(elapsedText) of \(trailingText)"
                )
                .accessibilityHint(playback.isAdPlaying ? "Disabled during an ad" : "Adjusts playback position")

            HStack {
                Text(elapsedText)
                    .font(.caption.monospacedDigit())
                    .foregroundColor(tokens.secondaryText)
                    .accessibilityHidden(true)

                Spacer()

                Text(trailingText)
                    .font(.caption.monospacedDigit())
                    .foregroundColor(tokens.secondaryText)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder
    private func utilityPillsRow(isPodcast: Bool) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: tokens.spacingSmall) {
                leadingUtilityPill(isPodcast: isPodcast)
                queueUtilityPill
            }
        } else {
            HStack {
                leadingUtilityPill(isPodcast: isPodcast)

                Spacer(minLength: 0)

                queueUtilityPill
            }
        }
    }

    @ViewBuilder
    private func leadingUtilityPill(isPodcast: Bool) -> some View {
        if isPodcast {
            glassUtilityPill(
                title: playback.playbackSpeed.shortLabel,
                systemImage: "speedometer",
                accessibilityLabel: "Playback speed, \(playback.playbackSpeed.accessibilityLabel)",
                accessibilityHint: "Cycles to the next playback speed"
            ) {
                playback.setPlaybackSpeed(playback.playbackSpeed.next())
            }
        } else {
            glassUtilityPill(
                title: "Lyrics",
                systemImage: "quote.bubble",
                accessibilityLabel: "Lyrics",
                accessibilityHint: "Opens the lyrics view"
            ) {
                isLyricsPresented = true
            }
        }
    }

    private var queueUtilityPill: some View {
        glassUtilityPill(
            title: "Queue",
            systemImage: "list.bullet",
            accessibilityLabel: "Queue",
            accessibilityHint: "Opens the playback queue"
        ) {
            isQueuePresented = true
        }
    }

    private func glassUtilityPill(
        title: String,
        systemImage: String,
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
                    .multilineTextAlignment(.center)
            }
            .foregroundColor(tokens.primaryText)
            .padding(.horizontal, tokens.spacingMedium)
            .padding(.vertical, tokens.spacingSmall)
            .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil, minHeight: 44)
            .background {
                ZStack {
                    if reduceTransparency {
                        Capsule()
                            .fill(tokens.resolvedChromeSurface(reduceTransparency: true))
                    } else {
                        Capsule()
                            .fill(.ultraThinMaterial)

                        Capsule()
                            .fill(Color.white.opacity(0.08))
                    }
                }
            }
            .overlay(
                Capsule()
                    .stroke(tokens.hairline, lineWidth: 1)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(accessibilityHint)
    }

    private var emptyPlaybackSection: some View {
        VStack(spacing: tokens.spacingMedium) {
            Spacer(minLength: 0)

            Image(systemName: "music.note.list")
                .font(.system(size: 40, weight: .medium))
                .foregroundColor(tokens.secondaryText)
                .accessibilityHidden(true)

            Text(playback.queue.isEmpty ? "Nothing Playing" : "Queue Ready")
                .font(.title3)
                .astralTitleStyle(tokens: tokens)
                .foregroundColor(tokens.primaryText)
                .accessibilityAddTraits(.isHeader)

            Text(
                playback.queue.isEmpty
                    ? "Pick any track from Home, Search, or Library to start listening."
                    : "\(playback.queue.count) \(playback.queue.count == 1 ? "song" : "songs") waiting in your queue."
            )
            .font(.subheadline)
            .foregroundColor(tokens.secondaryText)
            .multilineTextAlignment(.center)

            if !playback.queue.isEmpty {
                HStack(spacing: tokens.spacingSmall) {
                    Button {
                        playback.togglePlayPause()
                    } label: {
                        Label("Play Queue", systemImage: "play.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(tokens.onAccent)
                            .padding(.horizontal, tokens.spacingMedium)
                            .frame(minHeight: 44)
                            .background(
                                Capsule().fill(tokens.accent)
                            )
                    }
                    .buttonStyle(.plain)

                    Button {
                        isQueuePresented = true
                    } label: {
                        Label("View Queue", systemImage: "list.bullet")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(tokens.primaryText)
                            .padding(.horizontal, tokens.spacingMedium)
                            .frame(minHeight: 44)
                            .background(
                                Capsule().fill(tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency))
                            )
                            .overlay(
                                Capsule().stroke(tokens.hairline, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 4)
            }

            Spacer(minLength: 0)
        }
    }
}
