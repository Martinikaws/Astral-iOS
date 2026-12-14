// Unbuilt: not yet compiled with Xcode / swiftc on macOS.

import SwiftUI
import UIKit
import WebKit

@MainActor
struct SignInWebView: UIViewRepresentable {
    let initialURL: URL
    let reloadToken: Int
    let goBackToken: Int
    @Binding var isLoading: Bool
    @Binding var canGoBack: Bool
    @Binding var pageTitle: String
    @Binding var currentURL: URL?
    @Binding var loadError: String?

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear

        context.coordinator.lastInitialURL = initialURL
        context.coordinator.lastReloadToken = reloadToken
        context.coordinator.lastGoBackToken = goBackToken
        webView.load(URLRequest(url: initialURL))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.parent = self

        if context.coordinator.lastInitialURL != initialURL {
            context.coordinator.lastInitialURL = initialURL
            uiView.load(URLRequest(url: initialURL))
        }

        if context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastReloadToken = reloadToken
            if uiView.url != nil {
                uiView.reload()
            } else {
                uiView.load(URLRequest(url: initialURL))
            }
        }

        if context.coordinator.lastGoBackToken != goBackToken {
            context.coordinator.lastGoBackToken = goBackToken
            if uiView.canGoBack {
                uiView.goBack()
            }
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.stopLoading()
        uiView.navigationDelegate = nil
        uiView.uiDelegate = nil
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: SignInWebView
        var lastInitialURL: URL?
        var lastReloadToken: Int = 0
        var lastGoBackToken: Int = 0

        init(parent: SignInWebView) {
            self.parent = parent
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            syncState(
                from: webView,
                isLoading: true,
                updateError: true,
                errorMessage: nil,
                includeTitle: false
            )
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            syncState(
                from: webView,
                isLoading: nil,
                updateError: false,
                errorMessage: nil,
                includeTitle: true
            )
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            syncState(
                from: webView,
                isLoading: false,
                updateError: true,
                errorMessage: nil,
                includeTitle: true
            )
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code == NSURLErrorCancelled {
                syncState(
                    from: webView,
                    isLoading: webView.isLoading,
                    updateError: false,
                    errorMessage: nil,
                    includeTitle: false
                )
                return
            }
            syncState(
                from: webView,
                isLoading: false,
                updateError: true,
                errorMessage: error.localizedDescription,
                includeTitle: false
            )
        }

        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: Error
        ) {
            if (error as NSError).code == NSURLErrorCancelled {
                syncState(
                    from: webView,
                    isLoading: webView.isLoading,
                    updateError: false,
                    errorMessage: nil,
                    includeTitle: false
                )
                return
            }
            syncState(
                from: webView,
                isLoading: false,
                updateError: true,
                errorMessage: error.localizedDescription,
                includeTitle: false
            )
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction
        ) async -> WKNavigationActionPolicy {
            guard let scheme = navigationAction.request.url?.scheme?.lowercased() else {
                return .allow
            }
            if scheme == "http" || scheme == "https" || scheme == "about" {
                return .allow
            }
            return .cancel
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
            }
            return nil
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            syncState(
                from: webView,
                isLoading: false,
                updateError: true,
                errorMessage: "The sign-in page closed unexpectedly. Tap Retry to reload.",
                includeTitle: false
            )
        }

        private func syncState(
            from webView: WKWebView,
            isLoading: Bool?,
            updateError: Bool,
            errorMessage: String?,
            includeTitle: Bool
        ) {
            let url = webView.url
            let canGoBack = webView.canGoBack
            let title = webView.title ?? ""

            Task { @MainActor [weak self] in
                guard let self else { return }
                if let isLoading {
                    self.parent.isLoading = isLoading
                }
                if updateError {
                    self.parent.loadError = errorMessage
                }
                self.parent.currentURL = url
                self.parent.canGoBack = canGoBack
                if includeTitle, !title.isEmpty {
                    self.parent.pageTitle = title
                }
            }
        }
    }
}

@MainActor
struct ProviderSignInSheetView: View {
    let provider: AccountProvider

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var lookStore: LookStore

