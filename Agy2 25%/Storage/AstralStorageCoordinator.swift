// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Unified account-scoped storage coordinator connecting settings, recent searches, listen history,
// local playlists, library outbox, offline downloads, and playback cache.

import Combine
import CryptoKit
import Foundation

/// Provider identity for account-scoped storage partitioning.
public enum StorageAccountProvider: String, Codable, Equatable, Hashable, Sendable {
    case spotify = "spotify"
    case youtubeMusic = "ytmusic"
    case guest = "guest"
}

/// Identifies a signed-in (or guest) account across all account-scoped Astral stores.
public struct AstralAccountScope: Codable, Equatable, Hashable, Sendable {
    public let provider: StorageAccountProvider
    public let accountId: String

    public init?(provider: StorageAccountProvider, accountId: String) {
        let trimmed = accountId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        self.provider = provider
        self.accountId = trimmed
    }

    /// Canonical key used across `ListenHistoryStore`, `RecentSearchesStore`, and `LibraryOutboxStore`.
    public var storageKey: String {
        "\(provider.rawValue):\(accountId)"
    }

    /// Deterministic alphanumeric identifier (`[0-9a-f]{32}`) safe for `OfflineTrackStore`
    /// filesystem ownership markers and parked account directories.
    public var offlineUserId: String {
        let digest = SHA256.hash(data: Data(storageKey.utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// Profile key passed to `AppSettings.activeProfile`.
    public var settingsProfile: String {
        storageKey
    }
}

/// Summary returned when activating an account on `AstralStorageCoordinator`.
public struct AccountActivationReport: Equatable, Sendable {
    public let account: AstralAccountScope
    public let offlineClaimResult: OfflineAccountClaimResult
    public let pendingOutboxCount: Int
    public let keptForOtherAccountsOutboxCount: Int

    public init(
        account: AstralAccountScope,
        offlineClaimResult: OfflineAccountClaimResult,
        pendingOutboxCount: Int,
        keptForOtherAccountsOutboxCount: Int
    ) {
        self.account = account
        self.offlineClaimResult = offlineClaimResult
        self.pendingOutboxCount = pendingOutboxCount
        self.keptForOtherAccountsOutboxCount = keptForOtherAccountsOutboxCount
    }
}

/// Single entry point connecting Astral's persistent stores to the active account lifecycle.
///
/// UI (`SessionStore`, `CatalogStore`, `LibraryStore`, `PlaybackStore`) and Core (`AstralCoreService`)
/// share one `AstralStorageCoordinator` instance so sign-in, account switching, sign-out, and
/// account removal keep recent searches, listen history, offline downloads, settings profile, and
/// the deferred library outbox strictly isolated per account.
public final class AstralStorageCoordinator: ObservableObject, @unchecked Sendable {
    public let objectWillChange = ObservableObjectPublisher()

    private static let activeAccountPrefKey = "active_storage_account"

    public let directories: StorageDirectories
    public let preferences: PreferenceStore
    public let settings: AppSettings
    public let recentSearches: RecentSearchesStore
    public let listenHistory: ListenHistoryStore
    public let listenTracker: ListenSessionTracker
    public let listenBridge: PlaybackListenBridge
    public let localPlaylists: LocalPlaylistsStore
    public let localAudio: LocalAudioImportStore
    public let libraryOutbox: LibraryOutboxStore
    public let offlineTracks: OfflineTrackStore
    public let playbackCache: PlaybackCacheStore

    private let fileManager: FileManager
    private let lock = NSLock()
    private var currentAccount: AstralAccountScope?

    public init(
        directories: StorageDirectories,
        preferences: PreferenceStore = UserDefaultsPreferenceStore(),
        outboxSender: LibraryOutboxSender? = nil,
        autoSyncOutbox: Bool = true,
        outboxSleeper: (@Sendable (TimeInterval) async throws -> Void)? = nil,
        fileManager: FileManager = .default
    ) {
        self.directories = directories
        self.preferences = preferences
        self.fileManager = fileManager

        let restoredAccount = Self.decodeAccount(
            preferences.string(forKey: Self.activeAccountPrefKey, in: .myspotiPrefs)
        )
        self.currentAccount = restoredAccount

        self.settings = AppSettings(
            store: preferences,
            activeProfile: restoredAccount?.settingsProfile ?? ProfileScope.defaultProfile
        )
        self.recentSearches = RecentSearchesStore(
            store: preferences,
            activeAccountKey: restoredAccount?.storageKey
        )
        self.listenHistory = ListenHistoryStore(
            directories: directories,
            fileManager: fileManager
        )
        self.listenTracker = ListenSessionTracker(historyStore: listenHistory)
        self.listenBridge = PlaybackListenBridge(historyStore: listenHistory, tracker: listenTracker)
        self.localPlaylists = LocalPlaylistsStore(
            directories: directories,
            fileManager: fileManager
        )
        self.localAudio = LocalAudioImportStore(
            directories: directories,
            fileManager: fileManager
        )
        self.libraryOutbox = LibraryOutboxStore(
            store: preferences,
            sender: outboxSender,
            autoSync: autoSyncOutbox,
            isSignedInForLegacyMigration: restoredAccount != nil
                ? true
                : preferences.bool(forKey: "LoggedIn", in: .myspotiPrefs, default: false),
            sleeper: outboxSleeper
        )
        self.offlineTracks = OfflineTrackStore(
            directories: directories,
            fileManager: fileManager
        )
        self.playbackCache = PlaybackCacheStore(
            directories: directories,
            fileManager: fileManager
        )
    }

    /// Creates a production coordinator backed by standard iOS Application Support / Caches
    /// directories and `UserDefaults`, ensuring base folders exist and loading file-backed stores.
    public static func makeDefault(
        subdirectory: String = "Astral",
        userDefaults: UserDefaults = .standard,
        fileManager: FileManager = .default
    ) throws -> AstralStorageCoordinator {
        let dirs = try StorageDirectories.appDefault(subdirectory: subdirectory, fileManager: fileManager)
        try dirs.ensureBaseDirectoriesExist(fileManager: fileManager)
        let coordinator = AstralStorageCoordinator(
            directories: dirs,
            preferences: UserDefaultsPreferenceStore(userDefaults: userDefaults),
            fileManager: fileManager
        )
        coordinator.loadPersistentStores()
        return coordinator
    }

    /// Creates an isolated coordinator backed by `InMemoryPreferenceStore` and a temporary folder
    /// (for unit tests and DEBUG previews; never seeds sample data).
    public static func makeInMemory(
        rootDirectory: URL? = nil,
        autoSyncOutbox: Bool = false,
        fileManager: FileManager = .default
    ) throws -> AstralStorageCoordinator {
        let root = rootDirectory ?? fileManager.temporaryDirectory
            .appendingPathComponent("AstralStorage-\(UUID().uuidString)", isDirectory: true)
        let dirs = StorageDirectories(
            applicationSupportRoot: root.appendingPathComponent("support", isDirectory: true),
            cachesRoot: root.appendingPathComponent("caches", isDirectory: true)
        )
        try dirs.ensureBaseDirectoriesExist(fileManager: fileManager)
        let coordinator = AstralStorageCoordinator(
            directories: dirs,
            preferences: InMemoryPreferenceStore(),
            autoSyncOutbox: autoSyncOutbox,
            fileManager: fileManager
        )
        coordinator.loadPersistentStores()
        return coordinator
    }

    /// Currently active account scope, or `nil` when signed out.
    public var activeAccount: AstralAccountScope? {
        lock.withSync { currentAccount }
    }

    /// Loads disk-backed indexes (`local_playlists.json`, local audio index, offline download index, playback cache).
    public func loadPersistentStores() {
        localPlaylists.load()
        localAudio.load()
        _ = offlineTracks.load()
        playbackCache.load()
    }

    /// Activates `account` across all account-scoped stores, migrating legacy unscoped entries on
    /// first sign-in and claiming parked per-account data.
    @discardableResult
    public func activateAccount(
        _ account: AstralAccountScope,
        outboxSender: LibraryOutboxSender? = nil
    ) -> AccountActivationReport {
        listenBridge.reset()

        settings.activeProfile = account.settingsProfile
        settings.accountProvider = account.provider.rawValue
        preferences.setBool(account.provider != .guest, forKey: "LoggedIn", in: .myspotiPrefs)

        recentSearches.switchAccount(to: account.storageKey)
        listenHistory.claim(accountKey: account.storageKey)
        let claimResult = offlineTracks.claimForAccount(userId: account.offlineUserId)

        if let outboxSender {
            libraryOutbox.attachSender(outboxSender)
        }
        libraryOutbox.signedIn(accountId: account.storageKey)

        lock.withSync {
            currentAccount = account
            if let encoded = Self.encodeAccount(account) {
                preferences.setString(encoded, forKey: Self.activeAccountPrefKey, in: .myspotiPrefs)
            }
        }
        notifyChange()

        return AccountActivationReport(
            account: account,
            offlineClaimResult: claimResult,
            pendingOutboxCount: libraryOutbox.pendingCount,
            keptForOtherAccountsOutboxCount: libraryOutbox.keptForOtherAccountsCount
        )
    }

    /// Signs out of the active account, parking account-scoped data so the next account starts clean
    /// and this account's data returns if it signs back in later.
    public func signOut() {
        let previous: AstralAccountScope? = lock.withSync {
            let old = currentAccount
            currentAccount = nil
            preferences.removeValue(forKey: Self.activeAccountPrefKey, in: .myspotiPrefs)
            return old
        }

        listenBridge.reset()
        libraryOutbox.attachSender(nil)
        libraryOutbox.signedOut()
        listenHistory.park(accountKey: previous?.storageKey)
        if let previous {
            _ = offlineTracks.parkForSignOut(userId: previous.offlineUserId)
        }
        recentSearches.switchAccount(to: nil)
        recentSearches.discardLegacyUnscopedItems()
        settings.activeProfile = ProfileScope.defaultProfile
        preferences.setBool(false, forKey: "LoggedIn", in: .myspotiPrefs)

        notifyChange()
    }

    /// Permanently deletes all parked and queued data for `account`. If `account` is currently
    /// active, signs out first.
    public func forgetAccount(_ account: AstralAccountScope) {
        if activeAccount == account {
            signOut()
        }
        recentSearches.forgetAccount(account.storageKey)
        listenHistory.forget(accountKey: account.storageKey)
        libraryOutbox.forgetAccount(account.storageKey)
        let parkedOfflineDir = directories.offlineAccountsRoot
            .appendingPathComponent(account.offlineUserId, isDirectory: true)
        try? fileManager.removeItem(at: parkedOfflineDir)
        notifyChange()
    }

    /// Call when network connectivity or provider session readiness returns so deferred outbox
    /// mutations retry immediately instead of waiting for backoff expiry.
    public func handleConnectivityRestored() {
        libraryOutbox.requestSync()
    }

    // MARK: - Private helpers

    private static func encodeAccount(_ account: AstralAccountScope) -> String? {
        guard let data = try? JSONEncoder().encode(account) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func decodeAccount(_ raw: String?) -> AstralAccountScope? {
        guard let raw, let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(AstralAccountScope.self, from: data)
    }

    private func notifyChange() {
        if Thread.isMainThread {
            objectWillChange.send()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.objectWillChange.send()
            }
        }
    }
}
