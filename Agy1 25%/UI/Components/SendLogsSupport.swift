// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
//
// iOS 15+ "Send Logs" UI button and `UIActivityViewController` share-sheet wrapper.
// Do not use unguarded `ShareLink` (iOS 16+); `UIActivityViewController` works on iOS 15+.

import Foundation
import SwiftUI
import UIKit

/// Builds a redacted `DiagnosticStateSnapshot` from current UI/Core state and packages
/// a temporary `.zip` via `DiagnosticArchiveBuilder`.
@MainActor
enum AstralDiagnosticsExporter {
    static func captureSnapshot(
        session: SessionStore,
        playback: PlaybackStore
    ) -> DiagnosticStateSnapshot {
        let device = DeviceDiagnosticsInfo.captureOnMainActor()

        let authStageLabel: String
        switch session.authStage {
        case .welcome:
            authStageLabel = "welcome"
        case .signedIn:
            authStageLabel = "signedIn"
        }

        let coreState = session.core?.signInState ?? session.signInState
        let signInStateLabel: String
        switch coreState {
        case .idle:
            signInStateLabel = "idle"
        case .connecting:
            signInStateLabel = "connecting"
        case .needsSignIn:
            signInStateLabel = "needsSignIn"
        case .signedIn:
            signInStateLabel = "signedIn"
        case .failed:
            signInStateLabel = "failed"
        }

        let signIn = SignInDiagnosticState(
            authStage: authStageLabel,
            provider: session.selectedProvider.rawValue,
            coreSignInState: signInStateLabel,
            isRestoring: session.isRestoring,
            isSigningOut: session.isSigningOut,
            isSignInSheetPresented: session.isSignInSheetPresented,
            signInFailure: session.core?.signInFailure.map(describeFailure),
            lastError: session.core?.lastError
        )

        let rawDuration = playback.liveDurationSeconds > 0
            ? playback.liveDurationSeconds
            : Double(playback.currentTrack?.durationSeconds ?? 0)
        let safePosition = playback.currentTimeSeconds.isFinite
            ? Int(max(0, playback.currentTimeSeconds).rounded())
            : 0
        let safeDuration = rawDuration.isFinite
            ? Int(max(0, rawDuration).rounded())
            : 0

        let playbackState = PlaybackDiagnosticState(
            mode: playback.isLive ? "live" : "local",
            isPlaying: playback.isPlaying,
            isBuffering: playback.isBuffering,
            isAdPlaying: playback.isAdPlaying,
            hasCurrentTrack: playback.currentTrack != nil,
            currentTrackURI: playback.currentTrack?.id,
            queueCount: playback.queue.count,
            currentQueueIndex: playback.currentQueueIndex,
            positionSeconds: safePosition,
            durationSeconds: safeDuration,
            playbackFailure: session.core?.playbackFailure.map(describeFailure),
            errorMessage: playback.errorMessage
        )

        return DiagnosticStateSnapshot(
            device: device,
            signIn: signIn,
            playback: playbackState
        )
    }

    static func buildArchive(
        source: String,
        session: SessionStore,
        playback: PlaybackStore
    ) async throws -> URL {
        guard AstralDiagnosticsConfig.isEnabled else {
            throw DiagnosticArchiveError.disabled
        }
        AstralDiagnosticsLog.info(.diagnostics, "Building diagnostic log zip from \(source)")
        let snapshot = captureSnapshot(session: session, playback: playback)
        return try await Task.detached(priority: .userInitiated) {
            DiagnosticArchiveBuilder.pruneStaleTemporaryArchives()
            return try DiagnosticArchiveBuilder.buildZip(snapshot: snapshot)
        }.value
    }

    private static func describeFailure(_ failure: CoreProviderFailure) -> String {
        switch failure {
        case .signInRequired: return "signInRequired"
        case .offline: return "offline"
        case .pageLoadFailed: return "pageLoadFailed"
        case .pageLoadTimedOut: return "pageLoadTimedOut"
        case .bridgeUnavailable: return "bridgeUnavailable"
        case .pageChanged: return "pageChanged"
        case .timedOut: return "timedOut"
        case .permissionDenied: return "permissionDenied"
        case .rateLimited: return "rateLimited"
        case .invalidRequest: return "invalidRequest"
        case .invalidResponse: return "invalidResponse"
        case .providerRejected: return "providerRejected"
        case .libraryUnavailable: return "libraryUnavailable"
        case .libraryBusy: return "libraryBusy"
        case .libraryChangeUnconfirmed: return "libraryChangeUnconfirmed"
        case .http(let status): return "http(\(status))"
        case .playback(let playbackFailure):
            switch playbackFailure {
            case .invalidIndex: return "playback.invalidIndex"
            case .unavailable: return "playback.unavailable"
            case .wrongProvider: return "playback.wrongProvider"
            case .busy: return "playback.busy"
            case .ended: return "playback.ended"
            case .loadingFailed: return "playback.loadingFailed"
            case .playerUnavailable: return "playback.playerUnavailable"
            }
        }
    }
}

