// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Round 3 SponsorBlock "Skipped" toast with Undo + MediaInfoData builder for TrackItem.

import Foundation
import SwiftUI

@MainActor
struct SponsorBlockToastBanner: View {
    @EnvironmentObject private var sponsorToast: SponsorBlockToastStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        if let toast = sponsorToast.activeToast {
            HStack(spacing: tokens.spacingSmall) {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(tokens.accent)
                    .accessibilityHidden(true)

                Text(toast.message)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(tokens.primaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 4)

                Button {
                    sponsorToast.undo()
                } label: {
                    Text("Undo")
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(tokens.onAccent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(tokens.accent))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Undo sponsor skip")
                .accessibilityHint("Seeks back to the start of the skipped segment")

                Button {
                    sponsorToast.dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(tokens.secondaryText)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss skipped notice")
            }
            .padding(.horizontal, tokens.spacingMedium)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: tokens.cardCornerRadius, style: .continuous)
                    .fill(tokens.resolvedElevatedSurface(reduceTransparency: reduceTransparency))
            )
            .overlay(
                RoundedRectangle(cornerRadius: tokens.cardCornerRadius, style: .continuous)
                    .stroke(tokens.accent.opacity(0.45), lineWidth: 1)
            )
            .padding(.horizontal, tokens.spacingMedium)
            .padding(.vertical, 6)
            .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            .accessibilityElement(children: .contain)
        }
    }
}

@MainActor
struct MediaInfoSheetContainer: View {
    let data: MediaInfoData
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            MediaInfoCreditsView(data: data)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .navigationViewStyle(.stack)
    }
}

extension MediaInfoData {
    static func from(track: TrackItem, providerName: String?) -> MediaInfoData {
        var rows: [MediaInfoData.Row] = []
        if !track.artistName.isEmpty {
            rows.append(.init(label: "Artist", value: track.artistName))
        }
        if !track.albumTitle.isEmpty {
            rows.append(.init(label: "Album", value: track.albumTitle))
        }
        if track.durationSeconds > 0 {
            rows.append(.init(label: "Duration", value: MockCatalog.formatTime(Double(track.durationSeconds))))
        }
        if track.isExplicit {
            rows.append(.init(label: "Content Rating", value: "Explicit"))
        }
        if let providerName, !providerName.isEmpty {
            rows.append(.init(label: "Source", value: providerName))
        } else if track.id.hasPrefix("local:file:") {
            rows.append(.init(label: "Source", value: "Local File"))
        }
        rows.append(.init(label: "Identifier", value: track.id))

        let subtitleParts = [track.artistName, track.albumTitle].filter { !$0.isEmpty }
        var credits: [MediaInfoData.Credit] = []
        if !track.artistName.isEmpty {
            let names = track.artistName
                .components(separatedBy: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !names.isEmpty {
                credits.append(.init(role: "Performed by", names: names))
            }
        }

        return MediaInfoData(
            title: track.title,
            subtitle: subtitleParts.joined(separator: " · "),
            info: rows,
            credits: credits
        )
    }
}
