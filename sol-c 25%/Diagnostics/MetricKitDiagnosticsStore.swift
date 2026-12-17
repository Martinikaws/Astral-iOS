// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)

import CryptoKit
import Foundation
#if canImport(MetricKit)
import MetricKit
#endif

/// Persists redacted MetricKit diagnostic JSON payloads in a capped sandbox directory so
/// crash, hang, CPU, and disk-write reports survive across app launches for "Send logs".
public final class MetricKitDiagnosticsStore: @unchecked Sendable {
    public static let shared = MetricKitDiagnosticsStore(
        directory: MetricKitDiagnosticsStore.defaultDirectoryURL(),
        maxPayloads: defaultMaxPayloads,
        maxPayloadBytes: defaultMaxPayloadBytes,
        isEnabled: AstralDiagnosticsConfig.isEnabled
    )

    public static let defaultMaxPayloads: Int = 10
    public static let defaultMaxPayloadBytes: Int = 512 * 1024

    public let directory: URL
    public let maxPayloads: Int
    public let maxPayloadBytes: Int
    public let isEnabled: Bool

    private let lock = NSLock()
    private let fileManager: FileManager

    public init(
        directory: URL,
        maxPayloads: Int = defaultMaxPayloads,
        maxPayloadBytes: Int = defaultMaxPayloadBytes,
        isEnabled: Bool = AstralDiagnosticsConfig.isEnabled,
        fileManager: FileManager = .default
    ) {
        self.directory = directory
        self.maxPayloads = max(1, maxPayloads)
        self.maxPayloadBytes = max(1024, maxPayloadBytes)
        self.isEnabled = isEnabled
        self.fileManager = fileManager
    }

    /// Default sandbox directory under `Library/Caches/Astral/diagnostics/metrickit/`.
    public static func defaultDirectoryURL(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return base
            .appendingPathComponent("Astral", isDirectory: true)
            .appendingPathComponent("diagnostics", isDirectory: true)
            .appendingPathComponent("metrickit", isDirectory: true)
    }

