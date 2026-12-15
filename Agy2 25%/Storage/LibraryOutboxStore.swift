// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: data/LibraryOutbox.kt (failure classification, backoff, single-flight sync).

import Combine
import Foundation

/// Categorizes why a deferred library mutation failed and how the outbox should react.
public enum LibraryOutboxFailure: Equatable, Sendable {
    /// Offline, timeout, rate limited (408/429), or transient page reload: keep entry and pause pass.
    case network
    /// Provider 5xx or unrecognized error: keep entry, continue remaining entries, then retry with backoff.
    case server
    /// Session expired or refused (401/403): keep entry and pause pass until session recovers.
    case session
    /// Permanent client rejection (400/404/410 / invalid request): drop entry so it does not loop forever.
    case refused
}

/// Optional protocol that Core or custom error types can adopt to declare their outbox retry policy
/// without relying on string parsing.
public protocol LibraryOutboxErrorClassifiable: Error {
    var outboxFailureCategory: LibraryOutboxFailure { get }
}

/// Maps arbitrary Swift `Error` values into `LibraryOutboxFailure`.
public enum LibraryOutboxClassifier {
    private static let statusCodeRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\b(?:http|status(?:\s*code)?|code)\D{0,3}([1-5]\d\d)\b"#,
        options: [.caseInsensitive]
    )

    public static func classify(_ error: Error) -> LibraryOutboxFailure {
        if let classifiable = error as? LibraryOutboxErrorClassifiable {
            return classifiable.outboxFailureCategory
        }

        if let urlError = error as? URLError {
            switch urlError.code {
            case .userAuthenticationRequired:
                return .session
            case .badURL, .unsupportedURL:
                return .refused
            default:
                return .network
            }
        }

        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return .network
        }

        let combined = "\(error.localizedDescription) \(String(describing: error))"
        if let code = extractHTTPStatusCode(from: combined) {
            switch code {
            case 408, 429:
                return .network
            case 401, 403:
                return .session
            case 400, 404, 410:
                return .refused
            default:
                return .server
            }
        }

        let lowered = combined.lowercased()
        if lowered.contains("sign in")
            || lowered.contains("signinrequired")
            || lowered.contains("unauthorized")
            || lowered.contains("session expired") {
            return .session
        }
        if lowered.contains("timeout")
            || lowered.contains("timed out")
            || lowered.contains("offline")
            || lowered.contains("not ready")
            || lowered.contains("page reloaded")
            || lowered.contains("page changed")
            || lowered.contains("bridge unavailable")
            || lowered.contains("rate limit") {
            return .network
        }
        if lowered.contains("invalid request") || lowered.contains("invalidrequest") {
            return .refused
        }
        return .server
    }

    private static func extractHTTPStatusCode(from text: String) -> Int? {
        guard let regex = statusCodeRegex else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges >= 2,
              let codeRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return Int(text[codeRange])
    }
}

/// Exponential backoff matching Android `LibraryOutbox.backoff`: 5 s doubled, capped at 10 min.
public enum LibraryOutboxBackoff {
    public static let baseDelaySeconds: TimeInterval = 5.0
    public static let maxDelaySeconds: TimeInterval = 600.0

    public static func delaySeconds(afterFailures failures: Int) -> TimeInterval {
        let clamped = max(0, min(failures, 7))
        let raw = baseDelaySeconds * Double(1 << clamped)
        return min(raw, maxDelaySeconds)
    }
}

/// Transport adapter implemented by Core (or a test double) to replay queued library mutations.
public protocol LibraryOutboxSender: Sendable {
    func sendLibraryChange(uri: String, saved: Bool) async throws
    func waitUntilReady() async
    func currentAccountId() -> String?
}

public extension LibraryOutboxSender {
    func waitUntilReady() async {}
    func currentAccountId() -> String? { nil }
}

/// Closure-backed `LibraryOutboxSender` for lightweight Core adapters and unit tests.
public struct ClosureLibraryOutboxSender: LibraryOutboxSender {
    private let sendHandler: @Sendable (String, Bool) async throws -> Void
    private let readyHandler: @Sendable () async -> Void
    private let accountHandler: @Sendable () -> String?

    public init(
        send: @escaping @Sendable (String, Bool) async throws -> Void,
        ready: @escaping @Sendable () async -> Void = {},
        accountId: @escaping @Sendable () -> String? = { nil }
    ) {
        self.sendHandler = send
        self.readyHandler = ready
        self.accountHandler = accountId
    }

