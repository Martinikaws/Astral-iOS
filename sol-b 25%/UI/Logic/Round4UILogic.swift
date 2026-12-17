// SPDX-License-Identifier: GPL-3.0-only
// Unbuilt: not yet compiled with Xcode / swiftc on macOS.
// Pure Round 4 UI logic (Foundation-only, iOS 15+ / macOS 12+ SwiftPM testable):
// - Inbound Spotify / Astral deep-link and Jam invite URL parsing & canonical share URL builder
// - Jam roster sorting, availability, and host/guest permission rules
// - Spotify Connect device ordering, volume clamping, and stale-response protection
// - Friend Activity sorting & relative timestamp formatting
// - Source diagnostics & episode speed formatting

import Foundation

// MARK: - Inbound Deep Links & Share URLs

public enum InboundLinkTarget: Equatable, Sendable {
    case track(uri: String)
    case album(uri: String)
    case playlist(uri: String)
    case artist(uri: String)
    case show(uri: String)
    case episode(uri: String)
    case profile(userID: String)
    case jamInvite(token: String, rawURL: URL?)
}

public enum InboundLinkParser {
    private static let supportedEntityKinds: Set<String> = [
        "track", "album", "playlist", "artist", "show", "episode", "user"
    ]

    /// Parses an inbound `URL` (`spotify:...`, `https://open.spotify.com/...`, `astral://...`).
    /// Rejects non-HTTPS web links, URLs with userinfo/credentials, and malformed IDs.
    public static func parse(_ url: URL) -> InboundLinkTarget? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.user == nil,
              components.password == nil,
              let scheme = components.scheme?.lowercased() else {
            return nil
        }

        if scheme == "spotify" {
            return parseSpotifyURI(url.absoluteString)
        }

        if scheme == "astral" {
            let host = components.host?.lowercased() ?? ""
            let segments = pathSegments(from: components.path)
            if host == "jam", let first = segments.first, isValidJamToken(first) {
                return .jamInvite(token: first, rawURL: url)
            }
            if supportedEntityKinds.contains(host), let id = segments.first {
                return makeTarget(kind: host, id: id)
            }
            if segments.count >= 2 {
                let kind = segments[0].lowercased()
                let id = segments[1]
                if kind == "jam" && isValidJamToken(id) {
                    return .jamInvite(token: id, rawURL: url)
                }
                return makeTarget(kind: kind, id: id)
            }
            return nil
        }

        guard scheme == "https", let host = components.host?.lowercased() else {
            return nil
        }

        if host == "open.spotify.com" || host == "play.spotify.com" {
            var segments = pathSegments(from: components.path)
            if let first = segments.first, first.lowercased().hasPrefix("intl-") {
                segments.removeFirst()
            }
            guard segments.count >= 2 else { return nil }
            let kind = segments[0].lowercased()
            let identifier = segments[1]
            if kind == "socialsession" || kind == "jam" {
                guard isValidJamToken(identifier) else { return nil }
                return .jamInvite(token: identifier, rawURL: url)
            }
            return makeTarget(kind: kind, id: identifier)
        }

