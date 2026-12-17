// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)
// Ported from Astral Android: base/extensions/ExtensionRuntime.kt and prelude.js.
// Verified against Apple JavaScriptCore documentation:
//   - Public APIs used: JSVirtualMachine, JSContext, JSValue, JSExport, JSContext.current(),
//     JSValue(newErrorFromMessage:in:), evaluateScript(_:withSourceURL:), exceptionHandler.
//   - IMPORTANT PLATFORM LIMITATION (verified in Apple docs): Apple does NOT provide a public
//     JavaScriptCore API to forcefully interrupt/preempt a synchronous pure-JS infinite loop
//     (`JSContextGroupSetExecutionTimeLimit` is a private WebKit header symbol and is NOT used).
//     Accordingly, this runtime enforces:
//       1. Cooperative wall-clock deadline + per-call HTTP/log/storage budgets checked on every
//          host bridge invocation (throwing a JS Error back into JSContext).
//       2. String/RegExp/JSON size guards and removal of `eval` / `Function` constructor in prelude.
//       3. Isolated JSVirtualMachine + dedicated serial worker queue. Callers wait on a wall-clock
//          backstop (measured from the start of execution); a block that overruns it poisons the
//          runtime (all later calls fail fast) because the stuck JS thread cannot be preempted.
//     TODO: if untrusted third-party scripts require hard CPU preemption on iOS, run them inside
//           a disposable hidden WKWebView WebContent process rather than in-process JSContext.

import CryptoKit
import Foundation
import JavaScriptCore

// MARK: - Active Call Budget State

/// Monotonic nanosecond clock used for cooperative deadlines. Injectable so tests can drive the
/// deadline deterministically instead of depending on wall-clock timing.
public typealias ExtensionClock = @Sendable () -> UInt64

/// Only touched from the runtime's serial queue (one tracker per call), so no locking is needed.
private final class ActiveBudgetTracker {
    let budget: ExtensionExecutionBudget
    private let clock: ExtensionClock
    private let deadlineNanos: UInt64
    var httpCalls: Int = 0
    var logLines: Int = 0

    init(budget: ExtensionExecutionBudget, clock: @escaping ExtensionClock) {
        self.budget = budget
        self.clock = clock
        // Monotonic (not Date): immune to wall-clock jumps (NTP, manual change, DST).
        self.deadlineNanos = clock() &+ UInt64(budget.timeoutMs) &* 1_000_000
    }

    func remainingMs() -> Int64 {
        let now = clock()
        guard now < deadlineNanos else { return 0 }
        return Int64((deadlineNanos - now) / 1_000_000)
    }

    func checkDeadline() throws {
        if clock() > deadlineNanos {
            throw ExtensionRuntimeError.budgetExceeded("Execution exceeded \(budget.timeoutMs) ms budget")
        }
    }

    func consumeHTTPCall() throws {
        try checkDeadline()
        httpCalls += 1
        if httpCalls > budget.maxHttpCalls {
            throw ExtensionRuntimeError.budgetExceeded("Exceeded max \(budget.maxHttpCalls) HTTP calls in hook")
        }
    }

    func consumeLogLine() -> Bool {
        logLines += 1
        return logLines <= budget.maxLogLines
    }
}

// MARK: - Objective-C JSExport Bridge (0- and 1-arg selectors for unambiguous JS names)

@objc private protocol ExtensionHostJSBridgeExports: JSExport {
    @objc(info) func info() -> String
    @objc(locale) func locale() -> String
    @objc(mayProvide:) func mayProvide(_ hookName: String)
    @objc(mayListen:) func mayListen(_ eventName: String)
    @objc(http:) func http(_ requestJSON: String) -> String
    @objc(storageGet:) func storageGet(_ key: String) -> String?
    @objc(storageSet:) func storageSet(_ payloadJSON: String)
    @objc(storageRemove:) func storageRemove(_ key: String)
    @objc(setting:) func setting(_ key: String) -> String?
    @objc(nowPlaying) func nowPlaying() -> String?
    @objc(control:) func control(_ payloadJSON: String) -> Bool
    @objc(notify:) func notify(_ text: String)
    @objc(refresh:) func refresh(_ surface: String)
    @objc(pagePost:) func pagePost(_ json: String)
    @objc(whenOnline) func whenOnline()
    @objc(log:) func log(_ message: String)
    @objc(util:) func util(_ payloadJSON: String) -> String
    @objc(checkBudget) func checkBudget()
}

