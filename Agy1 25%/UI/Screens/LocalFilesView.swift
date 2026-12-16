// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Round 3 Local Audio Files surface: imports audio from Files (.fileImporter) into app storage
// and plays via AstralCoreService.play(_:authorizedURL:).

import Foundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct LocalFilesView: View {
    @EnvironmentObject private var localFiles: LocalFilesStore
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.tabletMetrics) private var tabletMetrics
    @Environment(\.tabletPageBottomClearance) private var tabletPageBottomClearance

    @State private var isImporterPresented = false
    @State private var searchText = ""

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var filteredItems: [LocalAudioFileItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return localFiles.items }
        return localFiles.items.filter { item in
            item.title.lowercased().contains(query)
                || item.artist.lowercased().contains(query)
                || item.album.lowercased().contains(query)
        }
    }

    var body: some View {
        ZStack {
            AstralLookBackdrop()

            contentList
                .tabletCappedWidth(
                    TabletWindowMetrics.maxPageWidth,
                    enabled: tabletMetrics.usesTabletPageAdaptations
                )
        }
        .navigationTitle("Local Files")
        .navigationBarTitleDisplayMode(.inline)
        .astralDarkNavigationBar()
        .searchable(text: $searchText, prompt: "Filter local files")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    isImporterPresented = true
                } label: {
                    Label("Import Audio", systemImage: "plus")
                }
                .accessibilityLabel("Import local audio files")
            }
        }
        .fileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: [.audio],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                Task { @MainActor in
                    await localFiles.importFiles(urls: urls)
                }
            case .failure(let error):
                localFiles.lastError = error.localizedDescription
            }
        }
    }

    @ViewBuilder
    private var contentList: some View {
        let baseList = List {
            if let error = localFiles.lastError, !error.isEmpty {
                Section {
                    HStack(spacing: tokens.spacingSmall) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                            .accessibilityHidden(true)
                        Text(error)
                            .font(.subheadline)
                            .foregroundColor(tokens.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                    .listRowSeparatorTint(tokens.hairline)
                }
            }

            if filteredItems.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(
                            localFiles.items.isEmpty ? "No Local Audio Files" : "No Matching Files",
                            systemImage: "folder.fill"
                        )
                        .font(.headline)
                        .foregroundColor(tokens.primaryText)

                        Text(
                            localFiles.items.isEmpty
                                ? "Import MP3, M4A, AAC, FLAC, or WAV files from the Files app to play them natively inside Astral."
                                : "Try a different title or artist filter."
                        )
                        .font(.subheadline)
                        .foregroundColor(tokens.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)

                        if localFiles.items.isEmpty {
                            Button {
                                isImporterPresented = true
                            } label: {
                                Label("Import from Files", systemImage: "square.and.arrow.down")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(tokens.onAccent)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    .background(
                                        Capsule().fill(tokens.accent)
                                    )
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 4)
                            .accessibilityLabel("Import audio from Files")
                        }
                    }
                    .padding(.vertical, 8)
                    .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                    .listRowSeparatorTint(tokens.hairline)
                }
            } else {
                Section {
                    ForEach(filteredItems) { item in
                        localFileRow(item)
                            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                            .listRowSeparatorTint(tokens.hairline)
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { filteredItems[$0].id }
                        for id in ids {
                            localFiles.remove(id: id)
                        }
                    }
                } header: {
                    Text(filteredItems.count == 1 ? "1 File" : "\(filteredItems.count) Files")
                        .foregroundColor(tokens.secondaryText)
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

    private func localFileRow(_ item: LocalAudioFileItem) -> some View {
        let track = item.toTrackItem()
        let isCurrent = playback.currentTrack?.id == track.id

        return Button {
            playback.playLocalFile(track: track, fileURL: localFiles.fileURL(for: item))
        } label: {
            HStack(spacing: tokens.spacingMedium) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(hex: track.accentHex))
                        .frame(width: 44, height: 44)
                    Image(systemName: isCurrent && playback.isPlaying ? "waveform" : "music.note")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(.white)
                }
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.body.weight(.semibold))
                        .foregroundColor(isCurrent ? tokens.accent : tokens.primaryText)
                        .lineLimit(1)

                    Text(
                        [
                            item.artist,
                            item.durationSeconds > 0 ? MockCatalog.formatTime(Double(item.durationSeconds)) : "",
                            DownloadFormattingLogic.formatByteCount(item.fileSizeBytes),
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
        .accessibilityLabel("\(item.title), \(item.artist)")
        .accessibilityHint("Plays this local audio file")
        .contextMenu {
            Button {
                playback.playLocalFile(track: track, fileURL: localFiles.fileURL(for: item))
            } label: {
                Label("Play", systemImage: "play.fill")
            }

            Button(role: .destructive) {
                localFiles.remove(id: item.id)
            } label: {
                Label("Delete Local File", systemImage: "trash")
            }
        }
    }
}
