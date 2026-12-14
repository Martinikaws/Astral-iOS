// SPDX-License-Identifier: GPL-3.0-only
// Web bridge message format adapted from Astral api-web PageBridge.kt (GPL-3.0).
import Foundation
import WebKit

/// Present this same web view for sign-in so the provider can keep and renew its session.
@MainActor
final class ProviderPage: NSObject, WKNavigationDelegate, WKUIDelegate {
    enum Site: String, Sendable {
        case spotify = "open.spotify.com"
        case youtubeMusic = "music.youtube.com"

        var signInURL: String {
            switch self {
            case .spotify:
                return "https://accounts.spotify.com/login?continue=https%3A%2F%2Fopen.spotify.com%2F"
            case .youtubeMusic:
                // Android YtmSession.kt, derived from InnerTune (GPL-3.0).
                return "https://accounts.google.com/ServiceLogin?ltmpl=music&service=youtube&passive=true" +
                    "&continue=https%3A%2F%2Fwww.youtube.com%2Fsignin%3Faction_handle_signin%3Dtrue%26next%3Dhttps%253A%252F%252Fmusic.youtube.com%252F"
            }
        }
    }

    enum Phase: Equatable {
        case idle, loading, interactive, ready, failed(PageChannel.Failure)
    }

    private static let handler = "astralProvider"
    let view: WKWebView
    let channel = PageChannel()
    let site: Site
    private let script: String
    private var navigation: WKNavigation?
    private var acceptingMessages = false
    private var readyTimeout: Task<Void, Never>?
    private var renewal: (from: Int, to: Int)?
    private(set) var phase: Phase = .idle {
        didSet { phaseChanged?(phase) }
    }
    var phaseChanged: (@MainActor (Phase) -> Void)?

    init(site: Site, dataStore: WKWebsiteDataStore, bridgeScript: String) {
        self.site = site
        script = bridgeScript
        let config = WKWebViewConfiguration()
        config.websiteDataStore = dataStore
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        view = WKWebView(frame: .zero, configuration: config)
        super.init()
        view.configuration.userContentController.add(Receiver(owner: self), name: Self.handler)
        view.navigationDelegate = self
        view.uiDelegate = self
    }

    func open() {
        guard let url = URL(string: "https://" + site.rawValue + "/") else { return }
        load(url)
    }

    func beginSignIn() {
        guard let url = URL(string: site.signInURL) else { return }
        load(url)
    }

    func load(_ url: URL) {
        guard let started = view.load(URLRequest(url: url)) else {
            invalidate(.failed(.unavailable))
            return
        }
        begin(started)
    }

    /// Coalesce simultaneous authentication failures, without retrying a request
    /// on a new account after an unrelated navigation.
    func renewSession(from oldGeneration: Int) async throws {
        if channel.generation == oldGeneration {
            guard phase == .ready, trusts(view.url), let started = view.reload() else {
                throw CatalogFailure.signedOut
            }
            begin(started)
            renewal = (oldGeneration, channel.generation)
        }
        guard let renewal, renewal.from == oldGeneration, renewal.to == channel.generation else {
            throw PageChannel.Failure.reloaded
        }
        try await waitUntilReady()
    }

    func waitUntilReady(while isCurrent: @MainActor () -> Bool = { true }) async throws {
        let generation = channel.generation
        while generation == channel.generation {
            try Task.checkCancellation()
            guard isCurrent() else { throw CancellationError() }
            switch phase {
            case .ready: return
            case .failed(let reason): throw reason
            case .interactive: throw CatalogFailure.signedOut
            case .idle: throw PageChannel.Failure.unavailable
            case .loading: try await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        try Task.checkCancellation()
        guard isCurrent() else { throw CancellationError() }
        if case .failed(let reason) = phase { throw reason }
        throw PageChannel.Failure.reloaded
    }

    func stopMedia() {
        if phase == .loading {
            view.stopLoading()
            invalidate(.idle)
        }
        view.pauseAllMediaPlayback(completionHandler: nil)
    }

    func request(_ method: String, args: [String: Any] = [:]) async throws -> Any {
        try await channel.request(method, args: args) { script, fail in
            self.view.evaluateJavaScript(script) { result, error in
                if error != nil { fail(PageChannel.Failure.rejected) }
                else if result as? Bool != true { fail(PageChannel.Failure.reloaded) }
            }
        }
    }

    private func begin(_ started: WKNavigation) {
        guard started !== navigation else { return }
        invalidate(.loading)
        navigation = started
        let generation = channel.generation
        readyTimeout = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }
            guard let self, self.channel.generation == generation, self.phase == .loading else { return }
            self.invalidate(.failed(.timeout))
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if let navigation { begin(navigation) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let navigation, navigation === self.navigation else { return }
        guard trusts(webView.url) else {
            // Interactive account pages may take as long as the user needs.
            readyTimeout?.cancel()
            phase = .interactive
            return
        }
        let generation = channel.generation
        acceptingMessages = true
        webView.evaluateJavaScript("""
        (() => {
            if (location.origin !== "https://\(site.rawValue)") return false;
            window.__mspPageGen = \(generation);
            window.__mspHostPost = payload => window.webkit.messageHandlers.\(Self.handler)
                .postMessage({ generation: \(generation), payload });
            \(script)
            return true;
        })()
        """) { [weak self] result, error in
            guard let self, self.channel.generation == generation else { return }
            if error != nil || result as? Bool != true { self.invalidate(.failed(.rejected)) }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if let navigation, navigation === self.navigation { invalidate(.failed(.unavailable)) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        if let navigation, navigation === self.navigation { invalidate(.failed(.unavailable)) }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if phase == .interactive, navigationAction.targetFrame == nil,
           navigationAction.request.url?.scheme?.lowercased() == "https",
           let started = webView.load(navigationAction.request) {
            begin(started)
        }
        return nil
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        invalidate(.failed(.reloaded))
    }

    private func trusts(_ url: URL?) -> Bool {
        guard let url else { return false }
        let host: String?
        if #available(iOS 16.0, *) { host = url.host(percentEncoded: false) }
        else { host = url.host }
        return url.scheme == "https" && host == site.rawValue && (url.port == nil || url.port == 443)
    }

    private func invalidate(_ next: Phase) {
        readyTimeout?.cancel()
        readyTimeout = nil
        acceptingMessages = false
        navigation = nil
        renewal = nil
        channel.reset()
        phase = next
    }

    @MainActor
    private final class Receiver: NSObject, WKScriptMessageHandler {
        weak var owner: ProviderPage?

        init(owner: ProviderPage) { self.owner = owner }

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            guard let owner, owner.acceptingMessages, message.webView === owner.view,
                  message.frameInfo.isMainFrame,
                  owner.trusts(message.frameInfo.request.url), owner.trusts(owner.view.url),
                  let envelope = message.body as? [String: Any],
                  let generation = envelope["generation"] as? Int,
                  generation == owner.channel.generation,
                  let payload = envelope["payload"] as? String else { return }
            owner.channel.receive(Data(payload.utf8), from: generation)
            if owner.channel.ready && owner.phase == .loading {
                owner.readyTimeout?.cancel()
                owner.phase = .ready
            }
        }
    }
}
