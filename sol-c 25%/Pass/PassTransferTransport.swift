// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android v1.1.13:
//   base/pass/src/main/kotlin/app/myspoti/pass/PassServer.kt (PassServer & PassClient)
//   base/app/src/main/java/com/music/spotui/pass/PassAndroid.kt (collect & apply)
//
// Uses Apple Network.framework (`NWListener` / `NWConnection`) over raw local-network TCP,
// matching Android's plain `ServerSocket`/`Socket` with end-to-end ECDH P-256 + AES-256-GCM
// encryption from `PassCrypto`. Requires `NSLocalNetworkUsageDescription` in `Info.plist`.

import Combine
import Foundation
#if canImport(AstralStorage)
import AstralStorage
#endif
#if canImport(Network)
import Network
#endif
#if canImport(WebKit)
import WebKit
#endif
#if canImport(CoreImage)
import CoreGraphics
import CoreImage
#endif

// MARK: - Errors & State

/// Errors raised during `:pass` LAN transfer.
public enum PassTransferError: LocalizedError, Equatable, Sendable {
    case noLocalNetwork
    case invalidPort
    case listenerFailed(String)
    case connectionFailed(String)
    case timedOut
    case refusedByReceiver
    case receiverApplyFailed
    case unexpectedHTTPStatus(Int)
    case unsupportedPlatform

    public var errorDescription: String? {
        switch self {
        case .noLocalNetwork:
            return "No local Wi-Fi or Ethernet network address was found."
        case .invalidPort:
            return "Invalid network port in the Pass invitation."
        case .listenerFailed(let detail):
            return "Could not start the local receiver: \(detail)"
        case .connectionFailed(let detail):
            return "Could not connect to the other device: \(detail)"
        case .timedOut:
            return "The transfer timed out. Confirm both devices are on the same local network."
        case .refusedByReceiver:
            return "The other device refused the transfer (its QR code may have changed)."
        case .receiverApplyFailed:
            return "The other device received the transfer but could not apply it."
        case .unexpectedHTTPStatus(let code):
            return "Unexpected response from the other device (HTTP \(code))."
        case .unsupportedPlatform:
            return "Local network transfer is not supported on this platform."
        }
    }
}

/// Human-readable summary of a completed `:pass` transfer.
public struct PassTransferSummary: Equatable, Sendable {
    public let peerName: String
    public let preferenceSuiteCount: Int
    public let extensionCount: Int
    public let extensionFileCount: Int
    public let hasSessionCookies: Bool

    public init(
        peerName: String,
        preferenceSuiteCount: Int,
        extensionCount: Int,
        extensionFileCount: Int,
        hasSessionCookies: Bool
    ) {
        self.peerName = peerName
        self.preferenceSuiteCount = preferenceSuiteCount
        self.extensionCount = extensionCount
        self.extensionFileCount = extensionFileCount
        self.hasSessionCookies = hasSessionCookies
    }

    public init(payload: PassPayload, fallbackPeerName: String = "") {
        self.peerName = payload.from.isEmpty ? fallbackPeerName : payload.from
        self.preferenceSuiteCount = payload.prefs.count
        self.extensionCount = payload.extensions.count
        self.extensionFileCount = payload.extensionFiles.count
        self.hasSessionCookies = !payload.cookies.isEmpty
    }
}

/// Observable transfer lifecycle state for UI binding.
public enum PassTransferState: Equatable, Sendable {
    case idle
    case receiving(invite: PassInvite, expiresAt: Date)
    case sending(targetName: String)
    case completed(PassTransferSummary)
    case failed(String)
}

// MARK: - LAN Server & Client (Network.framework)

#if canImport(Network)
/// Local-network receiver listening for one encrypted `:pass` transfer (mirrors Android `PassServer`).
public final class PassTransferServer: @unchecked Sendable {
    public static let defaultLifetimeSeconds: TimeInterval = 10 * 60

    private let deviceName: String
    private let advertisedHost: String
    private let keyPair: PassKeyPair
    private let token: Data
    private let lifetimeSeconds: TimeInterval
    private let onPayload: @Sendable (PassPayload) async -> Bool
    private let onDone: @Sendable (PassPayload?) -> Void

    private let queue = DispatchQueue(label: "astral.pass.server")
    private let stateLock = NSLock()
    private var listener: NWListener?
    private var lifetimeWorkItem: DispatchWorkItem?
    private var finished = false

