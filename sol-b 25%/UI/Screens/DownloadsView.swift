// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Round 3 Downloads screen over Agy2's OfflineDownloadManager snapshots & OfflineTrackStore.

import Foundation
import SwiftUI

@MainActor
struct DownloadsView: View {
    @EnvironmentObject private var storage: AppStorageStore
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.tabletPageBottomClearance) private var tabletPageBottomClearance

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var toolbarState: DownloadToolbarState {
        let mapped: [DownloadJobSummaryState] = storage.downloadJobs.map { Self.summaryState($0.state) }
        return DownloadToolbarState(states: mapped)
    }

    var body: some View {
        ZStack {
            AstralLookBackdrop()

            downloadsList
                .tabletCappedWidth(
                    TabletWindowMetrics.maxPageWidth,
                    enabled: tabletMetrics.usesTabletPageAdaptations
                )
        }
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
        .astralDarkNavigationBar()
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if let manager = storage.downloadManager,
                   toolbarState.canPauseAll || toolbarState.canResumeAll || toolbarState.canClearFinished {
                    Menu {
                        if toolbarState.canPauseAll {
                            Button {
                                manager.pauseAll()
                            } label: {
                                Label("Pause All", systemImage: "pause.circle")
                            }
                        }
                        if toolbarState.canResumeAll {
                            Button {
                                manager.resumeAll()
                            } label: {
                                Label("Resume All", systemImage: "play.circle")
                            }
                        }
                        if toolbarState.canClearFinished {
                            Button {
                                manager.clearFinished()
                            } label: {
                                Label("Clear Finished", systemImage: "checkmark.circle")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .foregroundColor(tokens.primaryText)
                            .accessibilityHidden(true)
                    }
                    .accessibilityLabel("Download queue actions")
                }
            }
        }
    }

    @ViewBuilder
    private var downloadsList: some View {
        let baseList = List {
            if !storage.downloadJobs.isEmpty {
                Section {
                    ForEach(storage.downloadJobs) { job in
                        downloadJobRow(job)
                            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                            .listRowSeparatorTint(tokens.hairline)
                    }
                } header: {
                    Text("Queue")
                        .foregroundColor(tokens.secondaryText)
                }
            }

            if !storage.downloadedTracks.isEmpty {
                Section {
                    ForEach(storage.downloadedTracks) { track in
                        downloadedTrackRow(track)
                            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                            .listRowSeparatorTint(tokens.hairline)
                    }
                } header: {
                    HStack {
                        Text("Downloaded")
                        Spacer()
                        Text(DownloadFormattingLogic.formatByteCount(storage.offlineTracks.totalBytes()))
                            .font(.caption.monospacedDigit())
                    }
                    .foregroundColor(tokens.secondaryText)
                }
            }

            if storage.downloadJobs.isEmpty && storage.downloadedTracks.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(
                            storage.hasDownloadBackend ? "No Downloads Yet" : "Downloads Unavailable",
                            systemImage: "arrow.down.circle"
                        )
                        .font(.headline)
                        .foregroundColor(tokens.primaryText)

                        Text(
                            storage.hasDownloadBackend
                                ? "Tracks you download for offline listening will appear here with live progress and queue controls."
                                : "Offline download fetching is not yet connected for this provider. Downloaded tracks and active transfers will appear here once enabled."
                        )
                        .font(.subheadline)
                        .foregroundColor(tokens.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 8)
                    .accessibilityElement(children: .combine)
                    .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                    .listRowSeparatorTint(tokens.hairline)
                }
            }
        }
        .listStyle(.insetGrouped)
        .astralHideScrollContentBackground()

        if tabletMetrics.usesTabletPageAdaptations {
            baseList
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if tabletPageBottomClearance > 0 {
                        Color.clear
                            .frame(height: tabletPageBottomClearance)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
        } else {
            baseList
        }
    }

    private func downloadJobRow(_ job: OfflineDownloadJob) -> some View {
        let summary = Self.summaryState(job.state)
        let statusText = DownloadFormattingLogic.statusLabel(
            for: summary,
            progress: job.progress,
            errorMessage: job.errorMessage
        )

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: tokens.spacingSmall) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(job.request.title.isEmpty ? job.id : job.request.title)
                        .font(.body.weight(.semibold))
                        .foregroundColor(tokens.primaryText)
                        .lineLimit(1)

                    if !job.request.artist.isEmpty {
                        Text(job.request.artist)
                            .font(.subheadline)
                            .foregroundColor(tokens.secondaryText)
                            .lineLimit(1)
                    }

                    Text(statusText)
                        .font(.caption)
                        .foregroundColor(
                            (job.state == .failed || job.state == .unavailable)
                                ? Color.orange
                                : tokens.secondaryText
                        )
                        .lineLimit(2)
                }

                Spacer(minLength: 8)

                jobActionButtons(for: job)
            }

            if job.state == .running {
                if job.progress >= 0 && job.progress <= 1 && job.progress.isFinite {
                    ProgressView(value: job.progress, total: 1.0)
                        .tint(tokens.accent)
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(tokens.accent)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func jobActionButtons(for job: OfflineDownloadJob) -> some View {
        if let manager = storage.downloadManager {
            HStack(spacing: 4) {
                switch job.state {
                case .queued, .running:
                    Button {
                        manager.pause(job.id)
                    } label: {
                        Image(systemName: "pause.circle")
                            .font(.system(size: 20))
                            .foregroundColor(tokens.accent)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Pause download for \(job.request.title)")
                case .paused:
                    Button {
                        manager.resume(job.id)
                    } label: {
                        Image(systemName: "play.circle")
                            .font(.system(size: 20))
                            .foregroundColor(tokens.accent)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Resume download for \(job.request.title)")
                case .failed, .unavailable:
                    Button {
                        manager.retry(job.id)
                    } label: {
                        Image(systemName: "arrow.clockwise.circle")
                            .font(.system(size: 20))
                            .foregroundColor(tokens.accent)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Retry download for \(job.request.title)")
                case .done:
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundColor(tokens.accent)
                        .accessibilityLabel("Downloaded")
                }

                Button {
                    manager.cancel(job.id)
                } label: {
                    Image(systemName: "xmark.circle")
                        .font(.system(size: 20))
                        .foregroundColor(tokens.secondaryText)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(job.state == .done ? "Remove \(job.request.title) from list" : "Cancel download for \(job.request.title)")
            }
        }
    }

    private func downloadedTrackRow(_ track: OfflineTrack) -> some View {
        HStack(spacing: tokens.spacingMedium) {
            Button {
                playback.playDownloadedTrack(track.trackId)
            } label: {
                HStack(spacing: tokens.spacingMedium) {
                    AstralArtworkView(
                        url: URL(string: track.coverUrl),
                        accentHex: 0x1F6F54,
                        fallbackSystemImage: track.isEpisode ? "mic.fill" : "arrow.down.circle.fill",
                        cornerRadius: 8,
                        iconFontSize: 18,
                        showsHairline: false
                    )
                    .frame(width: 44, height: 44)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title.isEmpty ? track.trackId : track.title)
                            .font(.body.weight(.semibold))
                            .foregroundColor(tokens.primaryText)
                            .lineLimit(1)

                        Text(
                            [
                                track.artist,
                                DownloadFormattingLogic.formatByteCount(track.bytes),
                            ]
                            .filter { !$0.isEmpty }
                            .joined(separator: " · ")
                        )
                        .font(.caption)
                        .foregroundColor(tokens.secondaryText)
                        .lineLimit(1)
                    }

                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play downloaded track \(track.title)")

            Button(role: .destructive) {
                storage.removeDownloadedTrack(trackId: track.trackId)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 16))
                    .foregroundColor(tokens.secondaryText)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove downloaded file for \(track.title)")
        }
        .padding(.vertical, 2)
    }

    private static func summaryState(_ state: OfflineDownloadJobState) -> DownloadJobSummaryState {
        switch state {
        case .queued: return .queued
        case .running: return .running
        case .paused: return .paused
        case .failed: return .failed
        case .unavailable: return .unavailable
        case .done: return .done
        }
    }
}