        return nil
    }

    /// Parses a raw `spotify:<kind>:<id>` URI string or an HTTPS Spotify URL string.
    public static func parse(text: String) -> InboundLinkTarget? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 2_048 else { return nil }
        if trimmed.lowercased().hasPrefix("spotify:") {
            return parseSpotifyURI(trimmed)
        }
        guard let url = URL(string: trimmed) else { return nil }
        return parse(url)
    }

    /// Extracts a Jam invite token from a URL, `spotify:socialsession:<token>`, or pasted bare token.
    public static func extractJamInviteToken(from input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let target = parse(text: trimmed) {
            if case .jamInvite(let token, _) = target {
                return token
            }
            return nil
        }
        if isValidJamToken(trimmed), trimmed.count >= 8 {
            return trimmed
        }
        return nil
    }

    /// Builds a canonical shareable `https://open.spotify.com/...` URL for a Spotify URI.
    public static func canonicalShareURL(forSpotifyURI uri: String) -> URL? {
        guard let target = parseSpotifyURI(uri) else { return nil }
        switch target {
        case .track(let u), .album(let u), .playlist(let u), .artist(let u), .show(let u), .episode(let u):
            let parts = u.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 3 else { return nil }
            return URL(string: "https://open.spotify.com/\(parts[1])/\(parts[2])")
        case .profile(let userID):
            return URL(string: "https://open.spotify.com/user/\(userID)")
        case .jamInvite(let token, _):
            return URL(string: "https://open.spotify.com/socialsession/\(token)")
        }
    }

    private static func parseSpotifyURI(_ raw: String) -> InboundLinkTarget? {
        // Strip query/fragment if any
        let cleaned = raw.split(whereSeparator: { $0 == "?" || $0 == "#" }).first.map(String.init) ?? raw
        let parts = cleaned.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, parts[0].lowercased() == "spotify" else { return nil }
        let kind = parts[1].lowercased()
        let id = parts[2]
        if kind == "socialsession" || kind == "jam" {
            guard isValidJamToken(id) else { return nil }
            return .jamInvite(token: id, rawURL: nil)
        }
        return makeTarget(kind: kind, id: id)
    }

    private static func makeTarget(kind: String, id: String) -> InboundLinkTarget? {
        switch kind {
        case "track":
            guard isValidBase62ID(id) else { return nil }
            return .track(uri: "spotify:track:\(id)")
        case "album":
            guard isValidBase62ID(id) else { return nil }
            return .album(uri: "spotify:album:\(id)")
        case "playlist":
            guard isValidBase62ID(id) else { return nil }
            return .playlist(uri: "spotify:playlist:\(id)")
        case "artist":
            guard isValidBase62ID(id) else { return nil }
            return .artist(uri: "spotify:artist:\(id)")
        case "show":
            guard isValidBase62ID(id) else { return nil }
            return .show(uri: "spotify:show:\(id)")
        case "episode":
            guard isValidBase62ID(id) else { return nil }
            return .episode(uri: "spotify:episode:\(id)")
        case "user":
            guard isValidUserID(id) else { return nil }
            return .profile(userID: id)
        default:
            return nil
        }
    }

    private static func pathSegments(from path: String) -> [String] {
        path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    }

    public static func isValidBase62ID(_ id: String) -> Bool {
        guard id.utf8.count == 22 else { return false }
        return id.utf8.allSatisfy { b in
            (48...57).contains(b) || (65...90).contains(b) || (97...122).contains(b)
        }
    }

    public static func isValidUserID(_ id: String) -> Bool {
        guard !id.isEmpty, id.utf8.count <= 128 else { return false }
        return id.utf8.allSatisfy { b in
            (48...57).contains(b) || (65...90).contains(b) || (97...122).contains(b)
                || b == 45 || b == 46 || b == 95
        }
    }

    public static func isValidJamToken(_ token: String) -> Bool {
        guard !token.isEmpty, token.utf8.count <= 256 else { return false }
        return token.utf8.allSatisfy { b in
            (48...57).contains(b) || (65...90).contains(b) || (97...122).contains(b)
                || b == 45 || b == 95
        }
    }
}

// MARK: - Jam Logic

public enum JamAvailabilityDecision: Equatable, Sendable {
    case available
    case restrictedFreeAccount
    case unsupportedProvider
    case unavailable(reason: String)
}

public struct JamParticipantDescriptor: Equatable, Identifiable, Sendable {
    public let id: String
    public let displayName: String
    public let isHost: Bool
    public let isCurrentUser: Bool

    public init(id: String, displayName: String, isHost: Bool, isCurrentUser: Bool = false) {
        self.id = id
        self.displayName = displayName
        self.isHost = isHost
        self.isCurrentUser = isCurrentUser
    }
}

public enum JamUILogic {
    public static func canStartJam(availability: JamAvailabilityDecision) -> Bool {
        availability == .available
    }

    public static func sortParticipants(_ participants: [JamParticipantDescriptor]) -> [JamParticipantDescriptor] {
        participants.sorted { lhs, rhs in
            if lhs.isHost != rhs.isHost {
                return lhs.isHost && !rhs.isHost
            }
            let cmp = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
            if cmp != .orderedSame {
                return cmp == .orderedAscending
            }
            return lhs.id < rhs.id
        }
    }

    public static func canControlPlayback(isHost: Bool, allowGuestControls: Bool) -> Bool {
        isHost || allowGuestControls
    }

    public static func canRemoveParticipant(actorIsHost: Bool, target: JamParticipantDescriptor) -> Bool {
        actorIsHost && !target.isHost && !target.isCurrentUser
    }
}

// MARK: - Spotify Connect Logic

public enum ConnectDeviceCategory: String, Codable, Equatable, Sendable {
    case smartphone
    case tablet
    case computer
    case speaker
    case tv
    case castAudio
    case car
    case gameConsole
    case unknown
}