    public init(
        deviceName: String,
        host: String? = PassInvite.localIPv4Address(),
        lifetimeSeconds: TimeInterval = PassTransferServer.defaultLifetimeSeconds,
        onPayload: @escaping @Sendable (PassPayload) async -> Bool,
        onDone: @escaping @Sendable (PassPayload?) -> Void = { _ in }
    ) throws {
        guard let host, !host.isEmpty else {
            throw PassTransferError.noLocalNetwork
        }
        self.deviceName = deviceName
        self.advertisedHost = host
        self.keyPair = PassCrypto.generateKeyPair()
        self.token = try PassCrypto.randomBytes(PassInvite.expectedTokenLength)
        self.lifetimeSeconds = max(1.0, lifetimeSeconds)
        self.onPayload = onPayload
        self.onDone = onDone
    }

    /// Starts listening on an ephemeral TCP port and returns the ready `PassInvite`.
    public func start() async throws -> PassInvite {
        let listener: NWListener
        do {
            listener = try NWListener(using: .tcp)
        } catch {
            throw PassTransferError.listenerFailed(error.localizedDescription)
        }

        stateLock.lock()
        self.listener = listener
        stateLock.unlock()

        listener.newConnectionHandler = { [weak self] connection in
            self?.handleConnection(connection)
        }

        let port: Int = try await withCheckedThrowingContinuation { continuation in
            let resumed = OnceFlag()
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    if let assigned = listener.port?.rawValue, assigned > 0 {
                        if resumed.claim() {
                            continuation.resume(returning: Int(assigned))
                        }
                    } else if resumed.claim() {
                        continuation.resume(throwing: PassTransferError.listenerFailed("no port assigned"))
                    }
                case .failed(let error):
                    if resumed.claim() {
                        continuation.resume(throwing: PassTransferError.listenerFailed(error.localizedDescription))
                    }
                    self?.stop()
                case .cancelled:
                    if resumed.claim() {
                        continuation.resume(throwing: PassTransferError.listenerFailed("cancelled"))
                    }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }

        let timeoutItem = DispatchWorkItem { [weak self] in
            self?.stop()
        }
        stateLock.lock()
        lifetimeWorkItem = timeoutItem
        stateLock.unlock()
        queue.asyncAfter(deadline: .now() + lifetimeSeconds, execute: timeoutItem)

        return PassInvite(
            host: advertisedHost,
            port: port,
            key: keyPair.publicKeyDER,
            token: token,
            name: deviceName
        )
    }

    /// Stops listening if still active and notifies `onDone(nil)` once.
    public func stop() {
        finish(with: nil)
    }

    // MARK: - Private Connection Handling

    private func finish(with payload: PassPayload?) {
        stateLock.lock()
        guard !finished else {
            stateLock.unlock()
            return
        }
        finished = true
        let activeListener = listener
        listener = nil
        let workItem = lifetimeWorkItem
        lifetimeWorkItem = nil
        stateLock.unlock()

        workItem?.cancel()
        activeListener?.cancel()
        onDone(payload)
    }

    private func handleConnection(_ connection: NWConnection) {
        let bufferBox = ConnectionBuffer()
        let timeoutWork = DispatchWorkItem {
            connection.cancel()
        }
        queue.asyncAfter(deadline: .now() + 30.0, execute: timeoutWork)

        connection.stateUpdateHandler = { state in
            if case .failed = state {
                timeoutWork.cancel()
                connection.cancel()
            }
        }
        connection.start(queue: queue)
        receiveMore(on: connection, buffer: bufferBox, timeoutWork: timeoutWork)
    }

