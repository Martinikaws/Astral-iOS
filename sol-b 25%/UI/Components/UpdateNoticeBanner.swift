// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import Foundation
import SwiftUI

/// Dismissible in-app update notice banner with a link to the newer build.
/// Renders nothing when no newer update notice is available (or while the feature URL is nil).
@MainActor
struct UpdateNoticeBanner: View {
    @EnvironmentObject private var updateStore: AppUpdateStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        if let notice = updateStore.availableUpdate {
            VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                HStack(alignment: .top, spacing: tokens.spacingSmall) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.subheadline)
                        .foregroundColor(tokens.accent)
                        .padding(.top, 2)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Update Available")
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(tokens.primaryText)
                            .fixedSize(horizontal: false, vertical: true)

                        Text("Astral \(notice.version) (build \(notice.build)) is available.")
                            .font(.footnote)
                            .foregroundColor(tokens.secondaryText)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Button {
                        updateStore.dismissNotice()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(tokens.secondaryText)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                            .accessibilityHidden(true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss update notice")
                    .accessibilityHint("Hides this update notice until a newer version is released")
                }

                Button {
                    openURL(notice.url)
                } label: {
                    HStack(spacing: 6) {
                        Text("View Update")
                            .font(.caption.weight(.semibold))
                        Image(systemName: "arrow.up.right")
                            .font(.caption2.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    .foregroundColor(tokens.onAccent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(minWidth: 44, minHeight: 44)
                    .background(
                        RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                            .fill(tokens.accent)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.bottom, 8)
                .accessibilityLabel("View update for Astral \(notice.version)")
                .accessibilityHint("Opens the update link in your browser")
            }
            .padding(.leading, tokens.spacingMedium)
            .padding(.trailing, 4)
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
            .accessibilityLabel("Update available: Astral \(notice.version), build \(notice.build)")
        }
    }
}
