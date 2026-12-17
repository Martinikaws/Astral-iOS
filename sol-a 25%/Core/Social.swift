// SPDX-License-Identifier: GPL-3.0-only
// Round 4: Jam, Spotify Connect, profiles and Friend Activity through the Spotify Web Player page.
// Behaviour follows Android v1.1.13 api-spotify SpotifyMore.kt (SpotifyJam, SpotifyDevices, SpotifyUsers).
// Every answer comes from Spotify; where the page lacks a service the call reports unsupported.
import Foundation

public enum SocialFailure: LocalizedError, Equatable, Sendable {
    case unsupported(String)
    case unconfirmed

    public var errorDescription: String? {
        switch self {
        case .unsupported(let reason): return reason
        case .unconfirmed: return "Spotify did not confirm the change. Refresh before trying again."
        }
    }
}

public enum CoreJamAvailability: Equatable, Sendable {
    case available, restrictedFreeAccount, unsupportedProvider
    case unavailable(String)
}

public struct CoreJamMember: Equatable, Sendable {
    /// The id the page's removeSessionMember takes: the username, else the member id.
    public let id: String
    public let name: String
    public let imageURL: URL?
    public let isHost: Bool
    public let isCurrentUser: Bool
}

public struct CoreJamSession: Equatable, Sendable {
    public let id: String
    public let joinToken: String?
    public let members: [CoreJamMember]
    public let isOwner: Bool
    /// Spotify's queue-only mode: guests may add songs but not control playback.
    public let queueOnly: Bool
    /// True when this device joined to stream the Jam itself, false when it controls the host.
    public var listensHere = false

    public var host: CoreJamMember? { members.first(where: \.isHost) }
}

public struct CoreConnectDevice: Equatable, Sendable {
    public let id: String
    public let name: String
    public let type: String
    public let isActive: Bool
    public let isLocal: Bool
    /// 0...1, nil when Spotify does not report one.
    public let volume: Double?
}

public struct CorePublicPlaylist: Equatable, Sendable {
    public let uri: String
    public let name: String
    public let ownerName: String?
    public let imageURL: URL?
}

public struct CoreUserProfile: Equatable, Sendable {
    public let id: String
    public let uri: String
    public let name: String
    public let imageURL: URL?
    public let followers: Int?
    public let following: Int?
    public let playlists: [CorePublicPlaylist]
    /// "Premium" or "Free" for the signed-in account only; nil when Spotify did not say.
    public var plan: String?
}

public struct CoreFriendActivity: Equatable, Sendable {
    public let userURI: String
    public let userName: String
    public let userImageURL: URL?
    public let trackURI: String
    public let trackName: String
    public let artistName: String
    public let albumName: String?
    public let contextURI: String?
    public let contextName: String?
    public let imageURL: URL?
    public let timestampMs: Int64

    public var userID: String {
        userURI.hasPrefix("spotify:user:") ? String(userURI.dropFirst("spotify:user:".count)) : userURI
    }
}

// MARK: - Pure readers (tested with fixtures)

enum SocialRead {
    typealias Object = CatalogRead.Object

