// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
//
// Presents Codex's own sign-in web view (`AstralCoreService.signInView`). The sheet does not create,
// configure or delegate a WKWebView: the service's ProviderPage owns the navigation delegate, the script
// bridge and the popup handling. This sheet only hosts it and reports `signInState`.

import Foundation
import SwiftUI
import UIKit
import WebKit

/// Hosts a web view that someone else owns. No delegates are set and nothing is stopped on dismantle.
@MainActor
struct HostedWebView: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView {
        webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

@MainActor
struct ProviderSignInSheetView: View {
    let provider: AccountProvider

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var lookStore: LookStore

    var body: some View {
        Group {
            if let core = session.core, core.provider == provider.coreSite {
                ProviderSignInContent(provider: provider, core: core)
            } else {
                // The service was dropped (cancelled elsewhere or the provider changed).
                Color.clear
                    .onAppear { dismiss() }
            }
        }
        .preferredColorScheme(.dark)
        .tint(lookStore.tokens.accent)
    }
}

@MainActor
private struct ProviderSignInContent: View {
    let provider: AccountProvider
    @ObservedObject var core: AstralCoreService

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var lookStore: LookStore

    private var tokens: AstralLookTokens { lookStore.tokens }

    /// Maps `core.lastError` back to the `PageChannel.Failure` recorded when
    /// `ProviderPage.Phase` enters `.failed(_:)` via `AstralCoreService`.
    private var pageChannelFailure: PageChannel.Failure? {
        guard let error = core.lastError, !error.isEmpty else { return nil }
        for failure in [
            PageChannel.Failure.timeout,
            .reloaded,
            .rejected,
            .unavailable,
            .offline,
            .navigationFailed,
            .navigationTimedOut,
            .bridgeUnavailable
        ] {
            if failure.errorDescription == error {
                return failure
            }
        }
        return nil
    }

    private var statusTitle: String {
        switch core.signInState {
        case .idle, .connecting:
            return "Connecting to \(provider.displayName)…"
        case .needsSignIn:
            return "Sign in with your \(provider.displayName) account"
        case .signedIn:
            return "Signed in"
        case .failed:
            switch pageChannelFailure {
            case .timeout, .navigationTimedOut:
                return "Sign-in timed out"
            case .offline:
                return "You appear to be offline"
            case .navigationFailed:
                return "Could not load \(provider.displayName)"
            case .bridgeUnavailable:
                return "Could not initialize \(provider.displayName)"
            case .reloaded:
                return "\(provider.displayName) page reloaded"
            case .rejected:
                return "Could not initialize \(provider.displayName)"
            case .unavailable:
                return "Could not load \(provider.displayName)"
            case nil:
                if let error = core.lastError, !error.isEmpty {
                    if error.localizedCaseInsensitiveContains("timed out") {
                        return "Sign-in timed out"
                    }
                    if error.localizedCaseInsensitiveContains("offline") {
                        return "You appear to be offline"
                    }
                }
                return "Sign-in failed"
            }
        }
    }

    private var statusDetail: String {
        switch core.signInState {
        case .idle, .connecting:
            return "Loading the \(provider.displayName) page."
        case .needsSignIn:
            if let error = core.lastError, !error.isEmpty {
                return error
            }
            return "Sign in on the page above. Astral continues automatically when the sign-in completes."
        case .signedIn:
            return "Opening Astral."
        case .failed:
            if let error = core.lastError, !error.isEmpty {
                if pageChannelFailure == .timeout {
                    return "\(error) The \(provider.displayName) player did not finish loading. Tap Try Again."
                }
                return error
            }
            return "The \(provider.displayName) sign-in did not complete. Tap Try Again."
        }
    }

    private var isBusy: Bool {
        switch core.signInState {
        case .idle, .connecting:
            return true
        case .needsSignIn, .signedIn, .failed:
            return false
        }
    }

    var body: some View {
        AstralModalNavigationView {
            ZStack {
                AstralLookBackdrop()

                VStack(spacing: 0) {
                    HostedWebView(webView: core.signInView)
                        .id(ObjectIdentifier(core.signInView))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    statusBar
                }
            }
            .navigationTitle("Sign in to \(provider.displayName)")
            .navigationBarTitleDisplayMode(.inline)
            .astralDarkNavigationBar(
                background: tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency)
            )
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") {
                        session.cancelSignIn()
                        dismiss()
                    }
                    .foregroundColor(tokens.primaryText)
                    .accessibilityLabel("Cancel sign-in")
                    .accessibilityHint("Closes the \(provider.displayName) sign-in sheet")
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        core.beginSignIn()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .accessibilityHidden(true)
                    }
                    .accessibilityLabel("Reload sign-in page")
                    .accessibilityHint("Reloads the \(provider.displayName) sign-in page")
                }
            }
        }
        .onChange(of: core.signInState) { state in
            if state == .signedIn {
                dismiss()
            }
        }
        .onAppear {
            if core.signInState == .signedIn {
                dismiss()
            }
        }
        .onDisappear {
            session.isSignInSheetPresented = false
        }
    }

    private var statusBar: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                ScrollView(.vertical, showsIndicators: false) {
                    statusContent
                }
                .frame(maxHeight: 220)
            } else {
                statusContent
            }
        }
        .background(tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(tokens.hairline)
                .frame(height: 1)
                .accessibilityHidden(true)
        }
    }

    private var statusContent: some View {
        VStack(alignment: .leading, spacing: tokens.spacingSmall) {
            HStack(alignment: .firstTextBaseline, spacing: tokens.spacingSmall) {
                if isBusy {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .controlSize(.small)
                        .tint(tokens.accent)
                        .accessibilityHidden(true)
                }

                Text(statusTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(tokens.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }

            Text(statusDetail)
                .font(.footnote)
                .foregroundColor(tokens.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            if core.signInState == .failed {
                Button {
                    core.beginSignIn()
                } label: {
                    Text("Try Again")
                        .font(.headline)
                        .foregroundColor(tokens.onAccent)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, tokens.spacingMedium)
                        .padding(.vertical, 13)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(
                            RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                                .fill(tokens.accent)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Try again")
                .accessibilityHint("Reloads the \(provider.displayName) sign-in page")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, tokens.spacingMedium)
        .padding(.vertical, tokens.spacingMedium)
        .accessibilityElement(children: .contain)
    }
}
