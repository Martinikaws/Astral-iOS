// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI

@MainActor
struct PodcastPlayerContentView: View {
    let track: TrackItem
    let usesGlassPills: Bool
    let maxArtworkSide: CGFloat
    let onOpenQueue: @MainActor () -> Void
    let onOpenShow: (@MainActor (PodcastEpisodeDetails) -> Void)?
    let onArtworkDragChanged: (@MainActor (CGFloat) -> Void)?
    let onArtworkDragEnded: (@MainActor (CGFloat, CGFloat) -> Void)?
    let onArtworkDragCancelled: (@MainActor () -> Void)?

    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var isSpeedSheetPresented: Bool = false
    @State private var isSleepTimerSheetPresented: Bool = false
    @State private var isEpisodeNotesSheetPresented: Bool = false

    init(
        track: TrackItem,
        usesGlassPills: Bool = false,
        maxArtworkSide: CGFloat = 300,
        onOpenQueue: @escaping @MainActor () -> Void,
        onOpenShow: (@MainActor (PodcastEpisodeDetails) -> Void)? = nil,
        onArtworkDragChanged: (@MainActor (CGFloat) -> Void)? = nil,
        onArtworkDragEnded: (@MainActor (CGFloat, CGFloat) -> Void)? = nil,
        onArtworkDragCancelled: (@MainActor () -> Void)? = nil
    ) {
        self.track = track
        self.usesGlassPills = usesGlassPills
        self.maxArtworkSide = maxArtworkSide
        self.onOpenQueue = onOpenQueue
        self.onOpenShow = onOpenShow
        self.onArtworkDragChanged = onArtworkDragChanged
        self.onArtworkDragEnded = onArtworkDragEnded
        self.onArtworkDragCancelled = onArtworkDragCancelled
    }

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var activeAccent: Color {
        usesGlassPills ? Color.liftedAccent(fromHex: track.accentHex) : tokens.accent
    }

    private var episodeDetails: PodcastEpisodeDetails? {
        if let mock = MockPodcastCatalog.episode(forTrackID: track.id) {
            return mock
        }
        guard let showURI = playback.currentEpisodeShowURI, !showURI.isEmpty else {
            return nil
        }
        let resolvedShowName = playback.currentEpisodeShowName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (resolvedShowName?.isEmpty == false) ? resolvedShowName! : (track.albumTitle.isEmpty ? track.artistName : track.albumTitle)
        return PodcastEpisodeDetails(
            id: track.id,
            showID: showURI,
            showName: title,
            publishDateLabel: "",
            summary: playback.currentEpisodeSummary ?? "",
            track: track
        )
    }

    private var showName: String {
        episodeDetails?.showName ?? playback.currentEpisodeShowName ?? track.artistName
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

    private var hasArtworkDrag: Bool {
        onArtworkDragChanged != nil || onArtworkDragEnded != nil
    }

    private var podcastArtworkDragGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { value in
                guard abs(value.translation.height) > abs(value.translation.width) else { return }
                onArtworkDragChanged?(max(0, value.translation.height))
            }
            .onEnded { value in
                guard abs(value.translation.height) > abs(value.translation.width) else {
                    onArtworkDragCancelled?()
                    return
                }
                onArtworkDragEnded?(
                    max(0, value.translation.height),
                    max(0, value.predictedEndTranslation.height)
                )
            }
    }

