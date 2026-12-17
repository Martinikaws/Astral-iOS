// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Pure Round 3 UI logic compiled into both the iOS 15.0 app target and the
// `AstralUILogicChecks` SwiftPM test target (`sol-b 25%/Package.swift`).

import Foundation

// MARK: - Bare Track ID Extraction (for OfflineDownloadManager)

public enum DownloadTrackIDLogic {
    /// Extracts a bare, filesystem-safe track ID (letters, digits, `-`, `_`, max 64 chars)
    /// from a provider URI (`spotify:track:<id>`, `ytmusic:track:<id>`, `spotify:episode:<id>`)
    /// or returns an already-bare ID if safe. Returns `nil` for unsafe or unsupported IDs.
    public static func bareTrackID(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let candidate: String
        let knownPrefixes = [
            "spotify:track:",
            "ytmusic:track:",
            "spotify:episode:",
        ]
        if let prefix = knownPrefixes.first(where: { trimmed.hasPrefix($0) }) {
            candidate = String(trimmed.dropFirst(prefix.count))
        } else if trimmed.contains(":") {
            // Unknown URI scheme or local file URI: never pass raw URIs into OfflineDownloadManager.
            return nil
        } else {
            candidate = trimmed
        }

        guard isSafeBareID(candidate) else { return nil }
        return candidate
    }

    public static func isSafeBareID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 64 && id.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_")
        }
    }
}

// MARK: - Download List Formatting & Toolbar State

public enum DownloadJobSummaryState: String, Equatable, Sendable {
    case queued
    case running
    case paused
    case failed
    case unavailable
    case done
}

public struct DownloadToolbarState: Equatable, Sendable {
    public let canPauseAll: Bool
    public let canResumeAll: Bool
    public let canClearFinished: Bool

    public init(states: [DownloadJobSummaryState]) {
        self.canPauseAll = states.contains { $0 == .queued || $0 == .running }
        self.canResumeAll = states.contains { $0 == .paused }
        self.canClearFinished = states.contains { $0 == .done }
    }
}

public enum DownloadFormattingLogic {
    public static func statusLabel(for state: DownloadJobSummaryState, progress: Double, errorMessage: String?) -> String {
        switch state {
        case .queued:
            return "Queued"
        case .running:
            if progress >= 0 && progress <= 1 && progress.isFinite {
                let pct = Int((progress * 100.0).rounded())
                return "Downloading \(pct)%"
            }
            return "Preparing download…"
        case .paused:
            return "Paused"
        case .failed:
            if let errorMessage, !errorMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return errorMessage
            }
            return "Download failed"
        case .unavailable:
            if let errorMessage, !errorMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return errorMessage
            }
            return "Unavailable"
        case .done:
            return "Downloaded"
        }
    }

    public static func formatByteCount(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0 KB" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024.0 {
            return "\(max(1, Int(kb.rounded()))) KB"
        }
        let mb = kb / 1024.0
        if mb < 1024.0 {
            return String(format: "%.1f MB", mb)
        }
        let gb = mb / 1024.0
        return String(format: "%.2f GB", gb)
    }
}

// MARK: - SponsorBlock Toast Logic

public enum SponsorBlockToastLogic {
    public static let autoDismissSeconds: TimeInterval = 6.0

    public static func categoryDisplayName(for rawCategory: String) -> String {
        switch rawCategory.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "sponsor":
            return "Sponsor"
        case "selfpromo":
            return "Self-Promotion"
        case "intro":
            return "Intro"
        case "outro":
            return "Outro"
        case "interaction":
            return "Interaction Reminder"
        default:
            let cleaned = rawCategory
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "_", with: " ")
            return cleaned.isEmpty ? "Segment" : cleaned.capitalized
        }
    }

    public static func skippedMessage(for rawCategory: String) -> String {
        "Skipped: \(categoryDisplayName(for: rawCategory))"
    }
}

// MARK: - Lyric Timing & Share Logic

public enum LyricToolsLogic {
    public static let minOffsetMs: Int64 = -5_000
    public static let maxOffsetMs: Int64 = 5_000
    public static let stepOffsetMs: Int64 = 250

    public static func clampOffsetMs(_ offsetMs: Int64) -> Int64 {
        min(max(offsetMs, minOffsetMs), maxOffsetMs)
    }

    public static func adjustedOffsetMs(_ current: Int64, delta: Int64) -> Int64 {
        clampOffsetMs(current + delta)
    }

    public static func effectivePositionMs(playbackMs: Int64, offsetMs: Int64) -> Int64 {
        max(0, playbackMs + clampOffsetMs(offsetMs))
    }

    public static func formatOffset(_ offsetMs: Int64) -> String {
        let clamped = clampOffsetMs(offsetMs)
        if clamped == 0 {
            return "0.00 s"
        }
        let seconds = Double(clamped) / 1000.0
        return String(format: "%+.2f s", seconds)
    }

    public static func shareText(title: String, artist: String, lines: [String]) -> String {
        let cleanLines = lines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !cleanLines.isEmpty else { return "" }

        let header: String
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty && !trimmedArtist.isEmpty {
            header = "\(trimmedTitle) — \(trimmedArtist)"
        } else if !trimmedTitle.isEmpty {
            header = trimmedTitle
        } else {
            header = trimmedArtist
        }

        let body = cleanLines.joined(separator: "\n")
        return header.isEmpty ? body : "\(header)\n\n\(body)"
    }
}

// MARK: - Local Audio Files Logic

public enum LocalAudioFilesLogic {
    public static let supportedExtensions: Set<String> = [
        "mp3", "m4a", "aac", "flac", "wav", "aiff", "aif", "alac", "caf", "mp4",
    ]

    public static func isSupportedAudioExtension(_ ext: String) -> Bool {
        supportedExtensions.contains(ext.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    /// Parses `"Artist - Title"` from a filename stem when audio metadata tags are missing.
    public static func fallbackMetadata(fromFileName fileName: String) -> (title: String, artist: String) {
        let withoutExt: String
        if let dot = fileName.lastIndex(of: "."), dot > fileName.startIndex {
            withoutExt = String(fileName[..<dot])
        } else {
            withoutExt = fileName
        }
        let cleaned = withoutExt
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let range = cleaned.range(of: " - ") {
            let left = String(cleaned[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let right = String(cleaned[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !left.isEmpty && !right.isEmpty {
                return (title: right, artist: left)
            }
        }
        return (title: cleaned.isEmpty ? "Untitled Audio" : cleaned, artist: "Local File")
    }
}

// MARK: - Recap Period Display Logic

public enum RecapPeriodDisplayLogic {
    public static func shortTitle(for rawPeriod: String) -> String {
        switch rawPeriod {
        case "week": return "Week"
        case "month": return "Month"
        case "year": return "Year"
        case "allTime": return "All Time"
        default: return rawPeriod.capitalized
        }
    }

    public static func sectionTitle(for rawPeriod: String) -> String {
        switch rawPeriod {
        case "week": return "This Week"
        case "month": return "This Month"
        case "year": return "This Year"
        case "allTime": return "All Time"
        default: return rawPeriod.capitalized
        }
    }
}