    /// Saves one serialized MetricKit diagnostic JSON payload, deduplicating by SHA-256 content hash,
    /// passing text through `LogRedactor.redactDocument(_:)`, capping payload size, and pruning old files.
    /// Returns the saved file URL when a new file is written, or `nil` if disabled, empty, or duplicate.
    @discardableResult
    public func savePayloadData(_ data: Data, timestamp: Date = Date()) -> URL? {
        guard isEnabled, !data.isEmpty else { return nil }

        let redactedText: String
        let sanitizedData: Data
        if let text = String(data: data, encoding: .utf8) {
            redactedText = LogRedactor.redactDocument(text)
            sanitizedData = Data(redactedText.utf8)
        } else {
            // Non-UTF-8 payloads are not expected from `MXDiagnosticPayload.jsonRepresentation()`.
            return nil
        }

        let boundedData: Data
        if sanitizedData.count > maxPayloadBytes {
            boundedData = Self.makeTruncatedJSONPayload(
                redactedText: redactedText,
                originalByteCount: sanitizedData.count,
                maxPayloadBytes: maxPayloadBytes
            )
        } else {
            boundedData = sanitizedData
        }

        let digestHex = Self.shortSHA256Hex(of: boundedData)
        let suffix = "-\(digestHex).json"

        lock.lock()
        defer { lock.unlock() }

        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let existing = listPayloadFilesLocked()
            if existing.contains(where: { $0.lastPathComponent.hasSuffix(suffix) }) {
                return nil
            }

            let stamp = Self.filenameTimestamp(timestamp)
            let targetURL = directory.appendingPathComponent("diagnostic-\(stamp)\(suffix)", isDirectory: false)
            try boundedData.write(to: targetURL, options: [.atomic])
            pruneExcessLocked()
            return targetURL
        } catch {
            return nil
        }
    }

    /// Returns all saved MetricKit diagnostic JSON files sorted oldest-to-newest by filename.
    public func savedPayloadFiles() -> [URL] {
        guard isEnabled else { return [] }
        lock.lock()
        defer { lock.unlock() }
        return listPayloadFilesLocked()
    }

    /// Removes all saved MetricKit diagnostic payloads.
    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        for url in listPayloadFilesLocked() {
            try? fileManager.removeItem(at: url)
        }
    }

    // MARK: - Private helpers (must be called while holding `lock`)

    private func listPayloadFilesLocked() -> [URL] {
        guard fileManager.fileExists(atPath: directory.path),
              let items = try? fileManager.contentsOfDirectory(
                  at: directory,
                  includingPropertiesForKeys: [.isRegularFileKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return []
        }

        return items
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func pruneExcessLocked() {
        let files = listPayloadFilesLocked()
        guard files.count > maxPayloads else { return }
        let excess = files.count - maxPayloads
        for url in files.prefix(excess) {
            try? fileManager.removeItem(at: url)
        }
    }

    private static func makeTruncatedJSONPayload(
        redactedText: String,
        originalByteCount: Int,
        maxPayloadBytes: Int
    ) -> Data {
        // Reserve room for wrapper JSON keys and JSON string escaping, then shrink on scalar boundaries.
        var previewLimit = max(0, maxPayloadBytes - 256)
        while previewLimit > 0 {
            let preview = utf8SafePrefix(of: redactedText, maxBytes: previewLimit)
            let wrapper: [String: Any] = [
                "truncated": true,
                "originalByteCount": originalByteCount,
                "maxPayloadBytes": maxPayloadBytes,
                "preview": preview,
            ]
            if let encoded = try? JSONSerialization.data(withJSONObject: wrapper, options: [.sortedKeys]),
               encoded.count <= maxPayloadBytes {
                return encoded
            }
            previewLimit /= 2
        }
        let minimal: [String: Any] = [
            "truncated": true,
            "originalByteCount": originalByteCount,
            "maxPayloadBytes": maxPayloadBytes,
        ]
        return (try? JSONSerialization.data(withJSONObject: minimal, options: [.sortedKeys]))
            ?? Data(#"{"truncated":true}"#.utf8)
    }

    /// Returns the longest UTF-8-valid prefix of `text` whose UTF-8 encoding is at most `maxBytes` bytes.
    private static func utf8SafePrefix(of text: String, maxBytes: Int) -> String {
        guard maxBytes > 0 else { return "" }
        var bytesUsed = 0
        var endIndex = text.startIndex
        for scalar in text.unicodeScalars {
            let scalarLen = scalar.utf8.count
            if bytesUsed + scalarLen > maxBytes {
                break
            }
            bytesUsed += scalarLen
            endIndex = text.unicodeScalars.index(after: endIndex)
        }
        return String(text[..<endIndex])
    }

    private static func shortSHA256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    private static func filenameTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }
}

/// Registers with `MXMetricManager` to receive and persist `MXDiagnosticPayload` reports.
/// No-op when `AstralDiagnosticsConfig.isEnabled == false`.
public final class MetricKitDiagnosticsCollector: NSObject, @unchecked Sendable {
    public static let shared = MetricKitDiagnosticsCollector(
        store: .shared,
        logStore: .shared,
        isEnabled: AstralDiagnosticsConfig.isEnabled
    )

    private let store: MetricKitDiagnosticsStore
    private let logStore: AppLogStore
    private let isEnabled: Bool
    private let lock = NSLock()
    private let processingQueue = DispatchQueue(label: "app.astral.diagnostics.metrickit", qos: .utility)
    private var isStarted = false

    public init(
        store: MetricKitDiagnosticsStore,
        logStore: AppLogStore,
        isEnabled: Bool = AstralDiagnosticsConfig.isEnabled
    ) {
        self.store = store
        self.logStore = logStore
        self.isEnabled = isEnabled
        super.init()
    }

    /// Starts observing `MXMetricManager.shared` and ingests any `pastDiagnosticPayloads`.
    /// Safe to call multiple times; does nothing when `isEnabled == false`.
    public func start() {
        guard isEnabled else { return }
        lock.lock()
        guard !isStarted else {
            lock.unlock()
            return
        }
        isStarted = true
        lock.unlock()

        #if canImport(MetricKit)
        MXMetricManager.shared.add(self)
        let pastPayloads = MXMetricManager.shared.pastDiagnosticPayloads
        if !pastPayloads.isEmpty {
            processingQueue.async { [weak self] in
                self?.handleDiagnosticPayloads(pastPayloads)
            }
        }
        #endif
    }

    /// Unregisters from `MXMetricManager.shared`.
    public func stop() {
        lock.lock()
        guard isStarted else {
            lock.unlock()
            return
        }
        isStarted = false
        lock.unlock()

        #if canImport(MetricKit)
        MXMetricManager.shared.remove(self)
        #endif
    }

    #if canImport(MetricKit)
    private func handleDiagnosticPayloads(_ payloads: [MXDiagnosticPayload]) {
        guard isEnabled else { return }
        var savedCount = 0
        for payload in payloads {
            let data = payload.jsonRepresentation()
            if store.savePayloadData(data, timestamp: payload.timeStampEnd) != nil {
                savedCount += 1
            }
        }
        if savedCount > 0 {
            logStore.log(
                category: .diagnostics,
                level: .info,
                message: "Saved \(savedCount) MetricKit diagnostic payload(s)"
            )
        }
    }
    #endif
}

#if canImport(MetricKit)
extension MetricKitDiagnosticsCollector: MXMetricManagerSubscriber {
    public func didReceive(_ payloads: [MXDiagnosticPayload]) {
        handleDiagnosticPayloads(payloads)
    }
}
#endif