    private var effectiveArtworkSide: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? min(maxArtworkSide, 180) : maxArtworkSide
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: tokens.spacingMedium) {
                        showContextHeader

                        podcastArtwork

                        VStack(spacing: tokens.spacingMedium) {
                            episodeMetadataRow

                            scrubberSection

                            podcastTransportRow
                        }

                        utilityRow
                    }
                    .padding(.vertical, tokens.spacingSmall)
                }
            } else {
                VStack(spacing: 0) {
                    showContextHeader

                    Spacer(minLength: tokens.spacingSmall)

                    podcastArtwork

                    Spacer(minLength: tokens.spacingSmall)

                    VStack(spacing: tokens.spacingMedium) {
                        episodeMetadataRow

                        scrubberSection

                        podcastTransportRow
                    }

                    Spacer(minLength: tokens.spacingSmall)

                    utilityRow
                }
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

    private var podcastArtwork: some View {
        AstralArtworkView(
            url: track.artworkURL,
            accentHex: track.accentHex,
            fallbackSystemImage: "mic.fill",
            cornerRadius: usesGlassPills ? 20 : tokens.cardCornerRadius,
            iconFontSize: 64,
            showsHairline: true
        )
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: effectiveArtworkSide, maxHeight: effectiveArtworkSide)
        .shadow(
            color: usesGlassPills ? Color.black.opacity(0.45) : Color.clear,
            radius: usesGlassPills ? 24 : 0,
            x: 0,
            y: usesGlassPills ? 12 : 0
        )
        .gesture(podcastArtworkDragGesture, including: hasArtworkDrag ? .all : .none)
    }

    @ViewBuilder
    private var showContextHeader: some View {
        if let details = episodeDetails, let onOpenShow {
            Button {
                onOpenShow(details)
            } label: {
                VStack(spacing: 2) {
                    Text("PLAYING FROM SHOW")
                        .tracking(0.8)
                        .font(.caption2.weight(.bold))
                        .foregroundColor(tokens.secondaryText)

                    HStack(spacing: 4) {
                        Text(details.showName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(tokens.primaryText)
                            .multilineTextAlignment(.center)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)

                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(tokens.secondaryText)
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Playing from show \(details.showName)")
            .accessibilityHint("Opens \(details.showName)")
        } else {
            VStack(spacing: 2) {
                Text("PLAYING FROM SHOW")
                    .tracking(0.8)
                    .font(.caption2.weight(.bold))
                    .foregroundColor(tokens.secondaryText)

                Text(showName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(tokens.primaryText)
                    .multilineTextAlignment(.center)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Playing from show \(showName)")
        }
    }

    private var episodeMetadataRow: some View {
        HStack(alignment: .center, spacing: tokens.spacingMedium) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(track.title)
                        .font(.title3)
                        .astralTitleStyle(tokens: tokens)
                        .foregroundColor(tokens.primaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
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
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    .fixedSize(horizontal: false, vertical: true)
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

    private var scrubberSection: some View {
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
                .shadow(
                    color: usesGlassPills ? activeAccent.opacity(0.35) : Color.clear,
                    radius: usesGlassPills ? 14 : 0,
                    x: 0,
                    y: usesGlassPills ? 6 : 0
                )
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

    @ViewBuilder
    private var utilityRow: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: tokens.spacingSmall) {
                HStack(spacing: tokens.spacingSmall) {
                    speedUtilityButton
                    sleepTimerUtilityButton
                }

                HStack(spacing: tokens.spacingSmall) {
                    episodeNotesUtilityButton
                    queueUtilityButton
                }
            }
        } else {
            HStack(spacing: tokens.spacingSmall) {
                speedUtilityButton
                sleepTimerUtilityButton
                episodeNotesUtilityButton
                queueUtilityButton
            }
        }
    }

    private var speedUtilityButton: some View {
        utilityButton(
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
    }

    private var sleepTimerUtilityButton: some View {
        utilityButton(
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
    }

    private var episodeNotesUtilityButton: some View {
        utilityButton(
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
    }

    private var queueUtilityButton: some View {
        utilityButton(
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

    private func utilityButton<Label: View>(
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
                .background {
                    utilityBackground
                }
                .overlay {
                    utilityBorder(isHighlighted: isHighlighted)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(accessibilityHint)
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
    }

    @ViewBuilder
    private var utilityBackground: some View {
        if usesGlassPills {
            if reduceTransparency {
                Capsule()
                    .fill(tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency))
            } else {
                ZStack {
                    Capsule()
                        .fill(.ultraThinMaterial)

                    Capsule()
                        .fill(Color.white.opacity(0.08))
                }
            }
        } else {
            RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                .fill(tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency))
        }
    }

    @ViewBuilder
    private func utilityBorder(isHighlighted: Bool) -> some View {
        let strokeColor = isHighlighted ? activeAccent.opacity(0.65) : tokens.hairline
        if usesGlassPills {
            Capsule()
                .stroke(strokeColor, lineWidth: 1)
        } else {
            RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                .stroke(strokeColor, lineWidth: 1)
        }
    }
}

@MainActor
struct PodcastSpeedSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        AstralModalNavigationView {
            ZStack {
                AstralLookBackdrop()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: tokens.spacingSmall) {
                        ForEach(PodcastPlaybackSpeed.allCases, id: \.id) { speed in
                            let isSelected = playback.playbackSpeed == speed

                            Button {
                                playback.setPlaybackSpeed(speed)
                                dismiss()
                            } label: {
                                HStack {
                                    if dynamicTypeSize.isAccessibilitySize {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(speed.shortLabel)
                                                .font(.body.weight(isSelected ? .semibold : .medium).monospacedDigit())
                                                .foregroundColor(isSelected ? tokens.accent : tokens.primaryText)
                                                .multilineTextAlignment(.leading)

                                            if speed == .x1_0 {
                                                Text("Normal")
                                                    .font(.caption)
                                                    .foregroundColor(tokens.secondaryText)
                                                    .multilineTextAlignment(.leading)
                                            }
                                        }
                                    } else {
                                        Text(speed.shortLabel)
                                            .font(.body.weight(isSelected ? .semibold : .medium).monospacedDigit())
                                            .foregroundColor(isSelected ? tokens.accent : tokens.primaryText)

                                        if speed == .x1_0 {
                                            Text("Normal")
                                                .font(.caption)
                                                .foregroundColor(tokens.secondaryText)
                                        }
                                    }

                                    Spacer(minLength: 0)

                                    if isSelected {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 15, weight: .bold))
                                            .foregroundColor(tokens.accent)
                                            .accessibilityHidden(true)
                                    }
                                }
                                .padding(.horizontal, tokens.spacingMedium)
                                .padding(.vertical, 10)
                                .frame(minHeight: 48)
                                .astralCardChrome(
                                    tokens: tokens,
                                    fill: isSelected
                                        ? tokens.resolvedElevatedSurface(reduceTransparency: reduceTransparency)
                                        : tokens.resolvedSurface(reduceTransparency: reduceTransparency)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(speed.accessibilityLabel)
                            .accessibilityHint("Sets podcast playback speed to \(speed.shortLabel)")
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                    .padding(tokens.spacingMedium)
                }
            }
            .navigationTitle("Playback Speed")
            .navigationBarTitleDisplayMode(.inline)
            .astralDarkNavigationBar()
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .accessibilityLabel("Done")
                    .accessibilityHint("Closes the playback speed selector")
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(lookStore.tokens.accent)
    }
}

@MainActor
struct PodcastSleepTimerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        AstralModalNavigationView {
            ZStack {
                AstralLookBackdrop()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: tokens.spacingSmall) {
                        ForEach(SleepTimerOption.allCases, id: \.id) { option in
                            let isSelected = playback.sleepTimer == option

                            Button {
                                playback.setSleepTimer(option)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(option.title)
                                        .font(.body.weight(isSelected ? .semibold : .medium))
                                        .foregroundColor(isSelected ? tokens.accent : tokens.primaryText)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)

                                    Spacer(minLength: 0)

                                    if isSelected {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 15, weight: .bold))
                                            .foregroundColor(tokens.accent)
                                            .accessibilityHidden(true)
                                    }
                                }
                                .padding(.horizontal, tokens.spacingMedium)
                                .padding(.vertical, 10)
                                .frame(minHeight: 48)
                                .astralCardChrome(
                                    tokens: tokens,
                                    fill: isSelected
                                        ? tokens.resolvedElevatedSurface(reduceTransparency: reduceTransparency)
                                        : tokens.resolvedSurface(reduceTransparency: reduceTransparency)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(option.title)
                            .accessibilityHint("Sets sleep timer to \(option.title)")
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                    .padding(tokens.spacingMedium)
                }
            }
            .navigationTitle("Sleep Timer")
            .navigationBarTitleDisplayMode(.inline)
            .astralDarkNavigationBar()
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .accessibilityLabel("Done")
                    .accessibilityHint("Closes the sleep timer selector")
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(lookStore.tokens.accent)
    }
}

@MainActor
struct PodcastEpisodeNotesSheet: View {
    let track: TrackItem
    let details: PodcastEpisodeDetails?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var showName: String {
        details?.showName ?? track.artistName
    }

    private var summaryText: String {
        details?.summary
            ?? "Episode notes are unavailable for this mock episode. Full show notes will load once Core podcast metadata is wired."
    }

    var body: some View {
        AstralModalNavigationView {
            ZStack {
                AstralLookBackdrop()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: tokens.spacingMedium) {
                        if dynamicTypeSize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                                episodeNotesArtwork
                                episodeNotesHeaderText
                            }
                        } else {
                            HStack(spacing: tokens.spacingMedium) {
                                episodeNotesArtwork
                                episodeNotesHeaderText
                                Spacer(minLength: 0)
                            }
                        }

                        VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                            Text("About This Episode")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(tokens.primaryText)
                                .accessibilityAddTraits(.isHeader)

                            Text(summaryText)
                                .font(.body)
                                .foregroundColor(tokens.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(tokens.spacingMedium)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .astralCardChrome(tokens: tokens)
                    }
                    .padding(tokens.spacingMedium)
                }
            }
            .navigationTitle("Episode Notes")
            .navigationBarTitleDisplayMode(.inline)
            .astralDarkNavigationBar()
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .accessibilityLabel("Done")
                    .accessibilityHint("Closes episode notes")
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(lookStore.tokens.accent)
    }

    private var episodeNotesArtwork: some View {
        AstralArtworkView(
            url: track.artworkURL,
            accentHex: track.accentHex,
            fallbackSystemImage: "mic.fill",
            cornerRadius: tokens.controlCornerRadius,
            iconFontSize: 24,
            showsHairline: true
        )
        .frame(width: 60, height: 60)
    }

    private var episodeNotesHeaderText: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(track.title)
                .font(.headline)
                .foregroundColor(tokens.primaryText)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)

            Text(showName)
                .font(.subheadline)
                .foregroundColor(tokens.secondaryText)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)

            if let publishDate = details?.publishDateLabel {
                Text(publishDate)
                    .font(.caption)
                    .foregroundColor(tokens.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
