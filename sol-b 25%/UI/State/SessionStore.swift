// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
//
// SessionStore owns the real core service (Codex's AstralCoreService) for the selected provider.
// Sign-in happens inside the service's own WKWebView (`signInView`), never in a second web view, so the
// service sees the page load and decides signed-in vs needs-sign-in itself.

import Combine
import Foundation
import SwiftUI
import WebKit

extension AccountProvider {
    /// The core's name for this provider; nil for the debug-only offline preview provider.
    var coreSite: ProviderPage.Site? {
        switch self {
        case .spotify:
            return .spotify
        case .ytMusic:
            return .youtubeMusic
        case .none:
            return nil
        }
    }

    /// Providers shown on the welcome screen. The offline preview provider (sample data, no core) is debug-only.
    static var selectable: [AccountProvider] {
        #if DEBUG
        return [.spotify, .ytMusic, .none]
        #else
        return [.spotify, .ytMusic]
        #endif
    }
}

@MainActor
final class SessionStore: ObservableObject {
    enum AuthStage: Hashable {
        case welcome
        case signedIn
    }

    struct RestoreNotice: Equatable {
        let provider: AccountProvider
        let message: String
        let canRetryRestore: Bool
    }

    @Published var authStage: AuthStage = .welcome
    @Published var selectedProvider: AccountProvider = .spotify
    @Published var currentAccount: AccountSummary?
    @Published private(set) var core: AstralCoreService?
    /// Bumps every time `core` is replaced or dropped, so views can rebind stores with `onChange`.
    @Published private(set) var coreGeneration: Int = 0
    @Published private(set) var signInState: AstralCoreService.SignInState = .idle
    @Published private(set) var isRestoring: Bool = false
    @Published private(set) var isSigningOut: Bool = false
    /// Sanitized outcome from a failed automatic restore or expired session, shown on Welcome.
    @Published private(set) var restoreNotice: RestoreNotice?
    /// Tracks whether `ProviderSignInSheetView` is actively presenting `core.signInView`, so
    /// `RootFlowView` only keeps `core.signInView` mounted off-sheet when the sheet is closed.
    @Published var isSignInSheetPresented: Bool = false

    /// Called synchronously whenever the core service is created or dropped, so the playback and catalog stores
    /// are rebound before any screen can read them (set once by RootFlowView).
    var coreDidChange: (@MainActor (AstralCoreService?) -> Void)?

    private var signInObservation: AnyCancellable?
    private let defaults: UserDefaults

    // TODO: move to Agy2's AppSettings (`accountProvider`) once the settings store is wired into the app.
    private static let lastProviderKey = "astral.ui.lastProvider"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Mock-backed session for SwiftUI previews and tests only.
    static func preview() -> SessionStore {
        let store = SessionStore(defaults: UserDefaults(suiteName: "astral.ui.preview") ?? .standard)
        store.signInOffline()
        return store
    }

    // MARK: - Restore and sign in

    /// Reopens the provider page on launch. If the stored web session is still valid the service reports
    /// `.signedIn` and the app goes straight to the main shell; otherwise the welcome screen stays.
    func restoreSessionIfPossible() {
        #if DEBUG
        // CI screenshots only: simctl cannot tap, so this launch argument opens the sample-data screens.
        if ProcessInfo.processInfo.arguments.contains("-astralPreview") { signInOffline(); return }
        #endif
        guard !isSigningOut, core == nil,
              authStage == .welcome,
              let raw = defaults.string(forKey: Self.lastProviderKey),
              let provider = AccountProvider(rawValue: raw),
              let service = makeCore(for: provider) else {
            return
        }
        isRestoring = true
        restoreNotice = nil
        AstralDiagnosticsLog.info(.signIn, "UI restoreSessionIfPossible provider=\(provider.rawValue)")
        service.restoreSession()
    }

    /// Retries automatic session restoration after a transient failure on the Welcome screen.
    func retryRestoreSession() {
        guard !isSigningOut, authStage == .welcome else { return }
        restoreNotice = nil
        discardCore()
        restoreSessionIfPossible()
    }

    /// Remounts and restores the provider session after `:pass` injects transferred WebKit cookies.
    func restoreAfterPassTransfer(provider: AccountProvider = .spotify) {
        guard !isSigningOut, provider.coreSite != nil else { return }
        restoreNotice = nil
        selectedProvider = provider
        defaults.set(provider.rawValue, forKey: Self.lastProviderKey)
        discardCore()
        authStage = .welcome
        restoreSessionIfPossible()
    }

    func dismissRestoreNotice() {
        restoreNotice = nil
    }

    /// Creates (or reuses) the service for `provider`, starts its interactive sign-in and returns it so the
    /// sheet can host `signInView`. Returns nil for the offline preview provider.
    @discardableResult
    func beginSignIn(provider: AccountProvider) -> AstralCoreService? {
        guard !isSigningOut else { return nil }
        guard let site = provider.coreSite else {
            signInOffline()
            return nil
        }
        isRestoring = false
        restoreNotice = nil
        let service: AstralCoreService
        if let existing = core, existing.provider == site {
            service = existing
        } else if let created = makeCore(for: provider) {
            service = created
        } else {
            return nil
        }
        service.beginSignIn()
        return service
    }

    /// The person chose to stop waiting for the stored session to reconnect.
    func cancelRestore() {
        isRestoring = false
        restoreNotice = nil
        if authStage != .signedIn {
            discardCore()
        }
    }

