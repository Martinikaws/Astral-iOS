// SPDX-License-Identifier: GPL-3.0-only
// Status: unbuilt (written without Xcode / macOS compiler)

#if canImport(Darwin)
import Darwin
#endif
import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Errors thrown while staging or zipping a diagnostics bundle.
public enum DiagnosticArchiveError: LocalizedError, Equatable, Sendable {
    case disabled
    case zipCoordinationFailed(String)
    case zipCopyFailed(String)
    case emptyArchive

    public var errorDescription: String? {
        switch self {
        case .disabled:
            return "Log export is disabled in this build."
        case .zipCoordinationFailed(let detail):
            return "Could not compress diagnostic logs (\(detail))."
        case .zipCopyFailed(let detail):
            return "Could not save diagnostic archive (\(detail))."
        case .emptyArchive:
            return "The generated diagnostic archive was empty."
        }
    }
}

/// Redacted app and device metadata included in `summary.json`.
public struct DeviceDiagnosticsInfo: Codable, Equatable, Sendable {
    public let appName: String
    public let bundleIdentifier: String
    public let appVersion: String
    public let appBuild: String
    public let modelIdentifier: String
    public let systemName: String
    public let systemVersion: String
    public let osVersionString: String
    public let isSimulator: Bool

    public init(
        appName: String,
        bundleIdentifier: String,
        appVersion: String,
        appBuild: String,
        modelIdentifier: String,
        systemName: String,
        systemVersion: String,
        osVersionString: String,
        isSimulator: Bool
    ) {
        self.appName = LogRedactor.redact(appName, maxLength: 128)
        self.bundleIdentifier = LogRedactor.redact(bundleIdentifier, maxLength: 128)
        self.appVersion = LogRedactor.redact(appVersion, maxLength: 64)
        self.appBuild = LogRedactor.redact(appBuild, maxLength: 64)
        self.modelIdentifier = LogRedactor.redact(modelIdentifier, maxLength: 64)
        self.systemName = LogRedactor.redact(systemName, maxLength: 64)
        self.systemVersion = LogRedactor.redact(systemVersion, maxLength: 64)
        self.osVersionString = LogRedactor.redact(osVersionString, maxLength: 128)
        self.isSimulator = isSimulator
    }

    /// Captures app and OS info on any thread (uses `ProcessInfo` rather than main-actor `UIDevice`).
    public static func current(
        bundle: Bundle = .main,
        systemName: String? = nil,
        systemVersion: String? = nil
    ) -> DeviceDiagnosticsInfo {
        let info = bundle.infoDictionary ?? [:]
        let appName = (info["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleName"] as? String)
            ?? "Astral"
        let bundleID = bundle.bundleIdentifier
            ?? (info["CFBundleIdentifier"] as? String)
            ?? "unknown"
        let version = (info["CFBundleShortVersionString"] as? String) ?? "unknown"
        let build = (info["CFBundleVersion"] as? String) ?? "unknown"

        let processInfo = ProcessInfo.processInfo
        let os = processInfo.operatingSystemVersion
        let fallbackVersion = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        #if os(iOS)
        let defaultSystemName = "iOS"
        #elseif os(macOS)
        let defaultSystemName = "macOS"
        #else
        let defaultSystemName = "AppleOS"
        #endif

        #if targetEnvironment(simulator)
        let isSim = true
        #else
        let isSim = false
        #endif

        return DeviceDiagnosticsInfo(
            appName: appName,
            bundleIdentifier: bundleID,
            appVersion: version,
            appBuild: build,
            modelIdentifier: hardwareModelIdentifier(),
            systemName: systemName ?? defaultSystemName,
            systemVersion: systemVersion ?? fallbackVersion,
            osVersionString: processInfo.operatingSystemVersionString,
            isSimulator: isSim
        )
    }

    /// Captures app and iOS/iPadOS device info on `@MainActor` (reads `UIDevice.current` when available).
    @MainActor
    public static func captureOnMainActor(bundle: Bundle = .main) -> DeviceDiagnosticsInfo {
        #if canImport(UIKit)
        let device = UIDevice.current
        return current(
            bundle: bundle,
            systemName: device.systemName,
            systemVersion: device.systemVersion
        )
        #else
        return current(bundle: bundle)
        #endif
    }

