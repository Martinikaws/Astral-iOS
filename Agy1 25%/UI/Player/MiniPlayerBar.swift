// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import SwiftUI

@MainActor
struct MiniPlayerBar: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore

    private var progressFraction: Double {
        let total = max(playback.durationSeconds, 1)
        return min(max(playback.currentTimeSeconds / total, 0), 1)
    }

    var body: some View {
        if let track = playback.currentTrack {
            VStack(spacing: 0) {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: lookStore.tokens.spacingSmall) {
                        trackInfoButton(track: track)

                        HStack(spacing: lookStore.tokens.spacingSmall) {
                            Spacer(minLength: 0)
                            transportButtons(track: track)
                        }
                    }
                    .padding(.horizontal, lookStore.tokens.spacingSmall)
                    .padding(.vertical, 6)
                } else {
                    HStack(spacing: lookStore.tokens.spacingSmall) {
                        trackInfoButton(track: track)
                        transportButtons(track: track)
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
        }
    }

    private func trackInfoButton(track: TrackItem) -> some View {
        Button {
            router.openNowPlaying()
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
                    Text(track.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(lookStore.tokens.primaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)

                    Text(track.artistName)
                        .font(.caption)
                        .foregroundColor(lookStore.tokens.secondaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                }

                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Now playing: \(track.title) by \(track.artistName)")
        .accessibilityHint("Opens the full player")
    }

    @ViewBuilder
    private func transportButtons(track: TrackItem) -> some View {
        Button {
            playback.togglePlayPause()
        } label: {
            Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(lookStore.tokens.primaryText)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
        .accessibilityHint(playback.isPlaying ? "Pauses playback" : "Resumes playback")

        if track.isPodcastEpisode {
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
            .accessibilityLabel("Skip forward 15 seconds")
            .accessibilityHint("Advances the episode by 15 seconds")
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
            .accessibilityLabel("Next track")
            .accessibilityHint("Skips to the next track in the queue")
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
