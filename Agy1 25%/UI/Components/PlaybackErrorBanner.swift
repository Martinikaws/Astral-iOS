// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import SwiftUI

/// Dismissible banner for the message in `PlaybackStore.errorMessage` (playback and queue failures from the core).
@MainActor
struct PlaybackErrorBanner: View {
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        if let message = playback.errorMessage, !message.isEmpty {
            HStack(alignment: .top, spacing: tokens.spacingSmall) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundColor(tokens.accent)
                    .padding(.top, 2)
                    .accessibilityHidden(true)

                Text(message)
                    .font(.footnote)
                    .foregroundColor(tokens.primaryText)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    playback.dismissError()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(tokens.secondaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .accessibilityHidden(true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss error")
                .accessibilityHint("Dismisses this playback error")
            }
            .padding(.leading, tokens.spacingMedium)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                    .fill(tokens.resolvedElevatedSurface(reduceTransparency: reduceTransparency))
            )
            .overlay(
                RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                    .stroke(tokens.hairline, lineWidth: 1)
            )
            .padding(.horizontal, tokens.spacingMedium)
            .padding(.top, tokens.spacingSmall)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Playback error: \(message)")
        }
    }
}