    private func receiveMore(
        on connection: NWConnection,
        buffer: ConnectionBuffer,
        timeoutWork: DispatchWorkItem
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else {
                timeoutWork.cancel()
                connection.cancel()
                return
            }
            if let data, !data.isEmpty {
                buffer.data.append(data)
            }

            switch PassWireFraming.parseHTTPRequest(buffer.data) {
            case .ready(let body):
                timeoutWork.cancel()
                self.processRequestBody(body, on: connection)
            case .rejected(let code, let message):
                timeoutWork.cancel()
                self.sendResponse(code: code, message: message, on: connection)
            case .incomplete:
                if error != nil || isComplete {
                    timeoutWork.cancel()
                    connection.cancel()
                } else {
                    self.receiveMore(on: connection, buffer: buffer, timeoutWork: timeoutWork)
                }
            }
        }
    }

    private func processRequestBody(_ body: Data, on connection: NWConnection) {
        let decodedPayload: PassPayload
        do {
            let envelope = try PassWireFraming.decodeEnvelope(body)
            decodedPayload = try PassCrypto.openPayload(keyPair: keyPair, token: token, sealed: envelope)
        } catch {
            sendResponse(code: 403, message: "refused", on: connection)
            return
        }

        let handler = onPayload
        Task { [weak self] in
            let applied = await handler(decodedPayload)
            guard let self else {
                connection.cancel()
                return
            }
            if applied {
                self.sendResponse(code: 200, message: "ok", on: connection) { [weak self] in
                    self?.finish(with: decodedPayload)
                }
            } else {
                self.sendResponse(code: 500, message: "not applied", on: connection)
            }
        }
    }

    private func sendResponse(
        code: Int,
        message: String,
        on connection: NWConnection,
        completion: (@Sendable () -> Void)? = nil
    ) {
        let response = PassWireFraming.buildHTTPResponse(statusCode: code, message: message)
        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
            completion?()
        })
    }
}

/// Local-network sender sealing `PassPayload` for a receiver's `PassInvite` (mirrors Android `PassClient`).
public enum PassTransferClient {
    public static func send(
        invite: PassInvite,
        payload: PassPayload,
        connectTimeoutSeconds: TimeInterval = 8.0,
        readTimeoutSeconds: TimeInterval = 60.0
    ) async throws {
        guard invite.port >= 1, invite.port <= 65535,
              let nwPort = NWEndpoint.Port(rawValue: UInt16(invite.port)) else {
            throw PassTransferError.invalidPort
        }

        let sealed = try PassCrypto.seal(
            payload: payload,
            receiverPublicKeyDER: invite.key,
            token: invite.token
        )
        let body = PassWireFraming.encodeEnvelope(sealed)
        let requestData = PassWireFraming.buildHTTPPostRequest(
            host: invite.host,
            port: invite.port,
            body: body
        )

        let queue = DispatchQueue(label: "astral.pass.client")
        let connection = NWConnection(
            host: NWEndpoint.Host(invite.host),
            port: nwPort,
            using: .tcp
        )

        let statusCode: Int = try await withCheckedThrowingContinuation { continuation in
            let done = OnceFlag()
            let connectTimer = DispatchWorkItem {
                if done.claim() {
                    connection.cancel()
                    continuation.resume(throwing: PassTransferError.timedOut)
                }
            }
            let readTimer = DispatchWorkItem {
                if done.claim() {
                    connection.cancel()
                    continuation.resume(throwing: PassTransferError.timedOut)
                }
            }
            queue.asyncAfter(deadline: .now() + connectTimeoutSeconds, execute: connectTimer)

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connectTimer.cancel()
                    queue.asyncAfter(deadline: .now() + readTimeoutSeconds, execute: readTimer)
                    connection.send(content: requestData, completion: .contentProcessed { error in
                        if let error {
                            readTimer.cancel()
                            if done.claim() {
                                connection.cancel()
                                continuation.resume(throwing: PassTransferError.connectionFailed(error.localizedDescription))
                            }
                            return
                        }
                        Self.readStatus(
                            from: connection,
                            accumulated: Data(),
                            readTimer: readTimer,
                            done: done,
                            continuation: continuation
                        )
                    })
                case .failed(let error):
                    connectTimer.cancel()
                    readTimer.cancel()
                    if done.claim() {
                        connection.cancel()
                        continuation.resume(throwing: PassTransferError.connectionFailed(error.localizedDescription))
                    }
                case .cancelled:
                    connectTimer.cancel()
                    readTimer.cancel()
                    if done.claim() {
                        continuation.resume(throwing: PassTransferError.connectionFailed("cancelled"))
                    }
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }

        switch statusCode {
        case 200:
            return
        case 403:
            throw PassTransferError.refusedByReceiver
        case 500:
            throw PassTransferError.receiverApplyFailed
        default:
            throw PassTransferError.unexpectedHTTPStatus(statusCode)
        }
    }

