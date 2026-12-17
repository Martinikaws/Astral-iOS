// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI

/// Presentation variants for the reusable iPad queue panel across Astral Basic,
/// Starry Night (1/2/3-pane slots), and Squared (portrait middle / landscape right stage).
enum TabletQueuePresentationStyle: Equatable, Sendable {
    /// Astral Basic bottom queue overlay/sheet: 20 pt header inset, 22 pt title,
    /// 64 pt rows, 48 pt section headings, 48 pt art with 4 pt corners, 12 pt art gap,
    /// and a footer with Shuffle/Repeat + Sleep Timer controls.
    case basicSheet

    /// Starry Night embedded 1-pane / 2-pane / 3-pane panel: top playback mode controls
    /// (Shuffle/Repeat) + Edit toggle, 60 pt rows, 48 pt art with 8 pt corners, 12 pt art gap.
    case starryPanel

    /// Squared portrait middle / landscape right stage: optional History section,
    /// Now Playing, Next Up, 8 pt vertical padding, 18 pt leading heading inset,
    /// 18/6/6/6 pt row padding, and inline Edit toggle.
    case squaredStage
}

/// Navigator-free tablet queue view supporting drag reorder, swipe delete, VoiceOver actions,
/// occurrence-unique row identity, and Look-specific presentation metrics.
@MainActor
struct TabletQueueView: View {
    private struct HistoryEntry: Identifiable, Equatable {
        let id: String
        let track: TrackItem
    }

    let style: TabletQueuePresentationStyle
    let onDismiss: (@MainActor () -> Void)?
    let onOpenSleepTimer: (@MainActor () -> Void)?
    let onUserInteraction: (@MainActor () -> Void)?

    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var editMode: EditMode = .inactive
    @State private var isSleepTimerDialogPresented: Bool = false

    init(
        style: TabletQueuePresentationStyle,
        onDismiss: (@MainActor () -> Void)? = nil,
        onOpenSleepTimer: (@MainActor () -> Void)? = nil,
        onUserInteraction: (@MainActor () -> Void)? = nil
    ) {
        self.style = style
        self.onDismiss = onDismiss
        self.onOpenSleepTimer = onOpenSleepTimer
        self.onUserInteraction = onUserInteraction
    }

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var isRepeatActive: Bool {
        if case .off = playback.repeatMode {
            return false
        }
        return true
    }

    private var activeAccent: Color {
        if style == .squaredStage || tokens.usesFloatingGlassChrome,
           let track = playback.currentTrack {
            return Color.liftedAccent(fromHex: track.accentHex)
        }
        return tokens.accent
    }

    private var allQueueEntries: [QueueEntryItem] {
        playback.queueEntries
    }

    private func isCurrentQueueEntry(_ entry: QueueEntryItem) -> Bool {
        resolvedCurrentIndex == entry.index
    }

    private var resolvedCurrentIndex: Int? {
        if let currentIndex = playback.currentQueueIndex,
           playback.queue.indices.contains(currentIndex) {
            return currentIndex
        }
        if let currentTrack = playback.currentTrack {
            return playback.queue.firstIndex(where: { $0.id == currentTrack.id })
        }
        return nil
    }

    private var currentQueueEntry: QueueEntryItem? {
        let entries = allQueueEntries
        if let currentIndex = resolvedCurrentIndex, entries.indices.contains(currentIndex) {
            return entries[currentIndex]
        }
        return nil
    }

    private var upcomingStartIndex: Int {
        let count = playback.queue.count
        if let currentIndex = resolvedCurrentIndex {
            return min(currentIndex + 1, count)
        }
        return 0
    }

    private var upcomingEntries: [QueueEntryItem] {
        let entries = allQueueEntries
        let start = min(upcomingStartIndex, entries.count)
        guard start < entries.count else { return [] }
        return Array(entries[start..<entries.count])
    }

    private var historyEntries: [HistoryEntry] {
        guard style == .squaredStage else { return [] }
        let currentID = playback.currentTrack?.id
        return playback.recentlyPlayed
            .filter { $0.id != currentID }
            .enumerated()
            .map { offset, track in
                HistoryEntry(id: "history#\(offset)#\(track.id)", track: track)
            }
    }

