// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Round 3/4 Source Picker, "Why this source?", and "Stats for Nerds" audio/output diagnostics sheet.
// Reads real Core playback source/quality state and AVAudioSession output route every second while open.
// Never fabricates codec/bitrate metrics for encrypted WKWebView provider streams.

import AVFoundation
import Foundation
import SwiftUI

@MainActor
struct SourceDiagnosticsSheetView: View {
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var storage: AppStorageStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var outputRouteName: String = "Default Output"
    @State private var outputPortType: String = ""
    @State private var hardwareSampleRateHz: Double = 0
    @State private var ioBufferDurationMs: Double = 0

    private var tokens: AstralLookTokens { lookStore.tokens }

    private var activeBackend: PlaybackAudioBackend {
        switch playback.activePlaybackSource {
        case .download, .authorized:
            return .nativeAVPlayer
        case .provider, .automatic, .none:
            return .webViewProvider
        }
    }

    var body: some View {
        NavigationView {
            ZStack {
                AstralLookBackdrop()

                List {
                    if !playback.availablePlaybackSources.isEmpty {
                        sourcePickerSection
                    }

                    whyThisSourceSection
                    statsForNerdsSection
                }
                .listStyle(.insetGrouped)
                .astralHideScrollContentBackground()
            }
            .navigationTitle("Source & Diagnostics")
            .navigationBarTitleDisplayMode(.inline)
            .astralDarkNavigationBar()
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                refreshAudioSessionMetrics()
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard !Task.isCancelled else { break }
                    refreshAudioSessionMetrics()
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var sourcePickerSection: some View {
        Section {
            ForEach(playback.availablePlaybackSources, id: \.self) { source in
                let isSelected = playback.activePlaybackSource == source
                Button {
                    playback.selectPlaybackSource(source)
                } label: {
                    HStack(spacing: tokens.spacingMedium) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(PlaybackDiagnosticsLogic.sourceDisplayName(rawSource: source.rawValue))
                                .font(.body.weight(isSelected ? .semibold : .regular))
                                .foregroundColor(isSelected ? tokens.accent : tokens.primaryText)
                            Text(PlaybackDiagnosticsLogic.sourceExplanation(rawSource: source.rawValue))
                                .font(.caption)
                                .foregroundColor(tokens.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer(minLength: 8)

                        if playback.isSelectingSource && !isSelected {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .scaleEffect(0.8)
                                .tint(tokens.accent)
                        } else if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(tokens.accent)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(playback.isSelectingSource)
                .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
                .listRowSeparatorTint(tokens.hairline)
            }
        } header: {
            Text("Playback Source")
                .foregroundColor(tokens.secondaryText)
        } footer: {
            Text("Explicitly choosing a download or local file keeps the current track and position without silently falling back to a network stream.")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private var whyThisSourceSection: some View {
        let capabilities = AudioPipelineCapabilities.forBackend(activeBackend)
        return Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(PlaybackDiagnosticsLogic.sourceDisplayName(rawSource: playback.activePlaybackSource?.rawValue))
                    .font(.headline)
                    .foregroundColor(tokens.primaryText)
                Text(PlaybackDiagnosticsLogic.sourceExplanation(rawSource: playback.activePlaybackSource?.rawValue))
                    .font(.subheadline)
                    .foregroundColor(tokens.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                if let reason = capabilities.equalizer.unavailableReason {
                    Divider().background(tokens.hairline)
                    Text(reason)
                        .font(.caption)
                        .foregroundColor(tokens.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)
            .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
        } header: {
            Text("Why This Source?")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private var statsForNerdsSection: some View {
        Section {
            if let track = playback.currentTrack {
                diagRow("Item", value: track.title)
                diagRow("Identifier", value: track.id)
            } else {
                diagRow("Item", value: "Nothing playing")
            }

            diagRow(
                "Active Source",
                value: PlaybackDiagnosticsLogic.sourceDisplayName(rawSource: playback.activePlaybackSource?.rawValue)
            )
            diagRow(
                "Streaming Quality",
                value: "\(PlaybackDiagnosticsLogic.qualityDisplayName(rawQuality: playback.streamingQuality.rawValue))\(playback.qualityAccepted ? " (applied)" : " (best effort)")"
            )
            diagRow("Data Saver", value: storage.settings.dataSaverEnabled ? "On" : "Off")
            if playback.isCurrentItemPodcast {
                diagRow("Episode Speed", value: PlaybackDiagnosticsLogic.formatEpisodeSpeed(playback.playbackSpeed.rawValue))
            }
            if playback.isCurrentItemLiveRadio {
                diagRow("Stream Mode", value: "Live Radio (seeking disabled)")
            }
            diagRow("Playback State", value: playbackStatusSummary)
            diagRow("Audio Output", value: outputPortType.isEmpty ? outputRouteName : "\(outputRouteName) (\(outputPortType))")
            if hardwareSampleRateHz > 0 {
                diagRow("Output Sample Rate", value: String(format: "%.1f kHz", hardwareSampleRateHz / 1_000.0))
            }
            if ioBufferDurationMs > 0 {
                diagRow("I/O Buffer", value: String(format: "%.1f ms", ioBufferDurationMs))
            }
            if let error = playback.errorMessage, !error.isEmpty {
                diagRow("Last Error", value: error)
            }
        } header: {
            Text("Stats for Nerds")
                .foregroundColor(tokens.secondaryText)
        } footer: {
            Text("For Spotify and YouTube Music web playback, stream decoding stays encrypted inside WebKit; only verified player and system output metrics are reported.")
                .foregroundColor(tokens.secondaryText)
        }
    }

    private var playbackStatusSummary: String {
        if playback.isAdPlaying { return "Ad break" }
        if playback.isBuffering { return "Buffering" }
        return playback.isPlaying ? "Playing" : "Paused"
    }

    private func diagRow(_ label: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(.caption)
                .foregroundColor(tokens.secondaryText)
                .frame(width: 120, alignment: .leading)
            Text(value)
                .font(.caption.monospaced())
                .foregroundColor(tokens.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .listRowBackground(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
        .listRowSeparatorTint(tokens.hairline)
    }

    private func refreshAudioSessionMetrics() {
        let session = AVAudioSession.sharedInstance()
        if let output = session.currentRoute.outputs.first {
            outputRouteName = output.portName.isEmpty ? "Default Output" : output.portName
            outputPortType = output.portType.rawValue
        } else {
            outputRouteName = "Default Output"
            outputPortType = ""
        }
        hardwareSampleRateHz = session.sampleRate
        ioBufferDurationMs = session.ioBufferDuration * 1_000.0
    }
}
