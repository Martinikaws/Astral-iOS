// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import SwiftUI

/// Dismissible banner for the message in `PlaybackStore.errorMessage` (playback and queue failures from the core).
@MainActor
struct PlaybackErrorBanner: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        if let message = playback.errorMessage, !message.isEmpty {
            VStack(alignment: .leading, spacing: tokens.spacingSmall) {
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

                HStack(spacing: tokens.spacingSmall) {
                    Button {
                        router.closeNowPlaying()
                        router.isDevicesSheetPresented = true
                    } label: {
                        Label("Devices", systemImage: "airplayaudio")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(tokens.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(tokens.resolvedSurface(reduceTransparency: reduceTransparency)))
                    }
                    .buttonStyle(.plain)

                    Button {
                        router.closeNowPlaying()
                        router.isSourceDiagnosticsPresented = true
                    } label: {
                        Label("Diagnostics", systemImage: "waveform.path.ecg")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(tokens.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(tokens.resolvedSurface(reduceTransparency: reduceTransparency)))
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 0)

                    if AstralDiagnosticsConfig.isEnabled {
                        SendLogsButton(source: "playbackError", style: .compactBanner)
                    }
                }
                .padding(.bottom, 8)
                .padding(.trailing, 8)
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
            .accessibilityLabel("Playback error: \(message)")
        }
    }
}

/// Dismissible confirmation or error banner for track like/unlike operations.
@MainActor
struct LibraryFeedbackBannerView: View {
    let onSignIn: (@MainActor () -> Void)?

    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(onSignIn: (@MainActor () -> Void)? = nil) {
        self.onSignIn = onSignIn
    }

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        if let feedback = playback.libraryFeedback {
            VStack(alignment: .leading, spacing: tokens.spacingSmall) {
                HStack(alignment: .top, spacing: tokens.spacingSmall) {
                    Image(systemName: iconName(for: feedback.kind))
                        .font(.subheadline)
                        .foregroundColor(tokens.accent)
                        .padding(.top, 2)
                        .accessibilityHidden(true)

                    Text(feedback.message)
                        .font(.footnote)
                        .foregroundColor(tokens.primaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button {
                        playback.dismissLibraryFeedback()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(tokens.secondaryText)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                            .accessibilityHidden(true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss library notice")
                    .accessibilityHint("Dismisses this library message")
                }

                if case .unconfirmed(let track) = feedback.kind {
                    let isRefreshing = playback.isLikeInProgress(track)
                    Button {
                        playback.refreshLikeStatus(for: track, announceResult: true)
                    } label: {
                        Text(isRefreshing ? "Refreshing…" : "Refresh Status")
                            .font(.caption.weight(.semibold))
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
                    .disabled(isRefreshing)
                    .opacity(isRefreshing ? 0.6 : 1)
                    .padding(.bottom, 8)
                    .accessibilityLabel("Refresh saved status for \(track.title)")
                    .accessibilityHint("Checks Spotify to confirm whether this track is liked")
                } else if feedback.requiresSignIn, let onSignIn {
                    Button {
                        playback.dismissLibraryFeedback()
                        onSignIn()
                    } label: {
                        Text("Sign In")
                            .font(.caption.weight(.semibold))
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
                    .accessibilityLabel("Sign in again")
                    .accessibilityHint("Returns to sign-in to reconnect your account")
                }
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
            .accessibilityLabel(accessibilityPrefix(for: feedback.kind) + feedback.message)
        }
    }

    private func iconName(for kind: LibraryFeedbackBanner.Kind) -> String {
        switch kind {
        case .confirmed:
            return "checkmark.circle.fill"
        case .error:
            return "exclamationmark.triangle.fill"
        case .unconfirmed:
            return "arrow.clockwise.circle.fill"
        }
    }

    private func accessibilityPrefix(for kind: LibraryFeedbackBanner.Kind) -> String {
        switch kind {
        case .confirmed:
            return "Library update: "
        case .error:
            return "Library error: "
        case .unconfirmed:
            return "Library status unconfirmed: "
        }
    }
}