public struct ConnectDeviceDescriptor: Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let category: ConnectDeviceCategory
    public let isActive: Bool
    public let isLocalDevice: Bool
    public let supportsVolume: Bool
    public let volumePercent: Int?

    public init(
        id: String,
        name: String,
        category: ConnectDeviceCategory,
        isActive: Bool,
        isLocalDevice: Bool,
        supportsVolume: Bool,
        volumePercent: Int?
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.isActive = isActive
        self.isLocalDevice = isLocalDevice
        self.supportsVolume = supportsVolume
        self.volumePercent = volumePercent
    }
}

public enum ConnectUILogic {
    public static func sortDevices(_ devices: [ConnectDeviceDescriptor]) -> [ConnectDeviceDescriptor] {
        devices.sorted { lhs, rhs in
            if lhs.isActive != rhs.isActive {
                return lhs.isActive && !rhs.isActive
            }
            if lhs.isLocalDevice != rhs.isLocalDevice {
                return lhs.isLocalDevice && !rhs.isLocalDevice
            }
            let cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if cmp != .orderedSame {
                return cmp == .orderedAscending
            }
            return lhs.id < rhs.id
        }
    }

    /// Protects a completed transfer or newer discovery response from being overwritten by a stale result.
    public static func shouldAcceptSnapshot(
        responseGeneration: Int,
        latestGeneration: Int,
        pendingTransferDeviceID: String?,
        snapshotActiveDeviceID: String?
    ) -> Bool {
        guard responseGeneration >= latestGeneration else { return false }
        if let pending = pendingTransferDeviceID,
           let active = snapshotActiveDeviceID,
           active != pending,
           responseGeneration == latestGeneration {
            return false
        }
        return true
    }

    public static func clampVolumePercent(_ value: Int) -> Int {
        min(max(value, 0), 100)
    }

    public static func sfSymbolName(for category: ConnectDeviceCategory) -> String {
        switch category {
        case .smartphone: return "iphone"
        case .tablet: return "ipad"
        case .computer: return "laptopcomputer"
        case .speaker: return "hifispeaker.fill"
        case .tv: return "tv.fill"
        case .castAudio: return "airplayaudio"
        case .car: return "car.fill"
        case .gameConsole: return "gamecontroller.fill"
        case .unknown: return "speaker.wave.2.fill"
        }
    }
}

// MARK: - Friend Activity Logic

public enum FriendActivityUILogic {
    public static func formatRelativeTime(timestampMs: Int64, nowMs: Int64) -> String {
        let deltaSec = max(0, (nowMs - timestampMs) / 1_000)
        if deltaSec < 60 {
            return "Just now"
        }
        let minutes = deltaSec / 60
        if minutes < 60 {
            return "\(minutes)m"
        }
        let hours = minutes / 60
        if hours < 24 {
            return "\(hours)h"
        }
        let days = hours / 24
        if days < 7 {
            return "\(days)d"
        }
        let weeks = days / 7
        return "\(weeks)w"
    }
}

// MARK: - Source Diagnostics & Episode Speed Formatting

public enum PlaybackDiagnosticsLogic {
    public static func sourceDisplayName(rawSource: String?) -> String {
        switch rawSource?.lowercased() {
        case "automatic": return "Automatic"
        case "provider": return "Provider Web Player"
        case "download": return "Offline Download"
        case "authorized": return "Local / Authorized File"
        default: return "Not Playing"
        }
    }

    public static func sourceExplanation(rawSource: String?) -> String {
        switch rawSource?.lowercased() {
        case "provider":
            return "Streaming directly through the signed-in provider web player. Stream encryption and transport are handled inside WebKit."
        case "download":
            return "Playing from an encrypted offline copy stored on this device."
        case "authorized":
            return "Playing directly from a user-imported local file or authorized media URL via native AVPlayer."
        case "automatic":
            return "Automatically chooses local files or downloads before falling back to the provider stream."
        default:
            return "Start playback to inspect the active audio source and output route."
        }
    }

    public static func qualityDisplayName(rawQuality: String) -> String {
        switch rawQuality.lowercased() {
        case "auto": return "Automatic"
        case "low": return "Low (Data Saver)"
        case "normal": return "Normal"
        case "high": return "High"
        case "very_high": return "Very High"
        default: return rawQuality
        }
    }

    public static func formatEpisodeSpeed(_ speed: Double) -> String {
        if abs(speed - 1.0) < 0.01 { return "1x" }
        if abs(speed - 2.0) < 0.01 { return "2x" }
        if abs(speed - 1.5) < 0.01 { return "1.5x" }
        return String(format: "%.3gx", speed)
    }
}