    /// Session ids, join tokens and device ids: the only characters put into a URL path.
    static func validID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 256 && value.utf8.allSatisfy { byte in
            (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) || byte == 45 || byte == 95
        }
    }

    /// Spotify usernames predate the id rules; the page percent-encodes them.
    static func validUserID(_ value: String) -> Bool {
        !value.isEmpty && value.utf16.count <= 128 &&
            !value.unicodeScalars.contains { $0.value < 32 || "/?#%".unicodeScalars.contains($0) }
    }

    static func string(_ object: Object?, _ keys: String...) -> String? {
        for key in keys {
            if let value = object?[key] as? String, !value.isEmpty { return value }
        }
        return nil
    }

    static func bool(_ object: Object?, _ keys: String...) -> Bool? {
        for key in keys {
            if let value = object?[key] as? Bool { return value }
        }
        return nil
    }

    static func int(_ object: Object?, _ key: String) -> Int? {
        (object?[key] as? NSNumber)?.intValue
    }

    static func url(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value), url.scheme == "https", url.host != nil else { return nil }
        return url
    }

    /// Both answer forms: social-connect's snake_case JSON and the page service's camelCase.
    static func jamSession(_ value: Any?, me: String?, ownerByDefault: Bool = false) -> CoreJamSession? {
        guard let session = value as? Object,
              let id = string(session, "session_id", "sessionId"), validID(id) else { return nil }
        let owner = string(session, "session_owner_id", "sessionOwnerId")
        let snake = session["session_members"] as? [Object] ?? []
        let rows = snake.isEmpty ? session["sessionMembers"] as? [Object] ?? [] : snake
        let isOwner = bool(session, "is_session_owner", "isSessionOwner") ?? ownerByDefault
        let members: [CoreJamMember] = rows.compactMap { member in
            let username = string(member, "username")
            let memberID = string(member, "id")
            guard let key = username ?? memberID else { return nil }
            // session_owner_id is the member's id (hex), not its username.
            let host = bool(member, "is_host", "isHost") ?? (owner != nil && (memberID == owner || username == owner))
            let mine = (me != nil && username == me) || (isOwner && host)
            return CoreJamMember(id: key, name: string(member, "display_name", "displayName", "username") ?? key,
                                 imageURL: url(string(member, "image_url", "imageUrl", "large_image_url")),
                                 isHost: host, isCurrentUser: mine)
        }
        let token = string(session, "join_session_token", "joinSessionToken").flatMap { validID($0) ? $0 : nil }
        return CoreJamSession(id: id, joinToken: token, members: members, isOwner: isOwner,
                              queueOnly: bool(session, "queue_only_mode", "queueOnlyMode") ?? false)
    }

    static let jamUnconfirmed = "Spotify did not confirm Jam for this account."

    /// The page's "no" counts only for an account known to be free: Android v1.1.13 saw Premium
    /// accounts told RESTRICTED that could still start a Jam. Spotify's own answer decides.
    static func jamAvailability(status: String?, premium: Bool?, supported: Bool) -> CoreJamAvailability {
        guard supported else { return .unavailable("This Spotify web player does not offer Jam.") }
        switch status?.uppercased() ?? "" {
        case "ENABLED", "AVAILABLE": return .available
        case "RESTRICTED", "DISABLED":
            if premium == false { return .restrictedFreeAccount }
            return premium == true ? .available : .unavailable(jamUnconfirmed)
        default: return .unavailable(jamUnconfirmed)
        }
    }

    static func premium(product: String?) -> Bool? {
        guard let product = product?.trimmingCharacters(in: .whitespaces), !product.isEmpty else { return nil }
        return product.uppercased() != "FREE"
    }

    static func inviteURL(link: String?, token: String) -> URL? {
        if let url = url(link), ["spotify.link", "open.spotify.com", "spotify.app.link"].contains(url.host ?? "") {
            return url
        }
        return validID(token) ? URL(string: "https://open.spotify.com/socialsession/" + token) : nil
    }

    static func devices(_ value: Any?) -> [CoreConnectDevice]? {
        guard let rows = value as? [Object] else { return nil }
        return rows.compactMap { row in
            guard let id = row["id"] as? String, validID(id) else { return nil }
            var volume = (row["volume"] as? NSNumber)?.doubleValue
            // shortcut: the page reports 0...1 today; a connect-state 0...65535 value is scaled. Recheck on a live page.
            if let raw = volume, raw > 1, raw <= 65535 { volume = raw / 65535 }
            return CoreConnectDevice(id: id, name: row["name"] as? String ?? "", type: row["type"] as? String ?? "unknown",
                                     isActive: row["isActive"] as? Bool ?? false, isLocal: row["isLocal"] as? Bool ?? false,
                                     volume: volume.flatMap { $0.isFinite && $0 >= 0 && $0 <= 1 ? $0 : nil })
        }
    }

    /// The raw values of Agy1's ConnectDeviceCategory.
    static func deviceKind(_ type: String) -> String {
        switch type.lowercased().replacingOccurrences(of: "_", with: "") {
        case "smartphone", "phone": return "smartphone"
        case "tablet": return "tablet"
        case "computer", "desktop", "laptop": return "computer"
        case "speaker", "avr", "audiodongle": return "speaker"
        case "tv", "stb": return "tv"
        case "castaudio", "castvideo": return "castAudio"
        case "automobile", "car": return "car"
        case "gameconsole": return "gameConsole"
        default: return "unknown"
        }
    }

    static func volumePercent(_ volume: Double?) -> Int? {
        volume.map { min(100, max(0, Int(($0 * 100).rounded()))) }
    }

    /// presence-view/v1/buddylist: {friends: [{timestamp, user{uri,name,imageUrl}, track{uri,name,imageUrl,
    /// album{uri,name}, artist{uri,name}, context{uri,name}}}]}. Latest first; rows without a track are dropped.
    static func buddyList(_ value: Any?) -> [CoreFriendActivity]? {
        guard let rows = (value as? Object)?["friends"] as? [Object] else { return nil }
        return rows.compactMap { row -> CoreFriendActivity? in
            let user = row["user"] as? Object
            let track = row["track"] as? Object
            guard let userURI = string(user, "uri"), userURI.hasPrefix("spotify:user:"),
                  let trackURI = string(track, "uri") else { return nil }
            let artist = track?["artist"] as? Object
            let album = track?["album"] as? Object
            let context = track?["context"] as? Object
            return CoreFriendActivity(
                userURI: userURI, userName: string(user, "name") ?? String(userURI.dropFirst("spotify:user:".count)),
                userImageURL: url(string(user, "imageUrl")), trackURI: trackURI, trackName: string(track, "name") ?? "",
                artistName: string(artist, "name") ?? "", albumName: string(album, "name"),
                contextURI: string(context, "uri"), contextName: string(context, "name"),
                imageURL: url(string(track, "imageUrl")),
                timestampMs: (row["timestamp"] as? NSNumber)?.int64Value ?? 0)
        }.sorted { $0.timestampMs > $1.timestampMs }
    }

    /// user-profile-view/v3/profile/{id}.
    static func profile(_ value: Any?, id: String) -> CoreUserProfile? {
        guard let profile = value as? Object else { return nil }
        let uri = string(profile, "uri") ?? "spotify:user:" + id
        let rows = profile["public_playlists"] as? [Object] ?? []
        let playlists = rows.compactMap { row -> CorePublicPlaylist? in
            guard let uri = string(row, "uri"), CatalogRead.spotifyID(uri, kind: "playlist") else { return nil }
            return CorePublicPlaylist(uri: uri, name: string(row, "name") ?? "", ownerName: string(row, "owner_name"),
                                      imageURL: url(string(row, "image_url")))
        }
        return CoreUserProfile(id: id, uri: uri, name: string(profile, "name") ?? id, imageURL: url(string(profile, "image_url")),
                               followers: int(profile, "followers_count"), following: int(profile, "following_count"),
                               playlists: playlists, plan: nil)
    }
}