    /// Reads the underlying hardware model identifier (e.g. `iPhone14,2` or `iPad13,4`) via `uname`.
    public static func hardwareModelIdentifier() -> String {
        #if canImport(Darwin)
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        let machine = mirror.children.reduce(into: "") { result, element in
            guard let value = element.value as? Int8, value != 0 else { return }
            result.append(Character(UnicodeScalar(UInt8(bitPattern: value))))
        }
        #else
        let machine = "unknown"
        #endif

        #if targetEnvironment(simulator)
        if let simModel = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"],
           !simModel.isEmpty {
            return simModel
        }
        #endif
        return machine.isEmpty ? "unknown" : machine
    }
}

/// Redacted sign-in state included in `summary.json` (never includes email, handle, cookies, or tokens).
public struct SignInDiagnosticState: Codable, Equatable, Sendable {
    public let authStage: String
    public let provider: String
    public let coreSignInState: String
    public let isRestoring: Bool
    public let isSigningOut: Bool
    public let isSignInSheetPresented: Bool
    public let signInFailure: String?
    public let lastError: String?

    public init(
        authStage: String,
        provider: String,
        coreSignInState: String,
        isRestoring: Bool,
        isSigningOut: Bool,
        isSignInSheetPresented: Bool,
        signInFailure: String? = nil,
        lastError: String? = nil
    ) {
        self.authStage = LogRedactor.redact(authStage, maxLength: 64)
        self.provider = LogRedactor.redact(provider, maxLength: 64)
        self.coreSignInState = LogRedactor.redact(coreSignInState, maxLength: 64)
        self.isRestoring = isRestoring
        self.isSigningOut = isSigningOut
        self.isSignInSheetPresented = isSignInSheetPresented
        self.signInFailure = signInFailure.map { LogRedactor.redact($0, maxLength: 256) }
        self.lastError = lastError.map { LogRedactor.redact($0, maxLength: 512) }
    }
}

/// Redacted playback state included in `summary.json`.
public struct PlaybackDiagnosticState: Codable, Equatable, Sendable {
    public let mode: String
    public let isPlaying: Bool
    public let isBuffering: Bool
    public let isAdPlaying: Bool
    public let hasCurrentTrack: Bool
    public let currentTrackURI: String?
    public let queueCount: Int
    public let currentQueueIndex: Int?
    public let positionSeconds: Int
    public let durationSeconds: Int
    public let playbackFailure: String?
    public let errorMessage: String?

    public init(
        mode: String,
        isPlaying: Bool,
        isBuffering: Bool,
        isAdPlaying: Bool,
        hasCurrentTrack: Bool,
        currentTrackURI: String? = nil,
        queueCount: Int,
        currentQueueIndex: Int? = nil,
        positionSeconds: Int,
        durationSeconds: Int,
        playbackFailure: String? = nil,
        errorMessage: String? = nil
    ) {
        self.mode = LogRedactor.redact(mode, maxLength: 32)
        self.isPlaying = isPlaying
        self.isBuffering = isBuffering
        self.isAdPlaying = isAdPlaying
        self.hasCurrentTrack = hasCurrentTrack
        self.currentTrackURI = currentTrackURI.map { LogRedactor.redact($0, maxLength: 128) }
        self.queueCount = max(0, queueCount)
        self.currentQueueIndex = currentQueueIndex
        self.positionSeconds = max(0, positionSeconds)
        self.durationSeconds = max(0, durationSeconds)
        self.playbackFailure = playbackFailure.map { LogRedactor.redact($0, maxLength: 256) }
        self.errorMessage = errorMessage.map { LogRedactor.redact($0, maxLength: 512) }
    }
}

/// Combined state snapshot passed into `DiagnosticArchiveBuilder`.
public struct DiagnosticStateSnapshot: Codable, Equatable, Sendable {
    public let device: DeviceDiagnosticsInfo
    public let signIn: SignInDiagnosticState
    public let playback: PlaybackDiagnosticState

    public init(
        device: DeviceDiagnosticsInfo,
        signIn: SignInDiagnosticState,
        playback: PlaybackDiagnosticState
    ) {
        self.device = device
        self.signIn = signIn
        self.playback = playback
    }
}