    private static func readStatus(
        from connection: NWConnection,
        accumulated: Data,
        readTimer: DispatchWorkItem,
        done: OnceFlag,
        continuation: CheckedContinuation<Int, Error>
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, isComplete, error in
            var next = accumulated
            if let data, !data.isEmpty {
                next.append(data)
            }
            if let status = PassWireFraming.parseHTTPResponseStatusCode(next) {
                readTimer.cancel()
                if done.claim() {
                    connection.cancel()
                    continuation.resume(returning: status)
                }
                return
            }
            if let error {
                readTimer.cancel()
                if done.claim() {
                    connection.cancel()
                    continuation.resume(throwing: PassTransferError.connectionFailed(error.localizedDescription))
                }
                return
            }
            if isComplete {
                readTimer.cancel()
                if done.claim() {
                    connection.cancel()
                    continuation.resume(returning: 0)
                }
                return
            }
            readStatus(
                from: connection,
                accumulated: next,
                readTimer: readTimer,
                done: done,
                continuation: continuation
            )
        }
    }
}

private final class ConnectionBuffer: @unchecked Sendable {
    var data = Data()
}

private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}
#endif

// MARK: - WebKit Spotify Cookie Bridge

#if canImport(WebKit)
/// Reads and writes `.spotify.com` session cookies on `WKWebsiteDataStore.default().httpCookieStore`
/// for `:pass` transfer interoperability with Android.
@MainActor
public enum PassWebKitCookieBridge {
    /// Collects all `.spotify.com` cookies currently stored in `dataStore`.
    public static func collectSpotifyCookies(
        from dataStore: WKWebsiteDataStore = .default()
    ) async -> [PassCookie] {
        let store = dataStore.httpCookieStore
        let cookies: [HTTPCookie] = await withCheckedContinuation { continuation in
            store.getAllCookies { all in
                continuation.resume(returning: all)
            }
        }
        return cookies.compactMap { cookie in
            let domain = cookie.domain.lowercased()
            guard domain == "spotify.com" || domain.hasSuffix(".spotify.com") else {
                return nil
            }
            return PassCookie(name: cookie.name, value: cookie.value)
        }
    }

    /// Injects received `PassCookie` entries for `.spotify.com` into `dataStore`.
    public static func applySpotifyCookies(
        _ cookies: [PassCookie],
        to dataStore: WKWebsiteDataStore = .default()
    ) async {
        guard !cookies.isEmpty else { return }
        let store = dataStore.httpCookieStore
        for entry in cookies {
            guard let httpCookie = entry.toHTTPCookie() else { continue }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                store.setCookie(httpCookie) {
                    continuation.resume()
                }
            }
        }
    }
}
#endif

// MARK: - QR Code Image Renderer

#if canImport(CoreImage)
/// Renders a `PassInvite` link into a crisp QR `CGImage` using `CIQRCodeGenerator` (iOS 7+ / macOS 10.10+).
public enum PassQRImageRenderer {
    public static func render(text: String, scale: CGFloat = 10.0) -> CGImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let clampedScale = max(1.0, scale)
        let scaled = output.transformed(by: CGAffineTransform(scaleX: clampedScale, y: clampedScale))
        let context = CIContext()
        return context.createCGImage(scaled, from: scaled.extent)
    }

    public static func render(invite: PassInvite, scale: CGFloat = 10.0) -> CGImage? {
        render(text: invite.toText(), scale: scale)
    }
}
#endif

// MARK: - High-Level Coordinator for UI

/// `@MainActor` coordinator driving the `:pass` receive and send flows for SwiftUI screens.
@MainActor
public final class PassTransferCoordinator: ObservableObject {
    @Published public private(set) var state: PassTransferState = .idle

    private struct ReceiveContext {
        let preferenceStore: PreferenceStore
        let extensionsDirectory: URL?
        let applyCookies: (@MainActor ([PassCookie]) async -> Void)?
        let onApplied: (@MainActor (PassTransferSummary) -> Void)?
    }

    #if canImport(Network)
    private var activeServer: PassTransferServer?
    #endif
    private var receiveContext: ReceiveContext?

    public init() {}

    /// Collects the current device's transferable preferences, extensions, and optional cookies.
    public static func collectPayload(
        deviceName: String,
        preferenceStore: PreferenceStore,
        extensionsDirectory: URL?,
        cookies: [PassCookie] = []
    ) -> PassPayload {
        let extensionFiles: [String: String]
        if let dir = extensionsDirectory {
            extensionFiles = (try? PassPayload.collectExtensionFiles(from: dir)) ?? [:]
        } else {
            extensionFiles = [:]
        }
        return PassPayload.export(
            from: deviceName,
            preferenceStore: preferenceStore,
            extensions: [],
            extensionFiles: extensionFiles,
            cookies: cookies
        )
    }