/// Connect's shared device state. A device list read before a transfer, an account change
/// or a newer read must not overwrite that newer state (Android SpotifyDevices.routeRevision).
struct ConnectRoute: Equatable {
    private(set) var devices: [CoreConnectDevice] = []
    private(set) var revision = 0

    mutating func begin() -> Int {
        revision &+= 1
        return revision
    }

    mutating func accept(_ snapshot: [CoreConnectDevice], from token: Int) -> Bool {
        guard token == revision else { return false }
        devices = snapshot
        return true
    }

    mutating func markActive(_ id: String) {
        revision &+= 1
        devices = devices.map {
            CoreConnectDevice(id: $0.id, name: $0.name, type: $0.type, isActive: $0.id == id, isLocal: $0.isLocal, volume: $0.volume)
        }
    }

    mutating func forget() {
        revision &+= 1
        devices = []
    }
}

// MARK: - Service

@MainActor
public final class CoreSocial {
    private unowned let core: AstralCoreService
    private var jam: CoreJamSession?
    private var listeningIn: String?
    private var route = ConnectRoute()
    private var owner: String?

    init(core: AstralCoreService) { self.core = core }

    /// The Jam and devices last read for the signed-in account.
    public var jamSession: CoreJamSession? { jam }
    public var devices: [CoreConnectDevice] { route.devices }

    /// Another account or a closed session: what was known belongs to the account that left.
    func forget() {
        jam = nil
        listeningIn = nil
        route.forget()
        owner = nil
    }

    private func spotify() throws -> SpotifyWebSession {
        guard case .spotify(let account) = core.session else {
            throw SocialFailure.unsupported("This needs a signed-in Spotify session.")
        }
        if owner != core.accountIdentifier {
            forget()
            owner = core.accountIdentifier
        }
        return account
    }