private final class ExtensionHostJSBridge: NSObject, ExtensionHostJSBridgeExports {
    let manifest: ExtensionManifest
    let grantedActions: Set<ExtensionAction>
    let host: any ExtensionHost
    var activeTracker: ActiveBudgetTracker?

    init(manifest: ExtensionManifest, grantedActions: Set<ExtensionAction>, host: any ExtensionHost) {
        self.manifest = manifest
        self.grantedActions = grantedActions
        self.host = host
    }

    private func failJS(_ message: String) {
        guard let ctx = JSContext.current() else { return }
        ctx.exception = JSValue(newErrorFromMessage: message, in: ctx)
    }

    private func enforceBudget() -> Bool {
        guard let tracker = activeTracker else { return true }
        do {
            try tracker.checkDeadline()
            return true
        } catch {
            failJS("\(error)")
            return false
        }
    }

    private func requireGrant(_ action: ExtensionAction) -> Bool {
        guard enforceBudget() else { return false }
        guard manifest.declares(action), grantedActions.contains(action) else {
            failJS("permission denied: \(action.rawValue)")
            return false
        }
        return true
    }

    func checkBudget() {
        _ = enforceBudget()
    }

    func info() -> String {
        let obj: [String: Any] = [
            "id": manifest.id,
            "name": manifest.name,
            "version": manifest.version,
            "apiVersion": manifest.apiVersion,
            "mirror": grantedActions.contains(.playbackMirror),
            "attest": grantedActions.contains(.attest),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: obj) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    func locale() -> String {
        host.localeTag()
    }

    func mayProvide(_ hookName: String) {
        guard enforceBudget() else { return }
        guard let hook = ExtensionHook(rawValue: hookName) else {
            failJS("unknown hook: \(hookName)")
            return
        }
        if let required = hook.requiredAction {
            _ = requireGrant(required)
        }
    }

    func mayListen(_ eventName: String) {
        guard enforceBudget() else { return }
        guard let event = ExtensionEvent(rawValue: eventName) else {
            failJS("unknown event: \(eventName)")
            return
        }
        _ = requireGrant(event.requiredAction)
    }

    func http(_ requestJSON: String) -> String {
        guard requireGrant(.network) else { return "{}" }
        if let tracker = activeTracker {
            do {
                try tracker.consumeHTTPCall()
            } catch {
                failJS("\(error)")
                return "{}"
            }
        }
        guard let data = requestJSON.data(using: .utf8),
              let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let urlStr = raw["url"] as? String else {
            failJS("http: invalid request JSON")
            return "{}"
        }
        guard let url = ExtensionNetGuard.validatePublicHTTPURL(urlStr),
              let urlHost = url.host?.lowercased() else {
            failJS("http: url blocked or invalid (\(urlStr))")
            return "{}"
        }
        guard manifest.allowsNetworkHost(urlHost) else {
            failJS("http: host not allowed by manifest (\(urlHost))")
            return "{}"
        }

        let method = ((raw["method"] as? String) ?? "GET").uppercased()
        let rawHeaders = (raw["headers"] as? [String: Any])?.reduce(into: [String: String]()) { acc, pair in
            if let s = pair.value as? String { acc[pair.key] = s }
        } ?? [:]
        let headers = ExtensionNetGuard.sanitizeHeaders(rawHeaders)
        let body = raw["body"] as? String
        let timeoutMs = (raw["timeout"] as? NSNumber)?.intValue

        let request = ExtensionHTTPRequest(
            url: urlStr,
            method: method,
            headers: headers,
            body: body,
            timeoutMs: timeoutMs
        )
        do {
            let response = try host.http(extensionId: manifest.id, request: request)
            let encoded = try JSONEncoder().encode(response)
            return String(decoding: encoded, as: UTF8.self)
        } catch {
            failJS("http failed: \(error.localizedDescription)")
            return "{}"
        }
    }

    func storageGet(_ key: String) -> String? {
        guard requireGrant(.storage) else { return nil }
        return host.storage(extensionId: manifest.id).get(key: key)
    }

    func storageSet(_ payloadJSON: String) {
        guard requireGrant(.storage) else { return }
        guard let data = payloadJSON.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let key = obj["key"] as? String,
              let value = obj["value"] as? String else {
            failJS("storage.set: invalid arguments")
            return
        }
        let store = host.storage(extensionId: manifest.id)
        let existingLen = store.get(key: key).map { key.count + $0.count } ?? 0
        let projected = store.characterCount() - existingLen + key.count + value.count
        guard projected <= ExtensionConstants.maxStorageCharacters else {
            failJS("storage.set: exceeds 512 KB storage limit")
            return
        }
        store.set(key: key, json: value)
    }

    func storageRemove(_ key: String) {
        guard requireGrant(.storage) else { return }
        host.storage(extensionId: manifest.id).remove(key: key)
    }

    func setting(_ key: String) -> String? {
        guard enforceBudget() else { return nil }
        return host.setting(extensionId: manifest.id, key: key)
    }

    func nowPlaying() -> String? {
        guard requireGrant(.playbackEvents) else { return nil }
        return host.nowPlayingJSON()
    }

    func control(_ payloadJSON: String) -> Bool {
        guard requireGrant(.playbackControl) else { return false }
        guard let data = payloadJSON.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let action = obj["action"] as? String else {
            return false
        }
        let arg = (obj["arg"] as? NSNumber)?.int64Value
        return host.control(extensionId: manifest.id, action: action, argumentMs: arg)
    }

    func notify(_ text: String) {
        guard requireGrant(.notify) else { return }
        host.notify(extensionId: manifest.id, text: String(text.prefix(200)))
    }

    func refresh(_ surface: String) {
        guard enforceBudget() else { return }
        host.refresh(extensionId: manifest.id, surface: surface)
    }

    func pagePost(_ json: String) {
        guard requireGrant(.webviewPage) else { return }
        host.postToPage(extensionId: manifest.id, json: json)
    }

    func whenOnline() {
        guard requireGrant(.network) else { return }
        host.whenOnline(extensionId: manifest.id)
    }

    func log(_ message: String) {
        guard enforceBudget() else { return }
        if activeTracker?.consumeLogLine() ?? true {
            host.log(extensionId: manifest.id, message: String(message.prefix(1_000)))
        }
    }

    func util(_ payloadJSON: String) -> String {
        guard enforceBudget() else { return "" }
        guard let data = payloadJSON.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let op = obj["op"] as? String,
              let arg = obj["arg"] as? String else {
            failJS("util: invalid arguments")
            return ""
        }

        switch op {
        case "sleep":
            let requested = Int64(arg) ?? 0
            let cap = activeTracker?.budget.maxSingleSleepMs ?? 2_000
            let remainingMs: Int64
            if let tracker = activeTracker {
                remainingMs = tracker.remainingMs()
            } else {
                remainingMs = cap
            }
            let clamped = max(0, min(requested, min(cap, remainingMs)))
            if clamped > 0 {
                Thread.sleep(forTimeInterval: Double(clamped) / 1_000.0)
            }
            _ = enforceBudget()
            return ""

        case "base64Encode":
            return Data(arg.utf8).base64EncodedString()

        case "base64Decode":
            guard let decoded = Data(base64Encoded: arg, options: [.ignoreUnknownCharacters]),
                  let text = String(data: decoded, encoding: .utf8) else {
                failJS("util.base64Decode: invalid base64")
                return ""
            }
            return text

        case "md5":
            return Insecure.MD5.hash(data: Data(arg.utf8)).map { String(format: "%02x", $0) }.joined()

        case "sha1":
            return Insecure.SHA1.hash(data: Data(arg.utf8)).map { String(format: "%02x", $0) }.joined()

        case "sha256":
            return SHA256.hash(data: Data(arg.utf8)).map { String(format: "%02x", $0) }.joined()

        case "hmacSha256":
            let parts = arg.split(separator: "\0", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else {
                failJS("util.hmacSha256: missing key/text")
                return ""
            }
            let key = SymmetricKey(data: Data(String(parts[0]).utf8))
            let mac = HMAC<SHA256>.authenticationCode(for: Data(String(parts[1]).utf8), using: key)
            return mac.map { String(format: "%02x", $0) }.joined()

        default:
            failJS("util: unsupported operation \(op)")
            return ""
        }
    }
}

// MARK: - Cross-thread call hand-off

/// Result hand-off between the caller thread and the runtime queue. The result is lock-protected and a caller
/// that gave up (`abandon`) can never observe, or race with, a late write from the still-running block.
private final class CallRendezvous<Value>: @unchecked Sendable {
    let started = DispatchSemaphore(value: 0)
    let finished = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var result: Result<Value, Error>?
    private var abandoned = false
    private var didStart = false

    /// Idempotent: signals `started` exactly once.
    func markStarted() {
        lock.lock()
        let first = !didStart
        didStart = true
        lock.unlock()
        if first { started.signal() }
    }

    func publish(_ value: Result<Value, Error>) {
        lock.lock()
        if !abandoned { result = value }
        lock.unlock()
        markStarted()
        finished.signal()
    }

    func abandon() {
        lock.lock()
        abandoned = true
        result = nil
        lock.unlock()
    }

    func take() -> Result<Value, Error>? {
        lock.lock()
        defer { lock.unlock() }
        return result
    }
}

// MARK: - JavaScriptCore Extension Runtime

/// Runs a single Astral JavaScript extension inside an isolated `JSVirtualMachine` + `JSContext`
/// with Astral's `myspoti` API surface, permission checks, size guards, and cooperative budgets.
public final class ExtensionRuntime: @unchecked Sendable {
    public let manifest: ExtensionManifest
    public let grantedActions: Set<ExtensionAction>

    private let host: any ExtensionHost
    private let queue: DispatchQueue
    /// Guards `isClosed` / `poisonReason` (the only state touched from more than one thread).
    private let stateLock = NSLock()
    /// Serializes callers so at most one block is ever queued/in flight.
    private let callLock = NSLock()
    private let clock: ExtensionClock
    private let queueKey = DispatchSpecificKey<Bool>()
    /// Extra real time allowed beyond a budget before the caller gives up on a block that never reached a
    /// cooperative deadline check (e.g. blocked host callback or runaway JS loop).
    private static let backstopGraceMs = 250
    private var poisonReason: String?
    private var isClosed = false
    // The three below are only read/written on `queue`.
    private var virtualMachine: JSVirtualMachine?
    private var context: JSContext?
    private var bridge: ExtensionHostJSBridge?

    public init(
        manifest: ExtensionManifest,
        sourceCode: String,
        grantedActions: Set<ExtensionAction>? = nil,
        host: any ExtensionHost,
        clock: @escaping ExtensionClock = { DispatchTime.now().uptimeNanoseconds }
    ) throws {
        let problems = manifest.problems()
        guard problems.isEmpty else {
            throw ExtensionRuntimeError.invalidManifest(problems)
        }
        self.manifest = manifest
        self.grantedActions = grantedActions ?? manifest.declaredActions
        self.host = host
        self.clock = clock
        self.queue = DispatchQueue(label: "app.astral.extension.\(manifest.id)", qos: .utility)
        self.queue.setSpecific(key: queueKey, value: true)

        try loadScript(sourceCode)
    }

    /// Invokes a registered hook (`myspoti.provide(hook, fn)`) with JSON input and returns its JSON output,
    /// or `nil` if the extension did not register that hook or returned `null`/`undefined`.
    public func callHook(
        _ hook: ExtensionHook,
        inputJSON: String = "null",
        budget: ExtensionExecutionBudget? = nil
    ) throws -> String? {
        let effectiveBudget = budget ?? ExtensionHookBudgets.budget(for: hook)
        return try runWithTimeout(budget: effectiveBudget) { ctx in
            guard let dispatch = ctx.objectForKeyedSubscript("__dispatch") else {
                throw ExtensionRuntimeError.scriptException("Missing __dispatch entry point")
            }
            let result = dispatch.call(withArguments: ["hook", hook.rawValue, inputJSON])
            if let exception = ctx.exception, !exception.isUndefined, !exception.isNull {
                let message = exception.toString() ?? "Unknown JS error"
                ctx.exception = nil
                throw ExtensionRuntimeError.scriptException(message)
            }
            guard let result, !result.isUndefined, !result.isNull else {
                return nil
            }
            return result.toString()
        }
    }

    /// Convenience typed helper for calling the `lyrics` hook and validating its `ExtensionLyricsResult`.
    public func callLyricsHook(track: ExtensionTrackInfo) throws -> ExtensionLyricsResult? {
        let input = try track.toJSONString()
        guard let output = try callHook(.lyrics, inputJSON: input) else { return nil }
        return try ExtensionLyricsResult.parse(json: output, fallbackProvider: manifest.name)
    }

    /// Convenience typed helper for calling the `audio-source` hook and validating its `ExtensionAudioStream`.
    public func callAudioSourceHook(track: ExtensionTrackInfo, ahead: Bool = false) throws -> ExtensionAudioStream? {
        let trackData = try JSONEncoder().encode(track)
        var obj = (try JSONSerialization.jsonObject(with: trackData) as? [String: Any]) ?? [:]
        obj["ahead"] = ahead
        let inputData = try JSONSerialization.data(withJSONObject: obj)
        let input = String(decoding: inputData, as: UTF8.self)
        guard let output = try callHook(.audioSource, inputJSON: input) else { return nil }
        return try ExtensionAudioStream.parse(json: output, providerId: manifest.id)
    }

    /// Delivers an event (`myspoti.on(event, fn)`) to all registered listeners.
    public func emitEvent(
        _ event: ExtensionEvent,
        payloadJSON: String = "null",
        budget: ExtensionExecutionBudget? = nil
    ) throws {
        let effectiveBudget = budget ?? ExtensionHookBudgets.budget(for: event)
        _ = try runWithTimeout(budget: effectiveBudget) { ctx in
            guard let dispatch = ctx.objectForKeyedSubscript("__dispatch") else {
                throw ExtensionRuntimeError.scriptException("Missing __dispatch entry point")
            }
            _ = dispatch.call(withArguments: ["event", event.rawValue, payloadJSON])
            if let exception = ctx.exception, !exception.isUndefined, !exception.isNull {
                let message = exception.toString() ?? "Unknown JS error"
                ctx.exception = nil
                throw ExtensionRuntimeError.scriptException(message)
            }
            return nil
        }
    }

    /// Releases the `JSContext` and `JSVirtualMachine`. Subsequent calls throw `.closed`.
    public func close() {
        stateLock.lock()
        isClosed = true
        stateLock.unlock()
        queue.async { [weak self] in
            self?.context = nil
            self?.bridge = nil
            self?.virtualMachine = nil
        }
    }

    // MARK: - Private Setup & Execution

    /// Marks the runtime unusable after a hook/load overran its wall-clock backstop. Runaway JS cannot be
    /// preempted with public JavaScriptCore API, so the context may still be executing on `queue`;
    /// refusing every later call guarantees nobody ever queues behind (and waits on) a stuck block.
    private func poison(_ reason: String) {
        stateLock.lock()
        if poisonReason == nil { poisonReason = reason }
        stateLock.unlock()
        close()
    }

    private func loadScript(_ sourceCode: String) throws {
        let loadBudget = ExtensionExecutionBudget(timeoutMs: ExtensionHookBudgets.loadMs)
        let call = CallRendezvous<Void>()
        let clock = self.clock

        queue.async {
            // JSVirtualMachine, JSContext, the bridge and every JSValue are created, used and released
            // only on this serial queue; capturedException is only touched by the handler on this same
            // thread while evaluateScript runs.
            let maybeVM: JSVirtualMachine? = JSVirtualMachine()
            guard let vm = maybeVM else {
                call.publish(.failure(ExtensionRuntimeError.contextCreationFailed))
                return
            }
            let maybeCtx: JSContext? = JSContext(virtualMachine: vm)
            guard let ctx = maybeCtx else {
                call.publish(.failure(ExtensionRuntimeError.contextCreationFailed))
                return
            }
            ctx.name = self.manifest.id

            let jsBridge = ExtensionHostJSBridge(
                manifest: self.manifest,
                grantedActions: self.grantedActions,
                host: self.host
            )
            // The load budget starts here, when script execution starts: VM/context creation and
            // queue scheduling latency (which balloon on a loaded CI machine) are not script time.
            let tracker = ActiveBudgetTracker(budget: loadBudget, clock: clock)
            jsBridge.activeTracker = tracker
            call.markStarted()

            var capturedException: String?
            ctx.exceptionHandler = { _, value in
                capturedException = value?.toString() ?? "JS exception"
            }

            ctx.setObject(jsBridge, forKeyedSubscript: "__host" as NSString)
            _ = ctx.evaluateScript(Self.preludeJS, withSourceURL: URL(string: "astral://prelude.js"))
            if let err = capturedException {
                jsBridge.activeTracker = nil
                call.publish(.failure(ExtensionRuntimeError.scriptException("prelude: \(err)")))
                return
            }

            _ = ctx.evaluateScript(sourceCode, withSourceURL: URL(string: "astral://\(self.manifest.id)/\(self.manifest.main)"))
            jsBridge.activeTracker = nil
            if let err = capturedException {
                call.publish(.failure(ExtensionRuntimeError.scriptException(err)))
                return
            }

            // never nil: JSC calls the handler unconditionally and a nil block segfaults
            ctx.exceptionHandler = { context, value in context?.exception = value }
            self.virtualMachine = vm
            self.context = ctx
            self.bridge = jsBridge
            call.publish(.success(()))
        }

        // Backstop only: wait for the block to START without a deadline (the queue is fresh, so this is
        // just thread-start latency), then give the script its budget (+ grace) measured from its start.
        call.started.wait()
        let waitResult = call.finished.wait(timeout: .now() + .milliseconds(Int(loadBudget.timeoutMs) + Self.backstopGraceMs))
        if waitResult == .timedOut {
            call.abandon()
            poison("load timed out")
            throw ExtensionRuntimeError.budgetExceeded("Extension load exceeded \(loadBudget.timeoutMs) ms")
        }
        if case .failure(let error)? = call.take() {
            close()
            throw error
        }
    }

    private func runWithTimeout(
        budget: ExtensionExecutionBudget,
        block: @escaping @Sendable (JSContext) throws -> String?
    ) throws -> String? {
        // A host callback running on `queue` that re-enters the runtime would wait on its own serial queue.
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            throw ExtensionRuntimeError.hostError("re-entrant extension call from a host callback")
        }

        // One in-flight call at a time; keeps ordering explicit and means nobody queues behind a block
        // that is still running (a timed-out block poisons the runtime before the next caller gets here).
        callLock.lock()
        defer { callLock.unlock() }

        stateLock.lock()
        let closedNow = isClosed
        let poisoned = poisonReason
        stateLock.unlock()
        if let poisoned {
            throw ExtensionRuntimeError.budgetExceeded("Extension disabled: \(poisoned)")
        }
        if closedNow {
            throw ExtensionRuntimeError.closed
        }

        let call = CallRendezvous<String?>()
        let clock = self.clock

        queue.async {
            guard let ctx = self.context, let jsBridge = self.bridge else {
                call.markStarted()
                call.publish(.failure(ExtensionRuntimeError.closed))
                return
            }
            let tracker = ActiveBudgetTracker(budget: budget, clock: clock)
            jsBridge.activeTracker = tracker
            ctx.exception = nil
            call.markStarted()
            defer { jsBridge.activeTracker = nil }

            do {
                let value = try block(ctx)
                try tracker.checkDeadline()
                call.publish(.success(value))
            } catch {
                call.publish(.failure(error))
            }
        }

        // The block is only ever queued behind the (short) close/load blocks, never behind stuck JS
        // (see `poison`), so waiting for its start needs no deadline. The wall-clock backstop then runs
        // from the start of execution, so scheduling delay under CPU load cannot consume the budget.
        call.started.wait()
        let waitResult = call.finished.wait(timeout: .now() + .milliseconds(Int(budget.timeoutMs) + Self.backstopGraceMs))
        if waitResult == .timedOut {
            call.abandon()
            poison("hook exceeded \(budget.timeoutMs) ms and could not be interrupted")
            throw ExtensionRuntimeError.budgetExceeded("Hook timed out after \(budget.timeoutMs) ms")
        }
        switch call.take() {
        case .success(let value)?:
            return value
        case .failure(let error)?:
            throw error
        case nil:
            throw ExtensionRuntimeError.closed
        }
    }

    /// Sandboxed JS prelude matching Android `base/extensions/.../prelude.js`:
    /// exposes frozen `myspoti` + `console`, installs string/RegExp/JSON size guards, and disables `eval`/`Function`.
    private static let preludeJS = #"""
    (function (host, global) {
      'use strict';
      var hooks = {};
      var listeners = {};
      var parse = function (text) { return text == null ? undefined : JSON.parse(text); };

      function response(r) {
        r.ok = r.status >= 200 && r.status < 300;
        r.json = function () { return JSON.parse(r.body); };
        return r;
      }

      function shape(r) {
        if (r == null || typeof r.url !== 'string') throw new TypeError('http.request({ url, method, headers, body })');
        var body = r.body;
        var headers = r.headers || {};
        if (body != null && typeof body !== 'string') {
          body = JSON.stringify(body);
          if (!Object.keys(headers).some(function (k) { return k.toLowerCase() === 'content-type'; })) {
            headers = Object.assign({ 'Content-Type': 'application/json' }, headers);
          }
        }
        return { url: r.url, method: r.method || 'GET', headers: headers, body: body == null ? undefined : body, timeout: r.timeout };
      }

      function request(r) { return response(parse(host.http(JSON.stringify(shape(r))))); }

      var infoObj = parse(host.info()) || {};

      var myspoti = {
        apiVersion: 1,
        get locale() { return String(host.locale()); },
        extension: Object.freeze(infoObj),

        provide: function (hook, fn) {
          if (typeof fn !== 'function') throw new TypeError('provide("' + hook + '", fn): fn must be a function');
          host.mayProvide(String(hook));
          hooks[hook] = fn;
        },

        on: function (event, fn) {
          if (typeof fn !== 'function') throw new TypeError('on("' + event + '", fn): fn must be a function');
          host.mayListen(String(event));
          (listeners[event] = listeners[event] || []).push(fn);
        },

        http: Object.freeze({
          request: request,
          all: function (list) {
            if (!Array.isArray(list)) throw new TypeError('http.all([...])');
            return list.slice(0, 4).map(function (item) {
              try { return request(item); } catch (e) { return { error: String(e && e.message || e) }; }
            });
          },
          get: function (url, options) { return request(Object.assign({}, options, { url: url, method: 'GET' })); },
          post: function (url, body, options) { return request(Object.assign({}, options, { url: url, method: 'POST', body: body })); },
        }),

        query: function (params) {
          return Object.keys(params || {}).filter(function (k) { return params[k] != null; })
            .map(function (k) { return encodeURIComponent(k) + '=' + encodeURIComponent(String(params[k])); }).join('&');
        },

        storage: Object.freeze({
          get: function (key) { return parse(host.storageGet(String(key))); },
          set: function (key, value) {
            host.storageSet(JSON.stringify({ key: String(key), value: JSON.stringify(value === undefined ? null : value) }));
          },
          remove: function (key) { host.storageRemove(String(key)); },
        }),

        settings: Object.freeze({
          get: function (key) { return parse(host.setting(String(key))); },
        }),

        player: Object.freeze({
          current: function () { return parse(host.nowPlaying()); },
          play: function () { return host.control(JSON.stringify({ action: 'play', arg: -1 })); },
          pause: function () { return host.control(JSON.stringify({ action: 'pause', arg: -1 })); },
          next: function () { return host.control(JSON.stringify({ action: 'next', arg: -1 })); },
          previous: function () { return host.control(JSON.stringify({ action: 'previous', arg: -1 })); },
          seek: function (ms) { return host.control(JSON.stringify({ action: 'seek', arg: Number(ms) })); },
        }),

        notify: function (text) { host.notify(String(text)); },

        features: Object.freeze([
          'audio.manifest', 'audio.expires', 'audio.quality', 'audio.source', 'audio.ahead',
          'http.all', 'status', 'results', 'util.sleep', 'lyrics.romanize'
        ]),

        work: Object.freeze({
          whenOnline: function () { host.whenOnline(); },
        }),

        ui: Object.freeze({
          refresh: function (place) { host.refresh(String(place)); },
        }),

        page: Object.freeze({
          post: function (data) { host.pagePost(JSON.stringify(data === undefined ? null : data)); },
        }),

        log: function () {
          host.log(Array.prototype.map.call(arguments, function (a) {
            return typeof a === 'string' ? a : JSON.stringify(a);
          }).join(' '));
        },

        util: Object.freeze({
          sleep: function (ms) {
            if (typeof ms !== 'number' || !isFinite(ms) || ms < 0 || Math.floor(ms) !== ms) {
              throw new TypeError('util.sleep: non-negative integer ms required');
            }
            host.util(JSON.stringify({ op: 'sleep', arg: String(Math.min(ms, 2000)) }));
          },
          base64Encode: function (text) { return host.util(JSON.stringify({ op: 'base64Encode', arg: String(text) })); },
          base64Decode: function (text) { return host.util(JSON.stringify({ op: 'base64Decode', arg: String(text) })); },
          md5: function (text) { return host.util(JSON.stringify({ op: 'md5', arg: String(text) })); },
          sha1: function (text) { return host.util(JSON.stringify({ op: 'sha1', arg: String(text) })); },
          sha256: function (text) { return host.util(JSON.stringify({ op: 'sha256', arg: String(text) })); },
          hmacSha256: function (key, text) {
            return host.util(JSON.stringify({ op: 'hmacSha256', arg: String(key) + '\u0000' + String(text) }));
          },
        }),
      };

      function dispatch(kind, name, args) {
        host.checkBudget();
        var input = parse(args);
        if (kind === 'hook') {
          var fn = hooks[name];
          if (!fn) return null;
          var out = fn(input);
          return out == null ? null : JSON.stringify(out);
        }
        (listeners[name] || []).forEach(function (fn) {
          host.checkBudget();
          fn(input);
        });
        return null;
      }

      var consoleObj = Object.freeze({ log: myspoti.log, info: myspoti.log, warn: myspoti.log, error: myspoti.log });
      var fixed = { writable: false, configurable: false, enumerable: false };
      Object.defineProperty(global, 'myspoti', Object.assign({ value: Object.freeze(myspoti) }, fixed));
      Object.defineProperty(global, 'console', Object.assign({ value: consoleObj }, fixed));
      Object.defineProperty(global, '__dispatch', Object.assign({ value: dispatch }, fixed));

      var MAX_STRING = 4 * 1024 * 1024;
      var MAX_INPUT = 8 * 1024 * 1024;
      function guard(proto, name, check) {
        var original = proto[name];
        if (typeof original !== 'function') return;
        Object.defineProperty(proto, name, {
          value: function () { check.apply(this, arguments); return original.apply(this, arguments); },
          writable: true, configurable: true, enumerable: false,
        });
      }
      function tooBig(what) { throw new RangeError(what + ': too large'); }
      guard(String.prototype, 'repeat', function (count) {
        if (String(this).length * Math.max(0, Number(count) || 0) > MAX_STRING) tooBig('String.prototype.repeat');
      });
      ['padStart', 'padEnd'].forEach(function (name) {
        guard(String.prototype, name, function (length) {
          if (Number(length) > MAX_STRING) tooBig('String.prototype.' + name);
        });
      });
      var jsonParse = JSON.parse;
      Object.defineProperty(JSON, 'parse', {
        value: function (text, reviver) {
          if (typeof text === 'string' && text.length > MAX_INPUT) tooBig('JSON.parse');
          return jsonParse.call(JSON, text, reviver);
        },
        writable: true, configurable: true, enumerable: false,
      });

      var refused = function Function() { throw new Error('code from strings is not allowed in extensions'); };
      refused.prototype = Function.prototype;
      Object.defineProperty(global, 'eval', Object.assign({ value: refused }, fixed));
      Object.defineProperty(Function.prototype, 'constructor', Object.assign({ value: refused }, fixed));
      Object.defineProperty(global, 'Function', Object.assign({ value: refused }, fixed));
    })(__host, this);
    delete this.__host;
    """#
}
