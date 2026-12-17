// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI

@MainActor
struct NowPlayingSheetView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @EnvironmentObject private var storage: AppStorageStore
    @EnvironmentObject private var sponsorToast: SponsorBlockToastStore
    @EnvironmentObject private var lyricTools: LyricToolsStore
    @EnvironmentObject private var jamStore: JamStore
    @EnvironmentObject private var nearbyJam: NearbyJamStore
    @EnvironmentObject private var connectStore: ConnectStore

    @State private var isQueuePresented = false
    @State private var isLyricsPresented = false
    @State private var isMediaInfoPresented = false
    @State private var isDevicesPresented = false
    @State private var isJamPresented = false
    @State private var isSourceDiagnosticsPresented = false
    @State private var isShareQRPresented = false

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
        ZStack {
            AstralLookBackdrop()

            VStack(spacing: lookStore.tokens.spacingLarge) {
                topBar

                if let track = playback.currentTrack {
                    if track.isPodcastEpisode {
                        PodcastPlayerContentView(
                            track: track,
                            usesGlassPills: false,
                            onOpenQueue: { isQueuePresented = true },
                            onOpenShow: { details in
                                router.closeNowPlaying()
                                router.push(
                                    .podcastShow(
                                        id: details.showID,
                                        title: details.showName,
                                        publisher: details.track.artistName,
                                        accentHex: details.track.accentHex,
                                        artworkURL: details.track.artworkURL
                                    )
                                )
                            }
                        )
                    } else if dynamicTypeSize.isAccessibilitySize {
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(spacing: lookStore.tokens.spacingLarge) {
                                musicArtwork(track: track)

                                trackMetadataRow(track: track)

                                scrubberSection

                                transportRow

                                bottomUtilityBar
                            }
                            .padding(.vertical, lookStore.tokens.spacingSmall)
                        }
                    } else {
                        Spacer(minLength: 0)

                        musicArtwork(track: track)

                        trackMetadataRow(track: track)

                        scrubberSection

                        transportRow

                        Spacer(minLength: 0)

                        bottomUtilityBar
                    }
                } else if dynamicTypeSize.isAccessibilitySize {
                    ScrollView(.vertical, showsIndicators: false) {
                        emptyPlaybackView
                    }
                } else {
                    emptyPlaybackView
                }
            }
            .padding(.horizontal, lookStore.tokens.spacingLarge)
            .padding(.top, lookStore.tokens.spacingSmall)
            .padding(.bottom, lookStore.tokens.spacingMedium)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                PlaybackErrorBanner()
                LibraryFeedbackBannerView(onSignIn: {
                    router.closeNowPlaying()
                    session.returnToSignIn()
                })
                SponsorBlockToastBanner()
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
        .sheet(isPresented: $isMediaInfoPresented) {
            if let track = playback.currentTrack {
                MediaInfoSheetContainer(
                    data: MediaInfoData.from(
                        track: track,
                        providerName: session.core != nil ? session.selectedProvider.displayName : nil
                    )
                )
            }
        }
        .sheet(isPresented: $isDevicesPresented) {
            ConnectDevicesSheetView()
                .environmentObject(connectStore)
                .environmentObject(lookStore)
        }
        .sheet(isPresented: $isJamPresented) {
            JamSheetView()
                .environmentObject(jamStore)
                .environmentObject(nearbyJam)
                .environmentObject(playback)
                .environmentObject(lookStore)
        }
        .sheet(isPresented: $isSourceDiagnosticsPresented) {
            SourceDiagnosticsSheetView()
                .environmentObject(playback)
                .environmentObject(storage)
                .environmentObject(lookStore)
        }
        .sheet(isPresented: $isShareQRPresented) {
            if let track = playback.currentTrack,
               let url = InboundLinkParser.canonicalShareURL(forSpotifyURI: track.id) {
                QRCodeShareSheetView(
                    title: track.title,
                    subtitle: track.artistName,
                    shareURL: url
                )
                .environmentObject(lookStore)
            }
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                router.closeNowPlaying()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(lookStore.tokens.primaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss Now Playing")
            .accessibilityHint("Closes the full-screen player")

            Spacer()

            Text("Now Playing")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(lookStore.tokens.secondaryText)
                .accessibilityAddTraits(.isHeader)

            Spacer()

            if let track = playback.currentTrack {
                Menu {
                    Button {
                        isMediaInfoPresented = true
                    } label: {
                        Label("Track Info & Credits", systemImage: "info.circle")
                    }

                    Button {
                        isDevicesPresented = true
                    } label: {
                        Label("Devices & AirPlay", systemImage: "airplayaudio")
                    }

                    if jamStore.isServiceAttached || session.selectedProvider == .spotify {
                        Button {
                            isJamPresented = true
                        } label: {
                            Label("Jam", systemImage: "person.2.wave.2")
                        }
                    }

                    Button {
                        isSourceDiagnosticsPresented = true
                    } label: {
                        Label("Source & Diagnostics", systemImage: "waveform.path.ecg")
                    }

                    if InboundLinkParser.canonicalShareURL(forSpotifyURI: track.id) != nil {
                        Button {
                            isShareQRPresented = true
                        } label: {
                            Label("Share & QR Code", systemImage: "qrcode")
                        }
                    }

                    if playback.canStartRadio && !playback.isAdPlaying {
                        Button {
                            router.closeNowPlaying()
                            router.push(
                                .radio(
                                    seedURI: track.id,
                                    title: track.title,
                                    accentHex: track.accentHex,
                                    artworkURL: track.artworkURL
                                )
                            )
                        } label: {
                            Label("Start Radio", systemImage: "dot.radiowaves.left.and.right")
                        }
                    }

                    if storage.canEnqueueProviderDownloads && DownloadTrackIDLogic.bareTrackID(from: track.id) != nil {
                        Button {
                            storage.enqueueDownload(for: track)
                        } label: {
                            Label("Download", systemImage: "arrow.down.circle")
                        }
                    }

                    Button {
                        isQueuePresented = true
                    } label: {
                        Label("Open Queue", systemImage: "list.bullet")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(lookStore.tokens.primaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .accessibilityHidden(true)
                }
                .accessibilityLabel("Track options")
                .accessibilityHint("Shows track info and credits, radio, and queue actions")
            } else {
                Button {
                    isQueuePresented = true
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(lookStore.tokens.primaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open queue")
                .accessibilityHint("Shows the upcoming tracks")
            }
        }
    }

    private func musicArtwork(track: TrackItem) -> some View {
        AstralArtworkView(
            url: track.artworkURL,
            accentHex: track.accentHex,
            fallbackSystemImage: "music.note",
            cornerRadius: lookStore.tokens.cardCornerRadius,
            iconFontSize: 64,
            showsHairline: true
        )
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? 200 : 320)
    }

    private func trackMetadataRow(track: TrackItem) -> some View {
        HStack(alignment: .center, spacing: lookStore.tokens.spacingMedium) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(track.title)
                        .font(.title2)
                        .astralTitleStyle(tokens: lookStore.tokens)
                        .foregroundColor(lookStore.tokens.primaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .fixedSize(horizontal: false, vertical: true)

                    if playback.isAdPlaying {
                        Text("Ad")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(lookStore.tokens.onAccent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule()
                                    .fill(lookStore.tokens.accent)
                            )
                            .accessibilityHidden(true)
                    } else if track.isExplicit {
                        Text("E")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(lookStore.tokens.onAccent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(lookStore.tokens.secondaryText)
                            )
                            .accessibilityLabel("Explicit")
                    }
                }

                Text(playback.isAdPlaying ? "Advertisement" : track.artistName)
                    .font(.headline.weight(.regular))
                    .foregroundColor(lookStore.tokens.secondaryText)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    .fixedSize(horizontal: false, vertical: true)

                if !playback.isAdPlaying && !track.albumTitle.isEmpty {
                    Text(track.albumTitle)
                        .font(.caption)
                        .foregroundColor(lookStore.tokens.secondaryText)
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
                                .tint(lookStore.tokens.accent)
                        } else if unconfirmed {
                            Image(systemName: "arrow.clockwise.circle")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundColor(lookStore.tokens.accent)
                        } else {
                            Image(systemName: playback.isCurrentTrackLiked ? "heart.fill" : "heart")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundColor(playback.isCurrentTrackLiked ? lookStore.tokens.accent : lookStore.tokens.secondaryText)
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

    private var scrubberSection: some View {
        VStack(spacing: lookStore.tokens.spacingSmall) {
            Slider(value: scrubberBinding, in: 0...max(playback.durationSeconds, 1))
                .tint(lookStore.tokens.accent)
                .disabled(playback.durationSeconds <= 0 || playback.isAdPlaying || playback.isCurrentItemLiveRadio)
                .accessibilityLabel("Playback position")
                .accessibilityValue(
                    "\(MockCatalog.formatTime(playback.currentTimeSeconds)) of \(MockCatalog.formatTime(playback.durationSeconds))"
                )
                .accessibilityHint(playback.isAdPlaying ? "Disabled during an ad" : "Adjusts playback position")

            HStack {
                Text(MockCatalog.formatTime(playback.currentTimeSeconds))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(lookStore.tokens.secondaryText)
                    .accessibilityHidden(true)

                Spacer()

                Text(MockCatalog.formatTime(playback.durationSeconds))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(lookStore.tokens.secondaryText)
                    .accessibilityHidden(true)
            }
        }
    }

    private var transportRow: some View {
        HStack(spacing: lookStore.tokens.spacingMedium) {
            Button {
                playback.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(playback.isShuffled ? lookStore.tokens.accent : lookStore.tokens.secondaryText)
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
                    .foregroundColor(lookStore.tokens.primaryText)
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
                        .fill(lookStore.tokens.accent)
                        .frame(width: 64, height: 64)

                    if playback.isBuffering {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(lookStore.tokens.onAccent)
                    } else {
                        Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundColor(lookStore.tokens.onAccent)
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
                    .foregroundColor(lookStore.tokens.primaryText)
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
                    .foregroundColor(isRepeatActive ? lookStore.tokens.accent : lookStore.tokens.secondaryText)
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

    @ViewBuilder
    private var bottomUtilityBar: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: lookStore.tokens.spacingSmall) {
                lyricsUtilityButton(fullWidth: true)
                queueUtilityButton(fullWidth: true)
            }
        } else {
            HStack {
                lyricsUtilityButton(fullWidth: false)

                Spacer()

                queueUtilityButton(fullWidth: false)
            }
        }
    }

    private func lyricsUtilityButton(fullWidth: Bool) -> some View {
        Button {
            isLyricsPresented = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "quote.bubble")
                    .font(.system(size: 16, weight: .semibold))
                    .accessibilityHidden(true)
                Text("Lyrics")
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundColor(lookStore.tokens.primaryText)
            .padding(.horizontal, lookStore.tokens.spacingMedium)
            .padding(.vertical, 10)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: lookStore.tokens.controlCornerRadius, style: .continuous)
                    .fill(lookStore.tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency))
            )
            .overlay(
                RoundedRectangle(cornerRadius: lookStore.tokens.controlCornerRadius, style: .continuous)
                    .stroke(lookStore.tokens.hairline, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: lookStore.tokens.controlCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Lyrics")
        .accessibilityHint("Opens word-synced lyrics")
    }

    private func queueUtilityButton(fullWidth: Bool) -> some View {
        Button {
            isQueuePresented = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "list.bullet")
                    .font(.system(size: 16, weight: .semibold))
                    .accessibilityHidden(true)
                Text("Queue")
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundColor(lookStore.tokens.primaryText)
            .padding(.horizontal, lookStore.tokens.spacingMedium)
            .padding(.vertical, 10)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: lookStore.tokens.controlCornerRadius, style: .continuous)
                    .fill(lookStore.tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency))
            )
            .overlay(
                RoundedRectangle(cornerRadius: lookStore.tokens.controlCornerRadius, style: .continuous)
                    .stroke(lookStore.tokens.hairline, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: lookStore.tokens.controlCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Queue")
        .accessibilityHint("Opens the playback queue")
    }

    private var emptyPlaybackView: some View {
        VStack(spacing: lookStore.tokens.spacingMedium) {
            Spacer()

            Image(systemName: "music.note.list")
                .font(.system(size: 44, weight: .medium))
                .foregroundColor(lookStore.tokens.secondaryText)
                .accessibilityHidden(true)

            Text(playback.queue.isEmpty ? "Nothing Playing" : "Queue Ready")
                .font(.title3)
                .astralTitleStyle(tokens: lookStore.tokens)
                .foregroundColor(lookStore.tokens.primaryText)
                .accessibilityAddTraits(.isHeader)

            Text(
                playback.queue.isEmpty
                    ? "Pick any track from Home, Search, or Library to start listening."
                    : "\(playback.queue.count) \(playback.queue.count == 1 ? "song" : "songs") waiting in your queue."
            )
            .font(.subheadline)
            .foregroundColor(lookStore.tokens.secondaryText)
            .multilineTextAlignment(.center)

            if !playback.queue.isEmpty {
                HStack(spacing: lookStore.tokens.spacingSmall) {
                    Button {
                        playback.togglePlayPause()
                    } label: {
                        Label("Play Queue", systemImage: "play.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(lookStore.tokens.onAccent)
                            .padding(.horizontal, lookStore.tokens.spacingMedium)
                            .frame(minHeight: 44)
                            .background(
                                Capsule().fill(lookStore.tokens.accent)
                            )
                    }
                    .buttonStyle(.plain)

                    Button {
                        isQueuePresented = true
                    } label: {
                        Label("View Queue", systemImage: "list.bullet")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(lookStore.tokens.primaryText)
                            .padding(.horizontal, lookStore.tokens.spacingMedium)
                            .frame(minHeight: 44)
                            .background(
                                Capsule().fill(lookStore.tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency))
                            )
                            .overlay(
                                Capsule().stroke(lookStore.tokens.hairline, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 4)
            }

            Spacer()
        }
    }
}

@MainActor
struct NowPlayingQueueSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore

    @State private var editMode: EditMode = .inactive

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        AstralModalNavigationView {
            ZStack {
                AstralLookBackdrop()

                if playback.queue.isEmpty {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: tokens.spacingSmall) {
                            Image(systemName: "list.bullet")
                                .font(.system(size: 32, weight: .medium))
                                .foregroundColor(tokens.secondaryText)
                                .accessibilityHidden(true)

                            Text("Queue is Empty")
                                .font(.headline)
                                .foregroundColor(tokens.primaryText)
                                .accessibilityAddTraits(.isHeader)

                            Text("Tracks you play next will appear here.")
                                .font(.subheadline)
                                .foregroundColor(tokens.secondaryText)
                        }
                        .padding(tokens.spacingLarge)
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    VStack(spacing: 0) {
                        if editMode == .active {
                            HStack(spacing: tokens.spacingSmall) {
                                Image(systemName: "line.3.horizontal")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(tokens.accent)
                                    .accessibilityHidden(true)

                                Text("Drag handles to reorder or swipe to remove.")
                                    .font(.caption)
                                    .foregroundColor(tokens.secondaryText)

                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, tokens.spacingMedium)
                            .padding(.vertical, tokens.spacingSmall)
                            .background(tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency))
                            .overlay(
                                Rectangle()
                                    .fill(tokens.hairline)
                                    .frame(height: 1)
                                    .accessibilityHidden(true),
                                alignment: .bottom
                            )
                        }

                        if !playback.manualQueuedEntries.isEmpty {
                            HStack(spacing: tokens.spacingSmall) {
                                Image(systemName: "text.badge.plus")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(tokens.accent)
                                    .accessibilityHidden(true)

                                Text(
                                    playback.manualQueuedEntries.count == 1
                                        ? "1 track added to Next in Queue"
                                        : "\(playback.manualQueuedEntries.count) tracks added to Next in Queue"
                                )
                                .font(.caption.weight(.semibold))
                                .foregroundColor(tokens.primaryText)

                                Spacer(minLength: 0)

                                Button {
                                    playback.clearManualQueue()
                                } label: {
                                    Text("Clear")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(tokens.accent)
                                        .frame(minWidth: 44, minHeight: 32)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Clear manually queued tracks")
                            }
                            .padding(.horizontal, tokens.spacingMedium)
                            .padding(.vertical, 6)
                            .background(tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency))
                            .overlay(
                                Rectangle()
                                    .fill(tokens.hairline)
                                    .frame(height: 1)
                                    .accessibilityHidden(true),
                                alignment: .bottom
                            )
                        }

                        List {
                            ForEach(playback.queueEntries) { entry in
                                let isCurrent = isCurrentQueueEntry(entry)
                                queueRow(for: entry, isCurrent: isCurrent)
                                    .deleteDisabled(playback.isLive && isCurrent)
                                    .listRowBackground(Color.clear)
                                    .listRowSeparator(.hidden)
                                    .listRowInsets(
                                        EdgeInsets(
                                            top: 4,
                                            leading: tokens.spacingMedium,
                                            bottom: 4,
                                            trailing: tokens.spacingMedium
                                        )
                                    )
                            }
                            .onMove { source, destination in
                                playback.moveQueueItems(from: source, to: destination)
                            }
                            .onDelete { offsets in
                                playback.removeQueueItems(at: offsets)
                            }
                        }
                        .listStyle(.plain)
                        .astralHideScrollContentBackground()
                        .environment(\.editMode, $editMode)
                    }
                }
            }
            .navigationTitle("Up Next")
            .navigationBarTitleDisplayMode(.inline)
            .astralDarkNavigationBar()
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if !playback.queue.isEmpty {
                        Button(editMode == .active ? "Finish" : "Reorder") {
                            let nextMode: EditMode = editMode == .active ? .inactive : .active
                            if reduceMotion {
                                editMode = nextMode
                            } else {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    editMode = nextMode
                                }
                            }
                        }
                        .accessibilityLabel(editMode == .active ? "Finish reordering queue" : "Reorder queue")
                        .accessibilityHint(
                            editMode == .active
                                ? "Exits queue editing mode"
                                : "Enables drag handles and swipe to remove tracks"
                        )
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .accessibilityLabel("Done")
                    .accessibilityHint("Closes the queue sheet")
                }
            }
            .onChange(of: playback.queue.isEmpty) { isEmpty in
                if isEmpty && editMode != .inactive {
                    editMode = .inactive
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(tokens.accent)
    }

    private func isCurrentQueueEntry(_ entry: QueueEntryItem) -> Bool {
        if let currentIndex = playback.currentQueueIndex {
            return currentIndex == entry.index
        }
        return playback.currentTrack?.id == entry.track.id
    }

    private func queueRow(for entry: QueueEntryItem, isCurrent: Bool) -> some View {
        let track = entry.track
        let index = entry.index
        let canMoveUp = index > 0
        let canMoveDown = index + 1 < playback.queue.count
        let canRemove = !(playback.isLive && isCurrent)

        return Button {
            guard editMode == .inactive, !playback.isAdPlaying else { return }
            playback.selectQueueItem(at: index)
        } label: {
            HStack(spacing: tokens.spacingSmall) {
                AstralArtworkView(
                    url: track.artworkURL,
                    accentHex: track.accentHex,
                    fallbackSystemImage: isCurrent ? "waveform" : (track.isPodcastEpisode ? "mic.fill" : "music.note"),
                    cornerRadius: tokens.controlCornerRadius,
                    iconFontSize: 16,
                    showsHairline: tokens.showsCardHairline
                )
                .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(isCurrent ? tokens.accent : tokens.primaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .multilineTextAlignment(.leading)

                    Text(track.artistName)
                        .font(.caption)
                        .foregroundColor(tokens.secondaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .multilineTextAlignment(.leading)

                    if dynamicTypeSize.isAccessibilitySize {
                        Text(track.formattedDuration)
                            .font(.caption.monospacedDigit())
                            .foregroundColor(tokens.secondaryText)
                    }
                }

                Spacer(minLength: 0)

                if !dynamicTypeSize.isAccessibilitySize {
                    Text(track.formattedDuration)
                        .font(.caption.monospacedDigit())
                        .foregroundColor(tokens.secondaryText)
                }
            }
            .padding(tokens.spacingSmall)
            .astralCardChrome(
                tokens: tokens,
                fill: isCurrent
                    ? tokens.resolvedElevatedSurface(reduceTransparency: reduceTransparency)
                    : tokens.resolvedSurface(reduceTransparency: reduceTransparency)
            )
            .contentShape(RoundedRectangle(cornerRadius: tokens.cardCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(track.title) by \(track.artistName), \(track.formattedDuration)\(isCurrent ? (playback.isPlaying ? ", currently playing" : ", paused") : "")"
        )
        .accessibilityHint(
            editMode == .inactive
                ? (playback.isAdPlaying ? "Track selection is disabled during an ad" : "Plays \(track.title)")
                : "Use actions to reorder or remove \(track.title)"
        )
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .astralConditionalAccessibilityAction(canMoveUp, named: "Move Up") {
            playback.moveQueueItemUp(at: index)
        }
        .astralConditionalAccessibilityAction(canMoveDown, named: "Move Down") {
            playback.moveQueueItemDown(at: index)
        }
        .astralConditionalAccessibilityAction(canRemove, named: "Remove from Queue") {
            playback.removeQueueItem(at: index)
        }
    }
}

@MainActor
struct NowPlayingLyricsSheet: View {
    let provider: (any LyricsTimelineProviding)?

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lookStore: LookStore

    init(provider: (any LyricsTimelineProviding)? = nil) {
        self.provider = provider
    }

    var body: some View {
        AstralModalNavigationView {
            ZStack {
                AstralLookBackdrop()

                WordSyncedLyricsView(provider: provider)
            }
            .navigationTitle("Lyrics")
            .navigationBarTitleDisplayMode(.inline)
            .astralDarkNavigationBar()
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .accessibilityLabel("Done")
                    .accessibilityHint("Closes the lyrics sheet")
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(lookStore.tokens.accent)
    }
}