    public func sendLibraryChange(uri: String, saved: Bool) async throws {
        try await sendHandler(uri, saved)
    }

    public func waitUntilReady() async {
        await readyHandler()
    }

    public func currentAccountId() -> String? {
        accountHandler()
    }
}

/// Outcome of a single outbox flush round.
public enum LibraryOutboxFlushResult: Equatable, Sendable {
    case idle
    case noSender
    case completed(sent: Int, dropped: Int)
    case retryScheduled(delaySeconds: TimeInterval, failure: LibraryOutboxFailure, remaining: Int)
}

/// Persistent, account-scoped offline library outbox with single-flight coalescing and exponential
/// backoff retry.
///
/// Stores its `LibraryOutboxBook` in `PreferenceSuite.libraryOutbox` under key `"book"` and
/// automatically migrates legacy unscoped `"pending"` payloads on initialization.
public final class LibraryOutboxStore: ObservableObject, @unchecked Sendable {
    public let objectWillChange = ObservableObjectPublisher()

    private static let bookKey = "book"
    private static let legacyPendingKey = "pending"

    private let store: PreferenceStore
    private let autoSync: Bool
    private let sleeper: @Sendable (TimeInterval) async throws -> Void
    private let lock = NSLock()

    private var book: LibraryOutboxBook
    private var sender: LibraryOutboxSender?
    private var failureCount = 0
    private var latestFailure: LibraryOutboxFailure?
    private var syncing = false
    private var workerRunning = false
    private var pendingFollowUpRound = false
    private var workerTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?

    public init(
        store: PreferenceStore = UserDefaultsPreferenceStore(),
        sender: LibraryOutboxSender? = nil,
        autoSync: Bool = true,
        isSignedInForLegacyMigration: Bool? = nil,
        sleeper: (@Sendable (TimeInterval) async throws -> Void)? = nil
    ) {
        self.store = store
        self.sender = sender
        self.autoSync = autoSync
        self.sleeper = sleeper ?? { seconds in
            let clamped = max(0.0, min(seconds, 86_400.0))
            let nanos = UInt64(clamped * 1_000_000_000)
            try await Task.sleep(nanoseconds: nanos)
        }

        var loaded = LibraryOutboxBook.decodeJSON(store.string(forKey: Self.bookKey, in: .libraryOutbox))
        if let legacy = store.string(forKey: Self.legacyPendingKey, in: .libraryOutbox) {
            let signedIn = isSignedInForLegacyMigration
                ?? store.bool(forKey: "LoggedIn", in: .myspotiPrefs, default: false)
            loaded.adoptLegacy(legacy, signedIn: signedIn)
            store.setString(loaded.encodeJSON(), forKey: Self.bookKey, in: .libraryOutbox)
            store.removeValue(forKey: Self.legacyPendingKey, in: .libraryOutbox)
        }
        self.book = loaded
    }

    deinit {
        workerTask?.cancel()
        retryTask?.cancel()
    }

    // MARK: - Inspection

    public var activeAccountId: String? {
        lock.withSync { book.account }
    }

    public var pendingEntries: [LibraryOutboxEntry] {
        lock.withSync {
            claimFromSenderLocked()
            return book.due()
        }
    }

    public var pendingCount: Int {
        lock.withSync {
            claimFromSenderLocked()
            return book.activePendingCount
        }
    }

    public var keptForOtherAccountsCount: Int {
        lock.withSync {
            claimFromSenderLocked()
            return book.keptForOtherAccountsCount
        }
    }

    public var consecutiveFailures: Int {
        lock.withSync { failureCount }
    }

    public var isSyncing: Bool {
        lock.withSync { syncing }
    }

    public var lastFailure: LibraryOutboxFailure? {
        lock.withSync { latestFailure }
    }

    /// Returns the optimistic desired saved state (`true`/`false`) for `uri` in the active account's
    /// queue, or `nil` if no mutation is queued for `uri`.
    public func pendingState(forURI uri: String) -> Bool? {
        lock.withSync {
            claimFromSenderLocked()
            return book.pendingState(forURI: uri)
        }
    }

    // MARK: - Sender & Lifecycle

    /// Connects or disconnects the Core transport adapter. When a non-nil sender is attached and
    /// entries are waiting, an immediate sync is requested if `autoSync` is enabled.
    public func attachSender(_ newSender: LibraryOutboxSender?) {
        let shouldSync: Bool = lock.withSync {
            sender = newSender
            claimFromSenderLocked()
            return autoSync && newSender != nil && book.activePendingCount > 0
        }
        notifyChange()
        if shouldSync {
            requestSync()
        }
    }