    /// Applies a received `PassPayload` to `preferenceStore`, `extensionsDirectory`, and optional cookie hook.
    @discardableResult
    public static func applyPayload(
        _ payload: PassPayload,
        preferenceStore: PreferenceStore,
        extensionsDirectory: URL?,
        applyCookies: (@MainActor ([PassCookie]) async -> Void)? = nil
    ) async -> Bool {
        guard payload.isSupportedVersion else { return false }
        payload.applyPreferences(to: preferenceStore)
        if let dir = extensionsDirectory, !payload.extensionFiles.isEmpty {
            do {
                _ = try payload.applyExtensionFiles(to: dir)
            } catch {
                return false
            }
        }
        if !payload.cookies.isEmpty, let applyCookies {
            await applyCookies(payload.cookies)
        }
        return true
    }

    /// Starts listening on the local network for one incoming `:pass` transfer.
    /// Calls `onApplied` on `@MainActor` after settings/extensions/cookies are applied so the app
    /// can reload settings and remount/restore the provider session (iOS does not call `exit(0)`).
    public func startReceiving(
        deviceName: String,
        preferenceStore: PreferenceStore,
        extensionsDirectory: URL?,
        lifetimeSeconds: TimeInterval = 10 * 60,
        applyCookies: (@MainActor ([PassCookie]) async -> Void)? = nil,
        onApplied: (@MainActor (PassTransferSummary) -> Void)? = nil
    ) async {
        stopReceiving()
        receiveContext = ReceiveContext(
            preferenceStore: preferenceStore,
            extensionsDirectory: extensionsDirectory,
            applyCookies: applyCookies,
            onApplied: onApplied
        )
        #if canImport(Network)
        do {
            let server = try PassTransferServer(
                deviceName: deviceName,
                lifetimeSeconds: lifetimeSeconds,
                onPayload: { [weak self] payload in
                    guard let self else { return false }
                    return await self.handleIncomingPayload(payload)
                },
                onDone: { [weak self] payload in
                    Task { @MainActor [weak self] in
                        self?.handleServerDone(payload)
                    }
                }
            )
            activeServer = server
            let invite = try await server.start()
            state = .receiving(invite: invite, expiresAt: Date().addingTimeInterval(lifetimeSeconds))
        } catch {
            activeServer = nil
            receiveContext = nil
            state = .failed(error.localizedDescription)
        }
        #else
        receiveContext = nil
        state = .failed(PassTransferError.unsupportedPlatform.localizedDescription)
        #endif
    }

    private func handleIncomingPayload(_ payload: PassPayload) async -> Bool {
        guard let ctx = receiveContext else { return false }
        return await Self.applyPayload(
            payload,
            preferenceStore: ctx.preferenceStore,
            extensionsDirectory: ctx.extensionsDirectory,
            applyCookies: ctx.applyCookies
        )
    }

    private func handleServerDone(_ payload: PassPayload?) {
        #if canImport(Network)
        activeServer = nil
        #endif
        let onApplied = receiveContext?.onApplied
        receiveContext = nil
        if let payload {
            let summary = PassTransferSummary(payload: payload)
            state = .completed(summary)
            onApplied?(summary)
        } else if case .receiving = state {
            state = .idle
        }
    }

    /// Stops any active receiver and returns to `.idle`.
    public func stopReceiving() {
        #if canImport(Network)
        let server = activeServer
        activeServer = nil
        server?.stop()
        #endif
        receiveContext = nil
        if case .receiving = state {
            state = .idle
        }
    }

    /// Sends `payload` to the receiver described by `invite`.
    public func send(invite: PassInvite, payload: PassPayload) async {
        stopReceiving()
        state = .sending(targetName: invite.name.isEmpty ? invite.host : invite.name)
        #if canImport(Network)
        do {
            try await PassTransferClient.send(invite: invite, payload: payload)
            state = .completed(PassTransferSummary(payload: payload, fallbackPeerName: invite.name))
        } catch {
            state = .failed(error.localizedDescription)
        }
        #else
        state = .failed(PassTransferError.unsupportedPlatform.localizedDescription)
        #endif
    }

    /// Resets state back to `.idle`.
    public func reset() {
        stopReceiving()
        state = .idle
    }
}
