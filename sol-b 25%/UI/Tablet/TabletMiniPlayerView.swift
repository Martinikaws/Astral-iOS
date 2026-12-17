// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Combine
import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Observes on-screen keyboard visibility on iOS / iPadOS so Starry Night and Squared
/// floating bottom chrome can yield cleanly while the keyboard is presented.
@MainActor
final class TabletKeyboardObserver: ObservableObject {
    @Published private(set) var isKeyboardVisible: Bool = false

    #if canImport(UIKit)
    private var cancellables: Set<AnyCancellable> = []

    init(notificationCenter: NotificationCenter = .default) {
        notificationCenter.publisher(for: UIResponder.keyboardWillShowNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.isKeyboardVisible else { return }
                    self.isKeyboardVisible = true
                }
            }
            .store(in: &cancellables)

        notificationCenter.publisher(for: UIResponder.keyboardWillHideNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isKeyboardVisible else { return }
                    self.isKeyboardVisible = false
                }
            }
            .store(in: &cancellables)
    }
    #else
    init() {}
    #endif
}

// MARK: - Astral Basic Tablet Mini Player

@MainActor
struct TabletBasicMiniPlayerView: View {
    let onOpenPlayer: @MainActor () -> Void

    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.layoutDirection) private var layoutDirection

    init(onOpenPlayer: @escaping @MainActor () -> Void) {
        self.onOpenPlayer = onOpenPlayer
    }

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var activeTrack: TrackItem? {
        guard let track = playback.currentTrack,
              !track.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return track
    }

    private var progressFraction: Double {
        let total = max(playback.durationSeconds, 1)
        return min(max(playback.currentTimeSeconds / total, 0), 1)
    }

    var body: some View {
        if let track = activeTrack {
            VStack(spacing: 0) {
                contentRow(for: track)
                progressLine
            }
            .background(tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency))
            .clipShape(RoundedRectangle(cornerRadius: tokens.chromeCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: tokens.chromeCornerRadius, style: .continuous)
                    .stroke(tokens.hairline, lineWidth: 1)
            )
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
            .frame(maxWidth: TabletWindowMetrics.maxBasicMiniPlayerWidth)
            .frame(maxWidth: .infinity)
            .simultaneousGesture(horizontalSkipGesture)
            .accessibilityAction(named: Text("Next Track")) {
                guard !playback.isAdPlaying else { return }
                playback.nextTrack()
            }
            .accessibilityAction(named: Text("Previous Track")) {
                guard !playback.isAdPlaying else { return }
                playback.previousTrack()
            }
        } else {
            EmptyView()
        }
    }

    @ViewBuilder
    private func contentRow(for track: TrackItem) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                trackInfoButton(for: track)

                HStack(spacing: tokens.spacingSmall) {
                    Spacer(minLength: 0)
                    saveOrLikeButton(for: track)
                    playPauseButton
                }
            }
            .padding(.horizontal, tokens.spacingSmall)
            .padding(.vertical, 6)
            .frame(minHeight: 54)
        } else {
            HStack(spacing: tokens.spacingSmall) {
                trackInfoButton(for: track)
                saveOrLikeButton(for: track)
                playPauseButton
            }
            .padding(.leading, tokens.spacingSmall)
            .padding(.trailing, 4)
            .padding(.vertical, 5)
            .frame(minHeight: 54)
        }
    }

    private func trackInfoButton(for track: TrackItem) -> some View {
        Button {
            onOpenPlayer()
        } label: {
            HStack(spacing: tokens.spacingSmall) {
                AstralArtworkView(
                    url: track.artworkURL,
                    accentHex: track.accentHex,
                    fallbackSystemImage: track.isPodcastEpisode ? "mic.fill" : "music.note",
                    cornerRadius: tokens.controlCornerRadius,
                    iconFontSize: 16,
                    showsHairline: tokens.showsCardHairline
                )
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(track.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(tokens.primaryText)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            .multilineTextAlignment(.leading)

                        if playback.isAdPlaying {
                            Text("Ad")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(tokens.onAccent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule()
                                        .fill(tokens.accent)
                                )
                        }
                    }

                    Text(playback.isAdPlaying ? "Advertisement" : track.artistName)
                        .font(.caption)
                        .foregroundColor(tokens.secondaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            playback.isAdPlaying
                ? "Advertisement playing"
                : "Now playing: \(track.title) by \(track.artistName)\(playback.isBuffering ? ", buffering" : "")"
        )
        .accessibilityHint("Opens the full player")
    }

    @ViewBuilder
    private func saveOrLikeButton(for track: TrackItem) -> some View {
        let isPodcast = track.isPodcastEpisode
        if isPodcast || playback.canToggleTrackLikes {
            let isSavedOrLiked = isPodcast ? playback.isEpisodeSaved(track) : playback.isLiked(track)
            let isInProgress = !isPodcast && playback.isLikeInProgress(track)
            let isUnconfirmed = !isPodcast && playback.isLikeUnconfirmed(track)
            let symbolName: String = {
                if isPodcast {
                    return isSavedOrLiked ? "star.fill" : "star"
                } else if isUnconfirmed {
                    return "arrow.clockwise.circle"
                } else {
                    return isSavedOrLiked ? "heart.fill" : "heart"
                }
            }()

            Button {
                if isPodcast {
                    playback.toggleSaveEpisode(track)
                } else {
                    playback.toggleLike(track)
                }
            } label: {
                Group {
                    if isInProgress {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .controlSize(.small)
                            .tint(tokens.accent)
                    } else {
                        Image(systemName: symbolName)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(
                                (isSavedOrLiked || isUnconfirmed) ? tokens.accent : tokens.secondaryText
                            )
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .disabled(playback.isAdPlaying || isInProgress)
            .opacity(playback.isAdPlaying ? 0.4 : 1)
            .accessibilityLabel(
                isPodcast
                    ? (isSavedOrLiked ? "Remove saved episode" : "Save episode")
                    : (isInProgress
                        ? "Updating Liked Songs"
                        : (isUnconfirmed
                            ? "Refresh liked status"
                            : (isSavedOrLiked ? "Unlike track" : "Like track")))
            )
            .accessibilityHint(
                playback.isAdPlaying
                    ? "Disabled during an ad"
                    : (isPodcast
                        ? "Toggles whether this episode is saved"
                        : (isUnconfirmed
                            ? "Checks your library to confirm whether this track is liked"
                            : "Toggles whether this track is liked"))
            )
        }
    }

    private var playPauseButton: some View {
        Button {
            playback.togglePlayPause()
        } label: {
            Group {
                if playback.isBuffering {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(tokens.primaryText)
                } else {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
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
                : (playback.isPlaying ? "Pause" : "Play")
        )
        .accessibilityHint(
            playback.isAdPlaying
                ? "Playback controls are disabled during an ad"
                : (playback.isPlaying ? "Pauses playback" : "Resumes playback")
        )
    }

    private var progressLine: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(tokens.hairline)

                Rectangle()
                    .fill(tokens.accent)
                    .frame(width: max(0, geometry.size.width * CGFloat(progressFraction)))
            }
        }
        .frame(height: 2)
        .accessibilityHidden(true)
    }

    private var horizontalSkipGesture: some Gesture {
        DragGesture(minimumDistance: 20)
            .onEnded { value in
                guard !playback.isAdPlaying else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                guard abs(dx) >= 48, abs(dx) > abs(dy) else { return }

                let effectiveDX = layoutDirection == .rightToLeft ? -dx : dx
                if effectiveDX < 0 {
                    playback.nextTrack()
                } else {
                    playback.previousTrack()
                }
            }
    }
}

// MARK: - Starry Night Tablet Mini Player

@MainActor
struct TabletStarryMiniPlayerView: View {
    let onOpenPlayer: @MainActor () -> Void

    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.layoutDirection) private var layoutDirection

    init(onOpenPlayer: @escaping @MainActor () -> Void) {
        self.onOpenPlayer = onOpenPlayer
    }

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var activeTrack: TrackItem? {
        guard let track = playback.currentTrack,
              !track.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return track
    }

    private var capsuleShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 28, style: .continuous)
    }

    var body: some View {
        if let track = activeTrack {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 8) {
                        trackInfoButton(for: track)

                        HStack(spacing: 4) {
                            Spacer(minLength: 0)
                            playPauseButton
                            nextButton(for: track)
                        }
                    }
                } else {
                    HStack(spacing: 4) {
                        trackInfoButton(for: track)
                        playPauseButton
                        nextButton(for: track)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(
                minHeight: 56,
                maxHeight: dynamicTypeSize.isAccessibilitySize ? nil : 56
            )
            .background {
                ZStack {
                    if reduceTransparency {
                        capsuleShape
                            .fill(tokens.resolvedChromeSurface(reduceTransparency: true))
                    } else {
                        capsuleShape
                            .fill(.ultraThinMaterial)

                        capsuleShape
                            .fill(Color(hex: 0x152238, alpha: 0.72))
                    }
                }
            }
            .clipShape(capsuleShape)
            .overlay(
                capsuleShape
                    .stroke(tokens.hairline, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.28), radius: 12, x: 0, y: 6)
            .simultaneousGesture(starrySwipeGesture)
            .accessibilityAction(named: Text("Next Track")) {
                guard !playback.isAdPlaying else { return }
                playback.nextTrack()
            }
            .accessibilityAction(named: Text("Previous Track")) {
                guard !playback.isAdPlaying else { return }
                playback.previousTrack()
            }
        } else {
            EmptyView()
        }
    }

    private func trackInfoButton(for track: TrackItem) -> some View {
        Button {
            onOpenPlayer()
        } label: {
            HStack(spacing: 10) {
                AstralArtworkView(
                    url: track.artworkURL,
                    accentHex: track.accentHex,
                    fallbackSystemImage: track.isPodcastEpisode ? "mic.fill" : "music.note",
                    cornerRadius: 8,
                    iconFontSize: 16,
                    showsHairline: true
                )
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(track.title)
                            .font(
                                dynamicTypeSize.isAccessibilitySize
                                    ? .headline
                                    : .system(size: 15, weight: .semibold)
                            )
                            .foregroundColor(tokens.primaryText)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            .multilineTextAlignment(.leading)

                        if playback.isAdPlaying {
                            Text("Ad")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(tokens.onAccent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule()
                                        .fill(tokens.accent)
                                )
                        }
                    }

                    if playback.isAdPlaying {
                        Text("Advertisement")
                            .font(dynamicTypeSize.isAccessibilitySize ? .subheadline : .caption)
                            .foregroundColor(tokens.secondaryText)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            .multilineTextAlignment(.leading)
                    } else if !track.artistName.isEmpty {
                        Text(track.artistName)
                            .font(dynamicTypeSize.isAccessibilitySize ? .subheadline : .caption)
                            .foregroundColor(tokens.secondaryText)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            .multilineTextAlignment(.leading)
                    }
                }

                Spacer(minLength: 0)
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            playback.isAdPlaying
                ? "Advertisement playing"
                : "Now playing: \(track.title) by \(track.artistName)\(playback.isBuffering ? ", buffering" : "")"
        )
        .accessibilityHint("Opens the full player. Swipe up to expand.")
    }

    private var playPauseButton: some View {
        Button {
            playback.togglePlayPause()
        } label: {
            Group {
                if playback.isBuffering {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(tokens.primaryText)
                } else {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(tokens.primaryText)
                }
            }
            .frame(width: 40, height: 40)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .disabled(playback.isAdPlaying)
        .opacity(playback.isAdPlaying ? 0.4 : 1)
        .accessibilityLabel(
            playback.isBuffering
                ? "Buffering"
                : (playback.isPlaying ? "Pause" : "Play")
        )
        .accessibilityHint(
            playback.isAdPlaying
                ? "Playback controls are disabled during an ad"
                : (playback.isPlaying ? "Pauses playback" : "Resumes playback")
        )
    }

    private func nextButton(for track: TrackItem) -> some View {
        let isPodcast = track.isPodcastEpisode
        return Button {
            if isPodcast {
                playback.skipForward(seconds: 15)
            } else {
                playback.nextTrack()
            }
        } label: {
            Image(systemName: isPodcast ? "goforward.15" : "forward.fill")
                .font(.system(size: isPodcast ? 20 : 19, weight: .semibold))
                .foregroundColor(tokens.primaryText)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
                .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .disabled(playback.isAdPlaying)
        .opacity(playback.isAdPlaying ? 0.4 : 1)
        .accessibilityLabel(isPodcast ? "Skip forward 15 seconds" : "Next track")
        .accessibilityHint(
            playback.isAdPlaying
                ? "Disabled during an ad"
                : (isPodcast ? "Advances the episode by 15 seconds" : "Skips to the next track in the queue")
        )
    }

    private var starrySwipeGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height

                if dy <= -24, abs(dy) > abs(dx) {
                    onOpenPlayer()
                    return
                }

                guard !playback.isAdPlaying else { return }
                guard abs(dx) >= 72, abs(dx) > abs(dy) else { return }

                let effectiveDX = layoutDirection == .rightToLeft ? -dx : dx
                if effectiveDX < 0 {
                    playback.nextTrack()
                } else {
                    playback.previousTrack()
                }
            }
    }
}