/// Top-level JSON schema written to `summary.json` inside the exported `.zip`.
public struct DiagnosticSummaryDocument: Codable, Equatable, Sendable {
    public let exportedAtUTC: String
    public let device: DeviceDiagnosticsInfo
    public let signInState: SignInDiagnosticState
    public let playbackState: PlaybackDiagnosticState
    public let logLineCount: Int
    public let metricKitPayloadCount: Int

    public init(
        exportedAtUTC: String,
        device: DeviceDiagnosticsInfo,
        signInState: SignInDiagnosticState,
        playbackState: PlaybackDiagnosticState,
        logLineCount: Int,
        metricKitPayloadCount: Int
    ) {
        self.exportedAtUTC = exportedAtUTC
        self.device = device
        self.signInState = signInState
        self.playbackState = playbackState
        self.logLineCount = logLineCount
        self.metricKitPayloadCount = metricKitPayloadCount
    }
}

/// Stages diagnostic files into a temporary directory and compresses them into a `.zip`
/// using Apple's `NSFileCoordinator` reading with `.forUploading` (no third-party packages).
public enum DiagnosticArchiveBuilder {
    /// Builds a `.zip` containing:
    /// - `summary.json` (app version & build, iOS version, device model identifier, sign-in & playback state)
    /// - `app.log` (redacted ring buffer / capped log file)
    /// - `metrickit/*.json` (any saved MetricKit diagnostic payloads)
    ///
    /// The caller is responsible for removing the returned temporary `.zip` file after sharing completes.
    public static func buildZip(
        snapshot: DiagnosticStateSnapshot,
        logStore: AppLogStore = .shared,
        metricKitStore: MetricKitDiagnosticsStore = .shared,
        outputDirectory: URL? = nil,
        isEnabled: Bool = AstralDiagnosticsConfig.isEnabled,
        now: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> URL {
        guard isEnabled else {
            throw DiagnosticArchiveError.disabled
        }

        let targetRoot = outputDirectory ?? fileManager.temporaryDirectory
        try fileManager.createDirectory(at: targetRoot, withIntermediateDirectories: true)

        let stageName = "astral-logs-\(filenameTimestamp(now))"
        let stagingParent = targetRoot.appendingPathComponent("astral-stage-\(UUID().uuidString)", isDirectory: true)
        let stagingDirectory = stagingParent.appendingPathComponent(stageName, isDirectory: true)
        try fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        defer {
            try? fileManager.removeItem(at: stagingParent)
        }

        try populateStagingDirectory(
            stagingDirectory,
            snapshot: snapshot,
            logStore: logStore,
            metricKitStore: metricKitStore,
            now: now,
            fileManager: fileManager
        )

        let shortID = String(UUID().uuidString.prefix(8)).lowercased()
        let zipDestination = targetRoot.appendingPathComponent("\(stageName)-\(shortID).zip", isDirectory: false)
        try? fileManager.removeItem(at: zipDestination)

        // NSFileCoordinator with `.forUploading` zips a directory into a temporary archive whose
        // lifetime ends as soon as the accessor closure returns, so we copy it inside the block.
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinatorError: NSError?
        var copyError: Error?
        var didRunAccessor = false

        coordinator.coordinate(
            readingItemAt: stagingDirectory,
            options: [.forUploading],
            error: &coordinatorError
        ) { zippedURL in
            didRunAccessor = true
            do {
                try fileManager.copyItem(at: zippedURL, to: zipDestination)
            } catch {
                copyError = error
            }
        }

        if let coordinatorError {
            try? fileManager.removeItem(at: zipDestination)
            throw DiagnosticArchiveError.zipCoordinationFailed(
                LogRedactor.redact("\(coordinatorError.domain) (\(coordinatorError.code))", maxLength: 128)
            )
        }
        if let copyError {
            try? fileManager.removeItem(at: zipDestination)
            let nsError = copyError as NSError
            throw DiagnosticArchiveError.zipCopyFailed(
                LogRedactor.redact("\(nsError.domain) (\(nsError.code))", maxLength: 128)
            )
        }
        guard didRunAccessor,
              fileManager.fileExists(atPath: zipDestination.path),
              let attributes = try? fileManager.attributesOfItem(atPath: zipDestination.path),
              let size = attributes[.size] as? NSNumber,
              size.intValue > 0 else {
            try? fileManager.removeItem(at: zipDestination)
            throw DiagnosticArchiveError.emptyArchive
        }

        return zipDestination
    }

    /// Populates a staging directory with `summary.json`, `app.log`, and optional `metrickit/*.json`.
    /// Exposed internally/publicly for deterministic unit testing alongside `buildZip`.
    @discardableResult
    public static func populateStagingDirectory(
        _ stagingDirectory: URL,
        snapshot: DiagnosticStateSnapshot,
        logStore: AppLogStore = .shared,
        metricKitStore: MetricKitDiagnosticsStore = .shared,
        now: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> DiagnosticSummaryDocument {
        try fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)

        let rawLogText = logStore.exportLogText()
        let logText: String
        let logLineCount: Int
        if rawLogText.isEmpty {
            logText = "# No log entries recorded.\n"
            logLineCount = 0
        } else {
            let lines = rawLogText.split(whereSeparator: { $0 == "\n" || $0 == "\r" })
            logLineCount = lines.count
            // Defense in depth: re-pass lines through LogRedactor on export as well.
            logText = lines.map { LogRedactor.redact(String($0)) }.joined(separator: "\n") + "\n"
        }

        let logFileURL = stagingDirectory.appendingPathComponent("app.log", isDirectory: false)
        try Data(logText.utf8).write(to: logFileURL, options: [.atomic])

        let payloadFiles = metricKitStore.savedPayloadFiles()
        var copiedPayloads = 0
        if !payloadFiles.isEmpty {
            let metricKitDir = stagingDirectory.appendingPathComponent("metrickit", isDirectory: true)
            try fileManager.createDirectory(at: metricKitDir, withIntermediateDirectories: true)
            for sourceURL in payloadFiles {
                let targetURL = metricKitDir.appendingPathComponent(sourceURL.lastPathComponent, isDirectory: false)
                if let data = try? Data(contentsOf: sourceURL),
                   let text = String(data: data, encoding: .utf8) {
                    let sanitized = LogRedactor.redactDocument(text)
                    let sanitizedData = Data(sanitized.utf8)
                    if (try? JSONSerialization.jsonObject(with: sanitizedData)) != nil {
                        try sanitizedData.write(to: targetURL, options: [.atomic])
                        copiedPayloads += 1
                    } else {
                        let stub = Data(#"{"omitted":true,"reason":"invalid_json"}"#.utf8)
                        try stub.write(to: targetURL, options: [.atomic])
                    }
                } else {
                    let stub = Data(#"{"omitted":true,"reason":"invalid_utf8"}"#.utf8)
                    try stub.write(to: targetURL, options: [.atomic])
                }
            }
        }

        let summary = DiagnosticSummaryDocument(
            exportedAtUTC: isoTimestamp(now),
            device: snapshot.device,
            signInState: snapshot.signIn,
            playbackState: snapshot.playback,
            logLineCount: logLineCount,
            metricKitPayloadCount: copiedPayloads
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let summaryData = try encoder.encode(summary)
        let summaryURL = stagingDirectory.appendingPathComponent("summary.json", isDirectory: false)
        try summaryData.write(to: summaryURL, options: [.atomic])

        return summary
    }

    /// Removes stale temporary `astral-logs-*.zip` archives older than `maxAge` from `directory`.
    public static func pruneStaleTemporaryArchives(
        in directory: URL? = nil,
        maxAge: TimeInterval = 3600,
        now: Date = Date(),
        fileManager: FileManager = .default
    ) {
        let root = directory ?? fileManager.temporaryDirectory
        guard let items = try? fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        for url in items where url.lastPathComponent.hasPrefix("astral-logs-") && url.pathExtension == "zip" {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            if let modified = values?.contentModificationDate, now.timeIntervalSince(modified) > maxAge {
                try? fileManager.removeItem(at: url)
            }
        }
    }

    private static func isoTimestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    private static func filenameTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }
}
