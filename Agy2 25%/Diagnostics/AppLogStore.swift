// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)

import Foundation

/// Severity levels for Astral's diagnostic app log.
public enum AppLogLevel: String, Codable, Equatable, Sendable {
    case info = "INFO"
    case warning = "WARN"
    case error = "ERROR"
}

/// Functional categories recorded in Astral's diagnostic app log.
public enum AppLogCategory: String, Codable, Equatable, Sendable {
    case app = "app"
    case signIn = "signin"
    case pageLoad = "pageload"
    case catalog = "catalog"
    case playback = "playback"
    case diagnostics = "diagnostics"
}

/// Thread-safe ring buffer + capped UTF-8 log file.
///
/// Every line is passed through `LogRedactor.redact(_:)` at write time before entering
/// either the in-memory ring buffer or the on-disk file.
public final class AppLogStore: @unchecked Sendable {
    /// Shared singleton used by the app target (backed by `Caches/Astral/diagnostics/app.log`).
    public static let shared = AppLogStore(
        fileURL: AppLogStore.defaultLogFileURL(),
        maxEntries: defaultMaxEntries,
        maxFileBytes: defaultMaxFileBytes,
        isEnabled: AstralDiagnosticsConfig.isEnabled
    )

    public static let defaultMaxEntries: Int = 300
    public static let defaultMaxFileBytes: Int = 256 * 1024

    public let fileURL: URL?
    public let maxEntries: Int
    public let maxFileBytes: Int
    public let isEnabled: Bool

    private let lock = NSLock()
    private let fileManager: FileManager
    private var entries: [String] = []

    public init(
        fileURL: URL?,
        maxEntries: Int = defaultMaxEntries,
        maxFileBytes: Int = defaultMaxFileBytes,
        isEnabled: Bool = AstralDiagnosticsConfig.isEnabled,
        fileManager: FileManager = .default
    ) {
        self.fileURL = fileURL
        self.maxEntries = max(1, maxEntries)
        self.maxFileBytes = max(1024, maxFileBytes)
        self.isEnabled = isEnabled
        self.fileManager = fileManager

        if isEnabled, let fileURL {
            lock.lock()
            trimFileIfNeededLocked(at: fileURL)
            lock.unlock()
        }
    }

    /// Default sandbox file path under `Library/Caches/Astral/diagnostics/app.log`.
    public static func defaultLogFileURL(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return base
            .appendingPathComponent("Astral", isDirectory: true)
            .appendingPathComponent("diagnostics", isDirectory: true)
            .appendingPathComponent("app.log", isDirectory: false)
    }

    /// Appends one event or error line to the ring buffer and capped log file.
    /// No-op when `isEnabled == false`.
    public func log(
        category: AppLogCategory,
        level: AppLogLevel = .info,
        message: String,
        timestamp: Date = Date()
    ) {
        log(categoryName: category.rawValue, level: level, message: message, timestamp: timestamp)
    }

    /// Appends one event or error line using a string category label.
    /// Every line is passed through `LogRedactor.redact(_:)` at write time.
    public func log(
        categoryName: String,
        level: AppLogLevel = .info,
        message: String,
        timestamp: Date = Date()
    ) {
        guard isEnabled else { return }

        let safeCategory = LogRedactor.redact(categoryName, maxLength: 32)
        let safeMessage = LogRedactor.redact(message)
        let stamp = Self.formatTimestamp(timestamp)
        // Run the assembled line through the single redaction function as well.
        let finalLine = LogRedactor.redact("\(stamp) [\(level.rawValue)] [\(safeCategory)] \(safeMessage)")

        lock.lock()
        defer { lock.unlock() }

        entries.append(finalLine)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }

        if let fileURL {
            appendToCappedFileLocked(line: finalLine, at: fileURL)
        }
    }

    /// Returns a snapshot of the current in-memory ring buffer lines (oldest to newest).
    public func recentLines() -> [String] {
        guard isEnabled else { return [] }
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    /// Returns the capped log text for export (preferring the persisted capped log file so
    /// pre-crash events from previous launches are preserved, falling back to the ring buffer).
    public func exportLogText() -> String {
        guard isEnabled else { return "" }
        lock.lock()
        defer { lock.unlock() }

        if let fileURL,
           fileManager.fileExists(atPath: fileURL.path),
           let data = try? Data(contentsOf: fileURL),
           !data.isEmpty,
           let text = String(data: data, encoding: .utf8) {
            return text
        }

        if entries.isEmpty {
            return ""
        }
        return entries.joined(separator: "\n") + "\n"
    }

    /// Clears both the in-memory ring buffer and the on-disk capped log file.
    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll()
        if let fileURL {
            try? fileManager.removeItem(at: fileURL)
        }
    }

    // MARK: - File helpers (must be called while holding `lock`)

    private func appendToCappedFileLocked(line: String, at url: URL) {
        let parent = url.deletingLastPathComponent()
        do {
            try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
            let payload = Data((line + "\n").utf8)

            if !fileManager.fileExists(atPath: url.path) {
                let bounded = Self.truncateToTailBoundary(payload, maxBytes: maxFileBytes)
                try bounded.write(to: url, options: [.atomic])
                return
            }

            let handle = try FileHandle(forWritingTo: url)
            do {
                _ = try handle.seekToEnd()
                try handle.write(contentsOf: payload)
                try handle.close()
            } catch {
                try? handle.close()
                throw error
            }

            trimFileIfNeededLocked(at: url)
        } catch {
            // Diagnostics persistence must never interrupt app flow.
        }
    }

    private func trimFileIfNeededLocked(at url: URL) {
        guard fileManager.fileExists(atPath: url.path) else { return }
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let fileSize = attributes[.size] as? NSNumber,
              fileSize.intValue > maxFileBytes else {
            return
        }

        guard let existing = try? Data(contentsOf: url) else { return }
        let targetBytes = max(1024, (maxFileBytes * 3) / 4)
        let trimmed = Self.truncateToTailBoundary(existing, maxBytes: min(targetBytes, maxFileBytes))
        try? trimmed.write(to: url, options: [.atomic])
    }

    /// Keeps the newest bytes up to `maxBytes`, advancing past any partial leading line so
    /// the resulting UTF-8 log always starts cleanly on a complete line boundary.
    private static func truncateToTailBoundary(_ data: Data, maxBytes: Int) -> Data {
        guard data.count > maxBytes else { return data }
        let startIndex = data.index(data.endIndex, offsetBy: -maxBytes)
        var slice = data[startIndex...]
        if let newlineIndex = slice.firstIndex(of: 0x0A) {
            let afterNewline = slice.index(after: newlineIndex)
            if afterNewline < slice.endIndex {
                slice = slice[afterNewline...]
            }
        }
        return Data(slice)
    }

    private static func formatTimestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }
}

/// Convenience entry points for app and Core logging.
public enum AstralDiagnosticsLog {
    public static func info(_ category: AppLogCategory, _ message: String) {
        AppLogStore.shared.log(category: category, level: .info, message: message)
    }

    public static func warning(_ category: AppLogCategory, _ message: String) {
        AppLogStore.shared.log(category: category, level: .warning, message: message)
    }

    public static func error(_ category: AppLogCategory, _ message: String) {
        AppLogStore.shared.log(category: category, level: .error, message: message)
    }

    public static func log(categoryName: String, level: AppLogLevel, message: String) {
        AppLogStore.shared.log(categoryName: categoryName, level: level, message: message)
    }
}