    /// nil: the page answered null (no Jam, or the service is missing).
    private func page(_ command: String, _ args: [String: Any] = [:], write: Bool = false) async throws -> Any? {
        let account = try spotify()
        let started = core.accountIdentifier
        let value = try await core.catalog(command) { _ in try await account.round4(command, args, write: write) }
        // A late answer for an account that has since left is dropped.
        guard core.accountIdentifier == started, owner == started else { throw CancellationError() }
        return value is NSNull ? nil : value
    }

    private func accountPremium() async throws -> Bool? {
        let account = try spotify()
        let root = try await core.catalog("accountAttributes") { _ in try await account.query(.accountAttributes) }
        return SocialRead.premium(product: root.path("data.me.account.product") as? String)
    }

    // MARK: Jam

    public func jamAvailability() async -> CoreJamAvailability {
        guard case .spotify = core.session else { return .unsupportedProvider }
        do {
            guard let status = try await page("jam.status") as? CatalogRead.Object else {
                return .unavailable(SocialRead.jamUnconfirmed)
            }
            let premium = try? await accountPremium()
            return SocialRead.jamAvailability(status: status["enabled"] as? String, premium: premium ?? nil,
                                              supported: status["supported"] as? Bool ?? false)
        } catch {
            return .unavailable(CoreProviderFailure.from(error)?.errorDescription ?? "Jam is unavailable right now.")
        }
    }

    /// Read from Spotify: also a Jam joined elsewhere, which the page does not know.
    public func refreshJam() async throws -> CoreJamSession? {
        guard let value = try await page("jam.current") else {
            jam = nil
            listeningIn = nil
            return nil
        }
        guard var session = SocialRead.jamSession(value, me: core.accountIdentifier) else {
            throw CoreProviderFailure.invalidResponse
        }
        session.listensHere = session.id == listeningIn
        jam = session
        return session
    }

    public func startJam() async throws -> CoreJamSession {
        if await jamAvailability() == .restrictedFreeAccount {
            throw SocialFailure.unsupported("Starting a Jam requires Spotify Premium.")
        }
        let value: Any?
        do {
            value = try await page("jam.start", write: true)
        } catch PageChannel.Failure.timeout {
            return try await jamAfterTimeout()
        }
        guard let session = SocialRead.jamSession(value, me: core.accountIdentifier, ownerByDefault: true) else {
            throw CoreProviderFailure.invalidResponse
        }
        jam = session
        listeningIn = nil
        return session
    }

    public func joinJam(token: String) async throws -> CoreJamSession {
        guard SocialRead.validID(token) else { throw CoreProviderFailure.invalidRequest }
        let value: Any?
        do {
            value = try await page("jam.join", ["token": token, "attempts": [UUID().uuidString, UUID().uuidString]],
                                   write: true)
        } catch PageChannel.Failure.timeout {
            return try await jamAfterTimeout()
        }
        guard let answer = value as? CatalogRead.Object,
              var session = SocialRead.jamSession(answer["session"], me: core.accountIdentifier) else {
            throw CoreProviderFailure.invalidResponse
        }
        let listening = answer["listening"] as? Bool == true
        session.listensHere = listening
        listeningIn = listening ? session.id : nil
        jam = session
        return session
    }

    /// A join or start can outlast the page's 15 s answer window and still succeed: ask Spotify.
    private func jamAfterTimeout() async throws -> CoreJamSession {
        guard let session = try await refreshJam() else { throw SocialFailure.unconfirmed }
        return session
    }

    /// The reference reads queue-only mode but has no way to change it from the web player.
    public func setJamGuestControls(_ allowed: Bool) async throws -> CoreJamSession {
        throw SocialFailure.unsupported("Guest controls can only be changed in the Spotify app.")
    }

    public func removeJamMember(id: String) async throws -> CoreJamSession {
        guard let current = jam, current.isOwner else {
            throw SocialFailure.unsupported("Only the Jam host can remove people.")
        }
        guard SocialRead.validUserID(id),
              let member = current.members.first(where: { $0.id == id }), !member.isHost, !member.isCurrentUser else {
            throw CoreProviderFailure.invalidRequest
        }
        guard try await page("jam.remove", ["id": id], write: true) != nil else {
            throw SocialFailure.unsupported("This Spotify web player cannot remove Jam guests.")
        }
        guard let after = try await refreshJam(), !after.members.contains(where: { $0.id == id }) else {
            throw SocialFailure.unconfirmed
        }
        return after
    }