    /// The sign-in sheet was cancelled before the service reported `.signedIn`.
    func cancelSignIn() {
        isSignInSheetPresented = false
        guard authStage != .signedIn else { return }
        if core?.signInState == .signedIn {
            coreSignInStateChanged(.signedIn)
            return
        }
        AstralDiagnosticsLog.info(.signIn, "UI cancelSignIn provider=\(selectedProvider.rawValue)")
        discardCore()
    }

    func signInOffline() {
        #if DEBUG
        guard !isSigningOut else { return }
        restoreNotice = nil
        discardCore()
        selectedProvider = .none
        currentAccount = AccountSummary(
            id: "astral:account:offline",
            displayName: "Guest Explorer",
            handle: "@local",
            provider: .none,
            planLabel: "Offline sample data"
        )
        authStage = .signedIn
        #endif
    }

    /// Discards the current service and returns to the welcome screen so the user can sign in again.
    func returnToSignIn() {
        isSignInSheetPresented = false
        isRestoring = false
        currentAccount = nil
        authStage = .welcome
        discardCore()
    }

    func signOut() {
        guard !isSigningOut else { return }
        AstralDiagnosticsLog.info(.signIn, "UI signOut provider=\(selectedProvider.rawValue)")
        isSigningOut = true
        isSignInSheetPresented = false
        restoreNotice = nil
        discardCore()
        AppLogStore.shared.clear()
        currentAccount = nil
        authStage = .welcome
        isRestoring = false
        defaults.removeObject(forKey: Self.lastProviderKey)
        Task { @MainActor [weak self] in
            await Self.clearProviderWebsiteData()
            self?.isSigningOut = false
        }
    }

    // MARK: - Private

    private func makeCore(for provider: AccountProvider) -> AstralCoreService? {
        guard let site = provider.coreSite else { return nil }
        discardCore(preserveSheetFlag: true)
        let service = AstralCoreService(provider: site)
        selectedProvider = provider
        core = service
        coreGeneration &+= 1
        coreDidChange?(service)
        signInState = service.signInState
        signInObservation = service.$signInState.sink { [weak self, weak service] _ in
            Task { @MainActor [weak self, weak service] in
                guard let self, let service, self.core === service else { return }
                self.coreSignInStateChanged(service.signInState)
            }
        }
        return service
    }

    private func discardCore(preserveSheetFlag: Bool = false) {
        signInObservation = nil
        if !preserveSheetFlag {
            isSignInSheetPresented = false
        }
        if let core {
            core.endProviderSession()
            self.core = nil
            coreGeneration &+= 1
            coreDidChange?(nil)
        }
        signInState = .idle
    }

    private func coreSignInStateChanged(_ state: AstralCoreService.SignInState) {
        guard core != nil else { return }
        signInState = state
        switch state {
        case .signedIn:
            isRestoring = false
            restoreNotice = nil
            currentAccount = Self.accountSummary(for: selectedProvider)
            defaults.set(selectedProvider.rawValue, forKey: Self.lastProviderKey)
            authStage = .signedIn
            AstralDiagnosticsLog.info(.signIn, "UI authStage -> signedIn provider=\(selectedProvider.rawValue)")
        case .needsSignIn:
            let wasRestoring = isRestoring
            isRestoring = false
            if authStage == .signedIn {
                // The provider session expired: back to the welcome screen to sign in again.
                AstralDiagnosticsLog.warning(.signIn, "UI session expired -> welcome provider=\(selectedProvider.rawValue)")
                restoreNotice = RestoreNotice(
                    provider: selectedProvider,
                    message: "Your \(selectedProvider.displayName) session expired. Sign in again to continue.",
                    canRetryRestore: false
                )
                authStage = .welcome
                currentAccount = nil
                discardCore()
            } else if wasRestoring {
                restoreNotice = RestoreNotice(
                    provider: selectedProvider,
                    message: "Your saved \(selectedProvider.displayName) session needs sign-in again.",
                    canRetryRestore: false
                )
                discardCore()
            }
        case .failed:
            let wasRestoring = isRestoring
            isRestoring = false
            if wasRestoring {
                let detail = core?.signInFailure?.uiDisplayMessage
                    ?? "Could not restore your \(selectedProvider.displayName) session. Check your connection and try again."
                restoreNotice = RestoreNotice(
                    provider: selectedProvider,
                    message: detail,
                    canRetryRestore: true
                )
                discardCore()
            }
        case .idle, .connecting:
            break
        }
    }

    private static func accountSummary(for provider: AccountProvider) -> AccountSummary {
        // The core does not expose a profile name, so the UI shows only what it knows for certain.
        AccountSummary(
            id: "astral:account:\(provider.rawValue)",
            displayName: "Signed in to \(provider.displayName)",
            handle: provider.coreSite?.rawValue ?? "",
            provider: provider,
            planLabel: "Connected through the \(provider.displayName) web player"
        )
    }

    /// Removes the web session cookies so the next launch does not restore the old account.
    /// TODO: verify in current Apple docs that `WKWebsiteDataStore.removeData(ofTypes:modifiedSince:)` has an
    /// async overload on iOS 16 (it should: Apple generates async variants of completion-handler methods).
    private static func clearProviderWebsiteData() async {
        let store = WKWebsiteDataStore.default()
        await store.removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
            modifiedSince: Date(timeIntervalSince1970: 0)
        )
    }
}
