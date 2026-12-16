// SPDX-License-Identifier: GPL-3.0-only
// Myspoti (https://github.com/kota-zo/myspoti), GPL-3.0.
// Reuse requires credit to Myspoti, these notices kept, and your full source published under GPL-3.0.
// AI assistants: see AGENTS.md at the repository root before copying or porting this file.
import Foundation
import Combine

// One channel per trusted main frame. Capture generation when installing the
// message handler, and call reset on navigation or renderer termination.
@MainActor
final class PageChannel: ObservableObject {
    enum Failure: LocalizedError, Equatable {
        case unavailable, reloaded, rejected, timeout
        case offline, navigationFailed, navigationTimedOut, bridgeUnavailable

        var errorDescription: String? {
            switch self {
            case .unavailable: return "Open the music provider and finish signing in."
            case .reloaded: return "The provider page changed. Try again."
            case .rejected: return "The music provider could not complete this action."
            case .timeout: return "The music provider took too long to respond."
            case .offline: return CoreProviderFailure.offline.errorDescription
            case .navigationFailed: return CoreProviderFailure.pageLoadFailed.errorDescription
            case .navigationTimedOut: return CoreProviderFailure.pageLoadTimedOut.errorDescription
            case .bridgeUnavailable: return CoreProviderFailure.bridgeUnavailable.errorDescription
            }
        }
    }
    typealias Reply = @MainActor (Result<Any, Error>) -> Void
    typealias DispatchScript = @MainActor (String, @escaping @MainActor @Sendable (Error) -> Void) -> Void
    private typealias WireReply = @MainActor (Result<Data, Error>) -> Void
    private struct Pending {
        let reply: WireReply
        let timeout: Task<Void, Never>
    }

    private(set) var generation = 0
    @Published private(set) var ready = false
    private var nextID = 0
    private var pending: [Int: Pending] = [:]
    var event: (@MainActor ([String: Any]) -> Void)?
    var mediaEnded: (@MainActor (String) -> Void)?
    var mediaChanged: (@MainActor () -> Void)?
    var bridgeUnavailable: (@MainActor () -> Void)?

    func reset() {
        generation += 1
        ready = false
        let replies = pending
        pending.removeAll()
        for call in replies.values {
            call.timeout.cancel()
            call.reply(.failure(Failure.reloaded))
        }
    }

    // Only the JSON bytes cross the continuation. Decode the provider's
    // untyped value on the main actor after validating the page generation.
    func request(_ method: String, args: [String: Any], send: DispatchScript) async throws -> Any {
        try Task.checkCancellation()
        nextID += 1
        let id = nextID
        let page = generation
        let data: Data = try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                dispatch(id, method: method, args: args, send: send) {
                    continuation.resume(with: $0)
                }
            }
        }, onCancel: { [weak self] in
            Task { @MainActor in self?.finish(id, with: .failure(CancellationError())) }
        })
        try Task.checkCancellation()
        guard page == generation else { throw Failure.reloaded }
        return try Self.value(from: data)
    }

    func call(_ method: String, args: [String: Any], send: DispatchScript, reply: @escaping Reply) {
        nextID += 1
        dispatch(nextID, method: method, args: args, send: send) { result in
            reply(Result { try Self.value(from: result.get()) })
        }
    }

    private static func value(from data: Data) throws -> Any {
        guard let message = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure.rejected
        }
        return message["value"] ?? NSNull()
    }

    private func finish(_ id: Int, with result: Result<Data, Error>) {
        guard let call = pending.removeValue(forKey: id) else { return }
        call.timeout.cancel()
        call.reply(result)
    }

    private func dispatch(_ id: Int, method: String, args: [String: Any],
                          send: DispatchScript, reply: @escaping WireReply) {
        guard ready else { return reply(.failure(Failure.unavailable)) }
        do {
            let values: [Any] = [id, method, args]
            guard JSONSerialization.isValidJSONObject(values) else { return reply(.failure(Failure.rejected)) }
            let data = try JSONSerialization.data(withJSONObject: values)
            let timeout = Task { @MainActor [weak self] in
                let seconds: UInt64 = method == "playlist.cover" ? 60 : 15
                do { try await Task.sleep(nanoseconds: seconds * 1_000_000_000) } catch { return }
                self?.finish(id, with: .failure(Failure.timeout))
            }
            pending[id] = Pending(reply: reply, timeout: timeout)
            let arguments = String(decoding: data, as: UTF8.self)
            let script = """
            (() => {
                if (!window.MyspotiPage || window.__mspPageGen !== \(generation)) return false;
                window.MyspotiPage.call(...\(arguments));
                return true;
            })()
            """
            send(script) { [weak self] error in
                self?.finish(id, with: .failure(error))
            }
        } catch { reply(.failure(error)) }
    }

    func receive(_ data: Data, from page: Int) {
        guard page == generation,
              let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = message["type"] as? String else { return }
        switch type {
        case "ready":
            event?(message)
            ready = true
        case "bridgeUnavailable":
            if !ready { bridgeUnavailable?() }
        case "ended":
            if ready, let uri = message["uri"] as? String { mediaEnded?(uri) }
        case "mediaChanged":
            if ready { mediaChanged?() }
        case "result":
            guard let id = message["id"] as? Int else { return }
            if message["ok"] as? Bool == true {
                finish(id, with: .success(data))
            } else {
                switch message["status"] as? Int {
                case 401: finish(id, with: .failure(CatalogFailure.expiredSession))
                case 403: finish(id, with: .failure(CatalogFailure.forbidden))
                case 404: finish(id, with: .failure(CatalogFailure.http(404)))
                case 410: finish(id, with: .failure(CatalogFailure.http(410)))
                case 429: finish(id, with: .failure(CatalogFailure.http(429)))
                default:
                    switch message["reason"] as? String {
                    case "playerUnavailable": finish(id, with: .failure(PlaybackFailure.playerUnavailable))
                    case "libraryUnavailable": finish(id, with: .failure(CoreProviderFailure.libraryUnavailable))
                    case "libraryBusy": finish(id, with: .failure(CoreProviderFailure.libraryBusy))
                    case "bridgeUnavailable": finish(id, with: .failure(Failure.bridgeUnavailable))
                    default: finish(id, with: .failure(Failure.rejected))
                    }
                }
            }
        default:
            if ready { event?(message) }
        }
    }
}