/// Presents a `UIActivityViewController` for a temporary file URL on iOS 15+ (iPhone & iPad).
/// Uses the topmost presented view controller in the active window so sharing works reliably
/// inside Settings lists, sign-in `.sheet` modals, and `.fullScreenCover` players.
@MainActor
struct ActivityShareSheetPresenter: UIViewControllerRepresentable {
    let fileURL: URL?
    let onDismiss: @MainActor (URL) -> Void
    let onPresentationFailed: (@MainActor (URL) -> Void)?

    init(
        fileURL: URL?,
        onDismiss: @escaping @MainActor (URL) -> Void,
        onPresentationFailed: (@MainActor (URL) -> Void)? = nil
    ) {
        self.fileURL = fileURL
        self.onDismiss = onDismiss
        self.onPresentationFailed = onPresentationFailed
    }

    @MainActor
    final class Coordinator {
        var presentedURL: URL?
        var pendingURL: URL?
        var retryTask: Task<Void, Never>?
        weak var presentedController: UIActivityViewController?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = .clear
        controller.view.isUserInteractionEnabled = false
        return controller
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        let coordinator = context.coordinator
        if let url = fileURL {
            guard coordinator.presentedURL != url,
                  coordinator.pendingURL != url,
                  coordinator.presentedController == nil else {
                return
            }
            coordinator.retryTask?.cancel()
            coordinator.retryTask = nil
            coordinator.pendingURL = url
            presentIfReady(
                url: url,
                from: uiViewController,
                coordinator: coordinator,
                remainingRetries: 3
            )
        } else {
            coordinator.retryTask?.cancel()
            coordinator.retryTask = nil
            coordinator.pendingURL = nil
            if let presented = coordinator.presentedController {
                coordinator.presentedController = nil
                coordinator.presentedURL = nil
                if !presented.isBeingDismissed {
                    presented.dismiss(animated: true)
                }
            }
        }
    }

    private func presentIfReady(
        url: URL,
        from uiViewController: UIViewController,
        coordinator: Coordinator,
        remainingRetries: Int
    ) {
        guard coordinator.pendingURL == url, coordinator.presentedController == nil else {
            return
        }

        guard let host = Self.topPresenter(from: uiViewController),
              !host.isBeingDismissed,
              !host.isBeingPresented else {
            if remainingRetries > 0 {
                let dismissCallback = onDismiss
                let failedCallback = onPresentationFailed
                coordinator.retryTask = Task { @MainActor [weak uiViewController, weak coordinator] in
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    guard !Task.isCancelled,
                          let uiViewController,
                          let coordinator,
                          coordinator.pendingURL == url,
                          coordinator.presentedController == nil else {
                        return
                    }
                    ActivityShareSheetPresenter(
                        fileURL: url,
                        onDismiss: dismissCallback,
                        onPresentationFailed: failedCallback
                    ).presentIfReady(
                        url: url,
                        from: uiViewController,
                        coordinator: coordinator,
                        remainingRetries: remainingRetries - 1
                    )
                }
            } else {
                coordinator.pendingURL = nil
                coordinator.retryTask = nil
                onPresentationFailed?(url)
                onDismiss(url)
            }
            return
        }

        let activityVC = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let popover = activityVC.popoverPresentationController {
            popover.sourceView = host.view
            popover.sourceRect = CGRect(
                x: host.view.bounds.midX,
                y: host.view.bounds.midY,
                width: 0,
                height: 0
            )
            popover.permittedArrowDirections = []
        }

        coordinator.pendingURL = nil
        coordinator.retryTask = nil
        coordinator.presentedURL = url
        coordinator.presentedController = activityVC

        let dismissCallback = onDismiss
        activityVC.completionWithItemsHandler = { _, _, _, _ in
            Task { @MainActor in
                coordinator.presentedURL = nil
                coordinator.presentedController = nil
                dismissCallback(url)
            }
        }

        host.present(activityVC, animated: true)
    }