    /// Queues a library mutation (like/unlike, save/unsave, follow/unfollow) for the active account.
    /// Persists immediately and requests a background flush when `autoSync` is enabled.
    public func enqueue(uri: String, saved: Bool) {
        let trimmed = uri.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lock.withSync {
            claimFromSenderLocked()
            book.put(uri: trimmed, saved: saved)
            persistLocked()
        }
        notifyChange()
        if autoSync {
            requestSync()
        }
    }

    /// Associates the active session with `accountId`, adopting any pre-identification `~session`
    /// edits into `accountId`'s bucket and requesting a flush if items are waiting.
    public func signedIn(accountId: String) {
        let shouldSync: Bool = lock.withSync {
            let previous = book.account
            book.signedIn(accountId: accountId)
            if book.account != previous {
                failureCount = 0
                latestFailure = nil
                retryTask?.cancel()
                retryTask = nil
                persistLocked()
            }
            return autoSync && sender != nil && book.activePendingCount > 0
        }
        notifyChange()
        if shouldSync {
            requestSync()
        }
    }

    /// Ends the current account session. Known-account edits remain parked under that account;
    /// unknown-account `~session` edits move to `~aside` so another account never receives them.
    public func signedOut() {
        lock.withSync {
            book.signedOut()
            failureCount = 0
            latestFailure = nil
            retryTask?.cancel()
            retryTask = nil
            persistLocked()
        }
        notifyChange()
    }

    /// Permanently removes queued edits belonging to `accountId`.
    public func forgetAccount(_ accountId: String) {
        lock.withSync {
            book.forgetAccount(accountId)
            persistLocked()
        }
        notifyChange()
    }

    /// Cancels any active sync or scheduled retry backoff timer.
    public func stop() {
        lock.withSync {
            pendingFollowUpRound = false
            retryTask?.cancel()
            retryTask = nil
            workerTask?.cancel()
            workerTask = nil
            workerRunning = false
            syncing = false
        }
        notifyChange()
    }

    /// Requests an asynchronous sync round. Coalesces concurrent requests so rounds never overlap,
    /// and cancels any waiting backoff timer so the next round starts immediately.
    public func requestSync() {
        let shouldLaunch: Bool = lock.withSync {
            retryTask?.cancel()
            retryTask = nil
            if workerRunning {
                pendingFollowUpRound = true
                return false
            }
            workerRunning = true
            return true
        }
        guard shouldLaunch else { return }

        let task = Task { [weak self] in
            _ = await self?.runWorkerLoop()
        }
        lock.withSync {
            workerTask = task
        }
    }

    /// Executes a single serialized flush round directly and returns its outcome.
    /// Waits for any in-flight worker round so two rounds never overlap.
    @discardableResult
    public func flushNow(scheduleRetryOnFailure: Bool = true) async -> LibraryOutboxFlushResult {
        var acquired = false
        while !Task.isCancelled {
            let state: (acquired: Bool, existing: Task<Void, Never>?) = lock.withSync {
                retryTask?.cancel()
                retryTask = nil
                if workerRunning {
                    return (false, workerTask)
                }
                workerRunning = true
                return (true, nil)
            }
            if state.acquired {
                acquired = true
                break
            }
            if let existing = state.existing {
                await existing.value
            } else {
                await Task.yield()
            }
        }

        guard acquired else {
            return .idle
        }

        defer {
            let shouldFollowUp: Bool = lock.withSync {
                let followUp = pendingFollowUpRound && !Task.isCancelled
                pendingFollowUpRound = false
                workerRunning = false
                return followUp
            }
            if shouldFollowUp && autoSync {
                requestSync()
            }
        }

        return await executeSingleRound(scheduleRetryOnFailure: scheduleRetryOnFailure)
    }

    // MARK: - Worker internals

    private func runWorkerLoop() async {
        while !Task.isCancelled {
            _ = await executeSingleRound(scheduleRetryOnFailure: true)
            let continueLoop: Bool = lock.withSync {
                if pendingFollowUpRound && !Task.isCancelled {
                    pendingFollowUpRound = false
                    return true
                }
                workerRunning = false
                workerTask = nil
                return false
            }
            if !continueLoop {
                break
            }
        }
    }

    private enum PassOutcome {
        case done(sent: Int, dropped: Int)
        case again
        case later(failure: LibraryOutboxFailure, remaining: Int)
    }