    @State private var isLoading: Bool = true
    @State private var canGoBack: Bool = false
    @State private var pageTitle: String = ""
    @State private var currentURL: URL? = nil
    @State private var loadError: String? = nil
    @State private var reloadToken: Int = 0
    @State private var goBackToken: Int = 0

    private var navigationTitleText: String {
        let trimmed = pageTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Sign in to \(provider.displayName)" : trimmed
    }

    private var displayedHost: String {
        if let host = currentURL?.host(percentEncoded: false), !host.isEmpty {
            return host
        }
        if let host = provider.signInURL?.host(percentEncoded: false), !host.isEmpty {
            return host
        }
        return provider.displayName
    }

    private var isSecureConnection: Bool {
        let activeURL = currentURL ?? provider.signInURL
        return activeURL?.scheme?.lowercased() == "https"
    }

    var body: some View {
        let tokens = lookStore.tokens

        NavigationStack {
            ZStack {
                AstralLookBackdrop()

                VStack(spacing: 0) {
                    if isLoading && provider.signInURL != nil {
                        loadingBar(tokens: tokens)
                    }

                    webContentArea(tokens: tokens)

                    bottomChromeBar(tokens: tokens)
                }
            }
            .navigationTitle(navigationTitleText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(tokens.resolvedChromeSurface(reduceTransparency: reduceTransparency), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .foregroundColor(tokens.primaryText)
                    .accessibilityLabel("Cancel sign-in")
                    .accessibilityHint("Dismisses the \(provider.displayName) sign-in sheet")
                }

                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        goBackToken += 1
                    } label: {
                        Image(systemName: "chevron.backward")
                            .accessibilityHidden(true)
                    }
                    .disabled(!canGoBack)
                    .accessibilityLabel("Go back")
                    .accessibilityHint("Returns to the previous page in the sign-in view")

                    Button {
                        loadError = nil
                        isLoading = true
                        reloadToken += 1
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .accessibilityHidden(true)
                    }
                    .disabled(provider.signInURL == nil)
                    .accessibilityLabel("Reload page")
                    .accessibilityHint("Reloads the \(provider.displayName) sign-in page")
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(tokens.accent)
    }

    private func loadingBar(tokens: AstralLookTokens) -> some View {
        HStack(spacing: tokens.spacingSmall) {
            ProgressView()
                .progressViewStyle(.circular)
                .controlSize(.small)
                .tint(tokens.accent)

            Text("Loading \(displayedHost)…")
                .font(.caption)
                .foregroundColor(tokens.secondaryText)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, tokens.spacingMedium)
        .padding(.vertical, 6)
        .background(
            reduceTransparency
                ? tokens.resolvedChromeSurface(reduceTransparency: true)
                : tokens.chromeSurface.opacity(0.92)
        )
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(tokens.hairline)
                .frame(height: 1)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Loading \(provider.displayName) sign-in page")
    }

    @ViewBuilder
    private func webContentArea(tokens: AstralLookTokens) -> some View {
        if let initialURL = provider.signInURL {
            ZStack {
                SignInWebView(
                    initialURL: initialURL,
                    reloadToken: reloadToken,
                    goBackToken: goBackToken,
                    isLoading: $isLoading,
                    canGoBack: $canGoBack,
                    pageTitle: $pageTitle,
                    currentURL: $currentURL,
                    loadError: $loadError
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(loadError == nil)
                .accessibilityHidden(loadError != nil)

                if let loadError {
                    (reduceTransparency ? tokens.background : Color.black.opacity(0.45))
                        .ignoresSafeArea()
                        .accessibilityHidden(true)

                    errorCard(message: loadError, tokens: tokens)
                        .padding(tokens.spacingLarge)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            unavailableURLCard(tokens: tokens)
                .padding(tokens.spacingLarge)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func errorCard(message: String, tokens: AstralLookTokens) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                ScrollView(.vertical, showsIndicators: false) {
                    errorCardContent(message: message, tokens: tokens)
                        .frame(maxWidth: .infinity)
                }
            } else {
                errorCardContent(message: message, tokens: tokens)
            }
        }
        .frame(maxWidth: 360)
        .astralCardChrome(tokens: tokens, fill: tokens.resolvedSurface(reduceTransparency: reduceTransparency))
    }

    private func errorCardContent(message: String, tokens: AstralLookTokens) -> some View {
        VStack(spacing: tokens.spacingMedium) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 30, weight: .semibold))
                .foregroundColor(tokens.accent)
                .accessibilityHidden(true)

            VStack(spacing: tokens.spacingSmall) {
                Text("Unable to Load Sign-In")
                    .font(.headline)
                    .astralTitleStyle(tokens: tokens)
                    .foregroundColor(tokens.primaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                Text(message)
                    .font(.subheadline)
                    .foregroundColor(tokens.secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                loadError = nil
                isLoading = true
                reloadToken += 1
            } label: {
                Text("Retry")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(tokens.onAccent)
                    .padding(.horizontal, tokens.spacingLarge)
                    .padding(.vertical, 10)
                    .frame(minWidth: 44, minHeight: 44)
                    .background(
                        RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous)
                            .fill(tokens.accent)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: tokens.controlCornerRadius, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Retry loading sign-in page")
            .accessibilityHint("Attempts to reload \(provider.displayName) sign-in")
        }
        .padding(tokens.spacingLarge)
    }

    private func unavailableURLCard(tokens: AstralLookTokens) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                ScrollView(.vertical, showsIndicators: false) {
                    unavailableURLCardContent(tokens: tokens)
                        .frame(maxWidth: .infinity)
                }
            } else {
                unavailableURLCardContent(tokens: tokens)
            }
        }
        .frame(maxWidth: 360)
        .astralCardChrome(tokens: tokens, fill: tokens.resolvedSurface(reduceTransparency: reduceTransparency))
    }