    public func leaveJam() async throws {
        var current = jam
        if current == nil { current = try await refreshJam() }
        guard let current else { return }
        _ = try await page("jam.leave", ["id": current.id], write: true)
        jam = nil
        listeningIn = nil
    }

    public func endJam() async throws {
        var current = jam
        if current == nil { current = try await refreshJam() }
        guard let current else { return }
        guard current.isOwner else { throw SocialFailure.unsupported("Only the Jam host can end the Jam.") }
        _ = try await page("jam.end", ["id": current.id], write: true)
        jam = nil
        listeningIn = nil
    }

    /// The page's short link, else Spotify's own socialsession link (Android inviteLink).
    public func jamInviteURL() async throws -> URL? {
        guard let token = jam?.joinToken else { return nil }
        let link = try? await page("jam.invite", ["token": token]) as? String
        return SocialRead.inviteURL(link: link ?? nil, token: token)
    }

    /// The shared queue's added songs, as the page's player reads them; nil when the page cannot say.
    public func jamQueue() async throws -> [String]? {
        try await page("jam.queue") as? [String]
    }

    public func addToJamQueue(trackURI: String) async throws {
        guard CatalogRead.spotifyID(trackURI, kind: "track") else { throw CoreProviderFailure.invalidRequest }
        guard try await page("jam.queueAdd", ["uri": trackURI], write: true) != nil else {
            throw SocialFailure.unsupported("This Spotify web player cannot add to the queue.")
        }
    }

    // MARK: Connect

    public func connectDevices() async throws -> [CoreConnectDevice] {
        _ = try spotify()
        let token = route.begin()
        guard let value = try await page("connect.devices") else {
            throw SocialFailure.unsupported("This Spotify web player does not list Connect devices.")
        }
        guard let snapshot = SocialRead.devices(value) else { throw CoreProviderFailure.invalidResponse }
        return route.accept(snapshot, from: token) ? snapshot : route.devices
    }

    public func transferPlayback(to id: String, play: Bool) async throws {
        guard SocialRead.validID(id) else { throw CoreProviderFailure.invalidRequest }
        guard try await page("connect.transfer", ["id": id, "play": play], write: true) != nil else {
            throw SocialFailure.unsupported("This Spotify web player cannot transfer playback.")
        }
        let device = route.devices.first(where: { $0.id == id })
        route.markActive(id)
        core.connectTransferred(to: id, device: device)
    }

    /// Another device's volume, sent from the page's own device as the web player's slider does.
    public func setDeviceVolume(percent: Int, id: String) async throws {
        guard SocialRead.validID(id), let device = route.devices.first(where: { $0.id == id }), !device.isLocal else {
            throw SocialFailure.unsupported("Use the system volume for this device.")
        }
        let level = Double(min(100, max(0, percent))) / 100
        guard try await page("connect.volume", ["id": id, "volume": level], write: true) != nil else {
            throw SocialFailure.unsupported("This Spotify web player cannot change that device's volume.")
        }
    }

    // MARK: Profiles and Friend Activity

    public func currentProfile() async throws -> CoreUserProfile {
        guard let me = core.accountIdentifier else { throw CoreProviderFailure.signInRequired }
        var profile = try await userProfile(id: me)
        let premium = try? await accountPremium()
        profile.plan = (premium ?? nil).map { $0 ? "Premium" : "Free" }
        return profile
    }

    public func userProfile(id: String) async throws -> CoreUserProfile {
        guard SocialRead.validUserID(id) else { throw CoreProviderFailure.invalidRequest }
        guard let value = try await page("social.profile", ["id": id]),
              let profile = SocialRead.profile(value, id: id) else { throw CoreProviderFailure.invalidResponse }
        return profile
    }

    public func friendActivity() async throws -> [CoreFriendActivity] {
        guard let value = try await page("social.buddylist"), let rows = SocialRead.buddyList(value) else {
            throw CoreProviderFailure.invalidResponse
        }
        return rows
    }
}
