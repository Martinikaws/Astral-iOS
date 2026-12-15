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
    /// Spotify serves phones a mobile page with no player for the bridge to attach to. As on Android
    /// (WebPlayerHost.kt), only the player site gets a desktop browser; sign-in pages keep the default.
    /// A Safari string, because the engine is WebKit.
    private static let desktopUserAgent: String = {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) " +
            "Version/\(os.majorVersion).\(os.minorVersion) Safari/605.1.15"
    }()
    let view: WKWebView
    private(set) var instanceID = UUID()
    let channel = PageChannel()
    let site: Site
    private let script: String
    private var navigation: WKNavigation?
    private var acceptingMessages = false
    private var closed = false
    private let timeoutHolder = ReadyTimeoutHolder()
    private var isPausingMedia = false
    private var loadID = 0
    private(set) var requestScope = 0
    private var renewal: (from: Int, toLoad: Int)?
    var isRenewing: Bool { renewal != nil }
    private(set) var phase: Phase = .idle {
        didSet {
            if phase != oldValue {
                let urlSummary = CoreEventLog.safeURL(view.url)
                switch phase {
                case .idle:
                    CoreEventLog.info("pageload", "[\(site.rawValue)] phase -> idle url=\(urlSummary)")
                case .loading:
                    CoreEventLog.info("pageload", "[\(site.rawValue)] phase -> loading url=\(urlSummary)")
                case .interactive:
                    CoreEventLog.info("pageload", "[\(site.rawValue)] phase -> interactive url=\(urlSummary)")
                case .ready:
                    CoreEventLog.info("pageload", "[\(site.rawValue)] phase -> ready gen=\(channel.generation) url=\(urlSummary)")
                case .failed(let reason):
                    CoreEventLog.error("pageload", "[\(site.rawValue)] phase -> failed(\(reason)) url=\(urlSummary)")
                }
            }
            phaseChanged?(phase)
        }
    }
    var phaseChanged: (@MainActor (Phase) -> Void)?

    init(site: Site, dataStore: WKWebsiteDataStore, bridgeScript: String) {
        self.site = site
        script = bridgeScript
        let config = WKWebViewConfiguration()
        config.websiteDataStore = dataStore
        config.allowsInlineMediaPlayback = true
        // TODO (device verify): Confirm on a physical iPhone whether disabling PiP avoids
        // unwanted 1x1 video PiP overlays on YouTube Music without harming background audio.
        config.allowsPictureInPictureMediaPlayback = false
        config.allowsAirPlayForMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        if site == .spotify { config.defaultWebpagePreferences.preferredContentMode = .desktop }
        view = WKWebView(frame: .zero, configuration: config)
        super.init()
        channel.bridgeUnavailable = { [weak self] in
            guard let self, self.phase == .loading else { return }
            self.invalidate(.failed(.bridgeUnavailable))
        }
        view.configuration.userContentController.add(Receiver(owner: self), name: Self.handler)
        view.navigationDelegate = self
        view.uiDelegate = self
    }

    func open() {
        guard let url = URL(string: "https://" + site.rawValue + "/") else { return }
        load(url)
    }

    func openIfNeeded() {
        switch phase {
        case .idle, .failed: open()
        case .loading, .interactive, .ready: break
        }
    }

    func beginSignIn() {
        guard let url = URL(string: site.signInURL) else { return }
        load(url)
    }

    func load(_ url: URL) {
        CoreEventLog.info("pageload", "[\(site.rawValue)] load \(CoreEventLog.safeURL(url))")
        closed = false
        loadID += 1
        invalidateRequests()
        view.customUserAgent = site == .spotify && trusts(url) ? Self.desktopUserAgent : nil
        guard let started = view.load(URLRequest(url: url)) else {
            invalidate(.failed(.navigationFailed))
            return
        }
        begin(started, isExplicitLoad: true)
    }

    /// Coalesce simultaneous authentication failures, without retrying a request
    /// on a new account after an unrelated navigation.
    func renewSession(from oldGeneration: Int) async throws {
        if channel.generation == oldGeneration {
            CoreEventLog.info("pageload", "[\(site.rawValue)] renewSession fromGen=\(oldGeneration)")
            guard phase == .ready, trusts(view.url), let started = view.reload() else {
                throw CatalogFailure.signedOut
            }
            loadID += 1
            renewal = (oldGeneration, loadID)
            begin(started, isExplicitLoad: true, isRenewal: true)
        }
        guard let renewal, renewal.from == oldGeneration, renewal.toLoad == loadID else {
            throw PageChannel.Failure.reloaded
        }
        try await waitUntilReady()
    }

    func invalidateRequests() { requestScope &+= 1 }

    func accountChanged() {
        instanceID = UUID()
        invalidateRequests()
    }

    func checkRequestScope(_ scope: Int) throws {
        try Task.checkCancellation()
        guard requestScope == scope else { throw CancellationError() }
    }

    // A watch navigation or player recovery can invalidate the page while
    // the same screen still awaits a result. Give that screen a retry action.
    func catalogError(_ error: Error, scope: Int) -> Error {
        if closed || Task.isCancelled { return CancellationError() }
        if requestScope == scope || CoreProviderFailure.from(error) == .libraryChangeUnconfirmed {
            return error
        }
        return CoreProviderFailure.pageChanged
    }

    func close() {
        closed = true
        loadID += 1
        invalidateRequests()
        invalidate(.idle)
        view.stopLoading()
    }

    func waitUntilReady(while isCurrent: @MainActor () -> Bool = { true }) async throws {
        let targetLoad = loadID
        while loadID == targetLoad {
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
        throw PageChannel.Failure.reloaded
    }

    func stopMedia(discardPendingPlay: Bool = false) {
        if phase == .loading {
            loadID += 1
            invalidateRequests()
            view.stopLoading()
            invalidate(.idle)
        } else if discardPendingPlay {
            // Canceling the Swift request cannot cancel an already-dispatched page command.
            open()
        }
        pauseMedia()
    }

    func pauseMedia() {
        guard !isPausingMedia else { return }
        isPausingMedia = true
        view.pauseAllMediaPlayback { [weak self] in
            Task { @MainActor [weak self] in self?.isPausingMedia = false }
        }
    }

    func waitForMediaPause() async throws {
        for _ in 0..<50 {
            if !isPausingMedia { return }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        if isPausingMedia { throw PageChannel.Failure.timeout }
    }

    func request(_ method: String, args: [String: Any] = [:]) async throws -> Any {
        let scope = requestScope
        do {
            let value = try await channel.request(method, args: args) { script, fail in
                self.view.evaluateJavaScript(script) { result, error in
                    if error != nil { fail(PageChannel.Failure.rejected) }
                    else if result as? Bool != true { fail(PageChannel.Failure.reloaded) }
                }
            }
            try checkRequestScope(scope)
            return value
        } catch {
            try checkRequestScope(scope)
            throw error
        }
    }

    private func begin(_ started: WKNavigation, isExplicitLoad: Bool = false, isRenewal: Bool = false) {
        guard started !== navigation else { return }
        // HTTP or client-side redirects while a load is already in flight should not
        // abort waitUntilReady() with `.reloaded`; only external loads or navigations
        // starting after the page left `.loading` bump `loadID`.
        let isRedirectDuringLoad = !isExplicitLoad && phase == .loading
        if !isExplicitLoad && !isRedirectDuringLoad {
            loadID += 1
            invalidateRequests()
        }
        invalidate(.loading, preserveRenewal: isRedirectDuringLoad || isRenewal)
        navigation = started
        let generation = channel.generation
        timeoutHolder.task = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }
            guard let self, self.channel.generation == generation, self.phase == .loading else { return }
            let failure: PageChannel.Failure = self.acceptingMessages ? .bridgeUnavailable : .navigationTimedOut
            self.invalidate(.failed(failure))
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if !closed, let navigation { begin(navigation) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let navigation, navigation === self.navigation else { return }
        guard trusts(webView.url) else {
            // The desktop identity is used for the player, and cleared before account-page actions.
            if site == .spotify { webView.customUserAgent = nil }
            timeoutHolder.cancel()
            phase = .interactive
            return
        }
        // The redirect back from sign-in still carries the phone user agent: load the player again.
        // The phase is still .loading, so begin() treats this as part of the same load.
        if site == .spotify, webView.customUserAgent != Self.desktopUserAgent, let url = webView.url {
            CoreEventLog.info("pageload", "[\(site.rawValue)] reloading with desktop UA at \(CoreEventLog.safeURL(url))")
            webView.customUserAgent = Self.desktopUserAgent
            if let again = webView.load(URLRequest(url: url)) { begin(again) }
            else { invalidate(.failed(.navigationFailed)) }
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
            if error != nil || result as? Bool != true { self.invalidate(.failed(.bridgeUnavailable)) }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        navigationFailed(navigation, error: error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        navigationFailed(navigation, error: error)
    }

    private func navigationFailed(_ navigation: WKNavigation?, error: Error) {
        guard let navigation, navigation === self.navigation else { return }
        let failure: PageChannel.Failure
        switch (error as? URLError)?.code {
        case .notConnectedToInternet?: failure = .offline
        case .timedOut?: failure = .navigationTimedOut
        default: failure = .navigationFailed
        }
        let nsError = error as NSError
        CoreEventLog.error(
            "pageload",
            "[\(site.rawValue)] navigationFailed \(failure) domain=\(nsError.domain) code=\(nsError.code) url=\(CoreEventLog.safeURL(view.url))"
        )
        invalidate(.failed(failure))
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if phase == .interactive, navigationAction.targetFrame == nil,
           navigationAction.request.url?.scheme?.lowercased() == "https",
           let started = webView.load(navigationAction.request) {
            loadID += 1
            invalidateRequests()
            begin(started, isExplicitLoad: true)
        }
        return nil
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard !closed else { return }
        CoreEventLog.error("pageload", "[\(site.rawValue)] WebContent process terminated")
        loadID += 1
        invalidate(.failed(.reloaded))
    }

    private func trusts(_ url: URL?) -> Bool {
        guard let url else { return false }
        let host: String?
        if #available(iOS 16.0, *) { host = url.host(percentEncoded: false) }
        else { host = url.host }
        return url.scheme == "https" && host == site.rawValue && (url.port == nil || url.port == 443)
    }

    private func invalidate(_ next: Phase, preserveRenewal: Bool = false) {
        timeoutHolder.cancel()
        acceptingMessages = false
        navigation = nil
        if !preserveRenewal {
            renewal = nil
        }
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
                owner.timeoutHolder.cancel()
                owner.phase = .ready
            }
        }
    }
}

private final class ReadyTimeoutHolder {
    var task: Task<Void, Never>?

    func cancel() {
        task?.cancel()
        task = nil
    }

    deinit {
        task?.cancel()
    }
}