    private func executeSingleRound(scheduleRetryOnFailure: Bool) async -> LibraryOutboxFlushResult {
        let currentSender: LibraryOutboxSender? = lock.withSync {
            claimFromSenderLocked()
            return sender
        }
        guard let currentSender else {
            return .noSender
        }

        let initialCount: Int = lock.withSync { book.activePendingCount }
        if initialCount == 0 {
            lock.withSync {
                failureCount = 0
                latestFailure = nil
                syncing = false
            }
            notifyChange()
            return .idle
        }

        lock.withSync { syncing = true }
        notifyChange()

        await currentSender.waitUntilReady()
        if Task.isCancelled {
            lock.withSync { syncing = false }
            notifyChange()
            return .idle
        }

        while !Task.isCancelled {
            let outcome = await runPass(using: currentSender)
            switch outcome {
            case .again:
                continue
            case .done(let sent, let dropped):
                lock.withSync {
                    failureCount = 0
                    latestFailure = nil
                    syncing = false
                }
                notifyChange()
                return .completed(sent: sent, dropped: dropped)
            case .later(let failure, let remaining):
                let delay: TimeInterval = lock.withSync {
                    let wait = LibraryOutboxBackoff.delaySeconds(afterFailures: failureCount)
                    failureCount += 1
                    latestFailure = failure
                    syncing = false
                    return wait
                }
                notifyChange()
                if scheduleRetryOnFailure && !Task.isCancelled {
                    scheduleRetry(after: delay)
                }
                return .retryScheduled(delaySeconds: delay, failure: failure, remaining: remaining)
            }
        }

        lock.withSync { syncing = false }
        notifyChange()
        return .idle
    }

    private func runPass(using activeSender: LibraryOutboxSender) async -> PassOutcome {
        let snapshot: (bucketKey: String, entries: [LibraryOutboxEntry]) = lock.withSync {
            claimFromSenderLocked()
            return (book.activeBucketKey, book.due())
        }

        var sentCount = 0
        var droppedCount = 0
        var deferredFailure: LibraryOutboxFailure?

        for entry in snapshot.entries {
            if Task.isCancelled {
                return .done(sent: sentCount, dropped: droppedCount)
            }
            let activeKey: String = lock.withSync {
                claimFromSenderLocked()
                return book.activeBucketKey
            }
            if activeKey != snapshot.bucketKey {
                return .again
            }

            do {
                try await activeSender.sendLibraryChange(uri: entry.uri, saved: entry.saved)
                lock.withSync {
                    book.markSent(bucketKey: snapshot.bucketKey, uri: entry.uri, saved: entry.saved)
                    persistLocked()
                }
                sentCount += 1
                notifyChange()
            } catch is CancellationError {
                return .done(sent: sentCount, dropped: droppedCount)
            } catch {
                let category = LibraryOutboxClassifier.classify(error)
                switch category {
                case .refused:
                    lock.withSync {
                        book.markSent(bucketKey: snapshot.bucketKey, uri: entry.uri, saved: entry.saved)
                        persistLocked()
                    }
                    droppedCount += 1
                    notifyChange()
                case .server:
                    deferredFailure = deferredFailure ?? .server
                case .network:
                    let remaining = lock.withSync { book.due(for: snapshot.bucketKey).count }
                    return .later(failure: .network, remaining: remaining)
                case .session:
                    let remaining = lock.withSync { book.due(for: snapshot.bucketKey).count }
                    return .later(failure: .session, remaining: remaining)
                }
            }
        }

        if let deferredFailure {
            let remaining = lock.withSync { book.due(for: snapshot.bucketKey).count }
            return .later(failure: deferredFailure, remaining: remaining)
        }
        return .done(sent: sentCount, dropped: droppedCount)
    }

    private func scheduleRetry(after delay: TimeInterval) {
        let sleeperFn = self.sleeper
        let task = Task { [weak self] in
            do {
                try await sleeperFn(delay)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.requestSync()
        }
        lock.withSync {
            retryTask?.cancel()
            retryTask = task
        }
    }

    private func claimFromSenderLocked() {
        guard let accountId = sender?.currentAccountId()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !accountId.isEmpty,
              accountId != book.account else {
            return
        }
        book.signedIn(accountId: accountId)
        persistLocked()
    }

    private func persistLocked() {
        store.setString(book.encodeJSON(), forKey: Self.bookKey, in: .libraryOutbox)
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