    private static func topPresenter(from viewController: UIViewController) -> UIViewController? {
        let root = viewController.view.window?.rootViewController ?? activeKeyWindowRootViewController()
        guard var top = root else { return nil }
        while let next = top.presentedViewController, !next.isBeingDismissed {
            top = next
        }
        return top
    }

    private static func activeKeyWindowRootViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let keyWindow = activeScene?.windows.first { $0.isKeyWindow } ?? activeScene?.windows.first
        return keyWindow?.rootViewController
    }
}

/// Reusable "Send Logs" button shared across Settings, the sign-in failure screen,
/// and the playback error banner. Hidden automatically when `AstralDiagnosticsConfig.isEnabled == false`.
@MainActor
struct SendLogsButton: View {
    enum Style {
        case settingsRow
        case secondaryAction
        case compactBanner
    }

    let source: String
    let style: Style

    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var playback: PlaybackStore
    @EnvironmentObject private var lookStore: LookStore
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var isExporting = false
    @State private var exportedZipURL: URL?
    @State private var exportErrorMessage: String?

    private var tokens: AstralLookTokens { lookStore.tokens }

    var body: some View {
        if AstralDiagnosticsConfig.isEnabled {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    triggerExport()
                } label: {
                    buttonLabel
                }
                .buttonStyle(.plain)
                .disabled(isExporting)
                .accessibilityLabel(isExporting ? "Preparing diagnostic logs" : "Send logs")
                .accessibilityHint("Creates a redacted diagnostic zip file and opens the share sheet")

                if let exportErrorMessage, !exportErrorMessage.isEmpty {
                    Text(exportErrorMessage)
                        .font(.caption)
                        .foregroundColor(tokens.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .background(
                ActivityShareSheetPresenter(
                    fileURL: exportedZipURL,
                    onDismiss: { finishedURL in
                        if exportedZipURL == finishedURL {
                            exportedZipURL = nil
                        }
                        try? FileManager.default.removeItem(at: finishedURL)
                    },
                    onPresentationFailed: { _ in
                        exportErrorMessage = "Could not open the share sheet right now. Try again."
                    }
                )
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            )
        }
    }

    @ViewBuilder
    private var buttonLabel: some View {
        switch style {
        case .settingsRow:
            HStack(spacing: tokens.spacingSmall) {
                if isExporting {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .controlSize(.small)
                        .tint(tokens.accent)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "square.and.arrow.up")
                        .foregroundColor(tokens.accent)
                        .accessibilityHidden(true)
                }

                Text(isExporting ? "Preparing Logs…" : "Send Logs")
                    .font(.body.weight(.semibold))
                    .foregroundColor(tokens.primaryText)

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())

        case .secondaryAction:
            HStack(spacing: tokens.spacingSmall) {
                if isExporting {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .controlSize(.small)
                        .tint(tokens.accent)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(tokens.primaryText)
                        .accessibilityHidden(true)
                }

                Text(isExporting ? "Preparing Logs…" : "Send Logs")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(tokens.primaryText)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, tokens.spacingMedium)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                    .fill(tokens.resolvedElevatedSurface(reduceTransparency: reduceTransparency))
            )
            .overlay(
                RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                    .stroke(tokens.hairline, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous))

        case .compactBanner:
            HStack(spacing: 6) {
                if isExporting {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .controlSize(.small)
                        .tint(tokens.accent)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "square.and.arrow.up")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(tokens.accent)
                        .accessibilityHidden(true)
                }

                Text(isExporting ? "Preparing Logs…" : "Send Logs")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(tokens.primaryText)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minWidth: 44, minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                    .fill(tokens.resolvedSurface(reduceTransparency: reduceTransparency))
            )
            .overlay(
                RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                    .stroke(tokens.hairline, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous))
        }
    }

    private func triggerExport() {
        guard !isExporting else { return }
        exportErrorMessage = nil
        isExporting = true
        Task { @MainActor in
            defer { isExporting = false }
            do {
                let zipURL = try await AstralDiagnosticsExporter.buildArchive(
                    source: source,
                    session: session,
                    playback: playback
                )
                exportedZipURL = zipURL
            } catch {
                AstralDiagnosticsLog.error(.diagnostics, "Log export failed from \(source)")
                exportErrorMessage = error.localizedDescription
            }
        }
    }
}