    private func unavailableURLCardContent(tokens: AstralLookTokens) -> some View {
        VStack(spacing: tokens.spacingMedium) {
            Image(systemName: provider.systemImage)
                .font(.system(size: 32, weight: .semibold))
                .foregroundColor(tokens.accent)
                .accessibilityHidden(true)

            VStack(spacing: tokens.spacingSmall) {
                Text(provider.displayName)
                    .font(.headline)
                    .astralTitleStyle(tokens: tokens)
                    .foregroundColor(tokens.primaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                Text("No web sign-in page is required for \(provider.displayName). You can continue directly into Astral.")
                    .font(.subheadline)
                    .foregroundColor(tokens.secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(tokens.spacingLarge)
    }

    private func bottomChromeBar(tokens: AstralLookTokens) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                ScrollView(.vertical, showsIndicators: false) {
                    bottomChromeContent(tokens: tokens)
                }
                .frame(maxHeight: 220)
            } else {
                bottomChromeContent(tokens: tokens)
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

    private func bottomChromeContent(tokens: AstralLookTokens) -> some View {
        VStack(alignment: .leading, spacing: tokens.spacingSmall) {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: isSecureConnection ? "lock.fill" : "globe")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(tokens.accent)
                                .accessibilityHidden(true)

                            Text(displayedHost)
                                .font(.caption.weight(.medium))
                                .foregroundColor(tokens.primaryText)
                                .lineLimit(nil)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Text(provider.displayName)
                            .font(.caption)
                            .foregroundColor(tokens.secondaryText)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: isSecureConnection ? "lock.fill" : "globe")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(tokens.accent)
                            .accessibilityHidden(true)

                        Text(displayedHost)
                            .font(.caption.weight(.medium))
                            .foregroundColor(tokens.primaryText)
                            .lineLimit(1)

                        Spacer(minLength: 0)

                        Text(provider.displayName)
                            .font(.caption)
                            .foregroundColor(tokens.secondaryText)
                            .lineLimit(1)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(isSecureConnection ? "Secure connection to" : "Browsing") \(displayedHost) for \(provider.displayName)")

            Button {
                session.signIn(provider: provider)
                dismiss()
            } label: {
                Text("Continue into Astral")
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
            .accessibilityLabel("Continue into Astral")
            .accessibilityHint("Completes \(provider.displayName) sign-in and enters Astral")

            Text("V1 keeps web sign-in cookies in WKWebsiteDataStore.default() while completing mock session entry until Core auth verification is wired.")
                .font(.caption2)
                .foregroundColor(tokens.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, tokens.spacingMedium)
        .padding(.vertical, tokens.spacingMedium)
    }
}
