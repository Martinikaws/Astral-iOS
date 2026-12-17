// SPDX-License-Identifier: GPL-3.0-only
// Astral iOS port: binds Core's Round 5 extension hooks (sol-a 25%/Core/ExtensionFeed.swift) to Agy2's
// ExtensionPolicyManager and its JavaScriptCore runtimes. See sol-a 25%/ROUND5-API-REQUESTS.md.
// Status: unbuilt. Flat app target only (the runtime types do not exist in the Core SwiftPM package).
import Foundation

/// Runs Core's hooks on the loaded runtimes, never on the main actor: every runtime call blocks
/// for up to its budget. A failing or poisoned extension is logged and skipped, never retried here.
final class CoreExtensionRuntimeHooks: CoreExtensionHooks, @unchecked Sendable {
    private let lock = NSLock()
    private var runtimes: [ExtensionRuntime] = []
    private let events = DispatchQueue(label: "app.astral.extensions.events", qos: .utility)
    private let feed = DispatchQueue(label: "app.astral.extensions.feed", qos: .userInitiated)

    init() {}

    func replace(_ list: [ExtensionRuntime]) {
        lock.lock()
        runtimes = list
        lock.unlock()
    }

    private var loaded: [ExtensionRuntime] {
        lock.lock()
        defer { lock.unlock() }
        return runtimes
    }

    func emit(_ event: CoreExtensionEvent, payloadJSON: String) {
        guard let kind = ExtensionEvent(rawValue: event.rawValue) else { return }
        let listeners = loaded.filter { $0.grantedActions.contains(kind.requiredAction) }
        guard !listeners.isEmpty else { return }
        events.async {
            for runtime in listeners {
                do {
                    try runtime.emitEvent(kind, payloadJSON: payloadJSON)
                } catch {
                    CoreEventLog.warning("extensions", "[\(runtime.manifest.id)] \(event.rawValue) event failed")
                }
            }
        }
    }

    func homeAnswers() async -> [CoreExtensionAnswer] {
        let providers = loaded.filter { $0.grantedActions.contains(.homeSections) }
        guard !providers.isEmpty else { return [] }
        return await withCheckedContinuation { continuation in
            feed.async {
                continuation.resume(returning: providers.map { (runtime: ExtensionRuntime) -> CoreExtensionAnswer in
                    let id = runtime.manifest.id
                    let name = runtime.manifest.name
                    do {
                        return CoreExtensionAnswer(extensionID: id, name: name, json: try runtime.callHook(.home))
                    } catch {
                        return CoreExtensionAnswer(extensionID: id, name: name, json: nil, problem: "\(error)")
                    }
                })
            }
        }
    }
}

enum CoreExtensionBinding {
    /// Call whenever the session's core changes and whenever `manager.records` changes
    /// (install, enable, grants, uninstall). A nil core unbinds playback from the extensions.
    @MainActor
    static func attach(_ core: AstralCoreService?, manager: ExtensionPolicyManager, hooks: CoreExtensionRuntimeHooks) {
        if let core {
            let snapshot = core.extensionNowPlaying
            manager.host.nowPlayingProvider = { snapshot.json }
            manager.host.controlHandler = { [weak core] (_: String, action: String, ms: Int64?) -> Bool in
                // Accepted for Core; Core still refuses with nothing playing or a remote Connect device.
                guard ExtensionControl(action: action, argumentMs: ms) != nil else { return false }
                Task { @MainActor in _ = await core?.performExtensionControl(action, argumentMs: ms) }
                return true
            }
        } else {
            // Signed out: nothing plays for the extensions, and their runtimes are released.
            manager.host.nowPlayingProvider = nil
            manager.host.controlHandler = nil
            hooks.replace([])
            manager.closeAllRuntimes()
            return
        }
        var seen = Set<String>()
        var runtimes: [ExtensionRuntime] = []
        let wanted = manager.orderedEnabledRecords(for: .home, requiring: .homeSections) +
            manager.orderedEnabledRecords(for: .playback, requiring: .playbackEvents)
        for record in wanted where seen.insert(record.id).inserted {
            // A runtime that fails to load is left out; the manager keeps its own error state.
            if let runtime = try? manager.runtime(for: record.id) { runtimes.append(runtime) }
        }
        hooks.replace(runtimes)
        core?.extensionHooks = hooks
    }
}