// MARK: - Squared Tablet Mini Player

private struct TabletSquaredMiniPlayerWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

@MainActor
struct TabletSquaredMiniPlayerView: View {
    private enum DragAxis {
        case horizontal
        case vertical
    }

    let track: TrackItem
    let isFolded: Bool
    let isTabletDock: Bool
    let onTapOpen: @MainActor () -> Void
    let onVerticalDragChanged: @MainActor (CGFloat) -> Void
    let onVerticalDragEnded: @MainActor (CGFloat, CGFloat) -> Void

    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection

    @State private var pillWidth: CGFloat = 0
    @State private var activeDragAxis: DragAxis? = nil
    @State private var bufferingRingRotation: Double = 0

    init(
        track: TrackItem,
        isFolded: Bool = false,
        isTabletDock: Bool = false,
        onTapOpen: @escaping @MainActor () -> Void,
        onVerticalDragChanged: @escaping @MainActor (CGFloat) -> Void = { _ in },
        onVerticalDragEnded: @escaping @MainActor (CGFloat, CGFloat) -> Void = { _, _ in }
    ) {
        self.track = track
        self.isFolded = isFolded
        self.isTabletDock = isTabletDock
        self.onTapOpen = onTapOpen
        self.onVerticalDragChanged = onVerticalDragChanged
        self.onVerticalDragEnded = onVerticalDragEnded
    }

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var hasRenderableTrack: Bool {
        !track.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !track.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var displayTitle: String {
        let trimmed = track.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? track.id : track.title
    }

    private var liftedAccent: Color {
        Color.liftedAccent(fromHex: track.accentHex)
    }

    private var progressFraction: Double {
        let total = max(playback.durationSeconds, 1)
        return min(max(playback.currentTimeSeconds / total, 0), 1)
    }

    private var artworkSide: CGFloat {
        isFolded ? 36 : 40
    }

    private var artworkTextGap: CGFloat {
        isFolded ? 8 : 10
    }

    private var horizontalPadding: CGFloat {
        isFolded ? 10 : 12
    }

    private var verticalPadding: CGFloat {
        isFolded ? 6 : 8
    }

    private var controlSlotSide: CGFloat {
        if isFolded {
            return 36
        }
        return isTabletDock ? 48 : 40
    }

    private var pillShape: RoundedRectangle {
        RoundedRectangle(
            cornerRadius: (isTabletDock && !isFolded) ? 32 : 24,
            style: .continuous
        )
    }

    var body: some View {
        if hasRenderableTrack {
            contentLayout
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, verticalPadding)
                .frame(
                    minHeight: (isTabletDock && !isFolded)
                        ? TabletWindowMetrics.squaredTabletMiniPlayerHeight
                        : nil
                )
                .overlay(alignment: .bottom) {
                    progressBar
                }
                .background {
                    ZStack {
                        if reduceTransparency {
                            pillShape
                                .fill(tokens.resolvedChromeSurface(reduceTransparency: true))
                        } else {
                            pillShape
                                .fill(.ultraThinMaterial)

                            pillShape
                                .fill(Color(hex: 0x161822, alpha: 0.50))

                            pillShape
                                .fill(liftedAccent.opacity(0.08))
                        }
                    }
                }
                .clipShape(pillShape)
                .overlay(
                    pillShape
                        .stroke(tokens.hairline, lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.32), radius: 14, x: 0, y: 6)
                .background(
                    GeometryReader { geometry in
                        Color.clear
                            .preference(
                                key: TabletSquaredMiniPlayerWidthKey.self,
                                value: geometry.size.width
                            )
                    }
                )
                .onPreferenceChange(TabletSquaredMiniPlayerWidthKey.self) { width in
                    if width > 0, width != pillWidth {
                        pillWidth = width
                    }
                }
                .simultaneousGesture(squaredDragGesture)
                .accessibilityAction(named: Text("Next Track")) {
                    guard !playback.isAdPlaying else { return }
                    playback.nextTrack()
                }
                .accessibilityAction(named: Text("Previous Track")) {
                    guard !playback.isAdPlaying else { return }
                    playback.previousTrack()
                }
        } else {
            EmptyView()
        }
    }