    private var hasEditableUpcoming: Bool {
        !upcomingEntries.isEmpty
    }

    private var isCompletelyEmpty: Bool {
        playback.queue.isEmpty && playback.currentTrack == nil
    }

    private var basicContextSubtitle: String {
        if playback.isAdPlaying {
            return "Playing Advertisement"
        }
        if let track = playback.currentTrack {
            let album = track.albumTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !album.isEmpty {
                return "Playing from \(album)"
            }
            let artist = track.artistName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !artist.isEmpty {
                return artist
            }
        }
        return playback.queue.isEmpty ? "No tracks queued" : "Playing from Queue"
    }

    // MARK: - Style Metrics

    private var artworkSide: CGFloat { 48 }

    private var artworkCornerRadius: CGFloat {
        switch style {
        case .basicSheet:
            return 4
        case .starryPanel:
            return 8
        case .squaredStage:
            return 8
        }
    }

    private var artworkTextGap: CGFloat { 12 }

    private var rowMinHeight: CGFloat {
        switch style {
        case .basicSheet:
            return 64
        case .starryPanel:
            return 60
        case .squaredStage:
            return 56
        }
    }

    private var headingMinHeight: CGFloat {
        switch style {
        case .basicSheet:
            return 48
        case .starryPanel:
            return 36
        case .squaredStage:
            return 32
        }
    }

    private var headingInsets: EdgeInsets {
        switch style {
        case .basicSheet:
            return EdgeInsets(top: 4, leading: 20, bottom: 2, trailing: 20)
        case .starryPanel:
            return EdgeInsets(top: 6, leading: 16, bottom: 2, trailing: 16)
        case .squaredStage:
            return EdgeInsets(top: 8, leading: 18, bottom: 2, trailing: 12)
        }
    }

    private var rowInsets: EdgeInsets {
        switch style {
        case .basicSheet:
            return EdgeInsets(top: 2, leading: 20, bottom: 2, trailing: 20)
        case .starryPanel:
            return EdgeInsets(top: 3, leading: 12, bottom: 3, trailing: 12)
        case .squaredStage:
            return EdgeInsets(top: 6, leading: 18, bottom: 6, trailing: 6)
        }
    }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            headerSection

            if editMode == .active && hasEditableUpcoming {
                editModeBanner
            }

