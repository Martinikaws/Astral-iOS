// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI

@MainActor
struct MiniPlayerBar: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore

    @State private var isQueuePresented: Bool = false

    private var progressFraction: Double {
        guard playback.currentTrack != nil else { return 0 }
        let total = max(playback.durationSeconds, 1)
        return min(max(playback.currentTimeSeconds / total, 0), 1)
    }

    var body: some View {
        if let displayTrack = playback.currentTrack ?? playback.queue.first {
            let isIdleQueue = (playback.currentTrack == nil)
            VStack(spacing: 0) {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: lookStore.tokens.spacingSmall) {
                        trackInfoButton(track: displayTrack, isIdleQueue: isIdleQueue)

                        HStack(spacing: lookStore.tokens.spacingSmall) {
                            Spacer(minLength: 0)
                            transportButtons(track: displayTrack, isIdleQueue: isIdleQueue)
                        }
                    }
                    .padding(.horizontal, lookStore.tokens.spacingSmall)
                    .padding(.vertical, 6)
                } else {
                    HStack(spacing: lookStore.tokens.spacingSmall) {
                        trackInfoButton(track: displayTrack, isIdleQueue: isIdleQueue)
                        transportButtons(track: displayTrack, isIdleQueue: isIdleQueue)
                    }
                    .padding(.leading, lookStore.tokens.spacingSmall)
                    .padding(.trailing, 4)
                    .padding(.vertical, 6)
                }

                progressBar
            }
            .background(lookStore.tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency))
            .clipShape(RoundedRectangle(cornerRadius: lookStore.tokens.chromeCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: lookStore.tokens.chromeCornerRadius, style: .continuous)
                    .stroke(lookStore.tokens.hairline, lineWidth: 1)
            )
            .padding(.horizontal, lookStore.tokens.spacingMedium)
            .padding(.bottom, lookStore.tokens.spacingSmall)
            .sheet(isPresented: $isQueuePresented) {
                NowPlayingQueueSheet()
                    .environmentObject(playback)
                    .environmentObject(lookStore)
                    .astralMediumLargeSheetPresentation()
            }
        }
    }

    private func trackInfoButton(track: TrackItem, isIdleQueue: Bool) -> some View {
        Button {
            if isIdleQueue {
                isQueuePresented = true
            } else {
                router.openNowPlaying()
            }
        } label: {
            HStack(spacing: lookStore.tokens.spacingSmall) {
                AstralArtworkView(
                    url: track.artworkURL,
                    accentHex: track.accentHex,
                    fallbackSystemImage: track.isPodcastEpisode ? "mic.fill" : "music.note",
                    cornerRadius: lookStore.tokens.controlCornerRadius,
                    iconFontSize: 16,
                    showsHairline: lookStore.tokens.showsCardHairline
                )
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(track.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(lookStore.tokens.primaryText)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            .multilineTextAlignment(.leading)

                        if !isIdleQueue && playback.isAdPlaying {
                            Text("Ad")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(lookStore.tokens.onAccent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule()
                                        .fill(lookStore.tokens.accent)
                                )
                        }
                    }

                    Text(
                        isIdleQueue
                            ? (playback.queue.count == 1 ? "1 song in queue" : "\(playback.queue.count) songs in queue")
                            : (playback.isAdPlaying ? "Advertisement" : track.artistName)
                    )
                    .font(.caption)
                    .foregroundColor(lookStore.tokens.secondaryText)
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
            isIdleQueue
                ? "Queued: \(track.title), \(playback.queue.count) \(playback.queue.count == 1 ? "song" : "songs") in queue"
                : (playback.isAdPlaying
                    ? "Advertisement playing"
                    : "Now playing: \(track.title) by \(track.artistName)\(playback.isBuffering ? ", buffering" : "")")
        )
        .accessibilityHint(isIdleQueue ? "Opens the playback queue" : "Opens the full player")
    }

    @ViewBuilder
    private func transportButtons(track: TrackItem, isIdleQueue: Bool) -> some View {
        Button {
            playback.togglePlayPause()
        } label: {
            Group {
                if playback.isBuffering {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(lookStore.tokens.primaryText)
                } else {
                    Image(systemName: (!isIdleQueue && playback.isPlaying) ? "pause.fill" : "play.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(lookStore.tokens.primaryText)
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
                isQueuePresented = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(lookStore.tokens.primaryText)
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
                    .foregroundColor(lookStore.tokens.primaryText)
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
                    .foregroundColor(lookStore.tokens.primaryText)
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
                    .fill(lookStore.tokens.hairline)

                Rectangle()
                    .fill(lookStore.tokens.accent)
                    .frame(width: max(0, geometry.size.width * CGFloat(progressFraction)))
            }
        }
        .frame(height: 2)
        .accessibilityHidden(true)
    }
}