    @ViewBuilder
    private var contentLayout: some View {
        if !isFolded && dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                trackInfoButton

                HStack(spacing: 4) {
                    Spacer(minLength: 0)
                    nextButton
                    playPauseButton
                }
            }
        } else {
            HStack(spacing: 4) {
                trackInfoButton

                if !isFolded {
                    nextButton
                }

                playPauseButton
            }
        }
    }

    private var trackInfoButton: some View {
        Button {
            onTapOpen()
        } label: {
            HStack(spacing: artworkTextGap) {
                AstralArtworkView(
                    url: track.artworkURL,
                    accentHex: track.accentHex,
                    fallbackSystemImage: track.isPodcastEpisode ? "mic.fill" : "music.note",
                    cornerRadius: 9,
                    iconFontSize: isFolded ? 14 : 16,
                    showsHairline: true
                )
                .frame(width: artworkSide, height: artworkSide)

                VStack(alignment: .leading, spacing: isFolded ? 1 : 2) {
                    HStack(spacing: 6) {
                        Text(displayTitle)
                            .font(
                                dynamicTypeSize.isAccessibilitySize && !isFolded
                                    ? .subheadline.weight(.semibold)
                                    : .system(size: isFolded ? 13 : 14, weight: .semibold)
                            )
                            .foregroundColor(tokens.primaryText)
                            .lineLimit(!isFolded && dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            .multilineTextAlignment(.leading)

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

                    Text(playback.isAdPlaying ? "Advertisement" : track.artistName)
                        .font(.caption)
                        .foregroundColor(tokens.secondaryText)
                        .lineLimit(!isFolded && dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 0)
            }
            .frame(minHeight: artworkSide)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            playback.isAdPlaying
                ? "Advertisement playing"
                : "Now playing: \(displayTitle) by \(track.artistName)\(playback.isBuffering ? ", buffering" : "")"
        )
        .accessibilityHint("Opens the full player. Drag up to expand.")
    }

    /// Android Squared order places Next first, then Play/Pause second (`SquaredFloatingMiniPlayer.kt:286-326`).
    private var nextButton: some View {
        let isPodcast = track.isPodcastEpisode
        return Button {
            if isPodcast {
                playback.skipForward(seconds: 15)
            } else {
                playback.nextTrack()
            }
        } label: {
            Image(systemName: isPodcast ? "goforward.15" : "forward.fill")
                .font(.system(size: isPodcast ? 18 : 17, weight: .semibold))
                .foregroundColor(tokens.primaryText)
                .frame(width: controlSlotSide, height: controlSlotSide)
                .contentShape(Rectangle())
                .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .disabled(playback.isAdPlaying)
        .opacity(playback.isAdPlaying ? 0.4 : 1)
        .accessibilityLabel(isPodcast ? "Skip forward 15 seconds" : "Next track")
        .accessibilityHint(
            playback.isAdPlaying
                ? "Disabled during an ad"
                : (isPodcast ? "Advances the episode by 15 seconds" : "Skips to the next track in the queue")
        )
    }

    private var playPauseButton: some View {
        Button {
            playback.togglePlayPause()
        } label: {
            ZStack {
                if playback.isBuffering {
                    bufferingRing
                }

                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: isFolded ? 16 : 18, weight: .semibold))
                    .foregroundColor(tokens.primaryText)
            }
            .frame(width: controlSlotSide, height: controlSlotSide)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .disabled(playback.isAdPlaying)
        .opacity(playback.isAdPlaying ? 0.4 : 1)
        .accessibilityLabel(
            playback.isBuffering
                ? (playback.isPlaying ? "Pause, buffering" : "Play, buffering")
                : (playback.isPlaying ? "Pause" : "Play")
        )
        .accessibilityHint(
            playback.isAdPlaying
                ? "Playback controls are disabled during an ad"
                : (playback.isPlaying ? "Pauses playback" : "Resumes playback")
        )
    }

    @ViewBuilder
    private var bufferingRing: some View {
        let ringDiameter = controlSlotSide - 6
        if reduceMotion {
            Circle()
                .stroke(
                    liftedAccent.opacity(0.65),
                    style: StrokeStyle(lineWidth: 2, dash: [4, 3])
                )
                .frame(width: ringDiameter, height: ringDiameter)
        } else {
            Circle()
                .trim(from: 0.0, to: 0.72)
                .stroke(
                    liftedAccent.opacity(0.85),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round)
                )
                .frame(width: ringDiameter, height: ringDiameter)
                .rotationEffect(.degrees(bufferingRingRotation))
                .onAppear {
                    bufferingRingRotation = 0
                    withAnimation(.linear(duration: 0.95).repeatForever(autoreverses: false)) {
                        bufferingRingRotation = 360
                    }
                }
                .onDisappear {
                    bufferingRingRotation = 0
                }
        }
    }

    private var progressBar: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(tokens.hairline)

                Capsule()
                    .fill(liftedAccent)
                    .frame(width: max(0, geometry.size.width * CGFloat(progressFraction)))
            }
        }
        .frame(height: 2)
        .padding(.horizontal, 14)
        .accessibilityHidden(true)
    }

    private var squaredDragGesture: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height

                if activeDragAxis == nil {
                    if abs(dy) >= abs(dx) {
                        activeDragAxis = .vertical
                    } else {
                        activeDragAxis = .horizontal
                    }
                }

                if activeDragAxis == .vertical {
                    onVerticalDragChanged(dy)
                }
            }
            .onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height
                let resolvedAxis = activeDragAxis ?? (abs(dy) >= abs(dx) ? .vertical : .horizontal)
                activeDragAxis = nil

                switch resolvedAxis {
                case .vertical:
                    onVerticalDragEnded(dy, value.predictedEndTranslation.height)
                case .horizontal:
                    guard !playback.isAdPlaying else { return }
                    let measuredWidth = max(pillWidth, 160)
                    let distanceThreshold = measuredWidth * 0.28
                    let fastThrowThreshold = distanceThreshold * 0.25
                    let predictedDX = value.predictedEndTranslation.width

                    let crossedDistance = abs(dx) >= distanceThreshold
                    let crossedFastThrow = abs(dx) >= fastThrowThreshold
                        && abs(predictedDX) >= distanceThreshold
                        && (dx * predictedDX > 0)

                    guard crossedDistance || crossedFastThrow else { return }

                    let effectiveDX = layoutDirection == .rightToLeft ? -dx : dx
                    if effectiveDX < 0 {
                        playback.nextTrack()
                    } else {
                        playback.previousTrack()
                    }
                }
            }
    }
}