            if isCompletelyEmpty {
                emptyQueueView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                queueList
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if style == .basicSheet {
                basicFooterBar
            }
        }
        .tint(activeAccent)
        .onChange(of: playback.queue.isEmpty) { isEmpty in
            if isEmpty && editMode != .inactive {
                editMode = .inactive
            }
        }
        .onChange(of: upcomingEntries.isEmpty) { isEmpty in
            if isEmpty && editMode != .inactive {
                editMode = .inactive
            }
        }
        .confirmationDialog(
            "Sleep Timer",
            isPresented: $isSleepTimerDialogPresented,
            titleVisibility: .visible
        ) {
            ForEach(SleepTimerOption.allCases) { option in
                Button(option.title) {
                    onUserInteraction?()
                    playback.setSleepTimer(option)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: - Headers

    @ViewBuilder
    private var headerSection: some View {
        switch style {
        case .basicSheet:
            basicHeader
        case .starryPanel:
            starryHeader
        case .squaredStage:
            squaredHeader
        }
    }

    private var basicHeader: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: tokens.spacingSmall) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Queue")
                        .font(.title2)
                        .astralTitleStyle(tokens: tokens)
                        .foregroundColor(tokens.primaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .accessibilityAddTraits(.isHeader)

                    Text(basicContextSubtitle)
                        .font(.caption)
                        .foregroundColor(tokens.secondaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                }

                Spacer(minLength: 0)

                if hasEditableUpcoming {
                    editToggleButton(inactiveTitle: "Edit", activeTitle: "Done")
                }

                if let onDismiss {
                    dismissButton(action: onDismiss)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 12)

            Rectangle()
                .fill(tokens.hairline)
                .frame(height: 1)
                .accessibilityHidden(true)
        }
    }

    private var starryHeader: some View {
        VStack(spacing: 0) {
            HStack(spacing: tokens.spacingSmall) {
                shuffleButton(compact: false)
                repeatButton(compact: false)

                Spacer(minLength: 0)

                if hasEditableUpcoming {
                    editToggleButton(inactiveTitle: "Edit", activeTitle: "Done")
                }

                if let onDismiss {
                    dismissButton(action: onDismiss)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Rectangle()
                .fill(tokens.hairline)
                .frame(height: 1)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var squaredHeader: some View {
        if hasEditableUpcoming || onDismiss != nil {
            HStack(spacing: tokens.spacingSmall) {
                Text("Queue")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(tokens.secondaryText)
                    .accessibilityAddTraits(.isHeader)

                Spacer(minLength: 0)

                if hasEditableUpcoming {
                    editToggleButton(inactiveTitle: "Edit", activeTitle: "Done")
                }

                if let onDismiss {
                    dismissButton(action: onDismiss)
                }
            }
            .padding(.leading, 18)
            .padding(.trailing, 12)
            .padding(.top, 8)
            .padding(.bottom, 4)
        }
    }

    private var editModeBanner: some View {
        HStack(spacing: tokens.spacingSmall) {
            Image(systemName: "line.3.horizontal")
                .font(.caption.weight(.semibold))
                .foregroundColor(activeAccent)
                .accessibilityHidden(true)

            Text("Drag handles to reorder or swipe to remove.")
                .font(.caption)
                .foregroundColor(tokens.secondaryText)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, style == .basicSheet ? 20 : 18)
        .padding(.vertical, 8)
        .background(tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency))
        .overlay(
            Rectangle()
                .fill(tokens.hairline)
                .frame(height: 1)
                .accessibilityHidden(true),
            alignment: .bottom
        )
    }

    // MARK: - Queue List

    private var queueList: some View {
        let startOffset = upcomingStartIndex
        let history = historyEntries
        let activeEntry = currentQueueEntry
        let fallbackCurrentTrack = activeEntry == nil ? playback.currentTrack : nil

        return List {
            if !history.isEmpty {
                sectionHeadingRow("History")
                    .moveDisabled(true)
                    .deleteDisabled(true)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(headingInsets)

                ForEach(history) { item in
                    historyRow(for: item)
                        .moveDisabled(true)
                        .deleteDisabled(true)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(rowInsets)
                }
            }

            if let activeEntry {
                sectionHeadingRow("Now Playing")
                    .moveDisabled(true)
                    .deleteDisabled(true)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(headingInsets)

                nowPlayingRow(track: activeEntry.track)
                    .moveDisabled(true)
                    .deleteDisabled(true)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(rowInsets)
            } else if let fallbackCurrentTrack {
                sectionHeadingRow("Now Playing")
                    .moveDisabled(true)
                    .deleteDisabled(true)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(headingInsets)

                nowPlayingRow(track: fallbackCurrentTrack)
                    .moveDisabled(true)
                    .deleteDisabled(true)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(rowInsets)
            }

            let manualQueued = playback.manualQueuedEntries
            let contextUpcoming = playback.contextUpcomingEntries

            if !manualQueued.isEmpty {
                HStack {
                    Text("Next in Queue")
                        .font(style == .basicSheet ? .subheadline.weight(.semibold) : .caption.weight(.semibold))
                        .foregroundColor(tokens.secondaryText)
                        .accessibilityAddTraits(.isHeader)

                    Spacer(minLength: 0)

                    Button {
                        onUserInteraction?()
                        playback.clearManualQueue()
                    } label: {
                        Text("Clear")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(activeAccent)
                            .frame(minWidth: 44, minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear Next in Queue")
                }
                .frame(minHeight: headingMinHeight, alignment: .leading)
                .moveDisabled(true)
                .deleteDisabled(true)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(headingInsets)

                ForEach(manualQueued) { entry in
                    upcomingQueueRow(
                        for: entry,
                        isCurrent: false,
                        upcomingStartIndex: startOffset
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(rowInsets)
                }
                .onDelete { offsets in
                    onUserInteraction?()
                    let mapped = IndexSet(offsets.compactMap { manualQueued.indices.contains($0) ? manualQueued[$0].index : nil })
                    playback.removeQueueItems(at: mapped)
                }
            }

            if !contextUpcoming.isEmpty {
                sectionHeadingRow(style == .starryPanel ? "Up Next" : "Next Up")
                    .moveDisabled(true)
                    .deleteDisabled(true)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(headingInsets)

                ForEach(contextUpcoming) { entry in
                    let isCurrent = isCurrentQueueEntry(entry)
                    upcomingQueueRow(
                        for: entry,
                        isCurrent: isCurrent,
                        upcomingStartIndex: startOffset
                    )
                    .deleteDisabled(playback.isLive && isCurrent)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(rowInsets)
                }
                .onMove { source, destination in
                    onUserInteraction?()
                    let mappedSource = IndexSet(source.compactMap { contextUpcoming.indices.contains($0) ? contextUpcoming[$0].index : nil })
                    let mappedDestination: Int
                    if contextUpcoming.indices.contains(destination) {
                        mappedDestination = contextUpcoming[destination].index
                    } else if let last = contextUpcoming.last {
                        mappedDestination = last.index + 1
                    } else {
                        mappedDestination = startOffset + destination
                    }
                    playback.moveQueueItems(from: mappedSource, to: mappedDestination)
                }
                .onDelete { offsets in
                    onUserInteraction?()
                    let mappedOffsets = IndexSet(offsets.compactMap { contextUpcoming.indices.contains($0) ? contextUpcoming[$0].index : nil })
                    playback.removeQueueItems(at: mappedOffsets)
                }
            } else if manualQueued.isEmpty, activeEntry != nil || fallbackCurrentTrack != nil {
                endOfQueueNoteRow
                    .moveDisabled(true)
                    .deleteDisabled(true)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(headingInsets)
            }
        }
        .listStyle(.plain)
        .astralHideScrollContentBackground()
        .environment(\.editMode, $editMode)
        .padding(.vertical, style == .squaredStage ? 8 : 0)
    }

    private func sectionHeadingRow(_ title: String) -> some View {
        HStack {
            Text(title)
                .font(style == .basicSheet ? .subheadline.weight(.semibold) : .caption.weight(.semibold))
                .foregroundColor(tokens.secondaryText)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 0)
        }
        .frame(minHeight: headingMinHeight, alignment: .leading)
    }

    private var endOfQueueNoteRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("End of queue")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(tokens.primaryText)

            Text("Add more tracks from Home, Search, or Library to keep listening.")
                .font(.caption)
                .foregroundColor(tokens.secondaryText)
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Rows

    private func nowPlayingRow(track: TrackItem) -> some View {
        let infoLabel = "\(track.title) by \(track.artistName), \(track.formattedDuration)\(playback.isPlaying ? ", currently playing" : ", paused")"

        return HStack(spacing: artworkTextGap) {
            HStack(spacing: artworkTextGap) {
                rowArtwork(track: track, isCurrent: true)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(track.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(activeAccent)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            .multilineTextAlignment(.leading)

                        if playback.isAdPlaying {
                            adBadge
                        }
                    }

                    Text(playback.isAdPlaying ? "Advertisement" : track.artistName)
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

                if style != .basicSheet && !dynamicTypeSize.isAccessibilitySize {
                    Image(systemName: playback.isPlaying ? "waveform" : "pause.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(activeAccent)
                        .accessibilityHidden(true)

                    Text(track.formattedDuration)
                        .font(.caption.monospacedDigit())
                        .foregroundColor(tokens.secondaryText)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(infoLabel)
            .accessibilityAddTraits(.isSelected)

            if style == .basicSheet {
                basicRowPlayPauseButton
            }
        }
        .padding(.horizontal, rowInternalHorizontalPadding)
        .padding(.vertical, rowInternalVerticalPadding)
        .frame(minHeight: rowMinHeight)
        .background(rowBackground(isCurrent: true))
        .overlay(rowBorder(isCurrent: true))
        .contentShape(RoundedRectangle(cornerRadius: rowCornerRadius, style: .continuous))
    }

    private func upcomingQueueRow(
        for entry: QueueEntryItem,
        isCurrent: Bool,
        upcomingStartIndex: Int
    ) -> some View {
        let track = entry.track
        let index = entry.index
        let canMoveUp = index > upcomingStartIndex
        let canMoveDown = index + 1 < playback.queue.count
        let canRemove = !(playback.isLive && isCurrent)

        return Button {
            guard editMode == .inactive, !playback.isAdPlaying else { return }
            onUserInteraction?()
            playback.selectQueueItem(at: index)
        } label: {
            HStack(spacing: artworkTextGap) {
                rowArtwork(track: track, isCurrent: isCurrent)

                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(isCurrent ? activeAccent : tokens.primaryText)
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
            .padding(.horizontal, rowInternalHorizontalPadding)
            .padding(.vertical, rowInternalVerticalPadding)
            .frame(minHeight: rowMinHeight)
            .background(rowBackground(isCurrent: isCurrent))
            .overlay(rowBorder(isCurrent: isCurrent))
            .contentShape(RoundedRectangle(cornerRadius: rowCornerRadius, style: .continuous))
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
            onUserInteraction?()
            playback.moveQueueItemUp(at: index)
        }
        .astralConditionalAccessibilityAction(canMoveDown, named: "Move Down") {
            onUserInteraction?()
            playback.moveQueueItemDown(at: index)
        }
        .astralConditionalAccessibilityAction(canRemove, named: "Remove from Queue") {
            onUserInteraction?()
            playback.removeQueueItem(at: index)
        }
    }

    private func historyRow(for item: HistoryEntry) -> some View {
        let track = item.track

        return Button {
            guard editMode == .inactive, !playback.isAdPlaying else { return }
            onUserInteraction?()
            if let existingIndex = playback.queue.firstIndex(where: { $0.id == track.id }) {
                playback.selectQueueItem(at: existingIndex)
            } else {
                playback.play(track)
            }
        } label: {
            HStack(spacing: artworkTextGap) {
                rowArtwork(track: track, isCurrent: false)
                    .opacity(0.82)

                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(tokens.primaryText.opacity(0.84))
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .multilineTextAlignment(.leading)

                    Text(track.artistName)
                        .font(.caption)
                        .foregroundColor(tokens.secondaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 0)

                if !dynamicTypeSize.isAccessibilitySize {
                    Text(track.formattedDuration)
                        .font(.caption.monospacedDigit())
                        .foregroundColor(tokens.secondaryText)
                }
            }
            .padding(.horizontal, rowInternalHorizontalPadding)
            .padding(.vertical, rowInternalVerticalPadding)
            .frame(minHeight: rowMinHeight)
            .background(rowBackground(isCurrent: false))
            .overlay(rowBorder(isCurrent: false))
            .contentShape(RoundedRectangle(cornerRadius: rowCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Previously played: \(track.title) by \(track.artistName), \(track.formattedDuration)")
        .accessibilityHint(playback.isAdPlaying ? "Track selection is disabled during an ad" : "Plays \(track.title)")
    }

    private func rowArtwork(track: TrackItem, isCurrent: Bool) -> some View {
        AstralArtworkView(
            url: track.artworkURL,
            accentHex: track.accentHex,
            fallbackSystemImage: isCurrent ? "waveform" : (track.isPodcastEpisode ? "mic.fill" : "music.note"),
            cornerRadius: artworkCornerRadius,
            iconFontSize: 16,
            showsHairline: tokens.showsCardHairline
        )
        .frame(width: artworkSide, height: artworkSide)
    }

    private var adBadge: some View {
        Text("Ad")
            .font(.caption2.weight(.bold))
            .foregroundColor(tokens.onAccent)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(activeAccent)
            )
            .accessibilityHidden(true)
    }

    private var rowCornerRadius: CGFloat {
        switch style {
        case .basicSheet:
            return 10
        case .starryPanel:
            return tokens.cardCornerRadius
        case .squaredStage:
            return 12
        }
    }

    private var rowInternalHorizontalPadding: CGFloat {
        switch style {
        case .basicSheet:
            return 8
        case .starryPanel:
            return 10
        case .squaredStage:
            return 8
        }
    }

    private var rowInternalVerticalPadding: CGFloat {
        switch style {
        case .basicSheet:
            return 6
        case .starryPanel:
            return 6
        case .squaredStage:
            return 4
        }
    }

    private func rowBackground(isCurrent: Bool) -> some View {
        let fill: Color = {
            if isCurrent {
                return tokens.resolvedElevatedSurface(reduceTransparency: reduceTransparency)
            }
            switch style {
            case .basicSheet:
                return Color.clear
            case .starryPanel:
                return tokens.resolvedSurface(reduceTransparency: reduceTransparency).opacity(reduceTransparency ? 1 : 0.72)
            case .squaredStage:
                return Color.clear
            }
        }()

        return RoundedRectangle(cornerRadius: rowCornerRadius, style: .continuous)
            .fill(fill)
    }

    private func rowBorder(isCurrent: Bool) -> some View {
        let strokeColor: Color = {
            if isCurrent {
                return tokens.showsCardHairline ? activeAccent.opacity(0.35) : tokens.hairline
            }
            return (style == .starryPanel && tokens.showsCardHairline) ? tokens.hairline : Color.clear
        }()

        return RoundedRectangle(cornerRadius: rowCornerRadius, style: .continuous)
            .stroke(strokeColor, lineWidth: 1)
    }

    // MARK: - Controls

    private var basicRowPlayPauseButton: some View {
        Button {
            onUserInteraction?()
            playback.togglePlayPause()
        } label: {
            Group {
                if playback.isBuffering {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(activeAccent)
                } else {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(activeAccent)
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .disabled(playback.isAdPlaying)
        .opacity(playback.isAdPlaying ? 0.4 : 1)
        .accessibilityLabel(playback.isBuffering ? "Buffering" : (playback.isPlaying ? "Pause" : "Play"))
        .accessibilityHint(playback.isAdPlaying ? "Disabled during an ad" : (playback.isPlaying ? "Pauses playback" : "Resumes playback"))
    }

    private func editToggleButton(inactiveTitle: String, activeTitle: String) -> some View {
        let isActive = editMode == .active
        return Button {
            onUserInteraction?()
            let nextMode: EditMode = isActive ? .inactive : .active
            if reduceMotion {
                editMode = nextMode
            } else {
                withAnimation(.easeInOut(duration: 0.2)) {
                    editMode = nextMode
                }
            }
        } label: {
            Text(isActive ? activeTitle : inactiveTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(isActive ? tokens.onAccent : tokens.primaryText)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(
                    Capsule()
                        .fill(
                            isActive
                                ? activeAccent
                                : tokens.resolvedSurface(reduceTransparency: reduceTransparency)
                        )
                )
                .overlay(
                    Capsule()
                        .stroke(isActive ? Color.clear : tokens.hairline, lineWidth: 1)
                )
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isActive ? "Finish editing queue" : "Edit queue")
        .accessibilityHint(
            isActive
                ? "Exits queue reordering mode"
                : "Enables drag handles and swipe to remove tracks"
        )
        .accessibilityAddTraits(isActive ? .isSelected : [])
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
        .accessibilityLabel("Close queue")
        .accessibilityHint("Dismisses the playback queue")
    }

    private func shuffleButton(compact: Bool) -> some View {
        Button {
            onUserInteraction?()
            playback.toggleShuffle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "shuffle")
                    .font(.system(size: compact ? 15 : 16, weight: .semibold))
                    .accessibilityHidden(true)

                if !compact && !dynamicTypeSize.isAccessibilitySize {
                    Text("Shuffle")
                        .font(.caption.weight(.semibold))
                }
            }
            .foregroundColor(playback.isShuffled ? tokens.onAccent : tokens.primaryText)
            .padding(.horizontal, compact ? 12 : 12)
            .frame(minWidth: 44, minHeight: 36)
            .background(
                Capsule()
                    .fill(
                        playback.isShuffled
                            ? activeAccent
                            : tokens.resolvedSurface(reduceTransparency: reduceTransparency)
                    )
            )
            .overlay(
                Capsule()
                    .stroke(playback.isShuffled ? Color.clear : tokens.hairline, lineWidth: 1)
            )
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!playback.supportsShuffleRepeat)
        .opacity(playback.supportsShuffleRepeat ? 1 : 0.4)
        .accessibilityLabel(playback.isShuffled ? "Shuffle on" : "Shuffle off")
        .accessibilityHint(playback.supportsShuffleRepeat ? "Toggles shuffle playback" : "Not available during live playback")
        .accessibilityAddTraits(playback.isShuffled ? .isSelected : [])
    }

    private func repeatButton(compact: Bool) -> some View {
        Button {
            onUserInteraction?()
            playback.cycleRepeatMode()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: playback.repeatMode.systemImage)
                    .font(.system(size: compact ? 15 : 16, weight: .semibold))
                    .accessibilityHidden(true)

                if !compact && !dynamicTypeSize.isAccessibilitySize {
                    Text("Repeat")
                        .font(.caption.weight(.semibold))
                }
            }
            .foregroundColor(isRepeatActive ? tokens.onAccent : tokens.primaryText)
            .padding(.horizontal, 12)
            .frame(minWidth: 44, minHeight: 36)
            .background(
                Capsule()
                    .fill(
                        isRepeatActive
                            ? activeAccent
                            : tokens.resolvedSurface(reduceTransparency: reduceTransparency)
                    )
            )
            .overlay(
                Capsule()
                    .stroke(isRepeatActive ? Color.clear : tokens.hairline, lineWidth: 1)
            )
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!playback.supportsShuffleRepeat)
        .opacity(playback.supportsShuffleRepeat ? 1 : 0.4)
        .accessibilityLabel(playback.repeatMode.accessibilityLabel)
        .accessibilityHint(playback.supportsShuffleRepeat ? "Cycles repeat mode" : "Not available during live playback")
        .accessibilityAddTraits(isRepeatActive ? .isSelected : [])
    }

    private var sleepTimerButton: some View {
        let isActive = playback.sleepTimer.isActive
        let badge = playback.sleepTimer.shortBadge

        return Button {
            onUserInteraction?()
            if let onOpenSleepTimer {
                onOpenSleepTimer()
            } else {
                isSleepTimerDialogPresented = true
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isActive ? "moon.zzz.fill" : "moon.zzz")
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityHidden(true)

                Text(badge ?? "Sleep")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundColor(isActive ? tokens.onAccent : tokens.primaryText)
            .padding(.horizontal, 12)
            .frame(minWidth: 44, minHeight: 36)
            .background(
                Capsule()
                    .fill(
                        isActive
                            ? activeAccent
                            : tokens.resolvedSurface(reduceTransparency: reduceTransparency)
                    )
            )
            .overlay(
                Capsule()
                    .stroke(isActive ? Color.clear : tokens.hairline, lineWidth: 1)
            )
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sleep timer")
        .accessibilityValue(playback.sleepTimer.title)
        .accessibilityHint("Chooses when playback stops automatically")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    // MARK: - Basic Footer

    private var basicFooterBar: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(tokens.hairline)
                .frame(height: 1)
                .accessibilityHidden(true)

            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                        HStack(spacing: tokens.spacingSmall) {
                            shuffleButton(compact: true)
                            repeatButton(compact: true)
                        }
                        sleepTimerButton
                    }
                } else {
                    HStack(spacing: tokens.spacingSmall) {
                        shuffleButton(compact: false)
                        repeatButton(compact: false)

                        Spacer(minLength: 0)

                        sleepTimerButton
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency))
        }
    }

    // MARK: - Empty State

    private var emptyQueueView: some View {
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
                    .multilineTextAlignment(.center)
            }
            .padding(tokens.spacingLarge)
            .frame(maxWidth: .infinity)
        }
    }
}
